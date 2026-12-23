import { http } from '@kit.NetworkKit';
import { fetchBtHttp, fetchBtHttpPost } from './BtHttp';
import { MAX_BT_JSON_BYTES, parseBtJsonResponse } from './BtJsonModel';
import { BtResourceItem } from './BtRssModel';
import { BtSourceRule, buildRssSearchUrl } from './BtSubscriptionModel';

interface KnabenQueryBody {
  readonly query: string;
  readonly size: number;
  readonly order_by: string;
  readonly order_direction: string;
}

const KNABEN_POST_URL_RE: RegExp = /^https:\/\/api\.knaben\.org\/v1(?:\/|\?|$)/i;

export class BtJsonSourceClient {
  static async query(rule: BtSourceRule, keyword: string): Promise<Array<BtResourceItem>> {
    if (rule.jsonAdapter === undefined) throw new Error('BT_INVALID_SOURCE');
    const isKnabenPost: boolean = rule.jsonAdapter === 'knaben' &&
      KNABEN_POST_URL_RE.test(rule.searchUrl) &&
      !rule.searchUrl.includes('{keyword}');
    if (isKnabenPost) {
      const payload: KnabenQueryBody = {
        query: keyword,
        size: 50,
        order_by: 'date',
        order_direction: 'desc'
      };
      const data: string = await fetchBtHttpPost(rule.searchUrl, JSON.stringify(payload), MAX_BT_JSON_BYTES);
      return parseBtJsonResponse(rule.jsonAdapter, data, rule.id, rule.name);
    }
    const url: string | undefined = (keyword.length === 0 ? rule.latestUrl : undefined) ??
      buildRssSearchUrl(rule.searchUrl, keyword);
    if (url === undefined) throw new Error('BT_INVALID_URL');
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_BT_JSON_BYTES);
    if (typeof data !== 'string') throw new Error('BT_JSON_FAILED');
    return parseBtJsonResponse(rule.jsonAdapter, data, rule.id, rule.name);
  }
}
