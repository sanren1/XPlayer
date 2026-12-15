import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  MEDIA_SERVER_TICKS_PER_MS,
  MEDIA_SERVER_QUALITY_PRESETS,
  MediaServerError,
  getMediaServerQualityPreset,
  ticksToMs,
  msToTicks,
  normalizeApiPrefix,
  buildMediaServerBaseUrl,
  buildMediaServerAuthHeader,
  parsePublicInfo,
  parseAuthResult,
  parseLibraries,
  parseItem,
  parseItemsPage,
  parsePlaybackInfo,
  selectDirectPlaySource,
  buildDirectStreamUrl,
  buildDownloadUrl,
  buildImageUrl,
  buildExternalSubtitleUrl,
  formatMediaServerSubtitleName,
  buildProgressRequestBody,
  buildPlaybackInfoRequestBody,
  resolveMediaServerUrl,
  rewriteHlsPlaylist,
  sanitizeDownloadFileName,
  pickMediaServerPrimaryEpisodeIndex
} from '../entry/src/main/ets/media/MediaServerCore.ts';

// 1. Constants & MediaServerError
assert.equal(MEDIA_SERVER_TICKS_PER_MS, 10000);
{
  const err = new MediaServerError('INVALID_CREDENTIALS', 'authenticate', 401);
  assert.ok(err instanceof Error);
  assert.equal(err.code, 'INVALID_CREDENTIALS');
  assert.equal(err.operation, 'authenticate');
  assert.equal(err.httpStatus, 401);
  assert.equal(err.message, 'MEDIA_SERVER_INVALID_CREDENTIALS');
}

// 2. ticksToMs & msToTicks defensive handling (Review Focus #4)
assert.equal(ticksToMs(undefined), 0);
assert.equal(ticksToMs(0), 0);
assert.equal(ticksToMs(-50000), 0);
assert.equal(ticksToMs(Number.NaN), 0);
assert.equal(ticksToMs(Number.POSITIVE_INFINITY), 0);
assert.equal(ticksToMs(Number.NEGATIVE_INFINITY), 0);
assert.equal(ticksToMs(123456789), 12345);
assert.equal(ticksToMs(1e30), Number.MAX_SAFE_INTEGER);

assert.equal(msToTicks(0), 0);
assert.equal(msToTicks(-100), 0);
assert.equal(msToTicks(Number.NaN), 0);
assert.equal(msToTicks(Number.POSITIVE_INFINITY), 0);
assert.equal(msToTicks(1500), 15000000);
assert.equal(msToTicks(1500.6), 15010000);

// 3. normalizeApiPrefix
assert.equal(normalizeApiPrefix(undefined), '');
assert.equal(normalizeApiPrefix(''), '');
assert.equal(normalizeApiPrefix('/'), '');
assert.equal(normalizeApiPrefix('///'), '');
assert.equal(normalizeApiPrefix('emby'), '/emby');
assert.equal(normalizeApiPrefix('/emby/'), '/emby');
assert.equal(normalizeApiPrefix('//media///emby//'), '/media/emby');

// 4. buildMediaServerBaseUrl (Review Focus #1: Emby /emby + reverse proxy /media)
{
  const reverseProxyEmby = {
    id: 'e1', name: 'Emby', protocol: 'emby', scheme: 'https',
    host: 'nas.example.com', path: '/media', username: 'u', authType: 'basic',
    apiPrefix: '/emby'
  };
  assert.equal(buildMediaServerBaseUrl(reverseProxyEmby), 'https://nas.example.com/media/emby');

  const alreadyHasEmby = {
    ...reverseProxyEmby,
    path: '/emby',
    apiPrefix: '/emby'
  };
  assert.equal(buildMediaServerBaseUrl(alreadyHasEmby), 'https://nas.example.com/emby');

  const alreadyNestedEmby = {
    ...reverseProxyEmby,
    path: '/media/emby/',
    apiPrefix: '/emby'
  };
  assert.equal(buildMediaServerBaseUrl(alreadyNestedEmby), 'https://nas.example.com/media/emby');

  const withPortAndRootPath = {
    id: 'j1', name: 'Jellyfin', protocol: 'jellyfin', scheme: 'http',
    host: '192.168.1.10', port: 8096, path: '/', username: 'u', authType: 'basic'
  };
  assert.equal(buildMediaServerBaseUrl(withPortAndRootPath), 'http://192.168.1.10:8096');
  assert.equal(buildMediaServerBaseUrl(withPortAndRootPath, '/emby'), 'http://192.168.1.10:8096/emby');
  assert.equal(buildMediaServerBaseUrl(reverseProxyEmby, ''), 'https://nas.example.com/media');
}

// 5. buildMediaServerAuthHeader (escaping + token handling)
{
  const noToken = buildMediaServerAuthHeader('dev-1', '1.2.3');
  assert.equal(noToken, 'MediaBrowser Client="XPlayer", Device="HarmonyOS", DeviceId="dev-1", Version="1.2.3"');
  assert.ok(!noToken.includes('Token='));

  const withToken = buildMediaServerAuthHeader('dev"1\\x\r\n', '1.0\n', 'tok"en\\123\r\n');
  assert.equal(
    withToken,
    'MediaBrowser Client="XPlayer", Device="HarmonyOS", DeviceId="dev\\"1\\\\x", Version="1.0", Token="tok\\"en\\\\123"'
  );
  assert.ok(!withToken.includes('\r'));
  assert.ok(!withToken.includes('\n'));
}

