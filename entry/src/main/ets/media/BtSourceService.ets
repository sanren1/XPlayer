import { BtJsonSourceClient } from './BtJsonSourceClient';
import { BtResourceItem, BtSiteFilter, BtSiteId, filterBtItems } from './BtRssModel';
import { GenericRssClient } from './GenericRssClient';
import { BtSourceCategory, BtSourceRule } from './BtSubscriptionModel';
import { BtSubscriptionService } from './BtSubscriptionService';

export interface BtEndpoints {
  readonly mikanBaseUrl: string;
  readonly dmhyBaseUrl: string;
}

export interface BtSearchResult {
  readonly items: Array<BtResourceItem>;
  readonly failedSites: Array<BtSiteId>;
  readonly sources: Array<BtSourceRule>;
}

interface BtSiteResult {
  readonly site: BtSiteId;
  readonly items: Array<BtResourceItem> | undefined;
}

export class BtSourceService {
  static async query(keyword: string, site: BtSiteFilter, _endpoints: BtEndpoints, cacheDir: string,
    onBatch?: (result: BtSearchResult, completed: number, total: number) => boolean): Promise<BtSearchResult> {
    const term: string = keyword.trim().replace(/\s+/g, ' ');
    const sources: Array<BtSourceRule> = await BtSubscriptionService.forCache(cacheDir).activeRssRules();
    const selected: Array<BtSourceRule> = sources.filter((rule: BtSourceRule): boolean => site === 'all' || rule.id === site);
    return BtSourceService.runQueries(selected, term, sources, onBatch);
  }

  static async queryByCategory(keyword: string, category: BtSourceCategory, site: BtSiteFilter, _endpoints: BtEndpoints,
    cacheDir: string,
    onBatch?: (result: BtSearchResult, completed: number, total: number) => boolean): Promise<BtSearchResult> {
    const term: string = keyword.trim().replace(/\s+/g, ' ');
    const sources: Array<BtSourceRule> = await BtSubscriptionService.forCache(cacheDir).activeRulesForCategory(category);
    const selected: Array<BtSourceRule> = sources.filter((rule: BtSourceRule): boolean => site === 'all' || rule.id === site);
    return BtSourceService.runQueries(selected, term, sources, onBatch);
  }

  private static async runQueries(selected: Array<BtSourceRule>, term: string, sources: Array<BtSourceRule>,
    onBatch?: (result: BtSearchResult, completed: number, total: number) => boolean): Promise<BtSearchResult> {
    const items: Array<BtResourceItem> = [];
    const failedSites: Array<BtSiteId> = [];
    for (let index: number = 0; index < selected.length; index += 4) {
      const batch: Array<BtSiteResult> = await Promise.all(selected.slice(index, index + 4)
        .map((rule: BtSourceRule): Promise<BtSiteResult> => BtSourceService.collect(rule, term)));
      for (const result of batch) {
        if (result.items === undefined) failedSites.push(result.site);
        else items.push(...result.items);
      }
      if (onBatch !== undefined &&
        !onBatch({ items: filterBtItems(items, 'all', '', ''), failedSites: failedSites.slice(), sources },
          index + batch.length, selected.length)) break;
    }
    return { items: filterBtItems(items, 'all', '', ''), failedSites, sources };
  }

  private static async collect(rule: BtSourceRule, term: string): Promise<BtSiteResult> {
    const site: BtSiteId = rule.id;
    try {
      const items: Array<BtResourceItem> = rule.factoryId === 'json'
        ? await BtJsonSourceClient.query(rule, term)
        : await GenericRssClient.query(rule, term);
      return { site, items };
    } catch (_) {
      return { site, items: undefined };
    }
  }
}
