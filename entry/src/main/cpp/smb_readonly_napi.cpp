#include <napi/native_api.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <poll.h>
#include <string>
#include <sys/socket.h>
#include <thread>
#include <unistd.h>
#include <unordered_map>
#include <vector>

#include <smb2/smb2.h>
#include <smb2/libsmb2.h>
#include <smb2/libsmb2-dcerpc.h>
#include <smb2/libsmb2-dcerpc-srvsvc.h>
#include <smb2/libsmb2-raw.h>

namespace {
constexpr uint64_t MAX_JS_INTEGER = 9007199254740991;
constexpr uint32_t MAX_READ = 4 * 1024 * 1024;
constexpr size_t PIPELINE_DEPTH = 6;
constexpr int TIMEOUT_SECONDS = 10;
constexpr int DOWNLOAD_TIMEOUT_SECONDS = 30;
constexpr auto INVALID_CREDENTIALS = "INVALID_CREDENTIALS";
constexpr auto NOT_FOUND = "NOT_FOUND";
constexpr auto UNREACHABLE = "UNREACHABLE";
constexpr auto SHARE_NOT_FOUND = "SHARE_NOT_FOUND";
constexpr auto CANCELLED = "CANCELLED";

// NT status (or errno) behind the last ErrorCategory on this worker thread; only the number is ever surfaced.
thread_local uint32_t lastStatus = 0;
// Connect stage behind the last failure (see ConnectStage); 0 = not a connect failure.
thread_local uint32_t lastStage = 0;
enum Stage : uint32_t { STAGE_NONE, STAGE_TCP_CONNECT, STAGE_NEGOTIATE, STAGE_SESSION_SETUP, STAGE_TREE_CONNECT,
    STAGE_TIMEOUT, STAGE_OTHER };

enum class Operation {
    Unlink, Rmdir, Connect, ListShares, List, Stat, OpenFile, ReadAt, DownloadToFd, DownloadToFdMulti,
    CancelDownload, CloseFile, Disconnect
};

// libsmb2 keeps a process-wide active-context list in init/destroy.
std::mutex contextLifecycleMutex;
void DestroyContext(smb2_context* context)
{
    std::lock_guard lock(contextLifecycleMutex);
    smb2_destroy_context(context);
}
using Context = std::unique_ptr<smb2_context, decltype(&DestroyContext)>;

struct Connection {
    std::mutex mutex;
    std::atomic<bool> cancelled{false};
    Context context{nullptr, DestroyContext};
    uint64_t nextFileId = 1;
    std::unordered_map<uint64_t, smb2fh*> files;
};

struct Registry {
    std::mutex mutex;
    uint64_t nextConnectionId = 1;
    std::unordered_map<uint64_t, std::shared_ptr<Connection>> connections;
};

struct Binding {
    const char* name;
    Operation operation;
    size_t argc;
};
constexpr std::array BINDINGS{
    Binding{"connect", Operation::Connect, 6}, Binding{"listShares", Operation::ListShares, 5},
    Binding{"list", Operation::List, 2}, Binding{"stat", Operation::Stat, 2},
    Binding{"unlink", Operation::Unlink, 2}, Binding{"rmdir", Operation::Rmdir, 2},
    Binding{"openFile", Operation::OpenFile, 2}, Binding{"readAt", Operation::ReadAt, 4},
    Binding{"downloadToFd", Operation::DownloadToFd, 5},
    Binding{"downloadToFdMulti", Operation::DownloadToFdMulti, 5},
    Binding{"cancelDownload", Operation::CancelDownload, 1},
    Binding{"closeFile", Operation::CloseFile, 2}, Binding{"disconnect", Operation::Disconnect, 1},
};

struct ModuleState {
    std::shared_ptr<Registry> registry = std::make_shared<Registry>();
    struct CallbackData {
        const Binding* binding;
        ModuleState* module;
    };
    std::array<CallbackData, BINDINGS.size()> callbacks{};
};

struct Entry {
    std::string name;
    smb2_stat_64 stat;
};

void ClearPassword(std::string& password)
{
    volatile char* bytes = password.data();
    for (size_t i = 0; i < password.size(); ++i) {
        bytes[i] = 0;
    }
    password.clear();
}

struct Request {
    ~Request() { ClearPassword(password); }
    Operation operation;
    std::shared_ptr<Registry> registry;
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    napi_threadsafe_function progressTsfn = nullptr;
    const char* error = nullptr;
    uint32_t status = 0;
    uint32_t stage = 0;
    uint64_t connectionId = 0;
    uint64_t fileId = 0;
    std::vector<uint64_t> connectionIds;
    std::vector<uint64_t> fileIds;
    uint64_t offset = 0;
    uint32_t length = 0;
    int fd = -1;
    uint64_t fileSize = 0;
    uint64_t bytesWritten = 0;
    std::string endpoint;
    std::string share;
    std::string username;
    std::string password;
    std::string domain;
    std::string path;
    smb2_stat_64 stat{};
    std::vector<Entry> entries;
    std::vector<std::string> shares;
    std::vector<uint8_t> data;
};

const char* ErrorCategory(int result, smb2_context* context, bool authenticating = false)
{
    const uint32_t nt = static_cast<uint32_t>(smb2_get_nterror(context));
    lastStatus = nt != 0 ? nt : static_cast<uint32_t>(result < 0 ? -result : result);
    switch (nt) {
        case SMB2_STATUS_LOGON_FAILURE:
        case SMB2_STATUS_NO_SUCH_USER:
        case SMB2_STATUS_WRONG_PASSWORD:
        case SMB2_STATUS_ACCOUNT_DISABLED:
        case SMB2_STATUS_ACCOUNT_LOCKED_OUT:
        case SMB2_STATUS_ACCOUNT_EXPIRED:
        case SMB2_STATUS_ACCOUNT_RESTRICTION:
        case SMB2_STATUS_PASSWORD_EXPIRED:
        case SMB2_STATUS_PASSWORD_MUST_CHANGE:
            return INVALID_CREDENTIALS;
        case SMB2_STATUS_BAD_NETWORK_NAME:
            return SHARE_NOT_FOUND;
        case SMB2_STATUS_NO_SUCH_FILE:
        case SMB2_STATUS_OBJECT_NAME_NOT_FOUND:
        case SMB2_STATUS_OBJECT_PATH_NOT_FOUND:
        case SMB2_STATUS_NOT_FOUND:
        case SMB2_STATUS_NOT_A_DIRECTORY:
        case SMB2_STATUS_FILE_IS_A_DIRECTORY:
            return NOT_FOUND;
        default:
            break;
    }
    if (result == -ENOENT || result == -ENOTDIR || result == -EISDIR) {
        return NOT_FOUND;
    }
    return authenticating && result == -EACCES ? INVALID_CREDENTIALS : UNREACHABLE;
}

bool SupportedDialect(uint16_t dialect)
{
    switch (dialect) {
        case SMB2_VERSION_0202:
        case SMB2_VERSION_0210:
        case SMB2_VERSION_0300:
        case SMB2_VERSION_0302:
        case SMB2_VERSION_0311:
            return true;
        default:
            return false;
    }
}

struct Pending {
    bool done = false;
    int status = 0;
    void* data = nullptr;
};

void OnReply(smb2_context*, int status, void* data, void* opaque)
{
    *static_cast<Pending*>(opaque) = {true, status, data};
}

// Services the context until the pending reply lands or the deadline passes.
bool Drive(smb2_context* smb, const Pending& pending, int seconds)
{
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(seconds);
    while (!pending.done && std::chrono::steady_clock::now() < deadline) {
        pollfd socket{smb2_get_fd(smb), static_cast<short>(smb2_which_events(smb)), 0};
        if (socket.fd < 0) {
            break;
        }
        const int polled = poll(&socket, 1, 250);
        if (polled < 0 && errno == EINTR) {
            continue;
        }
        if (polled < 0 || smb2_service(smb, socket.revents) < 0) {
            break;
        }
    }
    return pending.done;
}

// Which connect step failed. libsmb2's error text is matched here only and never leaves native code.
uint32_t ConnectStage(smb2_context* smb, bool finished)
{
    const std::string text = smb2_get_error(smb) ? smb2_get_error(smb) : "";
    const auto has = [&text](const char* part) { return text.find(part) != std::string::npos; };
    if (has("Tree Connect failed")) {
        return STAGE_TREE_CONNECT;
    }
    if (has("Session setup failed")) {
        return STAGE_SESSION_SETUP;
    }
    if (has("Negotiate failed")) {
        return STAGE_NEGOTIATE;
    }
    if (has("socket error") || has("Connect failed") || has("Socket connect failed") ||
        has("Failed to open smb2 socket") || has("Invalid address")) {
        // These messages end in "(errno)"; the number is the real cause (EPERM, ECONNREFUSED, ...).
        const size_t open = text.rfind('(');
        const int errnoValue = open == std::string::npos ? 0 : std::atoi(text.c_str() + open + 1);
        if (errnoValue > 0) {
            lastStatus = static_cast<uint32_t>(errnoValue);
        }
        return STAGE_TCP_CONNECT;
    }
    if (!finished) {
        // Nothing reported: the TCP handshake never completed, or the link dropped after it was up.
        return text.empty() ? STAGE_TIMEOUT : (smb2_get_dialect(smb) != 0 ? STAGE_SESSION_SETUP : STAGE_NEGOTIATE);
    }
    return STAGE_OTHER;
}

Context Connect(Request& req)
{
    Pending pending;  // declared first: destroying the context can still deliver a callback into it
    Context context(nullptr, DestroyContext);
    {
        std::lock_guard lock(contextLifecycleMutex);
        context.reset(smb2_init_context());
    }
    if (!context) {
        throw UNREACHABLE;
    }
    auto* smb = context.get();
    smb2_set_timeout(smb, TIMEOUT_SECONDS);
    // ANY advertises only 2.0.2 through 3.1.1 in the pinned release.
    smb2_set_version(smb, SMB2_VERSION_ANY);
    smb2_set_security_mode(smb, SMB2_NEGOTIATE_SIGNING_ENABLED);
    smb2_set_user(smb, req.username.c_str());
    smb2_set_password(smb, req.password.c_str());
    ClearPassword(req.password);
    smb2_set_domain(smb, req.domain.c_str());
    // Async + own poll loop: the sync wrapper collapses every socket failure into a bare -1.
    const int started = smb2_connect_share_async(smb, req.endpoint.c_str(), req.share.c_str(), nullptr, OnReply, &pending);
    // Two seconds past the PDU timeout so a stalled negotiate surfaces as a PDU timeout, not as a silent deadline.
    const bool finished = started == 0 && Drive(smb, pending, TIMEOUT_SECONDS + 2);
    smb2_set_password(smb, nullptr);
    const int result = started != 0 ? started : finished ? pending.status : -ETIMEDOUT;
    if (result != 0) {
        const char* category = ErrorCategory(result, smb, true);
        lastStage = ConnectStage(smb, started != 0 || finished);
        throw category;
    }
    if (!SupportedDialect(smb2_get_dialect(smb))) {
        throw UNREACHABLE;
    }
    return context;
}

int Await(Context& context, const Pending& pending, int started)
{
    auto* smb = context.get();
    if (started != 0) {
        throw ErrorCategory(started, smb);
    }
    if (!Drive(smb, pending, TIMEOUT_SECONDS)) {
        // Destroy while the callback data and any I/O buffers are still alive.
        context.reset();
        throw UNREACHABLE;
    }
    if (pending.status < 0) {
        throw ErrorCategory(pending.status, smb);
    }
    return pending.status;
}

void ListShares(Request& req)
{
    // The callback can also be delivered during context destruction after a timeout.
    Pending pending;
    auto context = Connect(req);
    auto* smb = context.get();
    const int status = Await(context, pending, smb2_share_enum_async(smb, SHARE_INFO_1, OnReply, &pending));
    const auto release = [smb](void* data) { smb2_free_data(smb, data); };
    std::unique_ptr<void, decltype(release)> reply(pending.data, release);
    if (status != 0 || !reply) {
        throw ErrorCategory(status, smb);
    }
    const auto& response = *static_cast<const srvsvc_NetrShareEnum_rep*>(reply.get());
    if (response.ses.Level != SHARE_INFO_1 || response.ses.ShareInfo.Level != SHARE_INFO_1) {
        throw UNREACHABLE;
    }
    const auto& shares = response.ses.ShareInfo.Level1;
    if (shares.EntriesRead == 0) {
        return;
    }
    if (!shares.Buffer || !shares.Buffer->share_info_1 || shares.EntriesRead > shares.Buffer->max_count) {
        throw UNREACHABLE;
    }
    for (uint32_t i = 0; i < shares.EntriesRead; ++i) {
        const auto& share = shares.Buffer->share_info_1[i];
        const std::string name = share.netname.utf8 ? share.netname.utf8 : "";
        if ((share.type & 0xff) == SHARE_TYPE_DISKTREE && !name.empty() && name.back() != '$') {
            req.shares.push_back(name);
        }
    }
}

void CloseFile(Context& context, smb2fh* file)
{
    Pending pending;
    Await(context, pending, smb2_close_async(context.get(), file, OnReply, &pending));
}

void ListDirectory(Request& req, Context& context)
{
    Pending pending;
    auto* smb = context.get();
    Await(context, pending, smb2_opendir_async(smb, req.path.c_str(), OnReply, &pending));
    const auto release = [smb](smb2dir* directory) { smb2_closedir(smb, directory); };
    std::unique_ptr<smb2dir, decltype(release)> directory(static_cast<smb2dir*>(pending.data), release);
    while (auto* entry = smb2_readdir(smb, directory.get())) {
        const std::string name = entry->name;
        if (name != "." && name != "..") {
            req.entries.push_back({name, entry->st});
        }
    }
    // smb2_readdir returns NULL at the end and on error alike; the error state was cleared before the operation.
    if (smb2_get_nterror(smb) != 0) {
        throw UNREACHABLE;
    }
}

void OpenFile(Request& req, Connection& connection)
{
    auto& context = connection.context;
    Pending open;
    auto* smb = connection.context.get();
    if (connection.nextFileId > MAX_JS_INTEGER) {
        throw UNREACHABLE;
    }
    Await(context, open, smb2_open_async(smb, req.path.c_str(), O_RDONLY, OnReply, &open));
    auto* file = static_cast<smb2fh*>(open.data);
    try {
        Pending stat;
        Await(context, stat, smb2_fstat_async(smb, file, &req.stat, OnReply, &stat));
        if (req.stat.smb2_type != SMB2_TYPE_FILE) {
            throw NOT_FOUND;
        }
        if (req.stat.smb2_size > MAX_JS_INTEGER) {
            throw UNREACHABLE;
        }
        req.fileId = connection.nextFileId++;
        connection.files.emplace(req.fileId, file);
    } catch (...) {
        if (context) {
            try {
                CloseFile(context, file);
            } catch (...) {
                // Release all remaining native handles when the close cannot complete.
                context.reset();
            }
        }
        throw;
    }
}

struct PipelineGuard {
    Context& context;
    size_t& inFlight;
    ~PipelineGuard()
    {
        if (inFlight > 0 && context) {
            context.reset();
        }
    }
};

void WriteAllToFd(int fd, const uint8_t* data, size_t size)
{
    size_t offset = 0;
    while (offset < size) {
        const ssize_t n = ::write(fd, data + offset, size - offset);
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            lastStatus = static_cast<uint32_t>(errno);
            throw UNREACHABLE;
        }
        if (n == 0) {
            throw UNREACHABLE;
        }
        offset += static_cast<size_t>(n);
    }
}

