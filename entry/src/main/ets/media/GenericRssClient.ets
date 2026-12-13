import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import { BtResourceItem, MAX_BT_RSS_BYTES, parseGenericBtRss } from './BtRssModel';
import { BtSourceRule, buildRssSearchUrl } from './BtSubscriptionModel';

export class GenericRssClient {
  static async query(rule: BtSourceRule, keyword: string): Promise<Array<BtResourceItem>> {
    const url: string | undefined = (keyword.length === 0 ? rule.latestUrl : undefined) ??
      buildRssSearchUrl(rule.searchUrl, keyword);
    if (url === undefined) throw new Error('BT_INVALID_URL');
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_BT_RSS_BYTES);
    if (typeof data !== 'string') throw new Error('BT_RSS_FAILED');
    return parseGenericBtRss(data, url, rule.id, rule.name);
  }
}
