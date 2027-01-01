#include <napi/native_api.h>

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/announce_entry.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/error_code.hpp>
#include <libtorrent/fingerprint.hpp>
#include <libtorrent/hex.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/posix_disk_io.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/span.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cctype>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <functional>
#include <memory>
#include <mutex>
#include <shared_mutex>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <sys/socket.h>
#include <network/netmanager/net_connection.h>

// Only this shared library links with --wrap=socket. Resource HTTP and the
// local player proxy remain on their own NetworkKit sockets.
static std::atomic<bool> allowSystemProxy{false};

static std::mutex gDirectNetworkMutex;
static std::chrono::steady_clock::time_point gDirectNetworkExpires;
static int gDirectNetworkCached = -1;

static void InvalidateDirectNetworkCache()
{
    std::lock_guard<std::mutex> lock(gDirectNetworkMutex);
    gDirectNetworkExpires = std::chrono::steady_clock::time_point{};
    gDirectNetworkCached = -1;
}

static int DirectNetwork()
{
    using namespace std::chrono;
    std::lock_guard<std::mutex> lock(gDirectNetworkMutex);
    const auto now = steady_clock::now();
    if (now < gDirectNetworkExpires) return gDirectNetworkCached;
    gDirectNetworkCached = -1;
    gDirectNetworkExpires = now + seconds(2);
    NetConn_NetHandleList nets{};
    if (OH_NetConn_GetAllNets(&nets) != 0) return -1;
    NetConn_NetHandle primary{};
    const bool hasDefault = OH_NetConn_GetDefaultNet(&primary) == 0;
    int best = -1;
    for (int i = 0; i < nets.netHandleListSize; ++i) {
        auto& net = nets.netHandles[i];
        NetConn_NetCapabilities caps{};
        if (OH_NetConn_GetNetCapabilities(&net, &caps) != 0) continue;
        const auto has = [&](NetConn_NetCap cap) {
            const auto end = caps.netCaps + caps.netCapsSize;
            return std::find(caps.netCaps, end, cap) != end;
        };
        const auto bearer = [&](NetConn_NetBearerType type) {
            const auto end = caps.bearerTypes + caps.bearerTypesSize;
            return std::find(caps.bearerTypes, end, type) != end;
        };
        if (!has(NETCONN_NET_CAPABILITY_INTERNET) || !has(NETCONN_NET_CAPABILITY_NOT_VPN) ||
            bearer(NETCONN_BEARER_VPN) || net.netId <= 0) continue;
        const int rank = hasDefault && net.netId == primary.netId ? 4 :
            (has(NETCONN_NET_CAPABILITY_VALIDATED) ? 2 : 0) + (bearer(NETCONN_BEARER_CELLULAR) ? 0 : 1);
        if (rank > best) {
            best = rank;
            gDirectNetworkCached = net.netId;
        }
    }
    return gDirectNetworkCached;
}

extern "C" int __real_socket(int, int, int);
extern "C" int __wrap_socket(int domain, int type, int protocol)
{
    const int fd = __real_socket(domain, type, protocol);
    if (fd < 0 || allowSystemProxy.load() || (domain != AF_INET && domain != AF_INET6)) return fd;
    NetConn_NetHandle net{};
    net.netId = DirectNetwork();
    if (net.netId > 0 && OH_NetConn_BindSocket(fd, &net) == 0) return fd;
    close(fd);
    errno = ENETUNREACH;
    return -1;
}

namespace {
namespace lt = libtorrent;
using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;
constexpr int UploadBudget = 512 * 1024;
constexpr int DefaultListenPort = 51413;
constexpr const char* FastResumeFileName = "task.fastresume";
constexpr off_t MaxFastResumeBytes = 2 * 1024 * 1024;
constexpr auto FastResumeSaveInterval = std::chrono::seconds(60);
constexpr auto DhtPeriodicSaveInterval = std::chrono::seconds(300);
constexpr auto NetworkRefreshDebounce = std::chrono::milliseconds(1500);
constexpr size_t MaxTrackerHealthEntries = 512;

int NormalizeListenPort(int64_t raw)
{
    if (raw == 0 || (raw >= 1024 && raw <= 65535)) {
        return static_cast<int>(raw);
    }
    return DefaultListenPort;
}

int UnchokeSlotsForUpload(int uploadBytes)
{
    if (uploadBytes <= 0 || uploadBytes >= 2 * 1024 * 1024) {
        return 16;
    }
    if (uploadBytes >= 1024 * 1024) {
        return 10;
    }
    return 8;
}

bool IsHttpsUrl(const std::string& url)
{
    if (url.size() < 9) {
        return false;
    }
    static constexpr char prefix[] = "https://";
    for (size_t i = 0; i < 8; ++i) {
        if (std::tolower(static_cast<unsigned char>(url[i])) != prefix[i]) {
            return false;
        }
    }
    return true;
}

void AppendUniqueUrl(std::vector<std::string>& out, const std::string& url)
{
    if (std::find(out.begin(), out.end(), url) == out.end()) {
        out.push_back(url);
    }
}

void FilterHttpsWebSeeds(lt::add_torrent_params& params)
{
    std::vector<std::string> keptUrlSeeds;
    for (const auto& url : params.url_seeds) {
        if (IsHttpsUrl(url)) {
            AppendUniqueUrl(keptUrlSeeds, url);
        }
    }
    std::vector<std::string> keptHttpSeeds;
    for (const auto& url : params.http_seeds) {
        if (IsHttpsUrl(url)) {
            AppendUniqueUrl(keptHttpSeeds, url);
        }
    }
    bool droppedTorrentWebSeed = false;
    std::vector<std::string> tiUrlSeeds;
    std::vector<std::string> tiHttpSeeds;
    if (params.ti) {
        for (const auto& seed : params.ti->web_seeds()) {
            if (!IsHttpsUrl(seed.url)) {
                droppedTorrentWebSeed = true;
                continue;
            }
            if (seed.type == lt::web_seed_entry::url_seed) {
                AppendUniqueUrl(tiUrlSeeds, seed.url);
            } else {
                AppendUniqueUrl(tiHttpSeeds, seed.url);
            }
        }
    }
    if (droppedTorrentWebSeed) {
        for (const auto& url : tiUrlSeeds) {
            AppendUniqueUrl(keptUrlSeeds, url);
        }
        for (const auto& url : tiHttpSeeds) {
            AppendUniqueUrl(keptHttpSeeds, url);
        }
        params.flags |= lt::torrent_flags::override_web_seeds;
    } else {
        params.flags &= ~lt::torrent_flags::override_web_seeds;
    }
    params.url_seeds = std::move(keptUrlSeeds);
    params.http_seeds = std::move(keptHttpSeeds);
}

bool InfoHashesMatch(const lt::info_hash_t& expected, const lt::info_hash_t& actual)
{
    if (expected == actual) {
        return true;
    }
    if (expected.has_v1() && actual.has_v1() && expected.v1 == actual.v1) {
        return true;
    }
    if (expected.has_v2() && actual.has_v2() && expected.v2 == actual.v2) {
        return true;
    }
    return false;
}

bool WriteAtomicFile(const std::string& path, const std::vector<char>& buf, const char* tmpSuffix)
{
    const auto part = path + tmpSuffix;
    const int fd = open(part.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        return false;
    }
    size_t done = 0;
    while (done < buf.size()) {
        const auto count = write(fd, buf.data() + done, buf.size() - done);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            close(fd);
            unlink(part.c_str());
            return false;
        }
        done += static_cast<size_t>(count);
    }
    close(fd);
    if (rename(part.c_str(), path.c_str()) != 0) {
        unlink(part.c_str());
        return false;
    }
    return true;
}

struct TrackerHealth {
    uint32_t successes = 0;
    uint32_t failures = 0;
    uint32_t consecutiveFails = 0;
};

struct Task {
    std::string infoHash;
    std::string directory;
    lt::torrent_handle handle;
    std::shared_ptr<lt::session> isolatedSession;
    std::atomic<bool> cancelled{false};
    std::atomic<bool> suppressResumeSave{false};
    bool isDownloadTask = false;
    bool isPrivate = false;
    Clock::time_point lastResumeSave{};
    bool removing = false;
    std::shared_mutex workers;
    mutable std::mutex deadlineMutex;
    mutable std::mutex reannounceMutex;
    mutable Clock::time_point lastReannounce{};
    mutable int stagnantPieceIndex = -1;
    mutable int64_t stagnantPieceBytes = 0;
    mutable Clock::time_point stagnantSince{};
    mutable std::atomic<uint64_t> readGeneration{0};
    mutable lt::file_index_t lastFile{-1};
    mutable int lastFirstPiece = -1;
    mutable int lastEndPiece = -1;
    mutable int lastTopFirst = -1;
    mutable int lastTopLast = -1;
    mutable std::unordered_set<int> protectedHeadTailPieces;
    mutable std::unordered_map<int, int> protectedHeadTailDeadlines;
};

class Engine;
static std::atomic<Engine*> gActiveEngine{nullptr};

class Engine {
public:
    ~Engine() { Shutdown(); }