void PwriteAllToFd(int fd, const uint8_t* data, size_t size, uint64_t offset)
{
    size_t written = 0;
    while (written < size) {
        const ssize_t n = ::pwrite(
            fd, data + written, size - written, static_cast<off_t>(offset + written));
        if (n < 0) {
            if (errno == EINTR) {
                continue;
            }
            lastStatus = static_cast<uint32_t>(errno);
            throw UNREACHABLE;
        }
        if (n == 0) {
            throw UNREACHABLE;
        }
        written += static_cast<size_t>(n);
    }
}

void CallProgressJs(napi_env env, napi_value jsCallback, void*, void* data)
{
    auto* delta = static_cast<uint64_t*>(data);
    const uint64_t value = *delta;
    delete delta;
    if (!env || !jsCallback) {
        return;
    }
    napi_value undefinedVal = nullptr;
    napi_value arg = nullptr;
    if (napi_get_undefined(env, &undefinedVal) == napi_ok &&
        napi_create_double(env, static_cast<double>(value), &arg) == napi_ok) {
        napi_call_function(env, undefinedVal, jsCallback, 1, &arg, nullptr);
    }
}

void ReadAt(Request& req, Context& context, smb2fh* file)
{
    auto* smb = context.get();
    const uint32_t maxRead = smb2_get_max_read_size(smb);
    if (maxRead == 0) {
        throw UNREACHABLE;
    }
    req.data.resize(req.length);
    if (req.length <= maxRead) {
        Pending pending;
        const int received = Await(context, pending,
            smb2_pread_async(smb, file, req.data.data(), req.length, req.offset, OnReply, &pending));
        if (static_cast<uint32_t>(received) > req.length) {
            context.reset();
            throw UNREACHABLE;
        }
        req.data.resize(static_cast<uint32_t>(received));
        return;
    }

    struct ReadSlot {
        Pending pending;
        uint32_t bufOffset = 0;
        uint32_t requested = 0;
    };
    std::array<ReadSlot, PIPELINE_DEPTH> slots{};
    size_t head = 0;
    size_t inFlight = 0;
    PipelineGuard guard{context, inFlight};

    uint32_t issued = 0;
    uint32_t read = 0;
    bool eof = false;
    bool shortReadFallback = false;
    auto lastActivity = std::chrono::steady_clock::now();

    while ((!eof && !shortReadFallback && issued < req.length) || inFlight > 0) {
        while (!eof && !shortReadFallback && inFlight < PIPELINE_DEPTH && issued < req.length) {
            const size_t idx = (head + inFlight) % PIPELINE_DEPTH;
            auto& slot = slots[idx];
            const uint32_t count = std::min(req.length - issued, maxRead);
            slot.pending = Pending{};
            slot.bufOffset = issued;
            slot.requested = count;
            const int started = smb2_pread_async(
                smb, file, req.data.data() + issued, count, req.offset + issued, OnReply, &slot.pending);
            if (started != 0) {
                const char* err = ErrorCategory(started, smb);
                if (inFlight > 0) {
                    context.reset();
                }
                throw err;
            }
            issued += count;
            ++inFlight;
        }
        if (inFlight > 0 && !slots[head].pending.done) {
            if (std::chrono::steady_clock::now() - lastActivity >= std::chrono::seconds(TIMEOUT_SECONDS)) {
                context.reset();
                throw UNREACHABLE;
            }
            pollfd sock{smb2_get_fd(smb), static_cast<short>(smb2_which_events(smb)), 0};
            if (sock.fd < 0) {
                context.reset();
                throw UNREACHABLE;
            }
            const int polled = poll(&sock, 1, 100);
            if (polled < 0 && errno == EINTR) {
                continue;
            }
            if (polled < 0 || smb2_service(smb, sock.revents) < 0) {
                context.reset();
                throw UNREACHABLE;
            }
        }
        while (inFlight > 0 && slots[head].pending.done) {
            auto& slot = slots[head];
            const int received = slot.pending.status;
            head = (head + 1) % PIPELINE_DEPTH;
            --inFlight;
            lastActivity = std::chrono::steady_clock::now();
            if (eof || shortReadFallback) {
                continue;
            }
            if (received < 0) {
                const char* err = ErrorCategory(received, smb);
                if (inFlight > 0) {
                    context.reset();
                }
                throw err;
            }
            if (static_cast<uint32_t>(received) > slot.requested) {
                context.reset();
                throw UNREACHABLE;
            }
            if (received == 0) {
                eof = true;
                continue;
            }
            read += static_cast<uint32_t>(received);
            if (static_cast<uint32_t>(received) < slot.requested) {
                shortReadFallback = true;
            }
        }
    }

    if (shortReadFallback && !eof) {
        while (read < req.length) {
            Pending pending;
            const uint32_t count = std::min(req.length - read, maxRead);
            const int received = Await(context, pending,
                smb2_pread_async(smb, file, req.data.data() + read, count, req.offset + read, OnReply, &pending));
            if (received == 0) {
                break;
            }
            if (static_cast<uint32_t>(received) > count) {
                context.reset();
                throw UNREACHABLE;
            }
            read += static_cast<uint32_t>(received);
        }
    }
    req.data.resize(read);
}