// 6. parsePublicInfo
{
  const info = parsePublicInfo(JSON.stringify({
    Id: 'srv-123',
    ServerName: 'Living Room Jellyfin',
    Version: '10.9.11',
    ProductName: 'Jellyfin Server'
  }));
  assert.deepEqual(info, {
    id: 'srv-123',
    serverName: 'Living Room Jellyfin',
    version: '10.9.11',
    productName: 'Jellyfin Server'
  });

  const infoNoProduct = parsePublicInfo(JSON.stringify({
    Id: 'srv-456',
    ServerName: 'My Emby',
    Version: '4.8.8.0'
  }));
  assert.deepEqual(infoNoProduct, {
    id: 'srv-456',
    serverName: 'My Emby',
    version: '4.8.8.0'
  });

  assert.equal(parsePublicInfo('not json'), undefined);
  assert.equal(parsePublicInfo('[]'), undefined);
  assert.equal(parsePublicInfo(JSON.stringify({ ServerName: 'NoId', Version: '1.0' })), undefined);
  assert.equal(parsePublicInfo(JSON.stringify({ Id: '', ServerName: 'EmptyId', Version: '1.0' })), undefined);
}

// 7. parseAuthResult
{
  const auth = parseAuthResult(JSON.stringify({
    AccessToken: 'secret-token-xyz',
    ServerId: 'srv-123',
    User: { Id: 'user-789', Name: 'alice' }
  }));
  assert.deepEqual(auth, {
    accessToken: 'secret-token-xyz',
    userId: 'user-789',
    serverId: 'srv-123'
  });

  assert.equal(parseAuthResult('{bad'), undefined);
  assert.equal(parseAuthResult(JSON.stringify({ AccessToken: '', ServerId: 's', User: { Id: 'u' } })), undefined);
  assert.equal(parseAuthResult(JSON.stringify({ AccessToken: 't', ServerId: 's' })), undefined);
}

// 8. parseLibraries (filters non-video libraries)
{
  const libs = parseLibraries(JSON.stringify({
    Items: [
      { Id: 'l1', Name: 'Movies', CollectionType: 'movies', ImageTags: { Primary: 'tag-m' } },
      { Id: 'l2', Name: 'TV Shows', CollectionType: 'TVShows' },
      { Id: 'l3', Name: 'Mixed', CollectionType: 'mixed' },
      { Id: 'l4', Name: 'Home Videos', CollectionType: 'homevideos' },
      { Id: 'l5', Name: 'Collections', CollectionType: 'boxsets' },
      { Id: 'l6', Name: 'Folders', CollectionType: 'folders' },
      { Id: 'l7', Name: 'Untyped', CollectionType: '' },
      { Id: 'l8', Name: 'Music', CollectionType: 'music' },
      { Id: 'l9', Name: 'Books', CollectionType: 'books' },
      { Id: 'l10', Name: 'Playlists', CollectionType: 'playlists' },
      { Id: 'l11', Name: 'Live TV', CollectionType: 'livetv' },
      { Id: 'l12', Name: 'Photos', CollectionType: 'photos' },
      { Id: 'l13', Name: 'Music Videos', CollectionType: 'musicvideos' }
    ]
  }));
  assert.equal(libs.length, 7);
  assert.deepEqual(libs.map((l) => l.id), ['l1', 'l2', 'l3', 'l4', 'l5', 'l6', 'l7']);
  assert.equal(libs[0].primaryImageTag, 'tag-m');
  assert.equal(libs[1].collectionType, 'tvshows');
  assert.deepEqual(parseLibraries('invalid'), []);
}