    void Start(std::string cacheDir, int port)
    {
        const int normalizedPort = NormalizeListenPort(port);
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (session_) {
                return;
            }
            cacheDir_ = std::move(cacheDir);
            listenPort_.store(normalizedPort, std::memory_order_relaxed);
            session_ = OpenSession(normalizedPort, false);
            stopping_ = false;
            netRefreshRequested_.store(false, std::memory_order_release);
            {
                std::lock_guard<std::mutex> dhtLock(dhtMutex_);
                lastDhtSave_ = Clock::now();
            }
            gActiveEngine.store(this, std::memory_order_release);
            RegisterNetworkCallbackLocked();
        }
        SetDiscovery(true);
        alerts_ = std::thread([this] {
            std::vector<lt::alert*> batch;
            auto lastPeriodicCheck = Clock::now();
            while (!stopping_) {
                session_->wait_for_alert(150ms);
                if (netRefreshRequested_.exchange(false, std::memory_order_acq_rel) && !stopping_) {
                    RefreshNetwork();
                }
                session_->pop_alerts(&batch);
                bool shouldWake = false;
                for (lt::alert* item : batch) {
                    if (lt::alert_cast<lt::metadata_received_alert>(item) ||
                        lt::alert_cast<lt::piece_finished_alert>(item)) {
                        shouldWake = true;
                        continue;
                    }
                    if (auto* rd = lt::alert_cast<lt::save_resume_data_alert>(item)) {
                        HandleSaveResumeDataAlert(*rd);
                        continue;
                    }
                    if (lt::alert_cast<lt::save_resume_data_failed_alert>(item)) {
                        CompletePendingResumeSave();
                        continue;
                    }
                    if (auto* sc = lt::alert_cast<lt::state_changed_alert>(item)) {
                        const bool fromReadyState =
                            sc->prev_state == lt::torrent_status::checking_files ||
                            sc->prev_state == lt::torrent_status::checking_resume_data ||
                            sc->prev_state == lt::torrent_status::finished ||
                            sc->prev_state == lt::torrent_status::seeding;
                        if (sc->state == lt::torrent_status::downloading && fromReadyState) {
                            sc->handle.force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval);
                            if (enableDht_.load(std::memory_order_relaxed)) {
                                sc->handle.force_dht_announce();
                            }
                            if (sc->prev_state == lt::torrent_status::checking_files) {
                                shouldWake = true;
                            }
                        }
                    }
                }
                if (shouldWake) {
                    Wake();
                }
                const auto now = Clock::now();
                if (!stopping_ && now - lastPeriodicCheck >= 5s) {
                    lastPeriodicCheck = now;
                    TriggerPeriodicSaves(now);
                }
            }
        });
    }

    void ScheduleNetworkRefresh()
    {
        netRefreshRequested_.store(true, std::memory_order_release);
    }

    int ListenPort() const
    {
        std::lock_guard<std::mutex> lock(engineMutex_);
        if (session_) {
            return static_cast<int>(session_->listen_port());
        }
        return listenPort_.load(std::memory_order_relaxed);
    }

    void RefreshNetwork()
    {
        const auto now = Clock::now();
        {
            std::lock_guard<std::mutex> lock(networkRefreshMutex_);
            if (lastNetworkRefresh_ != Clock::time_point{} &&
                now - lastNetworkRefresh_ < NetworkRefreshDebounce) {
                return;
            }
            lastNetworkRefresh_ = now;
        }
        InvalidateDirectNetworkCache();
        if (allowSystemProxy.load(std::memory_order_relaxed)) {
            RefreshSystemProxyFromOs(true);
        }
        std::vector<std::shared_ptr<Task>> snapshot;
        std::vector<std::shared_ptr<lt::session>> isolatedSnapshot;
        lt::session* baseSession = nullptr;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_ || stopping_) {
                return;
            }
            ++activeEngineOps_;
            baseSession = session_.get();
            snapshot.reserve(tasks_.size());
            for (const auto& item : tasks_) {
                snapshot.push_back(item.second);
                if (item.second->isolatedSession) {
                    isolatedSnapshot.push_back(item.second->isolatedSession);
                }
            }
        }
        OpGuard opGuard(*this);
        baseSession->reopen_network_sockets();
        RefreshRoute(*baseSession);
        for (const auto& iso : isolatedSnapshot) {
            iso->reopen_network_sockets();
            RefreshRoute(*iso);
        }
        const bool dhtEnabled = enableDht_.load(std::memory_order_relaxed);
        for (const auto& item : snapshot) {
            item->handle.force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval);
            if (dhtEnabled) {
                item->handle.force_dht_announce();
            }
        }
    }

    void TriggerResumeSaveIfEligible(Task& task)
    {
        if (!task.isDownloadTask || task.isolatedSession || task.suppressResumeSave.load(std::memory_order_acquire)) {
            return;
        }
        try {
            const auto st = task.handle.status(lt::status_flags_t{});
            if (!st.has_metadata ||
                st.state == lt::torrent_status::checking_files ||
                st.state == lt::torrent_status::checking_resume_data) {
                return;
            }
            {
                std::lock_guard<std::mutex> lock(engineMutex_);
                if (!session_ || stopping_ || task.removing) {
                    return;
                }
                task.lastResumeSave = Clock::now();
            }
            task.handle.save_resume_data(lt::torrent_handle::save_info_dict);
        } catch (...) {
            // Best-effort resume data trigger must never interrupt pause.
        }
    }

    void RecordTrackerHealth(const std::vector<lt::announce_entry>& trackers)
    {
        std::lock_guard<std::mutex> lock(trackerHealthMutex_);
        for (const auto& tracker : trackers) {
            bool anyOk = false;
            bool anyFail = false;
            for (const auto& endpoint : tracker.endpoints) {
                for (const auto& hash : endpoint.info_hashes) {
                    if (hash.start_sent && hash.fails == 0) {
                        anyOk = true;
                    } else if (hash.fails > 0) {
                        anyFail = true;
                    }
                }
            }
            if (!anyOk && !anyFail) {
                continue;
            }
            auto it = trackerHealth_.find(tracker.url);
            if (it == trackerHealth_.end()) {
                if (trackerHealth_.size() >= MaxTrackerHealthEntries) {
                    continue;
                }
                it = trackerHealth_.emplace(tracker.url, TrackerHealth{}).first;
            }
            if (anyOk) {
                ++it->second.successes;
                it->second.consecutiveFails = 0;
            } else {
                ++it->second.failures;
                ++it->second.consecutiveFails;
            }
        }
    }

    void RankTrackersByHealth(const std::vector<std::string>& candidates,
        std::vector<std::string>& healthy,
        std::vector<std::string>& normal,
        std::vector<std::string>& degraded) const
    {
        struct ScoredTracker {
            std::string url;
            double rate;
            uint32_t successes;
        };
        std::vector<ScoredTracker> healthyScored;
        {
            std::lock_guard<std::mutex> lock(trackerHealthMutex_);
            for (const auto& url : candidates) {
                const auto it = trackerHealth_.find(url);
                if (it == trackerHealth_.end()) {
                    normal.push_back(url);
                    continue;
                }
                const auto& h = it->second;
                if (h.successes > 0 && h.consecutiveFails < 3) {
                    const double total = static_cast<double>(h.successes + h.failures);
                    healthyScored.push_back({url, total > 0.0 ? static_cast<double>(h.successes) / total : 1.0, h.successes});
                } else if (h.consecutiveFails >= 3) {
                    degraded.push_back(url);
                } else {
                    normal.push_back(url);
                }
            }
        }
        std::stable_sort(healthyScored.begin(), healthyScored.end(),
            [](const ScoredTracker& a, const ScoredTracker& b) {
                if (a.rate != b.rate) return a.rate > b.rate;
                return a.successes > b.successes;
            });
        healthy.reserve(healthyScored.size());
        for (auto& item : healthyScored) {
            healthy.push_back(std::move(item.url));
        }
    }

    struct OpGuard {
        Engine& engine;
        explicit OpGuard(Engine& target) : engine(target) {}
        ~OpGuard() { engine.EndOp(); }
    };

    void EndOp()
    {
        std::lock_guard<std::mutex> lock(engineMutex_);
        if (activeEngineOps_ > 0) {
            --activeEngineOps_;
        }
        if (activeEngineOps_ == 0) {
            engineOpsCv_.notify_all();
        }
    }

    std::string Add(lt::add_torrent_params params, const std::string& root)
    {
        const auto hash = params.ti ? params.ti->info_hashes() : params.info_hashes;
        const std::string infoHash = HashToHex(hash);
        std::string id;
        bool stream = false;
        bool download = false;
        lt::session* baseSession = nullptr;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            stream = root == cacheDir_ + "/bt-stream";
            const auto downloadPrefix = cacheDir_ + "/bt-download/";
            download = root.rfind(downloadPrefix, 0) == 0 &&
                root.size() == downloadPrefix.size() + 36 &&
                root.find_first_not_of("0123456789abcdef-", downloadPrefix.size()) == std::string::npos;
            if (!session_ || stopping_ || (!stream && !download)) {
                throw "BT_INVALID_CACHE";
            }
            id = stream ? infoHash : root.substr(downloadPrefix.size());
            if (tasks_.count(id) || pendingAddIds_.count(id)) {
                throw "BT_SOURCE_ACTIVE";
            }
            pendingAddIds_.insert(id);
            ++activeEngineOps_;
            baseSession = session_.get();
        }
        OpGuard opGuard(*this);
        struct PendingAddGuard {
            Engine& engine;
            const std::string& id;
            bool active = true;
            ~PendingAddGuard()
            {
                if (!active) return;
                std::lock_guard<std::mutex> lock(engine.engineMutex_);
                engine.pendingAddIds_.erase(id);
            }
        } pendingGuard{*this, id};
        auto task = std::make_shared<Task>();
        task->infoHash = infoHash;
        task->directory = stream ? root + "/" + id : root;
        task->isDownloadTask = download;
        task->isPrivate = params.ti && params.ti->priv();
        task->lastResumeSave = Clock::now();
        params.save_path = task->directory;
        params.flags &= ~(lt::torrent_flags::auto_managed | lt::torrent_flags::paused);
        params.flags |= lt::torrent_flags::default_dont_download | lt::torrent_flags::duplicate_is_error;
        if (!task->isPrivate) {
            params.flags |= lt::torrent_flags::override_trackers;
        }
        FilterHttpsWebSeeds(params);
        if (download) {
            LoadFastResume(task->directory + "/" + FastResumeFileName, hash, params);
        }
        lt::error_code error;
        task->handle = baseSession->add_torrent(params, error);
        if (error == lt::errors::duplicate_torrent) {
            // Libtorrent deduplicates a swarm within a session. Independent file selections
            // and storage paths need independent handles when the swarm is already present.
            task->isolatedSession = OpenSession(0, true);
            params.flags |= lt::torrent_flags::paused;
            task->handle = task->isolatedSession->add_torrent(std::move(params), error);
        }
        if (error) {
            throw "BT_ADD_FAILED";
        }
        bool firstTask = false;
        bool aborted = false;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            pendingAddIds_.erase(id);
            pendingGuard.active = false;
            if (stopping_ || !session_) {
                aborted = true;
            } else {
                tasks_.emplace(id, task);
                firstTask = tasks_.size() == 1;
            }
        }
        if (aborted) {
            if (task->isolatedSession) {
                task->isolatedSession->remove_torrent(task->handle, lt::remove_flags_t{});
                task->isolatedSession.reset();
            } else {
                baseSession->remove_torrent(task->handle, lt::remove_flags_t{});
            }
            throw "BT_CANCELLED";
        }
        if (task->isolatedSession) {
            UpdateUploadBudget(true);
            task->handle.resume();
        }
        if (firstTask) {
            SetDiscovery(true);
        }
        if (enableDht_.load(std::memory_order_relaxed)) {
            task->handle.force_dht_announce();
        }
        return id;
    }

    std::shared_ptr<Task> Find(const std::string& id) const
    {
        std::lock_guard<std::mutex> lock(engineMutex_);
        const auto item = tasks_.find(id);
        return item == tasks_.end() ? nullptr : item->second;
    }

    void UpdateSettings(int upload, int download, bool dht, bool lsd, bool proxy, int listenPort = -1)
    {
        uploadLimitBytes_.store(upload, std::memory_order_relaxed);
        downloadLimitBytes_.store(download, std::memory_order_relaxed);
        enableDht_.store(dht, std::memory_order_relaxed);
        enableLsd_.store(lsd, std::memory_order_relaxed);
        UpdateRoute(proxy);
        bool hasSession = false;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            hasSession = static_cast<bool>(session_);
        }
        if (hasSession) {
            if (listenPort >= 0) {
                const int normalized = NormalizeListenPort(listenPort);
                if (normalized != listenPort_.load(std::memory_order_relaxed)) {
                    listenPort_.store(normalized, std::memory_order_relaxed);
                    ApplyListenPort(normalized);
                }
            }
            UpdateUploadBudget(false);
            SetDiscovery(true);
        }
    }

    void UpdateRoute(bool allow)
    {
        std::string host;
        int port = 0;
        if (allow) {
            auto proxy = std::make_unique<NetConn_HttpProxy>();
            if (OH_NetConn_GetDefaultHttpProxy(proxy.get()) == 0 && proxy->host[0] && proxy->port) {
                host = proxy->host;
                port = proxy->port;
            }
        }
        const bool changed = allowSystemProxy.exchange(allow) != allow;
        {
            std::lock_guard<std::mutex> lock(routeMutex_);
            if (!changed && host == proxyHost_ && port == proxyPort_) return;
            proxyHost_ = std::move(host);
            proxyPort_ = port;
        }
        std::vector<std::shared_ptr<Task>> snapshot;
        std::vector<std::shared_ptr<lt::session>> isolatedSnapshot;
        lt::session* baseSession = nullptr;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_) return;
            baseSession = session_.get();
            snapshot.reserve(tasks_.size());
            for (const auto& item : tasks_) {
                snapshot.push_back(item.second);
                if (item.second->isolatedSession) {
                    isolatedSnapshot.push_back(item.second->isolatedSession);
                }
            }
        }
        RefreshRoute(*baseSession);
        for (const auto& iso : isolatedSnapshot) {
            RefreshRoute(*iso);
        }
        for (const auto& item : snapshot) {
            auto& task = *item;
            task.handle.clear_peers();
            task.handle.force_reannounce();
            if (enableDht_.load(std::memory_order_relaxed)) {
                task.handle.force_dht_announce();
            }
        }
    }

    std::shared_ptr<Task> PrepareRemove(const std::string& id)
    {
        std::shared_ptr<Task> task;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_ || stopping_) {
                return nullptr;
            }
            const auto item = tasks_.find(id);
            if (item == tasks_.end() || item->second->removing) {
                return nullptr;
            }
            task = item->second;
            task->cancelled = true;
            task->removing = true;
            ++activeEngineOps_;
        }
        Wake();
        return task;
    }

    void CancelPrepareRemove(const std::shared_ptr<Task>& task)
    {
        std::lock_guard<std::mutex> lock(engineMutex_);
        task->removing = false;
        if (activeEngineOps_ > 0) {
            --activeEngineOps_;
        }
        if (activeEngineOps_ == 0) {
            engineOpsCv_.notify_all();
        }
    }

    void FinishRemove(const std::string& id, const std::shared_ptr<Task>& task, bool deleteFiles)
    {
        OpGuard opGuard(*this);
        task->cancelled = true;
        Wake();
        const std::unique_lock lock(task->workers);
        std::shared_ptr<lt::session> isolatedCopy;
        {
            std::lock_guard<std::mutex> engineLock(engineMutex_);
            isolatedCopy = task->isolatedSession;
        }
        const bool isolated = static_cast<bool>(isolatedCopy);
        if (deleteFiles) {
            task->suppressResumeSave.store(true, std::memory_order_release);
        } else if (!isolated && task->isDownloadTask) {
            TriggerResumeSaveAndWait({task}, 400ms);
        }
        auto& session = isolated ? *isolatedCopy : *session_;
        session.remove_torrent(task->handle, deleteFiles ? lt::session::delete_files : lt::remove_flags_t{});
        if (deleteFiles && task->isDownloadTask) {
            const std::string resumePath = task->directory + "/" + FastResumeFileName;
            unlink(resumePath.c_str());
            unlink((resumePath + ".tmp").c_str());
        }
        bool empty = false;
        {
            std::lock_guard<std::mutex> engineLock(engineMutex_);
            task->isolatedSession.reset();
            tasks_.erase(id);
            empty = tasks_.empty();
        }
        isolatedCopy.reset();
        if (isolated) {
            UpdateUploadBudget(false);
        }
        const auto now = Clock::now();
        bool shouldSaveDht = false;
        {
            std::lock_guard<std::mutex> dhtLock(dhtMutex_);
            shouldSaveDht = empty || lastDhtSave_ == Clock::time_point{} ||
                now - lastDhtSave_ >= std::chrono::seconds(60);
        }
        if (shouldSaveDht) {
            SaveDhtState(true);
        }
        // Keep DHT/LSD warm across tasks (respecting enableDht_ / enableLsd_) for faster subsequent peer discovery.
    }

    void Remove(const std::string& id, bool deleteFiles)
    {
        auto task = PrepareRemove(id);
        if (task) {
            FinishRemove(id, task, deleteFiles);
        }
    }

    void Shutdown()
    {
        std::vector<std::shared_ptr<Task>> saveTargets;
        bool hadSession = false;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_) {
                return;
            }
            hadSession = true;
            for (const auto& item : tasks_) {
                if (item.second->isDownloadTask && !item.second->isolatedSession &&
                    !item.second->suppressResumeSave.load(std::memory_order_acquire)) {
                    saveTargets.push_back(item.second);
                }
            }
        }
        if (hadSession && !saveTargets.empty()) {
            TriggerResumeSaveAndWait(saveTargets, 500ms);
        }
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_) {
                return;
            }
            gActiveEngine.store(nullptr, std::memory_order_release);
            UnregisterNetworkCallbackLocked();
            stopping_ = true;
            for (auto& item : tasks_) {
                item.second->cancelled = true;
            }
        }
        Wake();
        std::unordered_map<std::string, std::shared_ptr<Task>> remaining;
        {
            std::unique_lock<std::mutex> lock(engineMutex_);
            engineOpsCv_.wait(lock, [this] { return activeEngineOps_ == 0; });
            remaining = std::move(tasks_);
            tasks_.clear();
        }
        for (auto& item : remaining) {
            const std::unique_lock lock(item.second->workers);
            item.second->isolatedSession.reset();
        }
        remaining.clear();
        if (alerts_.joinable()) {
            alerts_.join();
        }
        std::thread dhtThread;
        {
            std::lock_guard<std::mutex> dhtLock(dhtMutex_);
            dhtThread = std::move(dhtSaveThread_);
        }
        if (dhtThread.joinable()) {
            dhtThread.join();
        }
        SaveDhtState(false);
        std::lock_guard<std::mutex> lock(engineMutex_);
        session_.reset();
    }

    void Wait(const Task& task, Clock::time_point deadline, const std::function<bool()>& ready)
    {
        for (;;) {
            std::unique_lock<std::mutex> lock(signalMutex_);
            const auto version = signalVersion_;
            lock.unlock();
            CheckActive(task);
            if (ready()) {
                CheckActive(task);
                return;
            }
            if (Clock::now() >= deadline) {
                throw "BT_TIMEOUT";
            }
            lock.lock();
            signal_.wait_until(lock, std::min(deadline, Clock::now() + 150ms), [&] {
                return task.cancelled || version != signalVersion_;
            });
        }
    }

    void ForceReannounce(const Task& task) const
    {
        task.handle.force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval);
        if (enableDht_.load(std::memory_order_relaxed)) {
            task.handle.force_dht_announce();
        }
        if (enableLsd_.load(std::memory_order_relaxed)) {
            task.handle.force_lsd_announce();
        }
    }

    void Wake()
    {
        {
            std::lock_guard<std::mutex> lock(signalMutex_);
            ++signalVersion_;
        }
        signal_.notify_all();
    }

    static void CheckActive(const Task& task)
    {
        if (task.cancelled) {
            throw "BT_CANCELLED";
        }
    }