void DownloadToFd(Request& req, Connection& connection, smb2fh* file)
{
    connection.cancelled.store(false);
    req.bytesWritten = 0;
    if (req.fileSize == 0) {
        return;
    }
    auto* smb = connection.context.get();
    const uint32_t maxRead = smb2_get_max_read_size(smb);
    if (maxRead == 0) {
        throw UNREACHABLE;
    }
    const uint32_t slotSize = std::min(maxRead, static_cast<uint32_t>(1024 * 1024));
    const size_t pipelineDepth = slotSize >= 512 * 1024
        ? 12
        : std::min<size_t>(16, std::max<size_t>(8, (12 * 1024 * 1024) / slotSize));
    const size_t poolSize = pipelineDepth + 4;

    const int sockFd = smb2_get_fd(smb);
    if (sockFd >= 0) {
        const int rcvBuf = 4 * 1024 * 1024;
        static_cast<void>(setsockopt(sockFd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf)));
    }

    auto emitProgress = [&req](uint64_t delta) {
        if (!req.progressTsfn || delta == 0) {
            return;
        }
        auto* payload = new uint64_t(delta);
        if (napi_call_threadsafe_function(req.progressTsfn, payload, napi_tsfn_nonblocking) != napi_ok) {
            delete payload;
        }
    };

    struct WriteTask {
        std::vector<uint8_t>* buffer = nullptr;
        size_t size = 0;
    };
    struct DownloadSlot {
        Pending pending;
        std::vector<uint8_t>* buffer = nullptr;
        uint32_t requested = 0;
    };

    // Declaration order guarantees destruction order:
    // 1. PipelineGuard resets connection.context while slots and pool remain alive.
    // 2. WriterGuard stops and joins writerThread while pool remains alive.
    // 3. slots and pool are destroyed last.
    std::vector<std::vector<uint8_t>> pool(poolSize);
    std::vector<DownloadSlot> slots(pipelineDepth);
    size_t head = 0;
    size_t inFlight = 0;

    std::mutex queueMutex;
    std::condition_variable queueCv;
    std::deque<std::vector<uint8_t>*> freeBuffers;
    std::deque<WriteTask> writeQueue;
    for (auto& buf : pool) {
        freeBuffers.push_back(&buf);
    }
    bool writerStop = false;
    bool writerAbort = false;
    bool writerFailed = false;
    uint32_t writerStatus = 0;
    uint64_t totalWritten = 0;

    std::thread writerThread([&]() {
        uint64_t pendingProgress = 0;
        auto lastProgressTime = std::chrono::steady_clock::now();
        for (;;) {
            WriteTask task;
            {
                std::unique_lock<std::mutex> lock(queueMutex);
                queueCv.wait(lock, [&]() {
                    return writerAbort || !writeQueue.empty() || writerStop;
                });
                if (writerAbort || (writeQueue.empty() && writerStop)) {
                    break;
                }
                task = writeQueue.front();
                writeQueue.pop_front();
            }
            bool ok = true;
            uint32_t failedStatus = 0;
            try {
                lastStatus = 0;
                WriteAllToFd(req.fd, task.buffer->data(), task.size);
            } catch (...) {
                ok = false;
                failedStatus = lastStatus;
            }
            {
                std::lock_guard<std::mutex> lock(queueMutex);
                freeBuffers.push_back(task.buffer);
                if (!ok) {
                    writerFailed = true;
                    writerStatus = failedStatus;
                    writerAbort = true;
                    queueCv.notify_all();
                    return;
                }
                totalWritten += static_cast<uint64_t>(task.size);
            }
            queueCv.notify_one();

            pendingProgress += static_cast<uint64_t>(task.size);
            const auto now = std::chrono::steady_clock::now();
            if (pendingProgress >= 2 * 1024 * 1024 ||
                now - lastProgressTime >= std::chrono::milliseconds(150)) {
                emitProgress(pendingProgress);
                pendingProgress = 0;
                lastProgressTime = now;
            }
        }
        bool shouldFlushProgress = false;
        {
            std::lock_guard<std::mutex> lock(queueMutex);
            shouldFlushProgress = !writerAbort && !writerFailed && !connection.cancelled.load();
        }
        if (shouldFlushProgress && pendingProgress > 0) {
            emitProgress(pendingProgress);
        }
    });

    struct WriterGuard {
        std::thread& thread;
        std::mutex& mutex;
        std::condition_variable& cv;
        bool& stop;
        bool& abort;
        ~WriterGuard()
        {
            if (thread.joinable()) {
                {
                    std::lock_guard<std::mutex> lock(mutex);
                    abort = true;
                    stop = true;
                }
                cv.notify_all();
                thread.join();
            }
        }
    };
    WriterGuard writerGuard{writerThread, queueMutex, queueCv, writerStop, writerAbort};
    PipelineGuard guard{connection.context, inFlight};

    auto returnBuffer = [&](std::vector<uint8_t>* buf) {
        if (!buf) {
            return;
        }
        {
            std::lock_guard<std::mutex> lock(queueMutex);
            freeBuffers.push_back(buf);
        }
        queueCv.notify_one();
    };

    auto tryAcquireBuffer = [&]() -> std::vector<uint8_t>* {
        std::lock_guard<std::mutex> lock(queueMutex);
        if (writerFailed) {
            lastStatus = writerStatus;
            throw UNREACHABLE;
        }
        if (freeBuffers.empty()) {
            return nullptr;
        }
        auto* buf = freeBuffers.front();
        freeBuffers.pop_front();
        return buf;
    };

    auto acquireBuffer = [&]() -> std::vector<uint8_t>* {
        for (;;) {
            if (connection.cancelled.load()) {
                if (inFlight > 0) {
                    connection.context.reset();
                }
                throw CANCELLED;
            }
            std::unique_lock<std::mutex> lock(queueMutex);
            if (writerFailed) {
                lastStatus = writerStatus;
                if (inFlight > 0) {
                    connection.context.reset();
                }
                throw UNREACHABLE;
            }
            if (!freeBuffers.empty()) {
                auto* buf = freeBuffers.front();
                freeBuffers.pop_front();
                return buf;
            }
            queueCv.wait_for(lock, std::chrono::milliseconds(50), [&]() {
                return writerFailed || !freeBuffers.empty();
            });
        }
    };

    auto enqueueWrite = [&](std::vector<uint8_t>* buf, size_t size) {
        {
            std::lock_guard<std::mutex> lock(queueMutex);
            if (writerFailed) {
                freeBuffers.push_back(buf);
                lastStatus = writerStatus;
                if (inFlight > 0) {
                    connection.context.reset();
                }
                throw UNREACHABLE;
            }
            writeQueue.push_back({buf, size});
        }
        queueCv.notify_one();
    };

    uint64_t nextIssueOffset = 0;
    uint64_t totalReceived = 0;
    auto lastActivity = std::chrono::steady_clock::now();
    bool eof = false;
    bool shortReadFallback = false;

    while ((!eof && !shortReadFallback && nextIssueOffset < req.fileSize) || inFlight > 0) {
        if (connection.cancelled.load()) {
            connection.context.reset();
            throw CANCELLED;
        }
        while (!eof && !shortReadFallback && inFlight < pipelineDepth && nextIssueOffset < req.fileSize) {
            std::vector<uint8_t>* buf = inFlight == 0 ? acquireBuffer() : tryAcquireBuffer();
            if (!buf) {
                break;
            }
            const size_t idx = (head + inFlight) % pipelineDepth;
            auto& slot = slots[idx];
            const uint32_t count = static_cast<uint32_t>(
                std::min<uint64_t>(req.fileSize - nextIssueOffset, slotSize));
            if (buf->size() < count) {
                buf->resize(count);
            }
            slot.pending = Pending{};
            slot.buffer = buf;
            slot.requested = count;
            const int started = smb2_pread_async(
                smb, file, buf->data(), count, nextIssueOffset, OnReply, &slot.pending);
            if (started != 0) {
                const char* err = ErrorCategory(started, smb);
                slot.buffer = nullptr;
                returnBuffer(buf);
                if (inFlight > 0) {
                    connection.context.reset();
                }
                throw err;
            }
            nextIssueOffset += count;
            ++inFlight;
        }
        if (inFlight > 0 && !slots[head].pending.done) {
            if (std::chrono::steady_clock::now() - lastActivity >= std::chrono::seconds(DOWNLOAD_TIMEOUT_SECONDS)) {
                connection.context.reset();
                throw UNREACHABLE;
            }
            pollfd sock{smb2_get_fd(smb), static_cast<short>(smb2_which_events(smb)), 0};
            if (sock.fd < 0) {
                connection.context.reset();
                throw UNREACHABLE;
            }
            const int polled = poll(&sock, 1, 100);
            if (polled < 0 && errno == EINTR) {
                continue;
            }
            if (polled < 0 || smb2_service(smb, sock.revents) < 0) {
                connection.context.reset();
                throw UNREACHABLE;
            }
        }
        while (inFlight > 0 && slots[head].pending.done) {
            auto& slot = slots[head];
            const int received = slot.pending.status;
            std::vector<uint8_t>* buf = slot.buffer;
            slot.buffer = nullptr;
            const uint32_t requested = slot.requested;
            head = (head + 1) % pipelineDepth;
            --inFlight;
            lastActivity = std::chrono::steady_clock::now();
            if (eof || shortReadFallback) {
                returnBuffer(buf);
                continue;
            }
            if (received < 0) {
                returnBuffer(buf);
                const char* err = ErrorCategory(received, smb);
                if (inFlight > 0) {
                    connection.context.reset();
                }
                throw err;
            }
            if (static_cast<uint32_t>(received) > requested) {
                returnBuffer(buf);
                connection.context.reset();
                throw UNREACHABLE;
            }
            if (received == 0) {
                returnBuffer(buf);
                eof = true;
                continue;
            }
            enqueueWrite(buf, static_cast<size_t>(received));
            totalReceived += static_cast<uint64_t>(received);
            if (static_cast<uint32_t>(received) < requested) {
                shortReadFallback = true;
            }
        }
    }

    if (shortReadFallback && !eof) {
        while (totalReceived < req.fileSize) {
            if (connection.cancelled.load()) {
                connection.context.reset();
                throw CANCELLED;
            }
            std::vector<uint8_t>* buf = acquireBuffer();
            const uint32_t count = static_cast<uint32_t>(
                std::min<uint64_t>(req.fileSize - totalReceived, slotSize));
            if (buf->size() < count) {
                buf->resize(count);
            }
            Pending pending;
            int received = 0;
            try {
                received = Await(connection.context, pending,
                    smb2_pread_async(smb, file, buf->data(), count, totalReceived, OnReply, &pending));
            } catch (...) {
                returnBuffer(buf);
                throw;
            }
            if (received == 0) {
                returnBuffer(buf);
                break;
            }
            if (static_cast<uint32_t>(received) > count) {
                returnBuffer(buf);
                connection.context.reset();
                throw UNREACHABLE;
            }
            enqueueWrite(buf, static_cast<size_t>(received));
            totalReceived += static_cast<uint64_t>(received);
        }
    }

    {
        std::lock_guard<std::mutex> lock(queueMutex);
        writerStop = true;
    }
    queueCv.notify_all();
    writerThread.join();

    if (writerFailed) {
        lastStatus = writerStatus;
        throw UNREACHABLE;
    }
    req.bytesWritten = totalWritten;
}