// 9. parseItem & parseItemsPage (Review Focus #4: Season 0, missing UserData, bad PlaybackPositionTicks)
{
  const season0Episode = parseItem({
    Id: 'ep-sp1',
    Name: 'OVA 1',
    Type: 'Episode',
    Overview: 'Special episode',
    ProductionYear: 2024,
    CommunityRating: 8.7,
    RunTimeTicks: 14400000000,
    Genres: ['Animation', 'Drama'],
    ImageTags: { Primary: 'p-tag' },
    BackdropImageTags: ['b-tag-1', 'b-tag-2'],
    SeriesId: 'ser-1',
    SeriesName: 'Frieren',
    SeasonId: 'sea-0',
    ParentIndexNumber: 0,
    IndexNumber: 1
    // UserData intentionally omitted
  });
  assert.ok(season0Episode);
  assert.equal(season0Episode.type, 'Episode');
  assert.equal(season0Episode.parentIndexNumber, 0);
  assert.equal(season0Episode.indexNumber, 1);
  assert.equal(season0Episode.runTimeMs, 1440000);
  assert.equal(season0Episode.primaryImageTag, 'p-tag');
  assert.equal(season0Episode.backdropImageTag, 'b-tag-1');
  assert.deepEqual(season0Episode.userData, { playbackPositionMs: 0, played: false });

  const badTicksItem = parseItem({
    Id: 'mov-1',
    Name: 'Bad Ticks Movie',
    Type: 'Movie',
    RunTimeTicks: -100,
    UserData: {
      PlaybackPositionTicks: -99999,
      Played: true,
      UnplayedItemCount: 0,
      LastPlayedDate: '2026-05-01T12:00:00Z'
    }
  });
  assert.ok(badTicksItem);
  assert.equal(badTicksItem.runTimeMs, 0);
  assert.equal(badTicksItem.userData.playbackPositionMs, 0);
  assert.equal(badTicksItem.userData.played, true);
  assert.equal(badTicksItem.userData.unplayedItemCount, 0);
  assert.equal(badTicksItem.userData.lastPlayedAtMs, Date.parse('2026-05-01T12:00:00Z'));

  const hugeTicksItem = parseItem({
    Id: 'mov-2',
    Name: 'Huge Ticks',
    Type: 'UnknownType',
    UserData: { PlaybackPositionTicks: 1e30, Played: false }
  });
  assert.ok(hugeTicksItem);
  assert.equal(hugeTicksItem.type, 'Other');
  assert.equal(hugeTicksItem.userData.playbackPositionMs, Number.MAX_SAFE_INTEGER);

  const page = parseItemsPage(JSON.stringify({
    Items: [
      { Id: 'm1', Name: 'Movie 1', Type: 'Movie' },
      { Name: 'Missing Id', Type: 'Movie' }
    ],
    TotalRecordCount: 42
  }));
  assert.equal(page.items.length, 1);
  assert.equal(page.totalCount, 42);
  assert.deepEqual(parseItemsPage('bad'), { items: [], totalCount: 0 });
}

// 10. parsePlaybackInfo, subtitle normalization, selectDirectPlaySource, formatMediaServerSubtitleName
{
  const playback = parsePlaybackInfo(JSON.stringify({
    PlaySessionId: 'ps-abc',
    MediaSources: [
      {
        Id: 'ms-transcode',
        Container: 'mkv',
        Size: 1000000,
        RunTimeTicks: 600000000,
        SupportsDirectPlay: false,
        MediaStreams: []
      },
      {
        Id: 'ms-direct',
        Container: 'mkv',
        Size: 8000000000,
        RunTimeTicks: 72000000000,
        SupportsDirectPlay: true,
        MediaStreams: [
          { Type: 'Video', Index: 0, Codec: 'hevc', Width: 3840, Height: 2160, VideoRange: 'HDR', BitDepth: 10 },
          { Type: 'Audio', Index: 1, Codec: 'eac3', Language: 'jpn', DisplayTitle: 'Japanese EAC3 5.1', Channels: 6 },
          { Type: 'Subtitle', Index: 2, Codec: 'subrip', Language: 'eng', DisplayTitle: 'English', IsDefault: false, IsForced: false, IsExternal: true },
          { Type: 'Subtitle', Index: 3, Codec: 'ass', Language: 'chs', Title: '简日双语', IsDefault: true, IsForced: false, IsExternal: true },
          { Type: 'Subtitle', Index: 4, Codec: 'ssa', Language: 'cht', IsDefault: false, IsForced: false, IsExternal: true },
          { Type: 'Subtitle', Index: 5, Codec: 'webvtt', Language: 'jpn', IsDefault: false, IsForced: true, IsExternal: true },
          { Type: 'Subtitle', Index: 6, Codec: 'hdmv_pgs_subtitle', Language: 'chi', IsDefault: false, IsForced: false, IsExternal: false },
          { Type: 'Subtitle', Index: 7, Codec: 'dvdsub', Language: 'eng', IsDefault: false, IsForced: false, IsExternal: false }
        ]
      }
    ]
  }));
  assert.ok(playback);
  assert.equal(playback.playSessionId, 'ps-abc');
  assert.equal(playback.mediaSources.length, 2);

  const selected = selectDirectPlaySource(playback.mediaSources);
  assert.ok(selected);
  assert.equal(selected.id, 'ms-direct');
  assert.deepEqual(selected.video, { codec: 'hevc', width: 3840, height: 2160, videoRange: 'HDR', bitDepth: 10 });
  assert.equal(selected.audioStreams.length, 1);
  assert.equal(selected.audioStreams[0].channels, 6);

  // dvdsub filtered out; subrip->srt, ass->ass, ssa->ssa, webvtt->vtt, hdmv_pgs_subtitle->sup
  assert.deepEqual(
    selected.subtitleStreams.map((s) => [s.index, s.format]),
    [[2, 'srt'], [3, 'ass'], [4, 'ssa'], [5, 'vtt'], [6, 'sup']]
  );

  // Fallback to first source when none supportsDirectPlay
  assert.equal(selectDirectPlaySource([playback.mediaSources[0]])?.id, 'ms-transcode');
  assert.equal(selectDirectPlaySource([]), undefined);

  // formatMediaServerSubtitleName
  assert.equal(formatMediaServerSubtitleName(selected.subtitleStreams[1]), '简体中文 · 简日双语 · ASS');
  assert.equal(formatMediaServerSubtitleName(selected.subtitleStreams[0]), '英语 · English · SRT');
  assert.equal(formatMediaServerSubtitleName(selected.subtitleStreams[2]), '繁体中文 · SSA');
  assert.equal(formatMediaServerSubtitleName({
    index: 9, codec: 'ass', format: 'ass', isDefault: false, isForced: false, isExternal: true
  }), 'ASS');

  assert.equal(parsePlaybackInfo('bad'), undefined);
  assert.equal(parsePlaybackInfo('{}'), undefined);
}