private:
    static void OnNetworkAvailableCb(NetConn_NetHandle*)
    {
        InvalidateDirectNetworkCache();
        if (auto* active = gActiveEngine.load(std::memory_order_acquire)) {
            active->ScheduleNetworkRefresh();
        }
    }

    static void OnNetCapabilitiesChangeCb(NetConn_NetHandle*, NetConn_NetCapabilities*)
    {
        InvalidateDirectNetworkCache();
        if (auto* active = gActiveEngine.load(std::memory_order_acquire)) {
            active->ScheduleNetworkRefresh();
        }
    }

    static void OnConnectionPropertiesCb(NetConn_NetHandle*, NetConn_ConnectionProperties*)
    {
        InvalidateDirectNetworkCache();
        if (auto* active = gActiveEngine.load(std::memory_order_acquire)) {
            active->ScheduleNetworkRefresh();
        }
    }

    static void OnNetLostCb(NetConn_NetHandle*)
    {
        InvalidateDirectNetworkCache();
    }

    static void OnNetUnavailableCb()
    {
        InvalidateDirectNetworkCache();
    }

    static void OnNetBlockStatusChangeCb(NetConn_NetHandle*, bool blocked)
    {
        InvalidateDirectNetworkCache();
        if (!blocked) {
            if (auto* active = gActiveEngine.load(std::memory_order_acquire)) {
                active->ScheduleNetworkRefresh();
            }
        }
    }

    void RegisterNetworkCallbackLocked()
    {
        if (netCallbackRegistered_) {
            return;
        }
        static NetConn_NetConnCallback callback = {
            OnNetworkAvailableCb,
            OnNetCapabilitiesChangeCb,
            OnConnectionPropertiesCb,
            OnNetLostCb,
            OnNetUnavailableCb,
            OnNetBlockStatusChangeCb
        };
        uint32_t callbackId = 0;
        if (OH_NetConn_RegisterDefaultNetConnCallback(&callback, &callbackId) == 0) {
            netCallbackId_ = callbackId;
            netCallbackRegistered_ = true;
        }
    }

    void UnregisterNetworkCallbackLocked()
    {
        if (!netCallbackRegistered_) {
            return;
        }
        OH_NetConn_UnregisterNetConnCallback(netCallbackId_);
        netCallbackRegistered_ = false;
        netCallbackId_ = 0;
    }

    void RefreshSystemProxyFromOs(bool allow)
    {
        std::string host;
        int port = 0;
        if (allow) {
            auto proxy = std::make_unique<NetConn_HttpProxy>();
            if (OH_NetConn_GetDefaultHttpProxy(proxy.get()) == 0 && proxy->host[0] && proxy->port) {
                host = proxy->host;
                port = proxy->port;
            }
        }
        std::lock_guard<std::mutex> lock(routeMutex_);
        proxyHost_ = std::move(host);
        proxyPort_ = port;
    }

    void ApplyListenPort(int port)
    {
        std::vector<std::shared_ptr<Task>> snapshot;
        lt::session* baseSession = nullptr;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_ || stopping_) {
                return;
            }
            ++activeEngineOps_;
            baseSession = session_.get();
            snapshot.reserve(tasks_.size());
            for (const auto& item : tasks_) {
                snapshot.push_back(item.second);
            }
        }
        OpGuard opGuard(*this);
        lt::settings_pack pack;
        pack.set_str(lt::settings_pack::listen_interfaces,
            "0.0.0.0:" + std::to_string(port) + ",[::]:" + std::to_string(port));
        baseSession->apply_settings(pack);
        const bool dhtEnabled = enableDht_.load(std::memory_order_relaxed);
        for (const auto& item : snapshot) {
            item->handle.force_reannounce(0, -1, lt::torrent_handle::ignore_min_interval);
            if (dhtEnabled) {
                item->handle.force_dht_announce();
            }
        }
    }

    static void LoadFastResume(const std::string& resumePath, const lt::info_hash_t& expectedHash,
        lt::add_torrent_params& params)
    {
        const int fd = open(resumePath.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
        if (fd < 0) {
            return;
        }
        struct stat st{};
        if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || st.st_size > MaxFastResumeBytes) {
            close(fd);
            unlink(resumePath.c_str());
            return;
        }
        std::vector<char> buf(static_cast<size_t>(st.st_size));
        size_t done = 0;
        while (done < buf.size()) {
            const auto count = read(fd, buf.data() + done, buf.size() - done);
            if (count < 0 && errno == EINTR) {
                continue;
            }
            if (count <= 0) {
                close(fd);
                unlink(resumePath.c_str());
                return;
            }
            done += static_cast<size_t>(count);
        }
        close(fd);
        try {
            lt::error_code ec;
            auto resumed = lt::read_resume_data(
                lt::span<char const>(buf.data(), static_cast<std::ptrdiff_t>(buf.size())), ec);
            if (ec || !InfoHashesMatch(expectedHash, resumed.info_hashes)) {
                unlink(resumePath.c_str());
                return;
            }
            params.peers = std::move(resumed.peers);
            params.banned_peers = std::move(resumed.banned_peers);
            params.have_pieces = std::move(resumed.have_pieces);
            params.unfinished_pieces = std::move(resumed.unfinished_pieces);
            params.verified_pieces = std::move(resumed.verified_pieces);
            params.piece_priorities = std::move(resumed.piece_priorities);
            params.file_priorities = std::move(resumed.file_priorities);
            params.merkle_trees = std::move(resumed.merkle_trees);
            params.merkle_tree_mask = std::move(resumed.merkle_tree_mask);
            params.verified_leaf_hashes = std::move(resumed.verified_leaf_hashes);
            params.total_uploaded = resumed.total_uploaded;
            params.total_downloaded = resumed.total_downloaded;
            params.active_time = resumed.active_time;
            params.finished_time = resumed.finished_time;
            params.seeding_time = resumed.seeding_time;
            params.added_time = resumed.added_time;
            params.completed_time = resumed.completed_time;
            params.last_seen_complete = resumed.last_seen_complete;
            params.last_download = resumed.last_download;
            params.last_upload = resumed.last_upload;
        } catch (...) {
            unlink(resumePath.c_str());
        }
    }

    void CompletePendingResumeSave()
    {
        std::lock_guard<std::mutex> lock(resumeSaveMutex_);
        if (pendingResumeSaves_ > 0) {
            --pendingResumeSaves_;
        }
        if (pendingResumeSaves_ == 0) {
            resumeSaveCv_.notify_all();
        }
    }

    void HandleSaveResumeDataAlert(const lt::save_resume_data_alert& alert)
    {
        std::string targetDir;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            for (const auto& item : tasks_) {
                if (item.second->handle == alert.handle) {
                    if (item.second->isDownloadTask && !item.second->isolatedSession &&
                        !item.second->suppressResumeSave.load(std::memory_order_acquire)) {
                        targetDir = item.second->directory;
                    }
                    break;
                }
            }
        }
        if (!targetDir.empty()) {
            try {
                auto buf = lt::write_resume_data_buf(alert.params);
                if (!buf.empty() && buf.size() <= static_cast<size_t>(MaxFastResumeBytes)) {
                    (void)WriteAtomicFile(targetDir + "/" + FastResumeFileName, buf, ".tmp");
                }
            } catch (...) {
                // Best-effort persistence must never interrupt the alert loop.
            }
        }
        CompletePendingResumeSave();
    }

    void TriggerResumeSaveAndWait(const std::vector<std::shared_ptr<Task>>& targets,
        std::chrono::milliseconds timeout)
    {
        if (!alerts_.joinable() || targets.empty()) {
            return;
        }
        int triggered = 0;
        for (const auto& task : targets) {
            if (!task || !task->isDownloadTask || task->isolatedSession ||
                task->suppressResumeSave.load(std::memory_order_acquire)) {
                continue;
            }
            bool counted = false;
            try {
                const auto st = task->handle.status(lt::status_flags_t{});
                if (!st.has_metadata ||
                    st.state == lt::torrent_status::checking_files ||
                    st.state == lt::torrent_status::checking_resume_data) {
                    continue;
                }
                {
                    std::lock_guard<std::mutex> lock(resumeSaveMutex_);
                    ++pendingResumeSaves_;
                }
                counted = true;
                task->handle.save_resume_data(lt::torrent_handle::save_info_dict);
                ++triggered;
            } catch (...) {
                if (counted) {
                    CompletePendingResumeSave();
                }
            }
        }
        if (triggered > 0) {
            std::unique_lock<std::mutex> lock(resumeSaveMutex_);
            resumeSaveCv_.wait_for(lock, timeout, [this] { return pendingResumeSaves_ == 0; });
        }
    }

    void TriggerPeriodicSaves(Clock::time_point now)
    {
        std::vector<lt::torrent_handle> resumeHandles;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_ || stopping_) {
                return;
            }
            for (const auto& item : tasks_) {
                auto& task = *item.second;
                if (!task.isDownloadTask || task.isolatedSession || task.removing ||
                    task.suppressResumeSave.load(std::memory_order_acquire)) {
                    continue;
                }
                if (now - task.lastResumeSave < FastResumeSaveInterval) {
                    continue;
                }
                task.lastResumeSave = now;
                resumeHandles.push_back(task.handle);
            }
        }
        for (const auto& handle : resumeHandles) {
            try {
                const auto st = handle.status(lt::status_flags_t{});
                if (!st.has_metadata ||
                    st.state == lt::torrent_status::checking_files ||
                    st.state == lt::torrent_status::checking_resume_data) {
                    continue;
                }
                handle.save_resume_data(lt::torrent_handle::save_info_dict);
            } catch (...) {
                // Ignore invalid or concurrently removed handles.
            }
        }
        bool shouldSaveDht = false;
        {
            std::lock_guard<std::mutex> dhtLock(dhtMutex_);
            shouldSaveDht = lastDhtSave_ == Clock::time_point{} ||
                now - lastDhtSave_ >= DhtPeriodicSaveInterval;
        }
        if (shouldSaveDht) {
            SaveDhtState(true);
        }
    }

    static std::string HashToHex(const lt::info_hash_t& hash)
    {
        return lt::aux::to_hex(hash.has_v1() ? hash.v1.to_string() : hash.v2.to_string());
    }

    std::string DhtStatePath() const
    {
        return cacheDir_ + "/bt-dht-state.bin";
    }

    void LoadDhtState(lt::session_params& params) const
    {
        if (cacheDir_.empty()) {
            return;
        }
        constexpr off_t MaxDhtStateBytes = 512 * 1024;
        const auto path = DhtStatePath();
        const int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
        if (fd < 0) {
            return;
        }
        struct stat st{};
        if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || st.st_size > MaxDhtStateBytes) {
            close(fd);
            return;
        }
        std::vector<char> buf(static_cast<size_t>(st.st_size));
        size_t done = 0;
        while (done < buf.size()) {
            const auto count = read(fd, buf.data() + done, buf.size() - done);
            if (count < 0 && errno == EINTR) {
                continue;
            }
            if (count <= 0) {
                close(fd);
                return;
            }
            done += static_cast<size_t>(count);
        }
        close(fd);
        try {
            auto restored = lt::read_session_params(
                lt::span<char const>(buf.data(), static_cast<std::ptrdiff_t>(buf.size())),
                lt::session::save_dht_state);
            if (restored.dht_state.nodes.size() >= 8 || restored.dht_state.nodes6.size() >= 8) {
                params.dht_state = std::move(restored.dht_state);
            } else {
                unlink(path.c_str());
            }
        } catch (...) {
            // Fall back silently to an empty DHT routing table when persisted state is corrupt.
        }
    }

    static void WriteDhtStateFile(const std::string& path, const std::vector<char>& buf)
    {
        try {
            const auto part = path + ".part";
            const int fd = open(part.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0600);
            if (fd < 0) {
                return;
            }
            size_t done = 0;
            while (done < buf.size()) {
                const auto count = write(fd, buf.data() + done, buf.size() - done);
                if (count < 0 && errno == EINTR) {
                    continue;
                }
                if (count <= 0) {
                    close(fd);
                    unlink(part.c_str());
                    return;
                }
                done += static_cast<size_t>(count);
            }
            close(fd);
            if (rename(part.c_str(), path.c_str()) != 0) {
                unlink(part.c_str());
                return;
            }
        } catch (...) {
            // Best-effort persistence must never interrupt shutdown or task removal.
        }
    }

    void SaveDhtState(bool async)
    {
        if (!session_ || !enableDht_.load(std::memory_order_relaxed) || cacheDir_.empty()) {
            return;
        }
        constexpr size_t MaxDhtStateBytes = 512 * 1024;
        try {
            const auto state = session_->session_state(lt::session::save_dht_state);
            if (state.dht_state.nodes.size() < 16 && state.dht_state.nodes6.size() < 8) {
                return;
            }
            auto buf = lt::write_session_params_buf(state, lt::session::save_dht_state);
            if (buf.empty() || buf.size() > MaxDhtStateBytes) {
                return;
            }
            const auto path = DhtStatePath();
            if (!async) {
                std::thread previous;
                {
                    std::lock_guard<std::mutex> dhtLock(dhtMutex_);
                    if (buf == lastDhtBuf_) {
                        return;
                    }
                    lastDhtBuf_ = buf;
                    lastDhtSave_ = Clock::now();
                    previous = std::move(dhtSaveThread_);
                }
                if (previous.joinable()) {
                    previous.join();
                }
                WriteDhtStateFile(path, buf);
                return;
            }
            std::thread previous;
            {
                std::lock_guard<std::mutex> dhtLock(dhtMutex_);
                if (buf == lastDhtBuf_ || dhtSaveInFlight_.load(std::memory_order_acquire)) {
                    return;
                }
                previous = std::move(dhtSaveThread_);
                lastDhtBuf_ = buf;
                lastDhtSave_ = Clock::now();
                dhtSaveInFlight_.store(true, std::memory_order_release);
            }
            if (previous.joinable()) {
                previous.join();
            }
            try {
                std::thread worker([this, path, data = std::move(buf)]() {
                    WriteDhtStateFile(path, data);
                    dhtSaveInFlight_.store(false, std::memory_order_release);
                });
                std::lock_guard<std::mutex> dhtLock(dhtMutex_);
                dhtSaveThread_ = std::move(worker);
            } catch (...) {
                dhtSaveInFlight_.store(false, std::memory_order_release);
                std::lock_guard<std::mutex> dhtLock(dhtMutex_);
                lastDhtBuf_.clear();
            }
        } catch (...) {
            // Best-effort persistence must never interrupt shutdown or task removal.
        }
    }

    void ConfigureProxy(lt::settings_pack& settings) const
    {
        std::string host;
        int port = 0;
        {
            std::lock_guard<std::mutex> lock(routeMutex_);
            host = proxyHost_;
            port = proxyPort_;
        }
        const bool active = !host.empty();
        settings.set_int(lt::settings_pack::proxy_type, active ? lt::settings_pack::http : lt::settings_pack::none);
        settings.set_str(lt::settings_pack::proxy_hostname, host);
        settings.set_int(lt::settings_pack::proxy_port, port);
        settings.set_bool(lt::settings_pack::proxy_peer_connections, active);
        settings.set_bool(lt::settings_pack::proxy_tracker_connections, active);
        settings.set_bool(lt::settings_pack::proxy_hostnames, active);
    }

    void RefreshRoute(lt::session& session) const
    {
        // Recreate the UDP listeners as well: uTP and DHT reuse their existing sockets.
        const auto interfaces = session.get_settings().get_str(lt::settings_pack::listen_interfaces);
        lt::settings_pack reset;
        reset.set_str(lt::settings_pack::listen_interfaces, "");
        session.apply_settings(reset);
        lt::settings_pack next;
        ConfigureProxy(next);
        next.set_str(lt::settings_pack::listen_interfaces, interfaces);
        session.apply_settings(next);
    }

    std::unique_ptr<lt::session> OpenSession(int port, bool isolated) const
    {
        lt::settings_pack settings;
        settings.set_str(lt::settings_pack::listen_interfaces,
            "0.0.0.0:" + std::to_string(port) + ",[::]:" + std::to_string(port));
        settings.set_bool(lt::settings_pack::enable_dht, enableDht_.load(std::memory_order_relaxed));
        settings.set_bool(lt::settings_pack::enable_lsd, enableLsd_.load(std::memory_order_relaxed));
        settings.set_bool(lt::settings_pack::enable_incoming_tcp, true);
        settings.set_bool(lt::settings_pack::enable_outgoing_tcp, true);
        settings.set_bool(lt::settings_pack::enable_incoming_utp, true);
        settings.set_bool(lt::settings_pack::enable_outgoing_utp, true);
        settings.set_bool(lt::settings_pack::enable_upnp, true);
        settings.set_bool(lt::settings_pack::enable_natpmp, true);
        settings.set_bool(lt::settings_pack::ssrf_mitigation, false);
        settings.set_bool(lt::settings_pack::announce_to_all_trackers, true);
        settings.set_bool(lt::settings_pack::announce_to_all_tiers, true);
        settings.set_bool(lt::settings_pack::allow_multiple_connections_per_ip, true);
        settings.set_bool(lt::settings_pack::use_dht_as_fallback, false);
        settings.set_bool(lt::settings_pack::strict_end_game_mode, false);
        settings.set_bool(lt::settings_pack::close_redundant_connections, false);
        settings.set_bool(lt::settings_pack::rate_limit_ip_overhead, false);
        settings.set_bool(lt::settings_pack::listen_system_port_fallback, true);
        settings.set_bool(lt::settings_pack::validate_https_trackers, false);
        settings.set_bool(lt::settings_pack::no_connect_privileged_ports, false);
        settings.set_bool(lt::settings_pack::prefer_rc4, true);
        settings.set_str(lt::settings_pack::user_agent, "XPlayer/1.3.1");
        settings.set_str(lt::settings_pack::peer_fingerprint, lt::generate_fingerprint("XP", 1, 3, 1, 0));
        settings.set_int(lt::settings_pack::out_enc_policy, lt::settings_pack::pe_enabled);
        settings.set_int(lt::settings_pack::in_enc_policy, lt::settings_pack::pe_enabled);
        settings.set_int(lt::settings_pack::allowed_enc_level, lt::settings_pack::pe_both);
        settings.set_int(lt::settings_pack::mixed_mode_algorithm, lt::settings_pack::prefer_tcp);
        settings.set_int(lt::settings_pack::active_downloads, 16);
        settings.set_int(lt::settings_pack::active_seeds, 8);
        settings.set_int(lt::settings_pack::active_limit, 32);
        settings.set_int(lt::settings_pack::unchoke_slots_limit,
            UnchokeSlotsForUpload(uploadLimitBytes_.load(std::memory_order_relaxed)));
        settings.set_int(lt::settings_pack::dht_upload_rate_limit, 32000);
        settings.set_int(lt::settings_pack::dht_search_branching, 8);
        settings.set_int(lt::settings_pack::dht_max_peers_reply, 100);
        settings.set_int(lt::settings_pack::dht_max_dht_items, 700);
        settings.set_bool(lt::settings_pack::dht_aggressive_lookups, true);
        settings.set_int(lt::settings_pack::peer_turnover, 8);
        settings.set_int(lt::settings_pack::peer_turnover_cutoff, 75);
        settings.set_int(lt::settings_pack::peer_turnover_interval, 15);
        settings.set_int(lt::settings_pack::min_reconnect_time, 3);
        settings.set_int(lt::settings_pack::peer_timeout, 25);
        settings.set_int(lt::settings_pack::connections_limit, 500);
        settings.set_int(lt::settings_pack::half_open_limit, 64);
        settings.set_int(lt::settings_pack::connection_speed, 120);
        settings.set_int(lt::settings_pack::torrent_connect_boost, 100);
        settings.set_int(lt::settings_pack::peer_connect_timeout, 8);
        settings.set_int(lt::settings_pack::handshake_timeout, 10);
        settings.set_int(lt::settings_pack::request_timeout, 8);
        settings.set_int(lt::settings_pack::piece_timeout, 8);
        settings.set_int(lt::settings_pack::whole_pieces_threshold, 10);
        settings.set_int(lt::settings_pack::inactivity_timeout, 30);
        settings.set_int(lt::settings_pack::max_failcount, 10);
        settings.set_int(lt::settings_pack::max_peerlist_size, 4000);
        settings.set_int(lt::settings_pack::max_paused_peerlist_size, 1000);
        settings.set_int(lt::settings_pack::max_out_request_queue, 1500);
        settings.set_int(lt::settings_pack::max_allowed_in_request_queue, 1000);
        settings.set_int(lt::settings_pack::aio_threads, 4);
        settings.set_int(lt::settings_pack::send_buffer_watermark, 2 * 1024 * 1024);
        settings.set_int(lt::settings_pack::send_buffer_low_watermark, 512 * 1024);
        settings.set_int(lt::settings_pack::send_buffer_watermark_factor, 150);
        settings.set_int(lt::settings_pack::num_want, 200);
        settings.set_int(lt::settings_pack::tracker_completion_timeout, 15);
        settings.set_int(lt::settings_pack::tracker_receive_timeout, 10);
        settings.set_int(lt::settings_pack::stop_tracker_timeout, 2);
        settings.set_int(lt::settings_pack::max_http_recv_buffer_size, 4 * 1024 * 1024);
        settings.set_str(lt::settings_pack::dht_bootstrap_nodes,
            "dht.libtorrent.org:25401,router.bittorrent.com:6881,router.utorrent.com:6881,dht.transmissionbt.com:6881");
        settings.set_int(lt::settings_pack::upload_rate_limit, uploadLimitBytes_.load(std::memory_order_relaxed));
        settings.set_int(lt::settings_pack::download_rate_limit, downloadLimitBytes_.load(std::memory_order_relaxed));
        ConfigureProxy(settings);
        settings.set_int(lt::settings_pack::alert_mask,
            static_cast<int>(lt::alert_category::error | lt::alert_category::status |
                lt::alert_category::piece_progress | lt::alert_category::storage));
        lt::session_params params(std::move(settings));
        (void)isolated;
        LoadDhtState(params);
        params.disk_io_constructor = lt::posix_disk_io_constructor;
        return std::make_unique<lt::session>(std::move(params));
    }

    void UpdateUploadBudget(bool waitForSettings)
    {
        // Paused torrents keep their session to preserve partial data. Counting those sessions
        // keeps the limit independent of pause/resume and leaves room for them to resume.
        std::vector<std::shared_ptr<lt::session>> isolatedSessions;
        lt::session* baseSession = nullptr;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_) return;
            baseSession = session_.get();
            for (const auto& item : tasks_) {
                if (item.second->isolatedSession) {
                    isolatedSessions.push_back(item.second->isolatedSession);
                }
            }
        }
        const int isolated = static_cast<int>(isolatedSessions.size());
        const int effectiveUpload = uploadLimitBytes_.load(std::memory_order_relaxed) == 0 ? 0 : std::max(1, uploadLimitBytes_.load(std::memory_order_relaxed) / (1 + isolated));
        lt::settings_pack settings;
        settings.set_int(lt::settings_pack::upload_rate_limit, effectiveUpload);
        settings.set_int(lt::settings_pack::unchoke_slots_limit, UnchokeSlotsForUpload(effectiveUpload));
        settings.set_int(lt::settings_pack::download_rate_limit,
            downloadLimitBytes_.load(std::memory_order_relaxed) == 0 ? 0 : std::max(1, downloadLimitBytes_.load(std::memory_order_relaxed) / (1 + isolated)));
        const auto apply = [&](lt::session& session) {
            session.apply_settings(settings);
            if (waitForSettings) {
                // Fence the async settings command before resuming the newly added handle.
                (void)session.get_settings();
            }
        };
        apply(*baseSession);
        for (const auto& iso : isolatedSessions) {
            apply(*iso);
        }
    }

    void SetDiscovery(bool enabled)
    {
        std::vector<std::shared_ptr<lt::session>> isolatedSessions;
        lt::session* baseSession = nullptr;
        {
            std::lock_guard<std::mutex> lock(engineMutex_);
            if (!session_) return;
            baseSession = session_.get();
            for (const auto& item : tasks_) {
                if (item.second->isolatedSession) {
                    isolatedSessions.push_back(item.second->isolatedSession);
                }
            }
        }
        const bool dhtEnabled = enabled && enableDht_.load(std::memory_order_relaxed);
        const bool lsdEnabled = enabled && enableLsd_.load(std::memory_order_relaxed);
        lt::settings_pack settings;
        settings.set_bool(lt::settings_pack::enable_dht, dhtEnabled);
        settings.set_bool(lt::settings_pack::enable_lsd, lsdEnabled);
        baseSession->apply_settings(settings);
        if (dhtEnabled) {
            baseSession->add_dht_node({"router.bitcomet.com", 6881});
            baseSession->add_dht_node({"dht.aelitis.com", 6881});
            baseSession->add_dht_node({"router.silotis.us", 6881});
            baseSession->add_dht_node({"dht.libtorrent.org", 25401});
            baseSession->add_dht_node({"router.utorrent.com", 6881});
            baseSession->add_dht_node({"router.bittorrent.com", 6881});
            baseSession->add_dht_node({"dht.transmissionbt.com", 6881});
        }
        for (const auto& iso : isolatedSessions) {
            iso->apply_settings(settings);
        }
    }

    std::string cacheDir_;
    mutable std::mutex routeMutex_;
    std::string proxyHost_;
    int proxyPort_ = 0;
    std::atomic<int> uploadLimitBytes_{UploadBudget};
    std::atomic<int> downloadLimitBytes_{0};
    std::atomic<int> listenPort_{DefaultListenPort};
    std::atomic<bool> enableDht_{true};
    std::atomic<bool> enableLsd_{true};
    mutable std::mutex engineMutex_;
    std::condition_variable engineOpsCv_;
    int activeEngineOps_ = 0;
    std::unordered_set<std::string> pendingAddIds_;
    std::unique_ptr<lt::session> session_;
    std::unordered_map<std::string, std::shared_ptr<Task>> tasks_;
    std::atomic<bool> stopping_{false};
    std::atomic<bool> netRefreshRequested_{false};
    bool netCallbackRegistered_ = false;
    uint32_t netCallbackId_ = 0;
    std::mutex networkRefreshMutex_;
    Clock::time_point lastNetworkRefresh_{};
    std::mutex resumeSaveMutex_;
    std::condition_variable resumeSaveCv_;
    int pendingResumeSaves_ = 0;
    mutable std::mutex trackerHealthMutex_;
    std::unordered_map<std::string, TrackerHealth> trackerHealth_;
    std::thread alerts_;
    std::mutex signalMutex_;
    std::condition_variable signal_;
    uint64_t signalVersion_ = 0;
    std::mutex dhtMutex_;
    Clock::time_point lastDhtSave_{};
    std::vector<char> lastDhtBuf_;
    std::atomic<bool> dhtSaveInFlight_{false};
    std::thread dhtSaveThread_;
};