void DownloadToFdMulti(Request& req)
{
    constexpr uint64_t MULTI_CHUNK_BYTES = 4 * 1024 * 1024;
    constexpr size_t MULTI_PIPELINE_DEPTH = 6;
    constexpr uint32_t MULTI_SLOT_MAX_BYTES = 1024 * 1024;
    constexpr uint64_t PROGRESS_FLUSH_BYTES = 2 * 1024 * 1024;
    constexpr auto PROGRESS_FLUSH_INTERVAL = std::chrono::milliseconds(150);

    req.bytesWritten = 0;
    const size_t count = req.connectionIds.size();
    if (count == 0 || count != req.fileIds.size()) {
        throw UNREACHABLE;
    }

    auto& registry = *req.registry;
    std::vector<std::shared_ptr<Connection>> connections;
    connections.reserve(count);
    {
        std::lock_guard lock(registry.mutex);
        for (size_t i = 0; i < count; ++i) {
            const auto pos = registry.connections.find(req.connectionIds[i]);
            if (pos == registry.connections.end()) {
                throw NOT_FOUND;
            }
            connections.push_back(pos->second);
        }
    }

    for (size_t i = 0; i < count; ++i) {
        std::lock_guard lock(connections[i]->mutex);
        if (!connections[i]->context) {
            throw NOT_FOUND;
        }
        if (connections[i]->files.find(req.fileIds[i]) == connections[i]->files.end()) {
            throw NOT_FOUND;
        }
    }

    if (req.fileSize == 0) {
        return;
    }

    static_cast<void>(::ftruncate(req.fd, static_cast<off_t>(req.fileSize)));

    auto emitProgress = [&req](uint64_t delta) {
        if (!req.progressTsfn || delta == 0) {
            return;
        }
        auto* payload = new uint64_t(delta);
        if (napi_call_threadsafe_function(req.progressTsfn, payload, napi_tsfn_nonblocking) != napi_ok) {
            delete payload;
        }
    };

    std::atomic<uint64_t> nextOffset{0};
    std::atomic<uint64_t> totalWritten{0};
    std::atomic<bool> abortAll{false};
    std::atomic<bool> anyCancelled{false};

    std::mutex errorMutex;
    const char* firstError = nullptr;
    uint32_t firstStatus = 0;
    auto recordError = [&](const char* category, uint32_t status) {
        if (category == CANCELLED || (category && std::strcmp(category, CANCELLED) == 0)) {
            anyCancelled.store(true);
            abortAll.store(true);
            return;
        }
        {
            std::lock_guard lock(errorMutex);
            if (!firstError) {
                firstError = category ? category : UNREACHABLE;
                firstStatus = status;
            }
        }
        abortAll.store(true);
    };

    std::mutex progressMutex;
    uint64_t pendingProgress = 0;
    auto lastProgressTime = std::chrono::steady_clock::now();
    auto addProgress = [&](uint64_t delta) {
        if (delta == 0 || !req.progressTsfn) {
            return;
        }
        uint64_t toEmit = 0;
        {
            std::lock_guard lock(progressMutex);
            pendingProgress += delta;
            const auto now = std::chrono::steady_clock::now();
            if (pendingProgress >= PROGRESS_FLUSH_BYTES || now - lastProgressTime >= PROGRESS_FLUSH_INTERVAL) {
                toEmit = pendingProgress;
                pendingProgress = 0;
                lastProgressTime = now;
            }
        }
        if (toEmit > 0) {
            emitProgress(toEmit);
        }
    };

    struct MultiReadSlot {
        Pending pending;
        std::vector<uint8_t> buffer;
        uint64_t offset = 0;
        uint32_t requested = 0;
    };

    auto worker = [&](size_t index) {
        lastStatus = 0;
        try {
            auto& connection = *connections[index];
            std::lock_guard lock(connection.mutex);
            if (connection.cancelled.load()) {
                anyCancelled.store(true);
                abortAll.store(true);
                return;
            }
            if (abortAll.load()) {
                return;
            }
            auto* smb = connection.context.get();
            if (!smb) {
                throw NOT_FOUND;
            }
            const auto filePos = connection.files.find(req.fileIds[index]);
            if (filePos == connection.files.end()) {
                throw NOT_FOUND;
            }
            smb2fh* file = filePos->second;
            smb2_set_error(smb, "");

            const uint32_t maxRead = smb2_get_max_read_size(smb);
            if (maxRead == 0) {
                throw UNREACHABLE;
            }
            const uint32_t slotSize = std::min(maxRead, MULTI_SLOT_MAX_BYTES);

            const int sockFd = smb2_get_fd(smb);
            if (sockFd >= 0) {
                const int rcvBuf = 4 * 1024 * 1024;
                static_cast<void>(setsockopt(sockFd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, sizeof(rcvBuf)));
            }

            // Declared before PipelineGuard so callbacks/context teardown finish while slots stay alive.
            std::array<MultiReadSlot, MULTI_PIPELINE_DEPTH> slots{};
            size_t inFlight = 0;
            PipelineGuard guard{connection.context, inFlight};

            for (;;) {
                if (connection.cancelled.load()) {
                    anyCancelled.store(true);
                    abortAll.store(true);
                    break;
                }
                if (abortAll.load()) {
                    break;
                }
                const uint64_t chunkStart = nextOffset.fetch_add(MULTI_CHUNK_BYTES);
                if (chunkStart >= req.fileSize) {
                    break;
                }
                const uint64_t chunkEnd = std::min<uint64_t>(req.fileSize, chunkStart + MULTI_CHUNK_BYTES);

                uint64_t issueOffset = chunkStart;
                uint64_t fallbackOffset = chunkStart;
                size_t head = 0;
                inFlight = 0;
                bool eof = false;
                bool shortReadFallback = false;
                auto lastActivity = std::chrono::steady_clock::now();

                while ((!eof && !shortReadFallback && issueOffset < chunkEnd) || inFlight > 0) {
                    if (connection.cancelled.load()) {
                        anyCancelled.store(true);
                        abortAll.store(true);
                        if (inFlight > 0) {
                            connection.context.reset();
                            inFlight = 0;
                        }
                        return;
                    }
                    if (abortAll.load()) {
                        if (inFlight > 0) {
                            connection.context.reset();
                            inFlight = 0;
                        }
                        return;
                    }
                    while (!eof && !shortReadFallback && inFlight < MULTI_PIPELINE_DEPTH && issueOffset < chunkEnd) {
                        const size_t idx = (head + inFlight) % MULTI_PIPELINE_DEPTH;
                        auto& slot = slots[idx];
                        const uint32_t reqLen = static_cast<uint32_t>(
                            std::min<uint64_t>(chunkEnd - issueOffset, slotSize));
                        if (slot.buffer.size() < reqLen) {
                            slot.buffer.resize(reqLen);
                        }
                        slot.pending = Pending{};
                        slot.offset = issueOffset;
                        slot.requested = reqLen;
                        const int started = smb2_pread_async(
                            smb, file, slot.buffer.data(), reqLen, issueOffset, OnReply, &slot.pending);
                        if (started != 0) {
                            throw ErrorCategory(started, smb);
                        }
                        issueOffset += reqLen;
                        ++inFlight;
                    }
                    if (inFlight > 0 && !slots[head].pending.done) {
                        if (std::chrono::steady_clock::now() - lastActivity >= std::chrono::seconds(DOWNLOAD_TIMEOUT_SECONDS)) {
                            connection.context.reset();
                            inFlight = 0;
                            throw UNREACHABLE;
                        }
                        pollfd sock{smb2_get_fd(smb), static_cast<short>(smb2_which_events(smb)), 0};
                        if (sock.fd < 0) {
                            connection.context.reset();
                            inFlight = 0;
                            throw UNREACHABLE;
                        }
                        const int polled = poll(&sock, 1, 100);
                        if (polled < 0 && errno == EINTR) {
                            continue;
                        }
                        if (polled < 0 || smb2_service(smb, sock.revents) < 0) {
                            connection.context.reset();
                            inFlight = 0;
                            throw UNREACHABLE;
                        }
                    }
                    while (inFlight > 0 && slots[head].pending.done) {
                        auto& slot = slots[head];
                        const int received = slot.pending.status;
                        const uint64_t slotOffset = slot.offset;
                        const uint32_t requested = slot.requested;
                        head = (head + 1) % MULTI_PIPELINE_DEPTH;
                        --inFlight;
                        lastActivity = std::chrono::steady_clock::now();

                        if (eof || shortReadFallback) {
                            continue;
                        }
                        if (connection.cancelled.load()) {
                            anyCancelled.store(true);
                            abortAll.store(true);
                            if (inFlight > 0) {
                                connection.context.reset();
                                inFlight = 0;
                            }
                            return;
                        }
                        if (abortAll.load()) {
                            if (inFlight > 0) {
                                connection.context.reset();
                                inFlight = 0;
                            }
                            return;
                        }
                        if (received < 0) {
                            throw ErrorCategory(received, smb);
                        }
                        if (static_cast<uint32_t>(received) > requested) {
                            connection.context.reset();
                            inFlight = 0;
                            throw UNREACHABLE;
                        }
                        if (received == 0) {
                            eof = true;
                            continue;
                        }
                        PwriteAllToFd(req.fd, slot.buffer.data(), static_cast<size_t>(received), slotOffset);
                        const uint64_t receivedBytes = static_cast<uint64_t>(received);
                        totalWritten.fetch_add(receivedBytes);
                        addProgress(receivedBytes);
                        if (static_cast<uint32_t>(received) < requested) {
                            shortReadFallback = true;
                            fallbackOffset = slotOffset + receivedBytes;
                        }
                    }
                }

                if (shortReadFallback && !eof) {
                    while (fallbackOffset < chunkEnd) {
                        if (connection.cancelled.load()) {
                            anyCancelled.store(true);
                            abortAll.store(true);
                            return;
                        }
                        if (abortAll.load()) {
                            return;
                        }
                        const uint32_t reqLen = static_cast<uint32_t>(
                            std::min<uint64_t>(chunkEnd - fallbackOffset, slotSize));
                        if (slots[0].buffer.size() < reqLen) {
                            slots[0].buffer.resize(reqLen);
                        }
                        Pending pending;
                        const int received = Await(connection.context, pending,
                            smb2_pread_async(smb, file, slots[0].buffer.data(), reqLen, fallbackOffset, OnReply, &pending));
                        if (received == 0) {
                            eof = true;
                            break;
                        }
                        if (static_cast<uint32_t>(received) > reqLen) {
                            connection.context.reset();
                            throw UNREACHABLE;
                        }
                        PwriteAllToFd(req.fd, slots[0].buffer.data(), static_cast<size_t>(received), fallbackOffset);
                        const uint64_t receivedBytes = static_cast<uint64_t>(received);
                        fallbackOffset += receivedBytes;
                        totalWritten.fetch_add(receivedBytes);
                        addProgress(receivedBytes);
                    }
                }

                if (eof) {
                    break;
                }
            }
        } catch (const char* category) {
            recordError(category, lastStatus);
        } catch (...) {
            recordError(UNREACHABLE, lastStatus);
        }
    };

    struct JoinGuard {
        std::vector<std::thread>& threads;
        ~JoinGuard()
        {
            for (auto& t : threads) {
                if (t.joinable()) {
                    t.join();
                }
            }
        }
    };

    std::vector<std::thread> threads;
    threads.reserve(count);
    {
        JoinGuard joinGuard{threads};
        try {
            for (size_t i = 0; i < count; ++i) {
                threads.emplace_back(worker, i);
            }
        } catch (...) {
            recordError(UNREACHABLE, 0);
        }
    }

    if (anyCancelled.load()) {
        throw CANCELLED;
    }
    if (firstError) {
        lastStatus = firstStatus;
        throw firstError;
    }

    uint64_t remaining = 0;
    {
        std::lock_guard lock(progressMutex);
        remaining = pendingProgress;
        pendingProgress = 0;
    }
    if (remaining > 0) {
        emitProgress(remaining);
    }
    req.bytesWritten = totalWritten.load();
}