// 11. URL builders (NEVER leak api_key or token)
{
  const base = 'https://nas.example.com/media/emby';
  const streamUrl = buildDirectStreamUrl(base, 'item/1', 'src 1', 'mkv');
  assert.equal(streamUrl, 'https://nas.example.com/media/emby/Videos/item%2F1/stream?static=true&MediaSourceId=src%201&container=mkv');
  assert.ok(!streamUrl.toLowerCase().includes('api_key'));
  assert.ok(!streamUrl.toLowerCase().includes('token'));

  const streamUrlBadContainer = buildDirectStreamUrl(base, 'item1', 'src1', 'mkv&api_key=leak');
  assert.equal(streamUrlBadContainer, 'https://nas.example.com/media/emby/Videos/item1/stream?static=true&MediaSourceId=src1');

  const imgUrl = buildImageUrl(base, 'item1', 'Primary', 600, 'tag123');
  assert.equal(imgUrl, 'https://nas.example.com/media/emby/Items/item1/Images/Primary?maxWidth=600&tag=tag123');
  assert.ok(!imgUrl.toLowerCase().includes('api_key'));
  assert.ok(!imgUrl.toLowerCase().includes('token'));

  const imgUrlNoTag = buildImageUrl(base, 'item1', 'Backdrop', 1280);
  assert.equal(imgUrlNoTag, 'https://nas.example.com/media/emby/Items/item1/Images/Backdrop?maxWidth=1280');

  const subUrl = buildExternalSubtitleUrl(base, 'item1', 'src1', {
    index: 3, codec: 'subrip', format: 'srt', isDefault: false, isForced: false, isExternal: true
  });
  assert.equal(subUrl, 'https://nas.example.com/media/emby/Videos/item1/src1/Subtitles/3/0/Stream.srt');
  assert.ok(!subUrl.toLowerCase().includes('api_key'));
  assert.ok(!subUrl.toLowerCase().includes('token'));
}

// 12. buildProgressRequestBody
{
  const body = buildProgressRequestBody({
    itemId: 'item-1',
    mediaSourceId: 'ms-1',
    playSessionId: 'ps-1',
    positionMs: 12345,
    isPaused: true
  });
  assert.deepEqual(JSON.parse(body), {
    ItemId: 'item-1',
    MediaSourceId: 'ms-1',
    PlaySessionId: 'ps-1',
    PlayMethod: 'DirectPlay',
    PositionTicks: 123450000,
    IsPaused: true,
    CanSeek: true
  });

  const bodyNoSeek = buildProgressRequestBody({
    itemId: 'item-2',
    mediaSourceId: 'ms-2',
    playSessionId: 'ps-2',
    positionMs: -50,
    isPaused: false,
    canSeek: false
  });
  assert.deepEqual(JSON.parse(bodyNoSeek), {
    ItemId: 'item-2',
    MediaSourceId: 'ms-2',
    PlaySessionId: 'ps-2',
    PlayMethod: 'DirectPlay',
    PositionTicks: 0,
    IsPaused: false,
    CanSeek: false
  });
}

