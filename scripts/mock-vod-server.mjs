import http from 'node:http';
import { pathToFileURL } from 'node:url';

function escapeHtml(text) {
  return String(text)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

/**
 * Generates minimal synthetic MPEG-TS packets (PAT + PMT + null packet, 188-byte aligned).
 * Contains zero external media content; used strictly for local protocol/sniffer testing.
 */
function buildSyntheticTsBytes() {
  const PACKET_SIZE = 188;
  const buf = Buffer.alloc(PACKET_SIZE * 3, 0xff);

  // Packet 0: PAT (PID 0x0000)
  buf[0] = 0x47;
  buf[1] = 0x40;
  buf[2] = 0x00;
  buf[3] = 0x10;
  buf[4] = 0x00; // pointer field
  buf[5] = 0x00; // table_id PAT
  buf[6] = 0xb0;
  buf[7] = 0x0d; // section_length = 13
  buf[8] = 0x00;
  buf[9] = 0x01; // transport_stream_id
  buf[10] = 0xc1;
  buf[11] = 0x00;
  buf[12] = 0x00;
  buf[13] = 0x00;
  buf[14] = 0x01; // program_number = 1
  buf[15] = 0xe1;
  buf[16] = 0x00; // PMT PID = 0x0100
  buf[17] = 0x2a;
  buf[18] = 0xb1;
  buf[19] = 0x04;
  buf[20] = 0xb2; // CRC32 placeholder

  // Packet 1: PMT (PID 0x0100)
  const p1 = PACKET_SIZE;
  buf[p1] = 0x47;
  buf[p1 + 1] = 0x41;
  buf[p1 + 2] = 0x00;
  buf[p1 + 3] = 0x10;
  buf[p1 + 4] = 0x00;
  buf[p1 + 5] = 0x02; // table_id PMT
  buf[p1 + 6] = 0xb0;
  buf[p1 + 7] = 0x0d;
  buf[p1 + 8] = 0x00;
  buf[p1 + 9] = 0x01;
  buf[p1 + 10] = 0xc1;
  buf[p1 + 11] = 0x00;
  buf[p1 + 12] = 0x00;
  buf[p1 + 13] = 0xe1;
  buf[p1 + 14] = 0x01; // PCR PID
  buf[p1 + 15] = 0xf0;
  buf[p1 + 16] = 0x00; // program_info_length = 0

  // Packet 2: Null packet (PID 0x1FFF)
  const p2 = PACKET_SIZE * 2;
  buf[p2] = 0x47;
  buf[p2 + 1] = 0x1f;
  buf[p2 + 2] = 0xff;
  buf[p2 + 3] = 0x10;

  return buf;
}

const SYNTHETIC_TS = buildSyntheticTsBytes();

function buildM3u8Playlist() {
  return [
    '#EXTM3U',
    '#EXT-X-VERSION:3',
    '#EXT-X-TARGETDURATION:2',
    '#EXT-X-MEDIA-SEQUENCE:0',
    '#EXTINF:2.0,',
    'seg0.ts',
    '#EXT-X-ENDLIST',
    ''
  ].join('\n');
}

export function startMockVodServer(port = 0, host = '127.0.0.1') {
  return new Promise((resolve, reject) => {
    const server = http.createServer((req, res) => {
      const reqUrl = new URL(req.url ?? '/', `http://${req.headers.host ?? `${host}:${port}`}`);
      const pathname = reqUrl.pathname;

      // 1. Search page matching sample-local-mock-vod XPath rules
      if (pathname === '/search') {
        const keyword = (reqUrl.searchParams.get('q') ?? '').trim() || '示例作品';
        const safeKw = escapeHtml(keyword);
        const html = `<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>搜索结果 - ${safeKw}</title></head>
<body>
  <ul class="search-list">
    <li><a class="title" href="/vod/demo-s1">${safeKw} 第一季</a></li>
    <li><a class="title" href="/vod/demo-s2">${safeKw} 第二季</a></li>
    <li><a class="title" href="/vod/demo-ova">${safeKw} 特别篇 OVA</a></li>
  </ul>
</body>
</html>`;
        res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
        res.end(html);
        return;
      }

      // 2. Detail page with two roads + .ad links to verify filtering
      const vodMatch = /^\/vod\/([A-Za-z0-9._-]+)$/.exec(pathname);
      if (vodMatch !== null) {
        const id = vodMatch[1];
        const html = `<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>详情 - ${escapeHtml(id)}</title></head>
<body>
  <div class="episode-road">
    <a href="/play/${escapeHtml(id)}-r1-e1">第01集</a>
    <a href="/play/${escapeHtml(id)}-r1-e2">第02集</a>
    <a href="/play/${escapeHtml(id)}-r1-e3">第03集</a>
    <a class="ad" href="/ad/banner-1">广告链接</a>
  </div>
  <div class="episode-road">
    <a href="/play/${escapeHtml(id)}-r2-e1">第01集</a>
    <a href="/play/${escapeHtml(id)}-r2-e2">第02集</a>
    <a class="ad" href="/ad/banner-2">推广</a>
  </div>
</body>
</html>`;
        res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
        res.end(html);
        return;
      }

      // 3. Play page that auto-requests /redirect/:id (302 -> /stream/:id/index.m3u8)
      const playMatch = /^\/play\/([A-Za-z0-9._-]+)$/.exec(pathname);
      if (playMatch !== null) {
        const id = playMatch[1];
        const redirectPath = `/redirect/${encodeURIComponent(id)}`;
        const html = `<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>播放 - ${escapeHtml(id)}</title></head>
<body>
  <video id="player" muted playsinline autoplay src="${redirectPath}"></video>
  <script>
    fetch('${redirectPath}', { method: 'GET' }).catch(function () {});
  </script>
</body>
</html>`;
        res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
        res.end(html);
        return;
      }

      // 4. 302 redirect to HLS playlist
      const redirectMatch = /^\/redirect\/([A-Za-z0-9._-]+)$/.exec(pathname);
      if (redirectMatch !== null) {
        const id = redirectMatch[1];
        res.writeHead(302, { Location: `/stream/${encodeURIComponent(id)}/index.m3u8` });
        res.end();
        return;
      }

      // 5. HLS playlist (requires Referer header)
      const m3u8Match = /^\/stream\/([A-Za-z0-9._-]+)\/index\.m3u8$/.exec(pathname);
      if (m3u8Match !== null) {
        const referer = req.headers.referer;
        if (typeof referer !== 'string' || referer.trim().length === 0) {
          res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end('Missing Referer');
          return;
        }
        res.writeHead(200, {
          'Content-Type': 'application/vnd.apple.mpegurl',
          'Cache-Control': 'no-store'
        });
        res.end(buildM3u8Playlist());
        return;
      }

      // 6. Synthetic TS segment (requires Referer header)
      const tsMatch = /^\/stream\/([A-Za-z0-9._-]+)\/seg0\.ts$/.exec(pathname);
      if (tsMatch !== null) {
        const referer = req.headers.referer;
        if (typeof referer !== 'string' || referer.trim().length === 0) {
          res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end('Missing Referer');
          return;
        }
        res.writeHead(200, {
          'Content-Type': 'video/mp2t',
          'Content-Length': String(SYNTHETIC_TS.length),
          'Cache-Control': 'no-store'
        });
        res.end(SYNTHETIC_TS);
        return;
      }

      // 7. Stremio HTTP stream endpoints
      const stremioMovieMatch = /^\/stremio\/stream\/movie\/(tt\d+)\.json$/.exec(pathname);
      if (stremioMovieMatch !== null) {
        const imdb = stremioMovieMatch[1];
        const payload = {
          streams: [
            {
              name: 'MockCDN 1080p',
              title: `${imdb}.1080p.WEB-DL.HLS`,
              url: `https://cdn.example.invalid/mock/movie/${imdb}/index.m3u8`,
              behaviorHints: {
                proxyHeaders: {
                  request: {
                    Referer: 'https://cdn.example.invalid/',
                    'User-Agent': 'XPlayer-Mock/1.0'
                  }
                }
              },
              subtitles: [
                {
                  id: 'zh',
                  lang: 'zho',
                  label: '简体中文',
                  url: `https://cdn.example.invalid/mock/movie/${imdb}/zh.vtt`
                }
              ]
            }
          ]
        };
        res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify(payload));
        return;
      }

      const stremioSeriesMatch = /^\/stremio\/stream\/series\/([^/]+)\.json$/.exec(pathname);
      if (stremioSeriesMatch !== null) {
        const rawId = decodeURIComponent(stremioSeriesMatch[1]);
        const payload = {
          streams: [
            {
              name: 'MockCDN 2160p',
              title: `${rawId}.2160p.WEB-DL.MP4`,
              url: `https://cdn.example.invalid/mock/series/${encodeURIComponent(rawId)}/video.mp4`,
              behaviorHints: {
                proxyHeaders: {
                  request: {
                    Referer: 'https://cdn.example.invalid/',
                    Origin: 'https://cdn.example.invalid'
                  }
                }
              },
              subtitles: [
                {
                  id: 'en',
                  lang: 'eng',
                  label: 'English',
                  url: `https://cdn.example.invalid/mock/series/${encodeURIComponent(rawId)}/en.vtt`
                }
              ]
            }
          ]
        };
        res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify(payload));
        return;
      }

      // 8. Share page for MacCMS sniff-fallback testing (same behavior as /play/:id)
      const shareMatch = /^\/share\/([A-Za-z0-9._-]+)$/.exec(pathname);
      if (shareMatch !== null) {
        const id = shareMatch[1];
        const redirectPath = `/redirect/${encodeURIComponent(id)}`;
        const html = `<!doctype html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>分享播放 - ${escapeHtml(id)}</title></head>
<body>
  <video id="player" muted playsinline autoplay src="${redirectPath}"></video>
  <script>
    fetch('${redirectPath}', { method: 'GET' }).catch(function () {});
  </script>
</body>
</html>`;
        res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
        res.end(html);
        return;
      }

      // 9. MacCMS V10 JSON API mock endpoint (/maccms/api.php/provide/vod)
      if (pathname === '/maccms/api.php/provide/vod') {
        const ac = (reqUrl.searchParams.get('ac') ?? 'list').trim().toLowerCase();
        const wd = (reqUrl.searchParams.get('wd') ?? '').trim();
        const ids = (reqUrl.searchParams.get('ids') ?? '').trim();
        const origin = reqUrl.origin;
        const title = wd.length > 0 ? `${wd} 第一季` : '星际演示剧 第一季';
        const item = {
          vod_id: 1001,
          vod_name: title,
          type_name: '动漫',
          vod_remarks: '更新至02集',
          vod_pic: '',
          vod_play_from: 'liangzi$$$lzm3u8',
          vod_play_note: '$$$',
          vod_play_url: [
            `第01集$${origin}/share/maccms-1001-e1#第02集$${origin}/share/maccms-1001-e2`,
            `第01集$${origin}/stream/maccms-1001-e1/index.m3u8#第02集$${origin}/stream/maccms-1001-e2/index.m3u8`
          ].join('$$$')
        };
        if (ac === 'list') {
          res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
          res.end(JSON.stringify({
            code: 1,
            msg: '数据列表',
            page: 1,
            pagecount: 1,
            total: 1,
            list: [{ vod_id: item.vod_id, vod_name: item.vod_name, type_name: item.type_name }]
          }));
          return;
        }
        const matched = ids.length === 0 || ids.split(',').includes('1001');
        res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({
          code: 1,
          msg: '数据列表',
          page: 1,
          pagecount: 1,
          total: matched ? 1 : 0,
          list: matched ? [item] : []
        }));
        return;
      }

      // 10. TVBox-style mock manifest (/mock/tvbox.json)
      if (pathname === '/mock/tvbox.json') {
        const origin = reqUrl.origin;
        const manifest = {
          sites: [
            {
              key: 'mock_maccms_json',
              name: '本地模拟苹果CMS',
              type: 1,
              api: `${origin}/maccms/api.php/provide/vod`,
              searchable: 1
            },
            {
              key: 'mock_spider_jar',
              name: '跳过爬虫源',
              type: 3,
              api: 'csp_MockSpider',
              searchable: 1
            },
            {
              key: 'mock_xml_legacy',
              name: '跳过XML源',
              type: 0,
              api: `${origin}/maccms/api.php/provide/vod/at/xml`,
              searchable: 1
            }
          ],
          lives: [
            { name: '模拟直播1', url: `${origin}/live/1.m3u8` },
            { name: '模拟直播2', url: `${origin}/live/2.m3u8` }
          ]
        };
        res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify(manifest));
        return;
      }

      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Not Found');
    });

    server.on('error', reject);
    server.listen(port, host, () => {
      const addr = server.address();
      const actualPort = typeof addr === 'object' && addr !== null ? addr.port : port;
      const baseUrl = `http://${host}:${actualPort}`;
      resolve({
        server,
        port: actualPort,
        baseUrl,
        close: () => new Promise((resClose) => server.close(() => resClose()))
      });
    });
  });
}

const isCli = process.argv[1] !== undefined && import.meta.url === pathToFileURL(process.argv[1]).href;
if (isCli) {
  const portArg = Number(process.env.PORT ?? '8787');
  const targetPort = Number.isInteger(portArg) && portArg > 0 ? portArg : 8787;
  startMockVodServer(targetPort).then(({ baseUrl }) => {
    console.log(`Mock VOD server listening at ${baseUrl}`);
  }).catch((err) => {
    console.error('Failed to start mock VOD server:', err);
    process.exit(1);
  });
}