void Disconnect(Connection& connection)
{
    Pending pending;
    auto context = std::move(connection.context);
    for (const auto& [id, file] : connection.files) {
        CloseFile(context, file);
    }
    connection.files.clear();
    auto* smb = context.get();
    // The upstream sync disconnect helper reuses the completed connect callback state.
    Await(context, pending, smb2_disconnect_share_async(smb, OnReply, &pending));
}

void Run(Request& req)
{
    auto& registry = *req.registry;
    if (req.operation == Operation::Connect) {
        auto connection = std::make_shared<Connection>();
        connection->context = Connect(req);
        std::lock_guard lock(registry.mutex);
        if (registry.nextConnectionId > MAX_JS_INTEGER) {
            throw UNREACHABLE;
        }
        req.connectionId = registry.nextConnectionId++;
        registry.connections.emplace(req.connectionId, std::move(connection));
        return;
    }
    if (req.operation == Operation::ListShares) {
        ListShares(req);
        return;
    }
    if (req.operation == Operation::CancelDownload) {
        std::lock_guard lock(registry.mutex);
        const auto position = registry.connections.find(req.connectionId);
        if (position != registry.connections.end()) {
            position->second->cancelled.store(true);
        }
        return;
    }
    if (req.operation == Operation::DownloadToFdMulti) {
        DownloadToFdMulti(req);
        return;
    }

    std::shared_ptr<Connection> connection;
    {
        std::lock_guard lock(registry.mutex);
        const auto position = registry.connections.find(req.connectionId);
        if (position == registry.connections.end()) {
            if (req.operation == Operation::Disconnect) {
                return;
            }
            throw NOT_FOUND;
        }
        connection = position->second;
        if (req.operation == Operation::Disconnect) {
            registry.connections.erase(position);
        }
    }
    std::lock_guard lock(connection->mutex);
    auto* smb = connection->context.get();
    if (!smb) {
        if (req.operation == Operation::Disconnect) {
            return;
        }
        throw NOT_FOUND;
    }
    smb2_set_error(smb, "");
    switch (req.operation) {
        case Operation::List:
            ListDirectory(req, connection->context);
            break;
        case Operation::Unlink:
        case Operation::Rmdir: {
            Pending pending;
            const int started = req.operation == Operation::Unlink
                ? smb2_unlink_async(smb, req.path.c_str(), OnReply, &pending)
                : smb2_rmdir_async(smb, req.path.c_str(), OnReply, &pending);
            Await(connection->context, pending, started);
            break;
        }
        case Operation::Stat: {
            Pending pending;
            Await(connection->context, pending, smb2_stat_async(smb, req.path.c_str(), &req.stat, OnReply, &pending));
            break;
        }
        case Operation::OpenFile:
            OpenFile(req, *connection);
            break;
        case Operation::ReadAt:
        case Operation::DownloadToFd:
        case Operation::CloseFile: {
            const auto position = connection->files.find(req.fileId);
            if (position == connection->files.end()) {
                throw NOT_FOUND;
            }
            auto* file = position->second;
            if (req.operation == Operation::ReadAt) {
                ReadAt(req, connection->context, file);
            } else if (req.operation == Operation::DownloadToFd) {
                DownloadToFd(req, *connection, file);
            } else {
                connection->files.erase(position);
                try {
                    CloseFile(connection->context, file);
                } catch (...) {
                    connection->context.reset();
                    throw;
                }
            }
            break;
        }
        case Operation::Disconnect:
            Disconnect(*connection);
            break;
        default:
            throw UNREACHABLE;
    }
}