// 13. Task 3 static source-level contract & security checks
{
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const clientPath = path.join(root, 'entry/src/main/ets/media/MediaServerClient.ets');
  const cachePath = path.join(root, 'entry/src/main/ets/media/MediaServerImageCache.ets');
  const settingsContentPath = path.join(root, 'entry/src/main/ets/components/settings/SettingsContent.ets');
  const diagModelPath = path.join(root, 'entry/src/main/ets/diagnostics/DiagnosticLogModel.ts');

  assert.ok(fs.existsSync(clientPath), 'MediaServerClient.ets must exist');
  assert.ok(fs.existsSync(cachePath), 'MediaServerImageCache.ets must exist');

  const clientSrc = fs.readFileSync(clientPath, 'utf8');
  const cacheSrc = fs.readFileSync(cachePath, 'utf8');
  const settingsContentSrc = fs.readFileSync(settingsContentPath, 'utf8');
  const diagModelSrc = fs.readFileSync(diagModelPath, 'utf8');

  for (const [name, src] of [['MediaServerClient.ets', clientSrc], ['MediaServerImageCache.ets', cacheSrc]]) {
    assert.ok(!/\bconsole\./.test(src), `${name}: must not call console.*`);
    assert.ok(!/api_key=/i.test(src), `${name}: must not concatenate api_key=`);
    assert.ok(!/@ohos\/axios/i.test(src), `${name}: must not import @ohos/axios`);
    const imports = [...src.matchAll(/^\s*import\s+[\s\S]*?from\s+['"]([^'"]+)['"]/gm)].map((m) => m[1]);
    for (const spec of imports) {
      assert.ok(
        spec.startsWith('./') || spec.startsWith('../') || spec.startsWith('@ohos.') || spec.startsWith('@kit.'),
        `${name}: disallowed third-party import "${spec}"`
      );
    }
  }

  // Every http.createHttp() call must have a matching destroy() in finally
  const createCount = (clientSrc.match(/http\.createHttp\s*\(/g) ?? []).length;
  const destroyCount = (clientSrc.match(/\.destroy\s*\(\s*\)/g) ?? []).length;
  assert.ok(createCount >= 1, 'MediaServerClient.ets must use http.createHttp()');
  assert.ok(destroyCount >= createCount, 'Every http.createHttp() must be paired with destroy()');
  assert.match(clientSrc, /finally\s*\{[\s\S]*?\.destroy\s*\(\s*\)/, 'destroy() must run inside finally');

  // Verify all required methods exist on MediaServerClient
  const requiredMethods = [
    'probe', 'authenticate', 'listLibraries', 'listItems', 'getItem',
    'listSeasons', 'listEpisodes', 'getPlaybackInfo', 'stopActiveEncoding',
    'fetchUpstream', 'downloadToFd', 'listResume',
    'headContentLength', 'readRange', 'downloadBinary',
    'reportPlaying', 'reportProgress', 'reportStopped', 'setPlayed'
  ];
  for (const method of requiredMethods) {
    assert.match(clientSrc, new RegExp(`async\\s+${method}\\s*\\(`), `MediaServerClient must implement ${method}()`);
  }

  // Verify LoopbackHlsProxy.ets security & contract
  const hlsProxyPath = path.join(root, 'entry/src/main/ets/media/LoopbackHlsProxy.ets');
  assert.ok(fs.existsSync(hlsProxyPath), 'LoopbackHlsProxy.ets must exist');
  const hlsProxySrc = fs.readFileSync(hlsProxyPath, 'utf8');
  assert.ok(!/\bconsole\./.test(hlsProxySrc), 'LoopbackHlsProxy.ets: must not call console.*');
  assert.ok(!/api_key=/i.test(hlsProxySrc), 'LoopbackHlsProxy.ets: must not concatenate api_key=');
  assert.match(hlsProxySrc, /address:\s*'127\.0\.0\.1'/, 'LoopbackHlsProxy.ets must bind 127.0.0.1');
  assert.match(hlsProxySrc, /local\.address\s*!==\s*'127\.0\.0\.1'/, 'LoopbackHlsProxy.ets must verify 127.0.0.1 bind');
  assert.match(hlsProxySrc, /generateRandom\s*\(\s*32\s*\)/, 'LoopbackHlsProxy.ets must generate 32-byte random capability');
  assert.match(hlsProxySrc, /\/r\/\$\{/, 'LoopbackHlsProxy.ets must use opaque /r/{id} route');
  assert.ok(!/http:\/\/127\.0\.0\.1:[^\n]*accessToken/.test(hlsProxySrc), 'LoopbackHlsProxy.ets must not put token in local URL');
  assert.ok(!/http:\/\/127\.0\.0\.1:[^\n]*upstreamUrl/.test(hlsProxySrc), 'LoopbackHlsProxy.ets must not put upstreamUrl in local URL');
  const hlsImports = [...hlsProxySrc.matchAll(/^\s*import\s+[\s\S]*?from\s+['"]([^'"]+)['"]/gm)].map((m) => m[1]);
  for (const spec of hlsImports) {
    assert.ok(
      spec.startsWith('./') || spec.startsWith('../') || spec.startsWith('@ohos.') || spec.startsWith('@kit.'),
      `LoopbackHlsProxy.ets: disallowed third-party import "${spec}"`
    );
  }

  // Verify MediaServerImageCache contract
  assert.match(cacheSrc, /export const MEDIA_SERVER_IMAGE_DIR:\s*string\s*=\s*'media-server-img'/);
  assert.match(cacheSrc, /createMd\s*\(\s*'SHA256'\s*\)/);
  assert.match(cacheSrc, /new AsyncLimiter\s*\(\s*4\s*\)|MAX_CONCURRENT_DOWNLOADS:\s*number\s*=\s*4/);
  assert.match(cacheSrc, /\.tmp/);
  assert.match(cacheSrc, /fs\.rename\s*\(/);
  assert.match(cacheSrc, /static async clearAll\s*\(/);
  assert.match(cacheSrc, /static async cacheBytes\s*\(/);

  // Verify SettingsContent integrates MediaServerImageCache cleanup and sizing
  assert.match(settingsContentSrc, /MediaServerImageCache\.clearAll\s*\(/);
  assert.match(settingsContentSrc, /MediaServerImageCache\.cacheBytes\s*\(/);

  // Verify DiagnosticProtocol includes jellyfin and emby
  assert.match(diagModelSrc, /export type DiagnosticProtocol\s*=[^;]*'jellyfin'[^;]*'emby'/);
}

// 14. Quality presets & buildPlaybackInfoRequestBody
{
  assert.equal(MEDIA_SERVER_QUALITY_PRESETS.length, 4);
  assert.deepEqual(MEDIA_SERVER_QUALITY_PRESETS.map((p) => p.id), ['original', '1080p', '720p', '480p']);
  assert.equal(getMediaServerQualityPreset('original').label, '原画（直链）');
  assert.equal(getMediaServerQualityPreset('original').shortLabel, '原画');
  assert.equal(getMediaServerQualityPreset('1080p').maxBitrate, 8000000);
  assert.equal(getMediaServerQualityPreset('1080p').maxHeight, 1080);
  assert.equal(getMediaServerQualityPreset('720p').maxBitrate, 4000000);
  assert.equal(getMediaServerQualityPreset('720p').maxHeight, 720);
  assert.equal(getMediaServerQualityPreset('480p').maxBitrate, 2000000);
  assert.equal(getMediaServerQualityPreset('480p').maxHeight, 480);

  assert.equal(buildPlaybackInfoRequestBody('original'), '{}');
  assert.equal(buildPlaybackInfoRequestBody('original', 'ms-1'), '{}');

  const body720 = JSON.parse(buildPlaybackInfoRequestBody('720p', 'ms-99'));
  assert.equal(body720.MaxStreamingBitrate, 4000000);
  assert.equal(body720.AutoOpenLiveStream, true);
  assert.equal(body720.MediaSourceId, 'ms-99');
  assert.deepEqual(body720.DeviceProfile.DirectPlayProfiles, []);
  assert.equal(body720.DeviceProfile.MaxStreamingBitrate, 4000000);
  assert.equal(body720.DeviceProfile.TranscodingProfiles[0].Protocol, 'hls');
  assert.equal(body720.DeviceProfile.TranscodingProfiles[0].Container, 'ts');
  assert.equal(body720.DeviceProfile.TranscodingProfiles[0].VideoCodec, 'h264');
  assert.equal(body720.DeviceProfile.CodecProfiles[0].Conditions[0].Property, 'Height');
  assert.equal(body720.DeviceProfile.CodecProfiles[0].Conditions[0].Value, '720');
  assert.equal(body720.DeviceProfile.SubtitleProfiles.length, 4);

  const body1080NoSrc = JSON.parse(buildPlaybackInfoRequestBody('1080p'));
  assert.equal(body1080NoSrc.MaxStreamingBitrate, 8000000);
  assert.equal('MediaSourceId' in body1080NoSrc, false);
  assert.equal(body1080NoSrc.DeviceProfile.CodecProfiles[0].Conditions[0].Value, '1080');
}

// 15. parsePlaybackInfo transcoding & path/name fields
{
  const info = parsePlaybackInfo(JSON.stringify({
    PlaySessionId: 'ps-hls-1',
    MediaSources: [
      {
        Id: 'ms-hls',
        Name: 'Inception (2010)',
        Path: '/data/movies/Inception (2010)/Inception.2010.2160p.mkv',
        Container: 'mkv',
        Size: 12345678,
        RunTimeTicks: 88800000000,
        SupportsDirectPlay: false,
        SupportsTranscoding: true,
        TranscodingUrl: '/videos/abc/master.m3u8?MediaSourceId=ms-hls&api_key=SECRET&PlaySessionId=ps-hls-1',
        TranscodingSubProtocol: 'hls',
        MediaStreams: []
      }
    ]
  }));
  assert.ok(info);
  assert.equal(info.mediaSources.length, 1);
  const src = info.mediaSources[0];
  assert.equal(src.supportsTranscoding, true);
  assert.equal(src.transcodingSubProtocol, 'hls');
  assert.equal(src.transcodingUrl, '/videos/abc/master.m3u8?MediaSourceId=ms-hls&api_key=SECRET&PlaySessionId=ps-hls-1');
  assert.equal(src.name, 'Inception (2010)');
  assert.equal(src.path, '/data/movies/Inception (2010)/Inception.2010.2160p.mkv');
}

// 16. resolveMediaServerUrl (same-origin, /emby prefix, stripping api_key, rejecting cross-origin)
{
  const jfBase = 'http://192.168.1.10:8096';
  assert.equal(
    resolveMediaServerUrl(jfBase, '/videos/123/master.m3u8?DeviceId=d1&api_key=SECRET&PlaySessionId=p1'),
    'http://192.168.1.10:8096/videos/123/master.m3u8?DeviceId=d1&PlaySessionId=p1'
  );
  assert.equal(
    resolveMediaServerUrl(jfBase, 'videos/123/master.m3u8?api_key=ONLY'),
    'http://192.168.1.10:8096/videos/123/master.m3u8'
  );
  assert.equal(
    resolveMediaServerUrl(jfBase, 'http://192.168.1.10:8096/videos/123/master.m3u8?X-Emby-Token=TOK&foo=1'),
    'http://192.168.1.10:8096/videos/123/master.m3u8?foo=1'
  );

  // Emby /emby prefix & reverse proxy
  const embyBase = 'https://nas.example.com/media/emby';
  assert.equal(
    resolveMediaServerUrl(embyBase, '/videos/123/master.m3u8?api_key=SECRET'),
    'https://nas.example.com/media/emby/videos/123/master.m3u8'
  );
  assert.equal(
    resolveMediaServerUrl(embyBase, '/emby/videos/123/master.m3u8?foo=bar'),
    'https://nas.example.com/media/emby/videos/123/master.m3u8?foo=bar'
  );
  assert.equal(
    resolveMediaServerUrl(embyBase, '/media/emby/videos/123/master.m3u8?foo=bar'),
    'https://nas.example.com/media/emby/videos/123/master.m3u8?foo=bar'
  );

  // Cross-origin and unsafe schemes must be rejected
  assert.equal(resolveMediaServerUrl(jfBase, 'http://evil.example.com/videos/123/master.m3u8'), undefined);
  assert.equal(resolveMediaServerUrl(jfBase, 'https://192.168.1.10:8096/videos/123/master.m3u8'), undefined);
  assert.equal(resolveMediaServerUrl(jfBase, '//evil.example.com/a.m3u8'), undefined);
  assert.equal(resolveMediaServerUrl(jfBase, 'file:///etc/passwd'), undefined);
  assert.equal(resolveMediaServerUrl(jfBase, 'javascript:alert(1)'), undefined);
  assert.equal(resolveMediaServerUrl(jfBase, '/videos/123\r\nInjected: 1'), undefined);
}

// 17. rewriteHlsPlaylist (master, variant, relative/root-relative, EXT-X-MAP, EXT-X-MEDIA, api_key stripping)
{
  const seen = new Map();
  let seq = 1;
  const proxyFor = (u) => {
    if (!seen.has(u)) {
      seen.set(u, `http://127.0.0.1:45678/cap/r/${seq++}`);
    }
    return seen.get(u);
  };

  const masterUrl = 'http://192.168.1.10:8096/videos/123/master.m3u8?PlaySessionId=ps1';
  const masterM3u8 = [
    '\uFEFF#EXTM3U',
    '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="English",URI="audio.m3u8?api_key=LEAK&idx=1"',
    '#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=800000,URI="/videos/123/iframes.m3u8?api_key=LEAK"',
    '#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1280x720,AUDIO="aac"',
    'main.m3u8?DeviceId=d1&api_key=LEAK',
    ''
  ].join('\r\n');

  const rewrittenMaster = rewriteHlsPlaylist(masterM3u8, masterUrl, proxyFor);
  assert.ok(!rewrittenMaster.includes('LEAK'));
  assert.ok(rewrittenMaster.includes('URI="http://127.0.0.1:45678/cap/r/1"'));
  assert.ok(rewrittenMaster.includes('URI="http://127.0.0.1:45678/cap/r/2"'));
  assert.ok(rewrittenMaster.includes('\nhttp://127.0.0.1:45678/cap/r/3\n'));
  assert.equal(seen.get('http://192.168.1.10:8096/videos/123/audio.m3u8?idx=1'), 'http://127.0.0.1:45678/cap/r/1');
  assert.equal(seen.get('http://192.168.1.10:8096/videos/123/iframes.m3u8'), 'http://127.0.0.1:45678/cap/r/2');
  assert.equal(seen.get('http://192.168.1.10:8096/videos/123/main.m3u8?DeviceId=d1'), 'http://127.0.0.1:45678/cap/r/3');

  const variantUrl = 'http://192.168.1.10:8096/videos/123/hls1/main.m3u8?DeviceId=d1';
  const variantM3u8 = [
    '#EXTM3U',
    '#EXT-X-TARGETDURATION:6',
    '#EXT-X-MAP:URI="init.mp4?api_key=SECRET"',
    '#EXTINF:6.000,',
    '0.ts?runtimeTicks=0&api_key=SECRET',
    '#EXTINF:6.000,',
    '/videos/123/hls1/1.ts?runtimeTicks=60000000',
    '#EXTINF:6.000,',
    'http://evil.example.com/steal.ts',
    '#EXT-X-ENDLIST'
  ].join('\n');

  const rewrittenVariant = rewriteHlsPlaylist(variantM3u8, variantUrl, proxyFor);
  assert.ok(!rewrittenVariant.includes('SECRET'));
  assert.ok(seen.has('http://192.168.1.10:8096/videos/123/hls1/init.mp4'));
  assert.ok(seen.has('http://192.168.1.10:8096/videos/123/hls1/0.ts?runtimeTicks=0'));
  assert.ok(seen.has('http://192.168.1.10:8096/videos/123/hls1/1.ts?runtimeTicks=60000000'));
  assert.ok(!seen.has('http://evil.example.com/steal.ts'), 'cross-origin segment must never be proxied');
}

// 18. buildDownloadUrl & sanitizeDownloadFileName
{
  const dlUrl = buildDownloadUrl('https://nas.example.com/media/emby/', 'item/42');
  assert.equal(dlUrl, 'https://nas.example.com/media/emby/Items/item%2F42/Download');
  assert.ok(!dlUrl.toLowerCase().includes('api_key'));
  assert.ok(!dlUrl.toLowerCase().includes('token'));

  const movieItem = {
    id: 'm1', name: 'Spider-Man: No Way Home?', type: 'Movie', runTimeMs: 0, genres: [],
    userData: { playbackPositionMs: 0, played: false }, mediaSources: []
  };
  const winSource = {
    id: 's1', container: 'mkv', size: 100, runTimeMs: 0, supportsDirectPlay: true, supportsTranscoding: true,
    path: 'D:\\Media\\Movies\\Spider-Man_2021.mkv', audioStreams: [], subtitleStreams: []
  };
  assert.equal(sanitizeDownloadFileName(movieItem, winSource), 'Spider-Man_2021.mkv');
  assert.equal(sanitizeDownloadFileName(movieItem, { ...winSource, path: undefined, container: 'matroska,webm' }), 'Spider-Man_ No Way Home_.mkv');
  assert.equal(sanitizeDownloadFileName(movieItem, { ...winSource, path: undefined, container: 'mov,mp4,m4a' }), 'Spider-Man_ No Way Home_.mp4');

  const epItem = {
    id: 'e1', name: 'The End of the Journey', type: 'Episode', runTimeMs: 0, genres: [],
    seriesName: 'Frieren: Beyond', parentIndexNumber: 1, indexNumber: 2,
    userData: { playbackPositionMs: 0, played: false }, mediaSources: []
  };
  assert.equal(sanitizeDownloadFileName(epItem, { ...winSource, path: undefined, container: 'mkv' }), 'Frieren_ Beyond - S01E02 - The End of the Journey.mkv');
  assert.equal(sanitizeDownloadFileName(epItem, { ...winSource, path: '/media/../../../..' }), 'Frieren_ Beyond - S01E02 - The End of the Journey.mkv');
}

// 19. pickMediaServerPrimaryEpisodeIndex
{
  const makeMsEp = (num, userData = {}) => ({
    id: `ep-${num}`,
    name: `Episode ${num}`,
    type: 'Episode',
    runTimeMs: 1200000,
    genres: [],
    parentIndexNumber: 1,
    indexNumber: num,
    userData: {
      playbackPositionMs: 0,
      played: false,
      ...userData
    },
    mediaSources: []
  });
  const makeSeries = (count, overrides = {}) =>
    Array.from({ length: count }, (_, i) => makeMsEp(i + 1, overrides[i + 1]));

  assert.equal(pickMediaServerPrimaryEpisodeIndex([]), -1);
  assert.equal(pickMediaServerPrimaryEpisodeIndex(makeSeries(5)), 0);

  // Ep 10 partial (t=100) + Ep 11 completed (t=200) -> Ep 12 (index 11)
  assert.equal(
    pickMediaServerPrimaryEpisodeIndex(makeSeries(13, {
      10: { playbackPositionMs: 300000, played: false, lastPlayedAtMs: 100 },
      11: { playbackPositionMs: 0, played: true, lastPlayedAtMs: 200 }
    })),
    11
  );

  // Ep 10 partial (t=100) + Ep 11 completed without timestamp -> Ep 12 (index 11)
  assert.equal(
    pickMediaServerPrimaryEpisodeIndex(makeSeries(13, {
      10: { playbackPositionMs: 300000, played: false, lastPlayedAtMs: 100 },
      11: { playbackPositionMs: 0, played: true }
    })),
    11
  );

  // Ep 1–11 completed (t=100) + Ep 3 re-watched partially (t=200) -> resume Ep 3 (index 2)
  const rewatchOverrides = {};
  for (let n = 1; n <= 11; n++) {
    rewatchOverrides[n] = { playbackPositionMs: 0, played: true, lastPlayedAtMs: 100 };
  }
  rewatchOverrides[3] = { playbackPositionMs: 420000, played: false, lastPlayedAtMs: 200 };
  assert.equal(pickMediaServerPrimaryEpisodeIndex(makeSeries(13, rewatchOverrides)), 2);

  // Ep 10 partial (t=100) + Ep 11 completed (t=200) + Ep 12 completed (t=150) + Ep 13 unplayed -> Ep 13 (index 12)
  assert.equal(
    pickMediaServerPrimaryEpisodeIndex(makeSeries(13, {
      10: { playbackPositionMs: 300000, played: false, lastPlayedAtMs: 100 },
      11: { playbackPositionMs: 0, played: true, lastPlayedAtMs: 200 },
      12: { playbackPositionMs: 0, played: true, lastPlayedAtMs: 150 }
    })),
    12
  );

  // Ep 10 partial (t=100) + Ep 11 (finale) completed (t=200) -> fallback resume Ep 10 (index 9)
  assert.equal(
    pickMediaServerPrimaryEpisodeIndex(makeSeries(11, {
      10: { playbackPositionMs: 300000, played: false, lastPlayedAtMs: 100 },
      11: { playbackPositionMs: 0, played: true, lastPlayedAtMs: 200 }
    })),
    9
  );

  // All completed -> index 0
  const allPlayed = {};
  for (let n = 1; n <= 4; n++) {
    allPlayed[n] = { playbackPositionMs: 0, played: true, lastPlayedAtMs: n * 100 };
  }
  assert.equal(pickMediaServerPrimaryEpisodeIndex(makeSeries(4, allPlayed)), 0);
}

console.log('verify-media-server-core OK');