Engine engine;

void Check(napi_status status)
{
    if (status != napi_ok) {
        throw "BT_INVALID_ARGUMENT";
    }
}

struct Args {
    napi_env env;
    napi_value values[5]{};

    Args(napi_env environment, napi_callback_info info) : env(environment)
    {
        size_t count = std::size(values);
        Check(napi_get_cb_info(env, info, &count, values, nullptr, nullptr));
    }

    napi_value Property(napi_value object, const char* name) const
    {
        napi_value value;
        Check(napi_get_named_property(env, object, name, &value));
        return value;
    }

    bool Present(napi_value value) const
    {
        if (!value) {
            return false;
        }
        napi_valuetype type;
        Check(napi_typeof(env, value, &type));
        return type != napi_undefined;
    }

    std::string String(napi_value value) const
    {
        size_t length;
        Check(napi_get_value_string_utf8(env, value, nullptr, 0, &length));
        std::string result(length + 1, '\0');
        Check(napi_get_value_string_utf8(env, value, result.data(), result.size(), &length));
        result.resize(length);
        if (result.find('\0') != std::string::npos) {
            throw "BT_INVALID_ARGUMENT";
        }
        return result;
    }

    int64_t Integer(napi_value value, int64_t max) const
    {
        double number;
        Check(napi_get_value_double(env, value, &number));
        if (!std::isfinite(number) || number < 0 || number > max || std::trunc(number) != number) {
            throw "BT_INVALID_ARGUMENT";
        }
        return static_cast<int64_t>(number);
    }

    bool Boolean(napi_value value) const
    {
        bool result;
        Check(napi_get_value_bool(env, value, &result));
        return result;
    }

    std::shared_ptr<Task> RequireTask() const
    {
        auto task = engine.Find(String(values[0]));
        if (!task) {
            throw "BT_TASK_MISSING";
        }
        return task;
    }
};

struct Value {
    napi_env env;

    napi_value Object() const
    {
        napi_value result;
        Check(napi_create_object(env, &result));
        return result;
    }

    napi_value Text(const std::string& text) const
    {
        napi_value result;
        Check(napi_create_string_utf8(env, text.data(), text.size(), &result));
        return result;
    }

    napi_value Number(double number) const
    {
        napi_value result;
        Check(napi_create_double(env, number, &result));
        return result;
    }

    napi_value Boolean(bool flag) const
    {
        napi_value result;
        Check(napi_get_boolean(env, flag, &result));
        return result;
    }

    void Set(napi_value object, const char* key, napi_value value) const
    {
        Check(napi_set_named_property(env, object, key, value));
    }

    napi_value Error(const char* code) const
    {
        napi_value result;
        Check(napi_create_error(env, nullptr, Text(code), &result));
        return result;
    }
};

struct Work {
    napi_async_work work = nullptr;
    napi_deferred promise = nullptr;
    std::shared_ptr<Task> task;
    const char* error = nullptr;
    std::function<void()> execute;
    std::function<napi_value(Value)> result;
};

napi_value Queue(napi_env env, std::unique_ptr<Work> job, const char* resource)
{
    napi_value result = nullptr;
    Check(napi_create_promise(env, &job->promise, &result));
    napi_status status = napi_create_async_work(env, nullptr, Value{env}.Text(resource),
        [](napi_env, void* data) {
            auto& work = *static_cast<Work*>(data);
            try {
                const std::shared_lock lock(work.task->workers);
                Engine::CheckActive(*work.task);
                work.execute();
            } catch (const char* error) {
                work.error = error;
            } catch (...) {
                work.error = "BT_NATIVE_ERROR";
            }
        },
        [](napi_env env, napi_status status, void* data) {
            std::unique_ptr<Work> work(static_cast<Work*>(data));
            if (env != nullptr) {
                napi_delete_async_work(env, work->work);
                const Value value{env};
                const char* failure;
                try {
                    Engine::CheckActive(*work->task);
                    if (status != napi_ok || work->error) {
                        throw work->error ? work->error : "BT_CANCELLED";
                    }
                    napi_resolve_deferred(env, work->promise, work->result(value));
                    return;
                } catch (const char* error) {
                    failure = error;
                } catch (...) {
                    failure = "BT_NATIVE_ERROR";
                }
                napi_value rejection = nullptr;
                try {
                    rejection = value.Error(failure);
                } catch (...) {
                    napi_get_and_clear_last_exception(env, &rejection);
                }
                if (rejection) {
                    napi_reject_deferred(env, work->promise, rejection);
                }
            }
        }, job.get(), &job->work);
    if (status == napi_ok) {
        status = napi_queue_async_work(env, job->work);
    }
    if (status != napi_ok) {
        if (job->work) {
            napi_delete_async_work(env, job->work);
        }
        napi_reject_deferred(env, job->promise, Value{env}.Error("BT_QUEUE_FAILED"));
    } else {
        job.release();
    }
    return result;
}

napi_value ResolveImmediately(napi_env env, napi_value value)
{
    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    Check(napi_create_promise(env, &deferred, &promise));
    Check(napi_resolve_deferred(env, deferred, value));
    return promise;
}