void Check(napi_status status)
{
    if (status != napi_ok) {
        throw UNREACHABLE;
    }
}

void ReadString(napi_env env, napi_value value, std::string& result)
{
    size_t size = 0;
    Check(napi_get_value_string_utf8(env, value, nullptr, 0, &size));
    result.resize(size + 1);
    Check(napi_get_value_string_utf8(env, value, result.data(), result.size(), &size));
    result.resize(size);
    if (result.find('\0') != std::string::npos) {
        throw UNREACHABLE;
    }
}

uint64_t ReadInteger(napi_env env, napi_value value, uint64_t min, uint64_t max)
{
    double number;
    Check(napi_get_value_double(env, value, &number));
    if (!std::isfinite(number) || number < static_cast<double>(min) ||
        number > static_cast<double>(max) || std::trunc(number) != number) {
        throw UNREACHABLE;
    }
    return static_cast<uint64_t>(number);
}

// Trust boundary: no backslash and no ".." segment may reach libsmb2.
void RejectUnsafePath(const std::string& path)
{
    if (path.find('\\') !=std::string::npos) {
        throw NOT_FOUND;
    }
    for (size_t start = 0; start <= path.size();) {
        const size_t end = std::min(path.find('/', start), path.size());
        if (path.compare(start, end - start, "..") == 0) {
            throw NOT_FOUND;
        }
        start = end + 1;
    }
}

