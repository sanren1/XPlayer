import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import { BtResourceItem, MAX_BT_RSS_BYTES, parseGenericBtRss } from './BtRssModel';
import { BtSourceRule, buildRssSearchUrl } from './BtSubscriptionModel';
import { MIKAN_ALT_ORIGIN, MIKAN_ORIGIN } from './MikanCalendarModel';

const MIKAN_ORIGIN_RE: RegExp = /^https:\/\/(mikanani\.me|mikanime\.tv)(?=\/|\?|$)/i;
let preferredMikanOrigin: string = '';

interface FetchedRssBody {
  readonly body: string;
  readonly effectiveUrl: string;
}

async function fetchRssWithMikanFallback(url: string): Promise<FetchedRssBody> {
  const match: RegExpExecArray | null = MIKAN_ORIGIN_RE.exec(url);
  if (match === null) {
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_BT_RSS_BYTES);
    if (typeof data !== 'string') throw new Error('BT_RSS_FAILED');
    return { body: data, effectiveUrl: url };
  }
  const originalOrigin: string = `https://${match[1].toLowerCase()}`;
  const rest: string = url.slice(match[0].length);
  const primaryOrigin: string = preferredMikanOrigin.length > 0 ? preferredMikanOrigin : originalOrigin;
  const fallbackOrigin: string = primaryOrigin === MIKAN_ORIGIN ? MIKAN_ALT_ORIGIN : MIKAN_ORIGIN;
  const primaryUrl: string = `${primaryOrigin}${rest}`;
  try {
    const data: string | ArrayBuffer = await fetchBtHttp(primaryUrl, http.HttpDataType.STRING, MAX_BT_RSS_BYTES);
    if (typeof data !== 'string') throw new Error('BT_RSS_FAILED');
    preferredMikanOrigin = primaryOrigin;
    return { body: data, effectiveUrl: primaryUrl };
  } catch (primaryErr) {
    const fallbackUrl: string = `${fallbackOrigin}${rest}`;
    try {
      const data: string | ArrayBuffer = await fetchBtHttp(fallbackUrl, http.HttpDataType.STRING, MAX_BT_RSS_BYTES);
      if (typeof data !== 'string') throw new Error('BT_RSS_FAILED');
      preferredMikanOrigin = fallbackOrigin;
      return { body: data, effectiveUrl: fallbackUrl };
    } catch (_) {
      throw primaryErr as Error;
    }
  }
}

export class GenericRssClient {
  static async query(rule: BtSourceRule, keyword: string): Promise<Array<BtResourceItem>> {
    const url: string | undefined = (keyword.length === 0 ? rule.latestUrl : undefined) ??
      buildRssSearchUrl(rule.searchUrl, keyword);
    if (url === undefined) throw new Error('BT_INVALID_URL');
    const fetched: FetchedRssBody = await fetchRssWithMikanFallback(url);
    return parseGenericBtRss(fetched.body, fetched.effectiveUrl, rule.id, rule.name);
  }
}
