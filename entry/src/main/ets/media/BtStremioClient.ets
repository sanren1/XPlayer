import { http } from '@kit.NetworkKit';
import { fetchBtHttp } from './BtHttp';
import { BtResourceItem } from './BtRssModel';
import { MAX_STREMIO_JSON_BYTES, buildStremioStreamUrl, parseStremioStreams } from './BtStremioModel';
import { BtSourceRule } from './BtSubscriptionModel';

export class BtStremioClient {
  static async queryMovie(rule: BtSourceRule, imdbId: string): Promise<Array<BtResourceItem>> {
    const url: string | undefined = buildStremioStreamUrl(rule.searchUrl, 'movie', imdbId);
    if (url === undefined) return [];
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_STREMIO_JSON_BYTES, 12000);
    if (typeof data !== 'string') throw new Error('BT_STREMIO_FAILED');
    return parseStremioStreams(data, rule.id, rule.name);
  }

  static async queryEpisode(
    rule: BtSourceRule,
    imdbId: string,
    season: number,
    episode: number
  ): Promise<Array<BtResourceItem>> {
    const url: string | undefined = buildStremioStreamUrl(rule.searchUrl, 'series', imdbId, season, episode);
    if (url === undefined) return [];
    const data: string | ArrayBuffer = await fetchBtHttp(url, http.HttpDataType.STRING, MAX_STREMIO_JSON_BYTES, 12000);
    if (typeof data !== 'string') throw new Error('BT_STREMIO_FAILED');
    return parseStremioStreams(data, rule.id, rule.name);
  }
}