void ReadArguments(napi_env env, const napi_value* args, size_t argc, Request& req)
{
    if (req.operation == Operation::Connect || req.operation == Operation::ListShares) {
        ReadString(env, args[0], req.endpoint);
        const auto port = ReadInteger(env, args[1], 1, 65535);
        if (req.endpoint.empty() || req.endpoint.find_first_of("/\\") != std::string::npos) {
            throw UNREACHABLE;
        }
        if (req.endpoint.front() == '[') {
            if (req.endpoint.find(']') != req.endpoint.size() - 1) {
                throw UNREACHABLE;
            }
        } else if (req.endpoint.find(':') != std::string::npos) {
            req.endpoint = "[" + req.endpoint + "]";
        }
        if (port != 445) {
            req.endpoint += ":" + std::to_string(port);
        }
        size_t credentialIndex = 2;
        if (req.operation == Operation::Connect) {
            ReadString(env, args[credentialIndex++], req.share);
            if (req.share.empty() || req.share.find_first_of("/\\") != std::string::npos) {
                throw NOT_FOUND;
            }
        } else {
            req.share = "IPC$";
        }
        ReadString(env, args[credentialIndex++], req.username);
        ReadString(env, args[credentialIndex++], req.password);
        ReadString(env, args[credentialIndex], req.domain);
        return;
    }
    if (req.operation == Operation::DownloadToFdMulti) {
        bool isConnArray = false;
        bool isFileArray = false;
        Check(napi_is_array(env, args[0], &isConnArray));
        Check(napi_is_array(env, args[1], &isFileArray));
        if (!isConnArray || !isFileArray) {
            throw UNREACHABLE;
        }
        uint32_t connLen = 0;
        uint32_t fileLen = 0;
        Check(napi_get_array_length(env, args[0], &connLen));
        Check(napi_get_array_length(env, args[1], &fileLen));
        if (connLen == 0 || connLen > 8 || connLen != fileLen) {
            throw UNREACHABLE;
        }
        req.connectionIds.reserve(connLen);
        req.fileIds.reserve(fileLen);
        for (uint32_t i = 0; i < connLen; ++i) {
            napi_value connItem = nullptr;
            napi_value fileItem = nullptr;
            Check(napi_get_element(env, args[0], i, &connItem));
            Check(napi_get_element(env, args[1], i, &fileItem));
            const uint64_t connId = ReadInteger(env, connItem, 1, MAX_JS_INTEGER);
            const uint64_t fileId = ReadInteger(env, fileItem, 1, MAX_JS_INTEGER);
            if (std::find(req.connectionIds.begin(), req.connectionIds.end(), connId) != req.connectionIds.end()) {
                throw UNREACHABLE;
            }
            req.connectionIds.push_back(connId);
            req.fileIds.push_back(fileId);
        }
        req.fd = static_cast<int>(ReadInteger(env, args[2], 0, INT32_MAX));
        req.fileSize = ReadInteger(env, args[3], 0, MAX_JS_INTEGER);
        if (argc >= 5) {
            napi_valuetype type = napi_undefined;
            Check(napi_typeof(env, args[4], &type));
            if (type == napi_function) {
                napi_value resourceName = nullptr;
                Check(napi_create_string_utf8(env, "smbDownloadProgress", NAPI_AUTO_LENGTH, &resourceName));
                Check(napi_create_threadsafe_function(
                    env, args[4], nullptr, resourceName, 0, 1,
                    nullptr, nullptr, nullptr, CallProgressJs, &req.progressTsfn));
            } else if (type != napi_undefined && type != napi_null) {
                throw UNREACHABLE;
            }
        }
        return;
    }
    req.connectionId = ReadInteger(env, args[0], 1, MAX_JS_INTEGER);
    switch (req.operation) {
        case Operation::List:
        case Operation::Stat:
        case Operation::Unlink:
        case Operation::Rmdir:
        case Operation::OpenFile:
            ReadString(env, args[1], req.path);
            RejectUnsafePath(req.path);
            if (req.path.empty() && (req.operation == Operation::Unlink || req.operation == Operation::Rmdir)) {
                throw NOT_FOUND;
            }
            break;
        case Operation::CloseFile:
        case Operation::ReadAt:
            req.fileId = ReadInteger(env, args[1], 1, MAX_JS_INTEGER);
            if (req.operation == Operation::ReadAt) {
                req.offset = ReadInteger(env, args[2], 0, MAX_JS_INTEGER);
                req.length = static_cast<uint32_t>(ReadInteger(env, args[3], 1, MAX_READ));
            }
            break;
        case Operation::DownloadToFd:
            req.fileId = ReadInteger(env, args[1], 1, MAX_JS_INTEGER);
            req.fd = static_cast<int>(ReadInteger(env, args[2], 0, INT32_MAX));
            req.fileSize = ReadInteger(env, args[3], 0, MAX_JS_INTEGER);
            if (argc >= 5) {
                napi_valuetype type = napi_undefined;
                Check(napi_typeof(env, args[4], &type));
                if (type == napi_function) {
                    napi_value resourceName = nullptr;
                    Check(napi_create_string_utf8(env, "smbDownloadProgress", NAPI_AUTO_LENGTH, &resourceName));
                    Check(napi_create_threadsafe_function(
                        env, args[4], nullptr, resourceName, 0, 1,
                        nullptr, nullptr, nullptr, CallProgressJs, &req.progressTsfn));
                } else if (type != napi_undefined && type != napi_null) {
                    throw UNREACHABLE;
                }
            }
            break;
        default:
            break;
    }
}