napi_value QueueEngineWork(napi_env env, std::unique_ptr<Work> job, const char* resource,
    const std::function<void()>& onQueueFail = {})
{
    napi_value result = nullptr;
    try {
        Check(napi_create_promise(env, &job->promise, &result));
    } catch (...) {
        if (onQueueFail) {
            onQueueFail();
        }
        throw;
    }
    napi_status status = napi_create_async_work(env, nullptr, Value{env}.Text(resource),
        [](napi_env, void* data) {
            auto& work = *static_cast<Work*>(data);
            try {
                work.execute();
            } catch (const char* error) {
                work.error = error;
            } catch (...) {
                work.error = "BT_NATIVE_ERROR";
            }
        },
        [](napi_env env, napi_status status, void* data) {
            std::unique_ptr<Work> work(static_cast<Work*>(data));
            if (env != nullptr) {
                napi_delete_async_work(env, work->work);
                const Value value{env};
                const char* failure;
                try {
                    if (status != napi_ok || work->error) {
                        throw work->error ? work->error : "BT_CANCELLED";
                    }
                    napi_resolve_deferred(env, work->promise, work->result(value));
                    return;
                } catch (const char* error) {
                    failure = error;
                } catch (...) {
                    failure = "BT_NATIVE_ERROR";
                }
                napi_value rejection = nullptr;
                try {
                    rejection = value.Error(failure);
                } catch (...) {
                    napi_get_and_clear_last_exception(env, &rejection);
                }
                if (rejection) {
                    napi_reject_deferred(env, work->promise, rejection);
                }
            }
        }, job.get(), &job->work);
    if (status == napi_ok) {
        status = napi_queue_async_work(env, job->work);
    }
    if (status != napi_ok) {
        if (job->work) {
            napi_delete_async_work(env, job->work);
        }
        if (onQueueFail) {
            onQueueFail();
        }
        napi_reject_deferred(env, job->promise, Value{env}.Error("BT_QUEUE_FAILED"));
    } else {
        job.release();
    }
    return result;
}

std::string CheckedPath(const lt::file_storage& files, lt::file_index_t file)
{
    if (file < lt::file_index_t{0} || file >= files.end_file() || files.pad_file_at(file) ||
        (files.file_flags(file) & lt::file_storage::flag_symlink)) {
        throw "BT_INVALID_FILE";
    }
    auto path = files.file_path(file);
    size_t start = 0;
    for (;;) {
        const auto end = path.find('/', start);
        const auto component = path.substr(start, end - start);
        if (component.empty() || component == "." || component == ".." ||
            std::any_of(component.begin(), component.end(), [](unsigned char c) {
                return c < 32 || c == 127 || c == '\\';
            })) {
            throw "BT_INVALID_FILE";
        }
        if (end == std::string::npos) {
            return path;
        }
        start = end + 1;
    }
}

bool IsVideo(std::string path)
{
    const auto dot = path.rfind('.');
    if (dot == std::string::npos) {
        return false;
    }
    path = path.substr(dot);
    std::transform(path.begin(), path.end(), path.begin(), [](unsigned char c) { return std::tolower(c); });
    return path == ".mkv" || path == ".mp4" || path == ".m4v" || path == ".avi" || path == ".mov" ||
        path == ".webm" || path == ".ts" || path == ".m2ts" || path == ".wmv" || path == ".flv";
}

struct HeadTailRanges {
    int64_t headBytes = 0;
    int64_t tailStart = 0;
    int64_t tailEnd = 0;
};

HeadTailRanges VideoHeadTailRanges(int64_t fileSize)
{
    if (fileSize <= 0) {
        return {};
    }
    constexpr int64_t TwoGiB = 2LL * 1024 * 1024 * 1024;
    constexpr int64_t MiB = 1024LL * 1024;
    const int64_t headBytes = std::min<int64_t>(fileSize, fileSize >= TwoGiB ? 6LL * MiB : 2LL * MiB);
    const int64_t tailBytes = std::min<int64_t>(fileSize, fileSize >= TwoGiB ? 2LL * MiB : 1LL * MiB);
    const int64_t tailStart = std::max<int64_t>(0, fileSize - tailBytes);
    return {headBytes, tailStart, fileSize};
}

bool MapByteRangeToPieces(const lt::torrent_info& info, lt::file_index_t file,
    int64_t startOffset, int64_t endOffset, lt::piece_index_t& firstPiece, lt::piece_index_t& lastPiece)
{
    if (endOffset <= startOffset || startOffset < 0) {
        return false;
    }
    const int64_t fileSize = info.files().file_size(file);
    if (fileSize <= 0 || startOffset >= fileSize) {
        return false;
    }
    const int64_t clampedEnd = std::min<int64_t>(endOffset, fileSize);
    firstPiece = info.map_file(file, startOffset, 1).piece;
    lastPiece = info.map_file(file, clampedEnd - 1, 1).piece;
    return firstPiece >= lt::piece_index_t{0} && lastPiece >= firstPiece &&
        lastPiece < lt::piece_index_t{info.num_pieces()};
}

napi_value MetadataValue(Value value, const std::string& id, const lt::torrent_info& info)
{
    const auto& files = info.files();
    const auto result = value.Object();
    value.Set(result, "infoHash", value.Text(id));
    value.Set(result, "name", value.Text(info.name()));
    value.Set(result, "totalSize", value.Number(info.total_size()));
    napi_value list;
    Check(napi_create_array(value.env, &list));
    uint32_t index = 0;
    for (auto file : files.file_range()) {
        if (files.pad_file_at(file) || (files.file_flags(file) & lt::file_storage::flag_symlink)) {
            continue;
        }
        const auto path = CheckedPath(files, file);
        auto entry = value.Object();
        value.Set(entry, "index", value.Number(static_cast<int>(file)));
        value.Set(entry, "path", value.Text(path));
        value.Set(entry, "size", value.Number(files.file_size(file)));
        value.Set(entry, "isVideo", value.Boolean(IsVideo(path)));
        Check(napi_set_element(value.env, list, index++, entry));
    }
    value.Set(result, "files", list);
    return result;
}

struct Range {
    lt::file_index_t file;
    int64_t offset;
    int length;
};

Range ReadRange(const Args& args)
{
    return {lt::file_index_t{static_cast<int>(args.Integer(args.values[1], INT32_MAX))},
        args.Integer(args.values[2], 9007199254740991LL),
        static_cast<int>(args.Integer(args.values[3], INT32_MAX))};
}

inline bool HasPiece(const lt::typed_bitfield<lt::piece_index_t>& pieces, lt::piece_index_t p)
{
    return p >= lt::piece_index_t{0} && p < pieces.end_index() && pieces.get_bit(p);
}

void PrioritizeVideoHeadTail(Task& task, const lt::torrent_info& info,
    const std::vector<lt::download_priority_t>& priorities)
{
    constexpr int MAX_HEAD_TAIL_PIECES = 2048;
    const auto& files = info.files();
    struct VideoEntry {
        lt::file_index_t file;
        std::string path;
        int64_t size;
    };
    std::vector<VideoEntry> videos;
    for (int index = 0; index < info.num_files(); ++index) {
        const auto priorityIndex = static_cast<size_t>(index);
        if (priorityIndex >= priorities.size() || priorities[priorityIndex] == lt::dont_download) {
            continue;
        }
        const lt::file_index_t file{index};
        if (files.pad_file_at(file) || (files.file_flags(file) & lt::file_storage::flag_symlink)) {
            continue;
        }
        const int64_t fileSize = files.file_size(file);
        if (fileSize <= 0) {
            continue;
        }
        auto path = files.file_path(file);
        if (!IsVideo(path)) {
            continue;
        }
        videos.push_back({file, std::move(path), fileSize});
    }
    std::sort(videos.begin(), videos.end(), [](const VideoEntry& a, const VideoEntry& b) {
        return a.path < b.path;
    });
    const auto st = task.handle.status(lt::torrent_handle::query_pieces);
    std::unordered_set<int> nextProtectedPieces;
    std::unordered_map<int, int> nextProtectedDeadlines;
    int videoOrdinal = 0;
    int budgetedPieces = 0;
    for (const auto& entry : videos) {
        if (budgetedPieces >= MAX_HEAD_TAIL_PIECES) {
            break;
        }
        const auto ranges = VideoHeadTailRanges(entry.size);
        lt::piece_index_t headFirst{0};
        lt::piece_index_t headLast{0};
        lt::piece_index_t tailFirst{0};
        lt::piece_index_t tailLast{0};
        const bool hasHead = MapByteRangeToPieces(info, entry.file, 0, ranges.headBytes, headFirst, headLast);
        const bool hasTail = MapByteRangeToPieces(info, entry.file, ranges.tailStart, ranges.tailEnd, tailFirst, tailLast);
        if (!hasHead && !hasTail) {
            continue;
        }
        const int baseDeadline = videoOrdinal * 1500;
        const int headCount = hasHead ? static_cast<int>(headLast - headFirst) + 1 : 0;
        const int tailCount = hasTail ? static_cast<int>(tailLast - tailFirst) + 1 : 0;
        const int maxCount = std::max(headCount, tailCount);
        int step = 0;
        const auto prioritizePiece = [&](lt::piece_index_t piece) -> bool {
            const int pieceIdx = static_cast<int>(piece);
            const bool inserted = nextProtectedPieces.insert(pieceIdx).second;
            if (!inserted) {
                return true;
            }
            if (budgetedPieces >= MAX_HEAD_TAIL_PIECES) {
                nextProtectedPieces.erase(pieceIdx);
                return false;
            }
            ++budgetedPieces;
            task.handle.piece_priority(piece, lt::top_priority);
            if (!HasPiece(st.pieces, piece)) {
                const int deadlineMs = baseDeadline + step * 40;
                task.handle.set_piece_deadline(piece, deadlineMs);
                auto it = nextProtectedDeadlines.find(pieceIdx);
                if (it == nextProtectedDeadlines.end() || deadlineMs < it->second) {
                    nextProtectedDeadlines[pieceIdx] = deadlineMs;
                }
                ++step;
            }
            return true;
        };
        for (int i = 0; i < maxCount && budgetedPieces < MAX_HEAD_TAIL_PIECES; ++i) {
            if (i < headCount && !prioritizePiece(lt::piece_index_t{static_cast<int>(headFirst) + i})) {
                break;
            }
            if (i < tailCount) {
                const lt::piece_index_t tailPiece{static_cast<int>(tailFirst) + i};
                if ((!hasHead || tailPiece < headFirst || tailPiece > headLast) && !prioritizePiece(tailPiece)) {
                    break;
                }
            }
        }
        if (step > 0) {
            ++videoOrdinal;
        }
    }
    std::lock_guard<std::mutex> lock(task.deadlineMutex);
    task.protectedHeadTailPieces = std::move(nextProtectedPieces);
    task.protectedHeadTailDeadlines = std::move(nextProtectedDeadlines);
}

int64_t AdaptiveAheadBytes(int64_t fileSize)
{
    const int64_t minAhead = 32LL * 1024 * 1024;
    const int64_t maxAhead = 96LL * 1024 * 1024;
    return std::clamp<int64_t>(fileSize / 10, minAhead, maxAhead);
}

constexpr int BackwardProbeTolerancePieces = 8;

lt::piece_index_t SetDeadlines(const Task& task, const lt::torrent_info& info, Range range,
    lt::piece_index_t& last)
{
    CheckedPath(info.files(), range.file);
    const auto size = info.files().file_size(range.file);
    if (range.offset >= size || range.length <= 0 || range.length > size - range.offset) {
        throw "BT_INVALID_RANGE";
    }
    const auto first = info.map_file(range.file, range.offset, 1).piece;
    last = info.map_file(range.file, range.offset + range.length - 1, 1).piece;
    const auto ahead = std::min<int64_t>(size - 1, range.offset + range.length - 1 + AdaptiveAheadBytes(size));
    const auto end = info.map_file(range.file, ahead, 1).piece;
    const int firstIdx = static_cast<int>(first);
    const int endIdx = static_cast<int>(end);
    const bool isSmallTailProbe = range.offset > 0 &&
        range.offset >= size - 2LL * 1024 * 1024 &&
        range.length <= 2 * 1024 * 1024;
    int prevTopFirst = -1;
    int prevTopLast = -1;
    bool isSeek = false;
    bool isBackwardProbe = false;
    bool isCompanionAuxFile = false;
    bool isSmallHeadProbe = false;
    std::vector<int> downgradeCandidates;
    std::vector<std::pair<int, int>> protectedToRestore;
    if (!isSmallTailProbe) {
        std::lock_guard<std::mutex> lock(task.deadlineMutex);
        if (task.lastFile >= lt::file_index_t{0} && task.lastFile != range.file && size <= 8 * 1024 * 1024) {
            isCompanionAuxFile = true;
        } else if (task.lastFile == range.file && task.lastFirstPiece > 8 &&
            firstIdx <= 4 && range.length <= 2 * 1024 * 1024) {
            // Preserve resume/seek prebuffer priorities when MPV probes container headers at offset 0.
            isSmallHeadProbe = true;
        } else {
            if (task.lastFile >= lt::file_index_t{0}) {
                isSeek = task.lastFile != range.file ||
                    firstIdx < task.lastFirstPiece - BackwardProbeTolerancePieces ||
                    firstIdx > task.lastEndPiece;
            }
            if (isSeek) {
                task.readGeneration.fetch_add(1, std::memory_order_relaxed);
            }
            prevTopFirst = task.lastTopFirst;
            prevTopLast = task.lastTopLast;
            if (!isSeek && task.lastFile == range.file && firstIdx < task.lastFirstPiece) {
                isBackwardProbe = true;
                task.lastFirstPiece = firstIdx;
                task.lastEndPiece = std::max(task.lastEndPiece, endIdx);
                task.lastTopFirst = task.lastTopFirst >= 0 ? std::min(task.lastTopFirst, firstIdx) : firstIdx;
                task.lastTopLast = std::max(task.lastTopLast, static_cast<int>(last));
            } else {
                task.lastFile = range.file;
                task.lastFirstPiece = firstIdx;
                task.lastEndPiece = endIdx;
                task.lastTopFirst = firstIdx;
                task.lastTopLast = static_cast<int>(last);
            }
            if (!isBackwardProbe && prevTopFirst >= 0 && prevTopLast >= prevTopFirst &&
                (prevTopFirst < firstIdx || prevTopLast > endIdx)) {
                for (int p = prevTopFirst; p <= prevTopLast; ++p) {
                    if ((p < firstIdx || p > endIdx) &&
                        task.protectedHeadTailPieces.find(p) == task.protectedHeadTailPieces.end()) {
                        downgradeCandidates.push_back(p);
                    }
                }
            }
            if (isSeek && !task.protectedHeadTailDeadlines.empty()) {
                protectedToRestore.reserve(task.protectedHeadTailDeadlines.size());
                for (const auto& entry : task.protectedHeadTailDeadlines) {
                    protectedToRestore.emplace_back(entry.first, entry.second);
                }
            }
        }
    }
    if (isCompanionAuxFile || isSmallHeadProbe) {
        for (auto piece = first; piece <= last; ++piece) {
            task.handle.piece_priority(piece, lt::top_priority);
            task.handle.set_piece_deadline(piece, 0);
        }
        return first;
    }
    const auto deadlineEnd = lt::piece_index_t{std::min<int>(endIdx, static_cast<int>(last) + 64)};
    const bool needPieceQuery = !downgradeCandidates.empty() || !protectedToRestore.empty();
    lt::torrent_status pieceStatus;
    if (needPieceQuery) {
        pieceStatus = task.handle.status(lt::torrent_handle::query_pieces);
    }
    for (int p : downgradeCandidates) {
        const lt::piece_index_t piece{p};
        if (!HasPiece(pieceStatus.pieces, piece)) {
            task.handle.piece_priority(piece, lt::default_priority);
        }
    }
    if (isSeek) {
        task.handle.clear_piece_deadlines();
        for (const auto& entry : protectedToRestore) {
            const int p = entry.first;
            if (p >= firstIdx && p <= static_cast<int>(deadlineEnd)) {
                continue;
            }
            const lt::piece_index_t piece{p};
            if (!HasPiece(pieceStatus.pieces, piece)) {
                task.handle.piece_priority(piece, lt::top_priority);
                task.handle.set_piece_deadline(piece, std::min(10000, 1500 + entry.second));
            }
        }
        engine.Wake();
    }
    for (auto piece = first; piece <= deadlineEnd; ++piece) {
        if (piece <= last) {
            task.handle.piece_priority(piece, lt::top_priority);
            task.handle.set_piece_deadline(piece, 0);
        } else {
            const int delta = static_cast<int>(piece - last);
            const int deadlineMs = delta <= 8 ? 25 * delta : std::min(10000, 250 + 60 * (delta - 8));
            task.handle.set_piece_deadline(piece, deadlineMs);
        }
    }
    return first;
}

