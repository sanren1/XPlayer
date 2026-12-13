import { http } from '@kit.NetworkKit';
import { BtResourceItem, MAX_BT_RSS_BYTES, parseDmhyRss } from './BtRssModel';
import { fetchBtHttp } from './BtHttp';
import { DEFAULT_DMHY_BASE_URL, sanitizeBtBaseUrl } from './TrackerListModel';

const RSS_PATH: string = '/topics/rss/rss.xml';

export class DmhyClient {
  static search(baseUrl: string, keyword: string): Promise<Array<BtResourceItem>> {
    return DmhyClient.feed(baseUrl, RSS_PATH + '?keyword=' + encodeURIComponent(keyword) + '&sort_id=2');
  }

  static latest(baseUrl: string): Promise<Array<BtResourceItem>> {
    return DmhyClient.feed(baseUrl, RSS_PATH);
  }

  private static async feed(rawBase: string, path: string): Promise<Array<BtResourceItem>> {
    const base: string = sanitizeBtBaseUrl(rawBase, DEFAULT_DMHY_BASE_URL);
    const data: string | ArrayBuffer = await fetchBtHttp(base + path, http.HttpDataType.STRING, MAX_BT_RSS_BYTES);
    if (typeof data !== 'string') throw new Error('BT_RSS_FAILED');
    return parseDmhyRss(data, base);
  }
}