napi_value Number(napi_env env, double number)
{
    napi_value value;
    Check(napi_create_double(env, number, &value));
    return value;
}

napi_value Text(napi_env env, const std::string& text)
{
    napi_value value;
    Check(napi_create_string_utf8(env, text.data(), text.size(), &value));
    return value;
}

napi_value StatObject(napi_env env, const smb2_stat_64& stat)
{
    if (stat.smb2_size > MAX_JS_INTEGER) {
        throw UNREACHABLE;
    }
    napi_value object, isDir;
    Check(napi_create_object(env, &object));
    Check(napi_get_boolean(env, stat.smb2_type == SMB2_TYPE_DIRECTORY, &isDir));
    Check(napi_set_named_property(env, object, "isDir", isDir));
    Check(napi_set_named_property(env, object, "size", Number(env, stat.smb2_size)));
    Check(napi_set_named_property(env, object, "mtimeMs",
        Number(env, stat.smb2_mtime * 1000.0 + stat.smb2_mtime_nsec / 1000000.0)));
    return object;
}

napi_value Result(napi_env env, const Request& req)
{
    napi_value value;
    switch (req.operation) {
        case Operation::Connect:
            return Number(env, req.connectionId);
        case Operation::ListShares:
            Check(napi_create_array_with_length(env, req.shares.size(), &value));
            for (size_t i = 0; i < req.shares.size(); ++i) {
                Check(napi_set_element(env, value, i, Text(env, req.shares[i])));
            }
            return value;
        case Operation::List:
            Check(napi_create_array_with_length(env, req.entries.size(), &value));
            for (size_t i = 0; i < req.entries.size(); ++i) {
                const auto& entry = req.entries[i];
                auto object = StatObject(env, entry.stat);
                Check(napi_set_named_property(env, object, "name", Text(env, entry.name)));
                Check(napi_set_element(env, value, i, object));
            }
            return value;
        case Operation::Stat:
            return StatObject(env, req.stat);
        case Operation::OpenFile:
            Check(napi_create_object(env, &value));
            Check(napi_set_named_property(env, value, "fileId", Number(env, req.fileId)));
            Check(napi_set_named_property(env, value, "size", Number(env, req.stat.smb2_size)));
            return value;
        case Operation::ReadAt: {
            void* bytes = nullptr;
            Check(napi_create_arraybuffer(env, req.data.size(), &bytes, &value));
            if (!req.data.empty()) {
                std::memcpy(bytes, req.data.data(), req.data.size());
            }
            return value;
        }
        case Operation::DownloadToFd:
        case Operation::DownloadToFdMulti:
            return Number(env, static_cast<double>(req.bytesWritten));
        default:
            Check(napi_get_undefined(env, &value));
            return value;
    }
}

void Reject(napi_env env, napi_deferred deferred, const char* category, uint32_t status = 0, uint32_t stage = 0)
{
    napi_value code, error;
    if (napi_create_string_utf8(env, category, NAPI_AUTO_LENGTH, &code) == napi_ok &&
        napi_create_error(env, code, code, &error) == napi_ok) {
        if (status != 0) {
            napi_value number;
            if (napi_create_double(env, static_cast<double>(status), &number) == napi_ok) {
                napi_set_named_property(env, error, "status", number);
            }
        }
        if (stage != 0) {
            napi_value number;
            if (napi_create_double(env, static_cast<double>(stage), &number) == napi_ok) {
                napi_set_named_property(env, error, "stage", number);
            }
        }
        napi_reject_deferred(env, deferred, error);
    }
}

void Execute(napi_env, void* data)
{
    auto& req = *static_cast<Request*>(data);
    lastStatus = 0;
    lastStage = 0;
    try {
        Run(req);
    } catch (const char* category) {
        req.error = category;
    } catch (...) {
        req.error = UNREACHABLE;
    }
    req.status = req.error ? lastStatus : 0;
    req.stage = req.error ? lastStage : 0;
    ClearPassword(req.password);
}

void Complete(napi_env env, napi_status status, void* data)
{
    std::unique_ptr<Request> req(static_cast<Request*>(data));
    if (req->progressTsfn) {
        napi_release_threadsafe_function(req->progressTsfn, napi_tsfn_release);
        req->progressTsfn = nullptr;
    }
    if (req->error || status != napi_ok) {
        Reject(env, req->deferred, req->error ? req->error : UNREACHABLE, req->status, req->stage);
    } else {
        try {
            Check(napi_resolve_deferred(env, req->deferred, Result(env, *req)));
        } catch (...) {
            Reject(env, req->deferred, UNREACHABLE);
        }
    }
    napi_delete_async_work(env, req->work);
}

napi_value Dispatch(napi_env env, napi_callback_info info)
{
    napi_deferred deferred;
    napi_value promise;
    if (napi_create_promise(env, &deferred, &promise) != napi_ok) {
        napi_throw_error(env, UNREACHABLE, UNREACHABLE);
        return nullptr;
    }
    std::unique_ptr<Request> req;
    try {
        std::array<napi_value, 7> args;
        size_t argc = args.size();
        void* opaque = nullptr;
        Check(napi_get_cb_info(env, info, &argc, args.data(), nullptr, &opaque));
        const auto& callback = *static_cast<const ModuleState::CallbackData*>(opaque);
        const bool validArgc = (callback.binding->operation == Operation::DownloadToFd ||
            callback.binding->operation == Operation::DownloadToFdMulti)
            ? (argc == 4 || argc == 5)
            : (argc == callback.binding->argc);
        if (!validArgc) {
            throw UNREACHABLE;
        }
        req = std::make_unique<Request>();
        req->deferred = deferred;
        req->registry = callback.module->registry;
        req->operation = callback.binding->operation;
        ReadArguments(env, args.data(), argc, *req);
        Check(napi_create_async_work(env, nullptr, Text(env, callback.binding->name), Execute,
            Complete, req.get(), &req->work));
        Check(napi_queue_async_work(env, req->work));
        req.release();
    } catch (const char* category) {
        Reject(env, deferred, category);
    } catch (...) {
        Reject(env, deferred, UNREACHABLE);
    }
    if (req) {
        if (req->progressTsfn) {
            napi_release_threadsafe_function(req->progressTsfn, napi_tsfn_release);
            req->progressTsfn = nullptr;
        }
        if (req->work) {
            napi_delete_async_work(env, req->work);
        }
    }
    return promise;
}

napi_value Init(napi_env env, napi_value exports)
{
    try {
        auto state = std::make_unique<ModuleState>();
        std::array<napi_property_descriptor, BINDINGS.size()> properties{};
        for (size_t i = 0; i < BINDINGS.size(); ++i) {
            state->callbacks[i] = {&BINDINGS[i], state.get()};
            properties[i] = {BINDINGS[i].name, nullptr, Dispatch, nullptr, nullptr, nullptr,
                napi_default, &state->callbacks[i]};
        }
        Check(napi_add_env_cleanup_hook(env, [](void* data) {
            delete static_cast<ModuleState*>(data);
        }, state.get()));
        state.release();
        Check(napi_define_properties(env, exports, properties.size(), properties.data()));
        return exports;
    } catch (...) {
        napi_throw_error(env, UNREACHABLE, UNREACHABLE);
        return nullptr;
    }
}

napi_module module = {1, 0, nullptr, Init, "xplayer_smb", nullptr, {nullptr}};
}

__attribute__((constructor)) static void RegisterXplayerSmb()
{
    napi_module_register(&module);
}