struct Fd {
    int value;
    ~Fd() { if (value >= 0) { close(value); } }
};

void ReadBytes(const Task& task, Range range, Clock::time_point deadline, std::vector<char>& bytes)
{
    Engine::CheckActive(task);
    const auto info = task.handle.torrent_file();
    if (!info) {
        throw "BT_METADATA_MISSING";
    }
    CheckedPath(info->files(), range.file);
    const auto size = info->files().file_size(range.file);
    if (range.offset >= size || range.length <= 0 || range.length > size - range.offset) {
        throw "BT_INVALID_RANGE";
    }
    const auto first = info->map_file(range.file, range.offset, 1).piece;
    auto last = info->map_file(range.file, range.offset + range.length - 1, 1).piece;
    const bool isSmallTailProbe = range.offset > 0 &&
        range.offset >= size - 2LL * 1024 * 1024 &&
        range.length <= 2 * 1024 * 1024;
    const auto initialStatus = task.handle.status(lt::torrent_handle::query_pieces);
    bool allReady = true;
    for (auto piece = first; piece <= last; ++piece) {
        if (!HasPiece(initialStatus.pieces, piece)) {
            allReady = false;
            break;
        }
    }
    bool needDeadlines = !allReady;
    if (!needDeadlines && !isSmallTailProbe) {
        std::lock_guard<std::mutex> lock(task.deadlineMutex);
        if (task.lastFile != range.file) {
            needDeadlines = true;
        }
    }
    if (needDeadlines) {
        SetDeadlines(task, *info, range, last);
    }
    if (!allReady) {
        uint64_t myGen = task.readGeneration.load(std::memory_order_relaxed);
        const int firstIdx = static_cast<int>(first);
        const int lastIdx = static_cast<int>(last);
        const auto checkSuperseded = [&]() -> bool {
            if (isSmallTailProbe) {
                return false;
            }
            if (task.readGeneration.load(std::memory_order_relaxed) == myGen) {
                return false;
            }
            std::lock_guard<std::mutex> lock(task.deadlineMutex);
            const uint64_t curGen = task.readGeneration.load(std::memory_order_relaxed);
            const bool outside = task.lastFile < lt::file_index_t{0} ||
                task.lastFile != range.file ||
                lastIdx < task.lastFirstPiece - BackwardProbeTolerancePieces ||
                firstIdx > task.lastEndPiece;
            if (outside) {
                return true;
            }
            myGen = curGen;
            return false;
        };
        const auto start = Clock::now();
        const auto baseTimeout = std::max(Clock::duration(1s), deadline - start);
        const auto hardCap = baseTimeout >= 45s
            ? start + std::chrono::seconds(180)
            : start + std::min(baseTimeout * 2, Clock::duration(std::chrono::seconds(90)));
        auto currentDeadline = deadline;
        int64_t lastProgressBytes = task.handle.status(lt::status_flags_t{}).total_wanted_done;
        auto nextReannounce = start + std::chrono::seconds(8);
        for (;;) {
            bool ready = false;
            bool superseded = false;
            const auto nowBeforeWait = Clock::now();
            const auto stepDeadline = nowBeforeWait < nextReannounce
                ? std::min(currentDeadline, nextReannounce)
                : currentDeadline;
            try {
                engine.Wait(task, stepDeadline, [&] {
                    if (checkSuperseded()) {
                        superseded = true;
                        return true;
                    }
                    const auto st = task.handle.status(lt::torrent_handle::query_pieces);
                    for (auto piece = first; piece <= last; ++piece) {
                        if (!HasPiece(st.pieces, piece)) {
                            return false;
                        }
                    }
                    return true;
                });
                ready = !superseded;
            } catch (const char* err) {
                if (std::strcmp(err, "BT_TIMEOUT") != 0) {
                    throw;
                }
            }
            if (superseded || checkSuperseded()) {
                throw "BT_RANGE_SUPERSEDED";
            }
            if (ready) {
                break;
            }
            const auto now = Clock::now();
            const auto st = task.handle.status(lt::status_flags_t{});
            if (now >= nextReannounce) {
                if (st.num_peers <= 2 || st.download_payload_rate < 8 * 1024) {
                    bool shouldReannounce = false;
                    {
                        std::lock_guard<std::mutex> lock(task.reannounceMutex);
                        if (task.lastReannounce == Clock::time_point{} || now - task.lastReannounce >= 8s) {
                            task.lastReannounce = now;
                            shouldReannounce = true;
                        }
                    }
                    if (shouldReannounce) {
                        engine.ForceReannounce(task);
                    }
                }
                nextReannounce = now + std::chrono::seconds(8);
            }
            if (now < currentDeadline) {
                continue;
            }
            const bool hasProgress = st.total_wanted_done > lastProgressBytes ||
                st.download_payload_rate >= 16 * 1024;
            if (hasProgress && now < hardCap) {
                if (st.total_wanted_done > lastProgressBytes) {
                    lastProgressBytes = st.total_wanted_done;
                }
                currentDeadline = std::min(hardCap, now + std::chrono::seconds(15));
                continue;
            }
            throw st.num_peers <= 0 ? "BT_NO_PEERS" : "BT_BUFFER_STALLED";
        }
    }
    const auto source = task.directory + "/" + CheckedPath(info->files(), range.file);
    const Fd file{open(source.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW)};
    if (file.value < 0) {
        throw "BT_READ_FAILED";
    }
    bytes.resize(range.length);
    size_t done = 0;
    while (done < bytes.size()) {
        Engine::CheckActive(task);
        const auto count = pread(file.value, bytes.data() + done, bytes.size() - done, range.offset + done);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            throw "BT_READ_FAILED";
        }
        done += count;
    }
}

napi_value InitSession(const Args& args)
{
    const auto root = args.String(args.values[0]);
    const int port = args.Present(args.values[1])
        ? NormalizeListenPort(args.Integer(args.values[1], 65535))
        : DefaultListenPort;
    // A visible physical network can still reject binding under a VPN policy.
    // Probe before adding the torrent, without sending a packet.
    if (allowSystemProxy.load()) {
        engine.UpdateRoute(true);
    } else {
        const int probe = __wrap_socket(AF_INET, SOCK_DGRAM, 0);
        if (probe < 0) throw "BT_DIRECT_NETWORK";
        close(probe);
    }
    engine.Start(root, port);
    return Value{args.env}.Boolean(true);
}

napi_value UpdateSettings(const Args& args)
{
    const auto options = args.values[0];
    int listenPort = -1;
    const auto listenPortVal = args.Property(options, "listenPort");
    if (args.Present(listenPortVal)) {
        listenPort = NormalizeListenPort(args.Integer(listenPortVal, 65535));
    }
    engine.UpdateSettings(args.Integer(args.Property(options, "uploadLimitBytes"), INT32_MAX),
        args.Integer(args.Property(options, "downloadLimitBytes"), INT32_MAX),
        args.Boolean(args.Property(options, "enableDht")), args.Boolean(args.Property(options, "enableLsd")),
        args.Boolean(args.Property(options, "allowSystemProxy")), listenPort);
    return nullptr;
}

napi_value RefreshNetwork(const Args&)
{
    engine.RefreshNetwork();
    return nullptr;
}

void ApplyTrackers(lt::add_torrent_params& params, const std::vector<std::string>& trackers,
    std::vector<std::string>& extraTrackers)
{
    if (params.ti && params.ti->priv()) {
        return;
    }
    constexpr size_t MaxTrackers = 150;
    constexpr size_t ReservedFallbackCount = 36;
    const auto isValidTracker = [](const std::string& url) {
        return url.rfind("udp://", 0) == 0 || url.rfind("http://", 0) == 0 || url.rfind("https://", 0) == 0;
    };
    const size_t tailStart = extraTrackers.size() > ReservedFallbackCount
        ? extraTrackers.size() - ReservedFallbackCount : 0;
    std::vector<std::string> reservedTail;
    for (size_t i = tailStart; i < extraTrackers.size(); ++i) {
        if (isValidTracker(extraTrackers[i]) &&
            std::find(reservedTail.begin(), reservedTail.end(), extraTrackers[i]) == reservedTail.end()) {
            reservedTail.push_back(std::move(extraTrackers[i]));
        }
    }
    std::vector<std::string> externalHead;
    externalHead.reserve(tailStart);
    for (size_t i = 0; i < tailStart; ++i) {
        if (isValidTracker(extraTrackers[i])) {
            externalHead.push_back(std::move(extraTrackers[i]));
        }
    }
    std::vector<std::string> healthyExternal;
    std::vector<std::string> normalExternal;
    std::vector<std::string> degradedExternal;
    engine.RankTrackersByHealth(externalHead, healthyExternal, normalExternal, degradedExternal);
    params.trackers.clear();
    params.tracker_tiers.clear();
    const auto appendUnique = [&](const std::string& url) {
        if (params.trackers.size() >= MaxTrackers || !isValidTracker(url)) return;
        if (std::find(params.trackers.begin(), params.trackers.end(), url) != params.trackers.end()) return;
        params.trackers.push_back(url);
        params.tracker_tiers.push_back(static_cast<int>(params.tracker_tiers.size()));
    };
    // Priority: 1) torrent/magnet original trackers, 2) healthy session trackers,
    // 3) reserved built-in fallback tail, 4) remaining external trackers, 5) degraded last.
    const size_t nonReservedBudget = MaxTrackers > reservedTail.size() ? MaxTrackers - reservedTail.size() : 0;
    for (const auto& tracker : trackers) {
        if (params.trackers.size() >= nonReservedBudget) break;
        appendUnique(tracker);
    }
    for (const auto& tracker : healthyExternal) {
        if (params.trackers.size() >= nonReservedBudget) break;
        appendUnique(tracker);
    }
    for (const auto& tracker : reservedTail) {
        appendUnique(tracker);
    }
    for (const auto& tracker : normalExternal) {
        if (params.trackers.size() >= MaxTrackers) break;
        appendUnique(tracker);
    }
    for (const auto& tracker : degradedExternal) {
        if (params.trackers.size() >= MaxTrackers) break;
        appendUnique(tracker);
    }
}

std::vector<std::string> ReadExtraTrackers(const Args& args, napi_value options)
{
    const auto extra = args.Property(options, "trackers");
    uint32_t count;
    Check(napi_get_array_length(args.env, extra, &count));
    std::vector<std::string> extraTrackers;
    const uint32_t readCount = std::min<uint32_t>(count, 256);
    extraTrackers.reserve(readCount);
    for (uint32_t i = 0; i < readCount; ++i) {
        napi_value item;
        Check(napi_get_element(args.env, extra, i, &item));
        extraTrackers.push_back(args.String(item));
    }
    return extraTrackers;
}

napi_value AddSource(const Args& args)
{
    const auto options = args.values[0];
    const auto magnet = args.Property(options, "magnet");
    const auto source = args.Property(options, "torrentBytes");
    lt::error_code error;
    lt::add_torrent_params params;
    std::vector<std::string> trackers;
    if (args.Present(source)) {
        void* data;
        size_t size;
        Check(napi_get_arraybuffer_info(args.env, source, &data, &size));
        if (!size || size > 8 * 1024 * 1024) {
            throw "BT_INVALID_SOURCE";
        }
        params.ti = std::make_shared<lt::torrent_info>(static_cast<char*>(data), static_cast<int>(size), error);
        if (!error) {
            for (const auto& entry : params.ti->trackers()) {
                trackers.push_back(entry.url);
            }
        }
    } else if (args.Present(magnet)) {
        params = lt::parse_magnet_uri(args.String(magnet), error);
        trackers = std::move(params.trackers);
    } else {
        throw "BT_INVALID_SOURCE";
    }
    if (error) {
        throw "BT_INVALID_SOURCE";
    }
    auto extraTrackers = ReadExtraTrackers(args, options);
    if (!(params.ti && params.ti->priv())) {
        ApplyTrackers(params, trackers, extraTrackers);
    }
    if (args.Boolean(args.Property(options, "sequential"))) {
        params.flags |= lt::torrent_flags::sequential_download;
    }
    return Value{args.env}.Text(engine.Add(std::move(params), args.String(args.Property(options, "saveDir"))));
}

napi_value AddSourceAsync(const Args& args)
{
    const auto options = args.values[0];
    const auto magnetVal = args.Property(options, "magnet");
    const auto sourceVal = args.Property(options, "torrentBytes");
    auto torrentBytes = std::make_shared<std::vector<char>>();
    std::string magnet;
    bool hasTorrentBytes = false;
    if (args.Present(sourceVal)) {
        void* data = nullptr;
        size_t size = 0;
        Check(napi_get_arraybuffer_info(args.env, sourceVal, &data, &size));
        if (!size || size > 8 * 1024 * 1024) {
            throw "BT_INVALID_SOURCE";
        }
        torrentBytes->resize(size);
        std::memcpy(torrentBytes->data(), data, size);
        hasTorrentBytes = true;
    } else if (args.Present(magnetVal)) {
        magnet = args.String(magnetVal);
    } else {
        throw "BT_INVALID_SOURCE";
    }
    auto extraTrackers = std::make_shared<std::vector<std::string>>(ReadExtraTrackers(args, options));
    const bool sequential = args.Boolean(args.Property(options, "sequential"));
    const std::string saveDir = args.String(args.Property(options, "saveDir"));
    auto taskId = std::make_shared<std::string>();
    auto work = std::make_unique<Work>();
    work->execute = [hasTorrentBytes, torrentBytes, magnet, extraTrackers, sequential, saveDir, taskId] {
        lt::error_code error;
        lt::add_torrent_params params;
        std::vector<std::string> trackers;
        if (hasTorrentBytes) {
            params.ti = std::make_shared<lt::torrent_info>(torrentBytes->data(),
                static_cast<int>(torrentBytes->size()), error);
            if (!error) {
                for (const auto& entry : params.ti->trackers()) {
                    trackers.push_back(entry.url);
                }
            }
        } else {
            params = lt::parse_magnet_uri(magnet, error);
            trackers = std::move(params.trackers);
        }
        if (error) {
            throw "BT_INVALID_SOURCE";
        }
        if (!(params.ti && params.ti->priv())) {
            ApplyTrackers(params, trackers, *extraTrackers);
        }
        if (sequential) {
            params.flags |= lt::torrent_flags::sequential_download;
        }
        *taskId = engine.Add(std::move(params), saveDir);
    };
    work->result = [taskId](Value value) { return value.Text(*taskId); };
    return QueueEngineWork(args.env, std::move(work), "BtAddSource");
}

