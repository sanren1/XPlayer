import { http } from '@kit.NetworkKit';
import { BtResourceItem, MAX_BT_RSS_BYTES, parseMikanRss } from './BtRssModel';
import { fetchBtHttp } from './BtHttp';
import { DEFAULT_MIKAN_BASE_URL, sanitizeBtBaseUrl, sanitizeBtTrackerUrl } from './TrackerListModel';

export class MikanClient {
  private static torrents: Map<string, Promise<ArrayBuffer>> = new Map();

  static search(baseUrl: string, keyword: string): Promise<Array<BtResourceItem>> {
    return MikanClient.feed(baseUrl, '/RSS/Search?searchstr=' + encodeURIComponent(keyword));
  }

  static latest(baseUrl: string): Promise<Array<BtResourceItem>> {
    return MikanClient.feed(baseUrl, '/RSS/Classic');
  }

  static downloadTorrent(rawUrl: string): Promise<ArrayBuffer> {
    const url: string = sanitizeBtTrackerUrl(rawUrl, '');
    if (!/\.torrent(?:\?|$)/i.test(url)) return Promise.reject(new Error('BT_INVALID_URL'));
    const existing: Promise<ArrayBuffer> | undefined = MikanClient.torrents.get(url);
    if (existing !== undefined) return existing;
    if (MikanClient.torrents.size >= 4) {
      const oldest: string | undefined = MikanClient.torrents.keys().next().value;
      if (oldest !== undefined) MikanClient.torrents.delete(oldest);
    }
    const next: Promise<ArrayBuffer> = fetchBtHttp(url, http.HttpDataType.ARRAY_BUFFER, 8 * 1024 * 1024)
      .then((data: string | ArrayBuffer): ArrayBuffer => {
        if (!(data instanceof ArrayBuffer) || data.byteLength === 0) throw new Error('BT_TORRENT_FAILED');
        return data;
      }).catch((error: Error): Promise<ArrayBuffer> => {
        if (MikanClient.torrents.get(url) === next) MikanClient.torrents.delete(url);
        return Promise.reject(error);
      });
    MikanClient.torrents.set(url, next);
    return next;
  }

  private static async feed(rawBase: string, path: string): Promise<Array<BtResourceItem>> {
    const base: string = sanitizeBtBaseUrl(rawBase, DEFAULT_MIKAN_BASE_URL);
    const data: string | ArrayBuffer = await fetchBtHttp(base + path, http.HttpDataType.STRING, MAX_BT_RSS_BYTES);
    if (typeof data !== 'string') throw new Error('BT_RSS_FAILED');
    return parseMikanRss(data, base);
  }
}