napi_value GetMetadata(const Args& args)
{
    const auto task = args.RequireTask();
    const auto deadline = Clock::now() + std::chrono::milliseconds(args.Integer(args.values[1], INT32_MAX));
    auto metadata = std::make_shared<std::shared_ptr<const lt::torrent_info>>();
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task, deadline, metadata] {
        auto nextReannounce = Clock::now() + std::chrono::seconds(8);
        for (;;) {
            const auto nowBeforeWait = Clock::now();
            const auto stepDeadline = nowBeforeWait < nextReannounce
                ? std::min(deadline, nextReannounce)
                : deadline;
            try {
                engine.Wait(*task, stepDeadline, [&] {
                    *metadata = task->handle.torrent_file();
                    return static_cast<bool>(*metadata);
                });
                return;
            } catch (const char* err) {
                if (std::strcmp(err, "BT_TIMEOUT") != 0) {
                    throw;
                }
                const auto now = Clock::now();
                if (now >= deadline) {
                    throw;
                }
                if (now >= nextReannounce && task->handle.status(lt::status_flags_t{}).num_peers == 0) {
                    engine.ForceReannounce(*task);
                    nextReannounce = now + std::chrono::seconds(15);
                }
            }
        }
    };
    work->result = [task, metadata](Value value) { return MetadataValue(value, task->infoHash, **metadata); };
    return Queue(args.env, std::move(work), "BtMetadata");
}

void ApplySelectFiles(Task& task, const std::vector<int>& fileIndices, bool sequential, bool prioritizeHeadTail)
{
    const auto info = task.handle.torrent_file();
    if (!info) {
        throw "BT_METADATA_MISSING";
    }
    std::vector<lt::download_priority_t> priorities(info->num_files(), lt::dont_download);
    for (int index : fileIndices) {
        if (index < 0 || index >= info->num_files()) {
            throw "BT_INVALID_ARGUMENT";
        }
        CheckedPath(info->files(), lt::file_index_t{index});
        priorities[static_cast<size_t>(index)] = lt::default_priority;
    }
    task.handle.prioritize_files(priorities);
    task.handle.set_flags(sequential ? lt::torrent_flags::sequential_download :
        lt::torrent_flags_t{}, lt::torrent_flags::sequential_download);
    if (prioritizeHeadTail) {
        PrioritizeVideoHeadTail(task, *info, priorities);
    }
    if (!fileIndices.empty()) {
        engine.ForceReannounce(task);
    }
}

napi_value SelectFiles(const Args& args)
{
    const auto task = args.RequireTask();
    const auto info = task->handle.torrent_file();
    if (!info) {
        throw "BT_METADATA_MISSING";
    }
    uint32_t count;
    Check(napi_get_array_length(args.env, args.values[1], &count));
    const bool sequential = args.Boolean(args.values[2]);
    const bool prioritizeHeadTail = args.Present(args.values[3]) && args.Boolean(args.values[3]);
    std::vector<int> fileIndices;
    fileIndices.reserve(count);
    for (uint32_t i = 0; i < count; ++i) {
        napi_value item;
        Check(napi_get_element(args.env, args.values[1], i, &item));
        fileIndices.push_back(static_cast<int>(args.Integer(item, info->num_files() - 1)));
    }
    ApplySelectFiles(*task, fileIndices, sequential, prioritizeHeadTail);
    return Value{args.env}.Boolean(true);
}

napi_value SelectFilesAsync(const Args& args)
{
    const auto task = args.RequireTask();
    uint32_t count = 0;
    Check(napi_get_array_length(args.env, args.values[1], &count));
    const bool sequential = args.Boolean(args.values[2]);
    const bool prioritizeHeadTail = args.Present(args.values[3]) && args.Boolean(args.values[3]);
    auto fileIndices = std::make_shared<std::vector<int>>();
    fileIndices->reserve(count);
    for (uint32_t i = 0; i < count; ++i) {
        napi_value item;
        Check(napi_get_element(args.env, args.values[1], i, &item));
        fileIndices->push_back(static_cast<int>(args.Integer(item, INT32_MAX)));
    }
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task, fileIndices, sequential, prioritizeHeadTail] {
        ApplySelectFiles(*task, *fileIndices, sequential, prioritizeHeadTail);
    };
    work->result = [](Value value) { return value.Boolean(true); };
    return Queue(args.env, std::move(work), "BtSelectFiles");
}

napi_value ClearPieceDeadlines(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    if (!task) {
        return Value{args.env}.Boolean(false);
    }
    task->handle.clear_piece_deadlines();
    {
        std::lock_guard<std::mutex> lock(task->deadlineMutex);
        task->lastFile = lt::file_index_t{-1};
        task->lastFirstPiece = -1;
        task->lastEndPiece = -1;
        task->lastTopFirst = -1;
        task->lastTopLast = -1;
    }
    const auto st = task->handle.status(lt::status_flags_t{});
    if (st.has_metadata && !(st.flags & lt::torrent_flags::paused)) {
        const auto info = task->handle.torrent_file();
        if (info) {
            const auto filePriorities = task->handle.get_file_priorities();
            PrioritizeVideoHeadTail(*task, *info, filePriorities);
        }
    }
    return Value{args.env}.Boolean(true);
}

napi_value PrioritizeRange(const Args& args)
{
    const auto task = args.RequireTask();
    const auto info = task->handle.torrent_file();
    if (!info) {
        throw "BT_METADATA_MISSING";
    }
    lt::piece_index_t last;
    SetDeadlines(*task, *info, ReadRange(args), last);
    return nullptr;
}

int64_t ComputeContiguousEndOffset(const Task& task, int fileIndex, int64_t fromOffset)
{
    const auto info = task.handle.torrent_file();
    if (!info) {
        return 0;
    }
    const auto& files = info->files();
    const auto file = lt::file_index_t{fileIndex};
    if (file < lt::file_index_t{0} || file >= files.end_file() || files.pad_file_at(file) ||
        (files.file_flags(file) & lt::file_storage::flag_symlink)) {
        return 0;
    }
    const int64_t fileSize = files.file_size(file);
    if (fileSize <= 0) {
        return 0;
    }
    if (fromOffset >= fileSize) {
        return std::clamp<int64_t>(fromOffset, 0, fileSize);
    }
    const int64_t safeOffset = std::clamp<int64_t>(fromOffset, 0, fileSize - 1);
    const auto startPiece = info->map_file(file, safeOffset, 1).piece;
    const auto endPiece = info->map_file(file, fileSize - 1, 1).piece;
    const auto st = task.handle.status(lt::torrent_handle::query_pieces);
    auto p = startPiece;
    while (p <= endPiece && HasPiece(st.pieces, p)) {
        ++p;
    }
    if (p == startPiece) {
        return safeOffset;
    }
    if (p > endPiece) {
        return fileSize;
    }
    const int64_t pieceGlobalStart = static_cast<int64_t>(static_cast<int>(p)) * info->piece_length();
    const int64_t fileGlobalStart = files.file_offset(file);
    return std::clamp<int64_t>(pieceGlobalStart - fileGlobalStart, safeOffset, fileSize);
}

napi_value GetContiguousEndOffset(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    if (!task) {
        return Value{args.env}.Number(0);
    }
    const int fileIndex = static_cast<int>(args.Integer(args.values[1], INT32_MAX));
    const int64_t fromOffset = args.Integer(args.values[2], 9007199254740991LL);
    return Value{args.env}.Number(ComputeContiguousEndOffset(*task, fileIndex, fromOffset));
}

napi_value GetContiguousEndOffsetAsync(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    const int fileIndex = static_cast<int>(args.Integer(args.values[1], INT32_MAX));
    const int64_t fromOffset = args.Integer(args.values[2], 9007199254740991LL);
    if (!task) {
        return ResolveImmediately(args.env, Value{args.env}.Number(0));
    }
    auto endOffset = std::make_shared<int64_t>(0);
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task, fileIndex, fromOffset, endOffset] {
        *endOffset = ComputeContiguousEndOffset(*task, fileIndex, fromOffset);
    };
    work->result = [endOffset](Value value) { return value.Number(*endOffset); };
    return Queue(args.env, std::move(work), "BtContiguousEnd");
}

bool RunPrioritizeAhead(const Task& task, int fileIndex, int64_t fromOffset)
{
    const auto info = task.handle.torrent_file();
    if (!info) {
        return false;
    }
    const auto& files = info->files();
    const auto file = lt::file_index_t{fileIndex};
    CheckedPath(files, file);
    const int64_t fileSize = files.file_size(file);
    if (fileSize <= 0) {
        return false;
    }
    const int64_t safeOffset = std::clamp<int64_t>(fromOffset, 0, fileSize - 1);
    const auto startPiece = info->map_file(file, safeOffset, 1).piece;
    const auto endPiece = info->map_file(file, fileSize - 1, 1).piece;
    const auto st = task.handle.status(lt::torrent_handle::query_pieces);
    auto missingPiece = startPiece;
    while (missingPiece <= endPiece && HasPiece(st.pieces, missingPiece)) {
        ++missingPiece;
    }
    if (missingPiece > endPiece) {
        std::lock_guard<std::mutex> lock(task.reannounceMutex);
        task.stagnantPieceIndex = -1;
        task.stagnantPieceBytes = 0;
        task.stagnantSince = Clock::time_point{};
        return true;
    }
    if (st.state == lt::torrent_status::downloading) {
        int64_t pieceBytes = 0;
        std::vector<lt::partial_piece_info> queue;
        task.handle.get_download_queue(queue);
        for (const auto& entry : queue) {
            if (entry.piece_index == missingPiece && entry.blocks != nullptr) {
                for (int i = 0; i < entry.blocks_in_piece; ++i) {
                    if (entry.blocks[i].state == lt::block_info::finished ||
                        entry.blocks[i].state == lt::block_info::writing) {
                        pieceBytes += entry.blocks[i].block_size;
                    } else {
                        pieceBytes += entry.blocks[i].bytes_progress;
                    }
                }
                break;
            }
        }
        bool shouldReannounce = false;
        const auto now = Clock::now();
        const int missingIdx = static_cast<int>(missingPiece);
        {
            std::lock_guard<std::mutex> lock(task.reannounceMutex);
            if (missingIdx != task.stagnantPieceIndex || pieceBytes > task.stagnantPieceBytes) {
                task.stagnantPieceIndex = missingIdx;
                task.stagnantPieceBytes = pieceBytes;
                task.stagnantSince = now;
            }
            const bool pieceStagnant = task.stagnantSince != Clock::time_point{} &&
                now - task.stagnantSince >= 6s;
            const bool lowPeersOrRate = st.num_peers <= 2 || st.download_payload_rate < 8 * 1024;
            if ((lowPeersOrRate || pieceStagnant) &&
                (task.lastReannounce == Clock::time_point{} || now - task.lastReannounce >= 8s)) {
                task.lastReannounce = now;
                shouldReannounce = true;
            }
        }
        if (shouldReannounce) {
            engine.ForceReannounce(task);
        }
    }
    const int64_t fileGlobalStart = files.file_offset(file);
    const int64_t missingGlobalStart = static_cast<int64_t>(static_cast<int>(missingPiece)) * info->piece_length();
    const int64_t missingOffset = std::clamp<int64_t>(missingGlobalStart - fileGlobalStart, safeOffset, fileSize - 1);
    const int64_t targetEnd = std::min<int64_t>(fileSize - 1, missingOffset + AdaptiveAheadBytes(fileSize));
    const auto targetEndPiece = info->map_file(file, targetEnd, 1).piece;
    lt::file_index_t activeFile{-1};
    int topFirst = -1;
    int topLast = -1;
    {
        std::lock_guard<std::mutex> lock(task.deadlineMutex);
        activeFile = task.lastFile;
        topFirst = task.lastTopFirst;
        topLast = task.lastTopLast;
    }
    int scheduled = 0;
    for (auto piece = missingPiece; piece <= targetEndPiece; ++piece) {
        if (activeFile == file && topFirst >= 0 &&
            static_cast<int>(piece) >= topFirst && static_cast<int>(piece) <= topLast) {
            continue;
        }
        if (!HasPiece(st.pieces, piece)) {
            const int delta = static_cast<int>(piece - missingPiece);
            task.handle.set_piece_deadline(piece, std::min(10000, 300 + 60 * delta));
            if (++scheduled >= 32) {
                break;
            }
        }
    }
    return true;
}

napi_value PrioritizeAhead(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    if (!task) {
        return Value{args.env}.Boolean(false);
    }
    const int fileIndex = static_cast<int>(args.Integer(args.values[1], INT32_MAX));
    const int64_t fromOffset = args.Integer(args.values[2], 9007199254740991LL);
    return Value{args.env}.Boolean(RunPrioritizeAhead(*task, fileIndex, fromOffset));
}

napi_value PrioritizeAheadAsync(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    const int fileIndex = static_cast<int>(args.Integer(args.values[1], INT32_MAX));
    const int64_t fromOffset = args.Integer(args.values[2], 9007199254740991LL);
    if (!task) {
        return ResolveImmediately(args.env, Value{args.env}.Boolean(false));
    }
    auto ok = std::make_shared<bool>(false);
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task, fileIndex, fromOffset, ok] {
        *ok = RunPrioritizeAhead(*task, fileIndex, fromOffset);
    };
    work->result = [ok](Value value) { return value.Boolean(*ok); };
    return Queue(args.env, std::move(work), "BtPrioritizeAhead");
}

napi_value ReadFileRange(const Args& args)
{
    const auto task = args.RequireTask();
    const auto range = ReadRange(args);
    const auto deadline = Clock::now() + std::chrono::milliseconds(args.Integer(args.values[4], INT32_MAX));
    auto bytes = std::make_shared<std::vector<char>>();
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task, range, deadline, bytes] { ReadBytes(*task, range, deadline, *bytes); };
    work->result = [bytes](Value value) {
        napi_value buffer;
        void* data;
        Check(napi_create_arraybuffer(value.env, bytes->size(), &data, &buffer));
        std::memcpy(data, bytes->data(), bytes->size());
        return buffer;
    };
    return Queue(args.env, std::move(work), "BtRead");
}

struct StatusSnapshot {
    lt::torrent_status status;
    std::vector<std::int64_t> bytes;
    std::vector<int> playableFileIndices;
    bool hasPlayable = false;
    int trackerCount = 0;
    int workingCount = 0;
    int listenPort = 0;
    bool hasIncoming = false;

    void Read(const std::shared_ptr<Task>& task, bool includeFiles, bool includeTrackers)
    {
        if (includeTrackers) {
            status = task->handle.status(lt::torrent_handle::query_pieces);
        } else {
            status = task->handle.status(lt::status_flags_t{});
        }
        listenPort = engine.ListenPort();
        hasIncoming = status.has_incoming;
        hasPlayable = includeTrackers;
        playableFileIndices.clear();
        if (status.has_metadata && includeFiles) task->handle.file_progress(bytes);
        if (includeTrackers && !status.errc && status.has_metadata &&
            status.state != lt::torrent_status::checking_files &&
            status.state != lt::torrent_status::checking_resume_data) {
            const auto info = task->handle.torrent_file();
            if (info) {
                const auto& files = info->files();
                const auto filePriorities = task->handle.get_file_priorities();
                const auto allHave = [&](lt::file_index_t file, int64_t startOffset, int64_t endOffset) -> bool {
                    lt::piece_index_t first{0};
                    lt::piece_index_t last{0};
                    if (!MapByteRangeToPieces(*info, file, startOffset, endOffset, first, last)) {
                        return false;
                    }
                    for (auto piece = first; piece <= last; ++piece) {
                        if (!HasPiece(status.pieces, piece)) {
                            return false;
                        }
                    }
                    return true;
                };
                for (int idx = 0; idx < info->num_files(); ++idx) {
                    const auto priorityIndex = static_cast<size_t>(idx);
                    if (priorityIndex >= filePriorities.size() || filePriorities[priorityIndex] == lt::dont_download) {
                        continue;
                    }
                    const lt::file_index_t file{idx};
                    if (files.pad_file_at(file) || (files.file_flags(file) & lt::file_storage::flag_symlink)) {
                        continue;
                    }
                    const int64_t fileSize = files.file_size(file);
                    if (fileSize <= 0 || !IsVideo(files.file_path(file))) {
                        continue;
                    }
                    const auto ranges = VideoHeadTailRanges(fileSize);
                    if (allHave(file, 0, ranges.headBytes) && allHave(file, ranges.tailStart, ranges.tailEnd)) {
                        playableFileIndices.push_back(idx);
                    }
                }
            }
        }
        if (includeTrackers) {
            const auto trackers = task->handle.trackers();
            engine.RecordTrackerHealth(trackers);
            const auto working = std::count_if(trackers.begin(), trackers.end(), [](const lt::announce_entry& tracker) {
                return std::any_of(tracker.endpoints.begin(), tracker.endpoints.end(), [](const lt::announce_endpoint& endpoint) {
                    return std::any_of(endpoint.info_hashes.begin(), endpoint.info_hashes.end(), [](const lt::announce_infohash& hash) {
                        return hash.start_sent && hash.fails == 0;
                    });
                });
            });
            trackerCount = static_cast<int>(trackers.size());
            workingCount = static_cast<int>(working);
        } else {
            trackerCount = 0;
            workingCount = 0;
        }
    }

    napi_value ToValue(Value value, const std::shared_ptr<Task>& task) const
    {
        const char* state = "downloading";
        if (status.errc) {
            state = "error";
        } else if (status.flags & lt::torrent_flags::paused) {
            state = "paused";
        } else if (!status.has_metadata) {
            state = "metadata";
        } else if (status.state == lt::torrent_status::checking_files ||
            status.state == lt::torrent_status::checking_resume_data) {
            state = "checking";
        } else if (status.is_finished) {
            state = "seeding";
        }
        const auto result = value.Object();
        value.Set(result, "state", value.Text(state));
        if (!bytes.empty()) {
            napi_value list;
            Check(napi_create_array_with_length(value.env, bytes.size(), &list));
            for (uint32_t i = 0; i < bytes.size(); ++i) {
                Check(napi_set_element(value.env, list, i, value.Number(bytes[i])));
            }
            value.Set(result, "fileBytes", list);
        }
        value.Set(result, "progress", value.Number(status.progress));
        value.Set(result, "downloadRate", value.Number(status.download_payload_rate));
        value.Set(result, "uploadRate", value.Number(status.upload_payload_rate));
        value.Set(result, "numPeers", value.Number(status.num_peers));
        value.Set(result, "infoHash", value.Text(task->infoHash));
        value.Set(result, "numSeeds", value.Number(status.num_seeds));
        value.Set(result, "numTrackers", value.Number(trackerCount));
        value.Set(result, "workingTrackers", value.Number(workingCount));
        value.Set(result, "downloadedBytes", value.Number(status.total_wanted_done));
        value.Set(result, "totalBytes", value.Number(status.total_wanted));
        value.Set(result, "listPeers", value.Number(status.list_peers));
        value.Set(result, "listSeeds", value.Number(status.list_seeds));
        value.Set(result, "connectCandidates", value.Number(status.connect_candidates));
        value.Set(result, "listenPort", value.Number(listenPort));
        value.Set(result, "hasIncoming", value.Boolean(hasIncoming));
        if (hasPlayable) {
            napi_value playableList;
            Check(napi_create_array_with_length(value.env, playableFileIndices.size(), &playableList));
            for (uint32_t i = 0; i < playableFileIndices.size(); ++i) {
                Check(napi_set_element(value.env, playableList, i, value.Number(playableFileIndices[i])));
            }
            value.Set(result, "playableFileIndices", playableList);
        }
        return result;
    }
};

napi_value GetStatus(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    if (!task) return nullptr;
    StatusSnapshot snapshot;
    snapshot.Read(task, args.Present(args.values[1]) && args.Boolean(args.values[1]), false);
    return snapshot.ToValue(Value{args.env}, task);
}

napi_value GetStatusAsync(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    const bool files = args.Present(args.values[1]) && args.Boolean(args.values[1]);
    if (!task) {
        napi_value undef = nullptr;
        Check(napi_get_undefined(args.env, &undef));
        return ResolveImmediately(args.env, undef);
    }
    const auto snapshot = std::make_shared<StatusSnapshot>();
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task, snapshot, files] { snapshot->Read(task, files, false); };
    work->result = [task, snapshot](Value value) { return snapshot->ToValue(value, task); };
    return Queue(args.env, std::move(work), "BtStatus");
}

napi_value GetDownloadStatus(const Args& args)
{
    const auto task = args.RequireTask();
    const bool files = args.Boolean(args.values[1]);
    const auto snapshot = std::make_shared<StatusSnapshot>();
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task, snapshot, files] { snapshot->Read(task, files, true); };
    work->result = [task, snapshot](Value value) { return snapshot->ToValue(value, task); };
    return Queue(args.env, std::move(work), "BtDownloadStatus");
}

napi_value PauseTask(const Args& args)
{
    const auto task = args.RequireTask();
    task->handle.pause();
    engine.TriggerResumeSaveIfEligible(*task);
    return nullptr;
}

void ApplyResumeTask(Task& task)
{
    task.handle.resume();
    const auto st = task.handle.status(lt::status_flags_t{});
    if ((st.flags & lt::torrent_flags::sequential_download) && st.has_metadata) {
        const auto info = task.handle.torrent_file();
        if (info) {
            const auto filePriorities = task.handle.get_file_priorities();
            PrioritizeVideoHeadTail(task, *info, filePriorities);
        }
    }
}

napi_value ResumeTask(const Args& args)
{
    ApplyResumeTask(*args.RequireTask());
    return nullptr;
}

napi_value ResumeTaskAsync(const Args& args)
{
    const auto task = args.RequireTask();
    auto work = std::make_unique<Work>();
    work->task = task;
    work->execute = [task] { ApplyResumeTask(*task); };
    work->result = [](Value value) {
        napi_value undef = nullptr;
        Check(napi_get_undefined(value.env, &undef));
        return undef;
    };
    return Queue(args.env, std::move(work), "BtResume");
}

napi_value RefreshPeers(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    if (!task) {
        return Value{args.env}.Boolean(false);
    }
    {
        std::lock_guard<std::mutex> lock(task->reannounceMutex);
        task->lastReannounce = Clock::now();
    }
    engine.ForceReannounce(*task);
    return Value{args.env}.Boolean(true);
}

napi_value ReconnectTask(const Args& args)
{
    const auto task = engine.Find(args.String(args.values[0]));
    if (!task) {
        return Value{args.env}.Boolean(false);
    }
    {
        std::lock_guard<std::mutex> lock(task->deadlineMutex);
        task->lastFile = lt::file_index_t{-1};
        task->lastFirstPiece = -1;
        task->lastEndPiece = -1;
        task->lastTopFirst = -1;
        task->lastTopLast = -1;
    }
    task->readGeneration.fetch_add(1, std::memory_order_relaxed);
    engine.Wake();
    task->handle.clear_piece_deadlines();
    task->handle.clear_peers();
    engine.ForceReannounce(*task);
    return Value{args.env}.Boolean(true);
}

napi_value RemoveTask(const Args& args)
{
    engine.Remove(args.String(args.values[0]), args.Boolean(args.values[1]));
    return nullptr;
}

napi_value RemoveTaskAsync(const Args& args)
{
    const std::string id = args.String(args.values[0]);
    const bool deleteFiles = args.Present(args.values[1]) && args.Boolean(args.values[1]);
    const auto task = engine.PrepareRemove(id);
    if (!task) {
        napi_value undef = nullptr;
        Check(napi_get_undefined(args.env, &undef));
        return ResolveImmediately(args.env, undef);
    }
    auto work = std::make_unique<Work>();
    work->execute = [id, task, deleteFiles] { engine.FinishRemove(id, task, deleteFiles); };
    work->result = [](Value value) {
        napi_value undef = nullptr;
        Check(napi_get_undefined(value.env, &undef));
        return undef;
    };
    return QueueEngineWork(args.env, std::move(work), "BtRemove", [task] { engine.CancelPrepareRemove(task); });
}

napi_value ShutdownSession(const Args& args)
{
    engine.Shutdown();
    return nullptr;
}

double ComputeAllocatedFileSize(const std::string& path)
{
    struct stat info{};
    if (lstat(path.c_str(), &info) != 0) {
        if (errno == ENOENT) {
            return 0;
        }
        throw "BT_CACHE_STAT_FAILED";
    }
    return S_ISREG(info.st_mode) ? info.st_blocks * 512.0 : 0;
}

napi_value AllocatedFileSize(const Args& args)
{
    return Value{args.env}.Number(ComputeAllocatedFileSize(args.String(args.values[0])));
}

napi_value AllocatedFileSizeAsync(const Args& args)
{
    const std::string path = args.String(args.values[0]);
    auto size = std::make_shared<double>(0);
    auto work = std::make_unique<Work>();
    work->execute = [path, size] { *size = ComputeAllocatedFileSize(path); };
    work->result = [size](Value value) { return value.Number(*size); };
    return QueueEngineWork(args.env, std::move(work), "BtAllocatedSize");
}

int OpenDownloadPart(const std::string& path)
{
    const int fd = open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        if (errno == EPERM) throw "FOLDER_WRITE_BLOCKED";
        if (errno == EACCES) throw "FOLDER_PERMISSION_FAILED";
        throw "BT_COPY_OPEN_FAILED";
    }
    return fd;
}

napi_value CreateDownloadPart(const Args& args)
{
    return Value{args.env}.Number(OpenDownloadPart(args.String(args.values[0])));
}

napi_value CreateDownloadPartAsync(const Args& args)
{
    struct PartFd {
        int value = -1;
        ~PartFd()
        {
            if (value >= 0) {
                close(value);
            }
        }
    };
    const std::string path = args.String(args.values[0]);
    auto holder = std::make_shared<PartFd>();
    auto work = std::make_unique<Work>();
    work->execute = [path, holder] { holder->value = OpenDownloadPart(path); };
    work->result = [holder](Value value) {
        napi_value result = value.Number(holder->value);
        holder->value = -1;
        return result;
    };
    return QueueEngineWork(args.env, std::move(work), "BtCreatePart");
}

bool RenameDownloadPart(const std::string& source, const std::string& target)
{
    if (renameat2(AT_FDCWD, source.c_str(), AT_FDCWD, target.c_str(), RENAME_NOREPLACE) == 0) {
        return true;
    }
    if (errno == EEXIST) {
        return false;
    }
    if (errno == EINVAL || errno == ENOSYS || errno == EOPNOTSUPP) {
        struct stat st {};
        if (lstat(target.c_str(), &st) == 0) {
            return false;
        }
        if (errno == ENOENT) {
            // Reserve the absent name so another publisher cannot claim it before rename.
            const int fd = open(target.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
            if (fd < 0) {
                if (errno == EEXIST) {
                    return false;
                }
                throw "BT_COPY_RENAME_FAILED";
            }
            struct stat reservation {};
            const bool haveIdentity = fstat(fd, &reservation) == 0;
            const auto ownsTarget = [&] {
                return haveIdentity && lstat(target.c_str(), &st) == 0 &&
                    st.st_dev == reservation.st_dev && st.st_ino == reservation.st_ino;
            };
            if (ownsTarget() && rename(source.c_str(), target.c_str()) == 0) {
                close(fd);
                return true;
            }
            if (ownsTarget()) {
                unlink(target.c_str());
            }
            close(fd);
        }
    }
    throw "BT_COPY_RENAME_FAILED";
}

napi_value FinishDownloadPart(const Args& args)
{
    return Value{args.env}.Boolean(RenameDownloadPart(args.String(args.values[0]), args.String(args.values[1])));
}

napi_value FinishDownloadPartAsync(const Args& args)
{
    const std::string source = args.String(args.values[0]);
    const std::string target = args.String(args.values[1]);
    auto ok = std::make_shared<bool>(false);
    auto work = std::make_unique<Work>();
    work->execute = [source, target, ok] { *ok = RenameDownloadPart(source, target); };
    work->result = [ok](Value value) { return value.Boolean(*ok); };
    return QueueEngineWork(args.env, std::move(work), "BtFinishPart");
}

template<napi_value (*method)(const Args&)>
napi_value Call(napi_env env, napi_callback_info info)
{
    try {
        const auto result = method(Args(env, info));
        if (result) {
            return result;
        }
        napi_value value;
        Check(napi_get_undefined(env, &value));
        return value;
    } catch (const char* error) {
        napi_throw_error(env, nullptr, error);
    } catch (...) {
        napi_throw_error(env, nullptr, "BT_NATIVE_ERROR");
    }
    return nullptr;
}

napi_value Init(napi_env env, napi_value exports)
{
    const napi_property_descriptor methods[] = {
        {"initSession", nullptr, Call<InitSession>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"updateSettings", nullptr, Call<UpdateSettings>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"addSource", nullptr, Call<AddSource>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"addSourceAsync", nullptr, Call<AddSourceAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getMetadata", nullptr, Call<GetMetadata>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"selectFiles", nullptr, Call<SelectFiles>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"selectFilesAsync", nullptr, Call<SelectFilesAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"clearPieceDeadlines", nullptr, Call<ClearPieceDeadlines>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prioritizeRange", nullptr, Call<PrioritizeRange>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getContiguousEndOffset", nullptr, Call<GetContiguousEndOffset>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getContiguousEndOffsetAsync", nullptr, Call<GetContiguousEndOffsetAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prioritizeAhead", nullptr, Call<PrioritizeAhead>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"prioritizeAheadAsync", nullptr, Call<PrioritizeAheadAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"readFileRange", nullptr, Call<ReadFileRange>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getDownloadStatus", nullptr, Call<GetDownloadStatus>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getStatus", nullptr, Call<GetStatus>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getStatusAsync", nullptr, Call<GetStatusAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"pauseTask", nullptr, Call<PauseTask>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resumeTask", nullptr, Call<ResumeTask>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"resumeTaskAsync", nullptr, Call<ResumeTaskAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"refreshPeers", nullptr, Call<RefreshPeers>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"refreshNetwork", nullptr, Call<RefreshNetwork>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"reconnectTask", nullptr, Call<ReconnectTask>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"removeTask", nullptr, Call<RemoveTask>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"removeTaskAsync", nullptr, Call<RemoveTaskAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"shutdownSession", nullptr, Call<ShutdownSession>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"allocatedFileSize", nullptr, Call<AllocatedFileSize>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"allocatedFileSizeAsync", nullptr, Call<AllocatedFileSizeAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createDownloadPart", nullptr, Call<CreateDownloadPart>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"createDownloadPartAsync", nullptr, Call<CreateDownloadPartAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"finishDownloadPart", nullptr, Call<FinishDownloadPart>, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"finishDownloadPartAsync", nullptr, Call<FinishDownloadPartAsync>, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, std::size(methods), methods);
    return exports;
}

napi_module module = {1, 0, nullptr, Init, "xplayer_torrent", nullptr, {nullptr}};
}

extern "C" __attribute__((constructor)) void RegisterTorrentModule()
{
    napi_module_register(&module);
}
