import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import {
  BtSourceRule,
  buildRssSearchUrl,
  effectiveBtSourceCategories
} from './BtSubscriptionModel';
import { normalizeUrlEncoding, resolveRelativeHttpUrl } from './HtmlXPathCore';
import { buildMacCmsListUrl, normalizeMacCmsApiUrl } from './MacCmsModel';
import { sanitizeBtTrackerUrl } from './TrackerListModel';
import { isPrivateOrLoopbackHost } from './VodModel';
import { isWebRuleHttpPlaintext, withDefaultReferer } from './VodSourceService';
import { DEFAULT_BROWSER_UA, WebSelectorClient, WebSelectorError } from './WebSelectorClient';
import {
  WebSelectorRuleConfig,
  WebSelectorSearchRequest,
  buildWebSelectorSearchRequest,
  parseWebSearchHtml
} from './WebSelectorModel';

export type SourceProbeDetailCode = 'ok' | 'empty' | 'http' | 'timeout' | 'http-confirm' | 'error';

export interface SourceProbeResult {
  readonly ruleId: string;
  readonly ok: boolean;
  readonly latencyMs: number;
  readonly statusLabel: string;
  readonly detailCode: SourceProbeDetailCode;
  readonly httpStatus?: number;
  readonly itemCount?: number;
}

const PROBE_TIMEOUT_MS: number = 8000;
const PROBE_MAX_BYTES: number = 512 * 1024;
const PROBE_MAX_REDIRECTS: number = 5;
const PROBE_CONTROL_CHAR_RE: RegExp = /[\u0000-\u001F\u007F]/;
const KNABEN_POST_URL_RE: RegExp = /^https:\/\/api\.knaben\.org\/v1(?:\/|\?|$)/i;

interface RawProbeResponse {
  readonly statusCode: number;
  readonly body: string;
}

function decodeProbeBody(result: string | Object | ArrayBuffer): string {
  if (typeof result === 'string') {
    return result;
  }
  if (result instanceof ArrayBuffer) {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
    return decoder.decodeToString(new Uint8Array(result));
  }
  return '';
}

function looksLikeHtmlResponse(body: string): boolean {
  const head: string = body.slice(0, 4096);
  return /<!doctype\s+html|<html\b/i.test(head);
}

function parseJsonOrFail(ruleId: string, body: string, latencyMs: number): Object | SourceProbeResult {
  try {
    return JSON.parse(body) as Object;
  } catch (_) {
    if (looksLikeHtmlResponse(body)) {
      return { ruleId, ok: false, latencyMs, statusLabel: '需验证', detailCode: 'error' };
    }
    return { ruleId, ok: false, latencyMs, statusLabel: '格式异常', detailCode: 'error' };
  }
}

function pickProbeKeyword(rule: BtSourceRule): string {
  const cats = effectiveBtSourceCategories(rule);
  if (cats.includes('anime') || cats.includes('tv')) {
    return '进击的巨人';
  }
  return '复仇者';
}

function mapProbeError(ruleId: string, err: Object, latencyMs: number): SourceProbeResult {
  if (err instanceof WebSelectorError) {
    if (err.code === 'HTTP_CONFIRM_REQUIRED') {
      return { ruleId, ok: false, latencyMs, statusLabel: 'HTTP 明文', detailCode: 'http-confirm' };
    }
    if (err.code === 'HTTP_ERROR') {
      const label: string = err.httpStatus !== undefined ? `HTTP ${err.httpStatus}` : 'HTTP 错误';
      return { ruleId, ok: false, latencyMs, statusLabel: label, detailCode: 'http', httpStatus: err.httpStatus };
    }
    if (err.code === 'TIMEOUT') {
      return { ruleId, ok: false, latencyMs, statusLabel: '超时', detailCode: 'timeout' };
    }
    if (err.code === 'CANCELLED') {
      return { ruleId, ok: false, latencyMs, statusLabel: '已取消', detailCode: 'error' };
    }
    return { ruleId, ok: false, latencyMs, statusLabel: '无法连接', detailCode: 'error' };
  }
  const msg: string = err instanceof Error ? err.message : '';
  if (msg === 'PROBE_TIMEOUT' || msg === 'VOD_WEB_TIMEOUT') {
    return { ruleId, ok: false, latencyMs, statusLabel: '超时', detailCode: 'timeout' };
  }
  if (msg === 'PROBE_HTTP_CONFIRM') {
    return { ruleId, ok: false, latencyMs, statusLabel: 'HTTP 明文', detailCode: 'http-confirm' };
  }
  if (msg === 'PROBE_CANCELLED' || msg === 'VOD_WEB_CANCELLED') {
    return { ruleId, ok: false, latencyMs, statusLabel: '已取消', detailCode: 'error' };
  }
  return { ruleId, ok: false, latencyMs, statusLabel: '无法连接', detailCode: 'error' };
}

function validateProbeUrl(rawUrl: string, allowHttp: boolean, allowPrivateHost: boolean): string {
  const trimmed: string = rawUrl.trim();
  if (trimmed.length === 0 || PROBE_CONTROL_CHAR_RE.test(trimmed)) {
    throw new Error('PROBE_INVALID_URL');
  }
  const lower: string = trimmed.toLowerCase();
  let normalized: string = '';
  if (lower.startsWith('http://')) {
    if (!allowHttp) {
      throw new Error('PROBE_HTTP_CONFIRM');
    }
    normalized = normalizeUrlEncoding(trimmed);
  } else if (lower.startsWith('https://')) {
    if (sanitizeBtTrackerUrl(trimmed, '').length === 0) {
      throw new Error('PROBE_INVALID_URL');
    }
    normalized = normalizeUrlEncoding(trimmed);
  } else {
    throw new Error('PROBE_INVALID_URL');
  }
  if (!allowPrivateHost && isPrivateOrLoopbackHost(normalized)) {
    throw new Error('PROBE_INVALID_URL');
  }
  return normalized;
}

function isRedirectStatus(statusCode: number): boolean {
  return statusCode === 301 || statusCode === 302 || statusCode === 303 ||
    statusCode === 307 || statusCode === 308;
}

function getHeaderIgnoreCase(rawHeader: Object | undefined, nameLower: string): string | undefined {
  if (rawHeader === undefined || rawHeader === null || typeof rawHeader !== 'object') return undefined;
  const rec: Record<string, Object> = rawHeader as Record<string, Object>;
  const keys: Array<string> = Object.keys(rec);
  for (let i: number = 0; i < keys.length; i++) {
    if (keys[i].toLowerCase() === nameLower) {
      const val: Object = rec[keys[i]];
      if (typeof val === 'string') return val.trim();
      if (Array.isArray(val) && val.length > 0 && typeof val[0] === 'string') {
        return (val[0] as string).trim();
      }
    }
  }
  return undefined;
}

async function probeHttpRequest(
  url: string,
  method: 'GET' | 'POST',
  body?: string,
  accept?: string,
  allowHttp: boolean = false,
  allowPrivateHost: boolean = false,
  shouldCancel?: () => boolean
): Promise<RawProbeResponse> {
  let currentUrl: string = validateProbeUrl(url, allowHttp, allowPrivateHost);
  let currentMethod: 'GET' | 'POST' = method;
  let currentBody: string | undefined = method === 'POST' ? body : undefined;
  const deadlineMs: number = Date.now() + PROBE_TIMEOUT_MS;

  for (let redirectCount: number = 0; redirectCount <= PROBE_MAX_REDIRECTS; redirectCount++) {
    if (shouldCancel !== undefined && shouldCancel()) {
      throw new Error('PROBE_CANCELLED');
    }
    const remainingMs: number = deadlineMs - Date.now();
    if (remainingMs <= 0) {
      throw new Error('PROBE_TIMEOUT');
    }
    const request: http.HttpRequest = http.createHttp();
    let timer: number = -1;
    let destroyed: boolean = false;
    let rejectCancel: ((err: Error) => void) | undefined = undefined;
    const destroyOnce = (): void => {
      if (destroyed) return;
      destroyed = true;
      request.destroy();
    };
    const abortRequest = (): void => {
      destroyOnce();
      if (rejectCancel !== undefined) {
        rejectCancel(new Error('PROBE_CANCELLED'));
      }
    };
    SourceProbeService.registerActiveAbort(abortRequest);
    try {
      const timedOut: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
        (_resolve, reject): void => {
          timer = setTimeout((): void => reject(new Error('PROBE_TIMEOUT')), remainingMs);
        }
      );
      const cancelled: Promise<http.HttpResponse> = new Promise<http.HttpResponse>(
        (_resolve, reject): void => {
          rejectCancel = (err: Error): void => reject(err);
        }
      );
      const headers: Record<string, string> = {
        'User-Agent': DEFAULT_BROWSER_UA,
        'Accept': accept ?? 'application/json,text/xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8'
      };
      if (currentMethod === 'POST') {
        headers['Content-Type'] = 'application/json';
      }
      const reqOptions: http.HttpRequestOptions = {
        method: currentMethod === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
        header: headers as Object,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: remainingMs,
        readTimeout: remainingMs,
        maxRedirects: 0,
        maxLimit: PROBE_MAX_BYTES,
        usingCache: false,
        usingProxy: true
      };
      if (currentMethod === 'POST' && currentBody !== undefined) {
        reqOptions.extraData = currentBody;
      }
      if (shouldCancel !== undefined && shouldCancel()) {
        throw new Error('PROBE_CANCELLED');
      }
      const requestPromise: Promise<http.HttpResponse> = request.request(currentUrl, reqOptions);
      requestPromise.catch((): void => {});
      const response: http.HttpResponse = await Promise.race([requestPromise, timedOut, cancelled]);
      if (shouldCancel !== undefined && shouldCancel()) {
        throw new Error('PROBE_CANCELLED');
      }
      const statusCode: number = response.responseCode;
      if (isRedirectStatus(statusCode)) {
        const location: string | undefined = getHeaderIgnoreCase(response.header, 'location');
        if (location !== undefined && location.length > 0) {
          if (redirectCount >= PROBE_MAX_REDIRECTS) {
            return {
              statusCode,
              body: ''
            };
          }
          const resolvedNext: string = resolveRelativeHttpUrl(currentUrl, location);
          if (resolvedNext.length === 0) {
            throw new Error('PROBE_INVALID_URL');
          }
          currentUrl = validateProbeUrl(resolvedNext, allowHttp, allowPrivateHost);
          if (statusCode === 303) {
            currentMethod = 'GET';
            currentBody = undefined;
          }
          continue;
        }
      }
      return {
        statusCode,
        body: decodeProbeBody(response.result)
      };
    } finally {
      SourceProbeService.unregisterActiveAbort(abortRequest);
      if (timer >= 0) clearTimeout(timer);
      destroyOnce();
    }
  }
  throw new Error('PROBE_INVALID_URL');
}

async function probeWebSelector(
  rule: BtSourceRule,
  allowHttp: boolean,
  shouldCancel?: () => boolean
): Promise<SourceProbeResult> {
  const webRule: WebSelectorRuleConfig | undefined = rule.webRule;
  if (webRule === undefined) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: '无法连接', detailCode: 'error' };
  }
  if (isWebRuleHttpPlaintext(rule) && !allowHttp) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: 'HTTP 明文', detailCode: 'http-confirm' };
  }
  if (shouldCancel !== undefined && shouldCancel()) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: '已取消', detailCode: 'error' };
  }
  const keyword: string = pickProbeKeyword(rule);
  const req: WebSelectorSearchRequest | undefined = buildWebSelectorSearchRequest(webRule, keyword);
  if (req === undefined) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: '无法连接', detailCode: 'error' };
  }
  const startMs: number = Date.now();
  try {
    const html: string = await WebSelectorClient.fetchHtml(req.url, {
      method: req.method,
      body: req.body,
      headers: withDefaultReferer(req.headers, webRule.baseUrl),
      allowHttp,
      timeoutMs: PROBE_TIMEOUT_MS,
      shouldCancel,
      registerCancel: (cancel: () => void): (() => void) => {
        SourceProbeService.registerActiveAbort(cancel);
        return (): void => {
          SourceProbeService.unregisterActiveAbort(cancel);
        };
      }
    });
    const latencyMs: number = Math.max(0, Date.now() - startMs);
    if (shouldCancel !== undefined && shouldCancel()) {
      return { ruleId: rule.id, ok: false, latencyMs, statusLabel: '已取消', detailCode: 'error' };
    }
    const works = parseWebSearchHtml(html, webRule);
    if (works.length >= 1) {
      return {
        ruleId: rule.id,
        ok: true,
        latencyMs,
        statusLabel: `可用 · ${latencyMs}ms`,
        detailCode: 'ok',
        itemCount: works.length
      };
    }
    return {
      ruleId: rule.id,
      ok: false,
      latencyMs,
      statusLabel: `解析 0 条 · ${latencyMs}ms`,
      detailCode: 'empty',
      itemCount: 0
    };
  } catch (err) {
    return mapProbeError(rule.id, err as Object, Math.max(0, Date.now() - startMs));
  }
}

async function probeStremio(rule: BtSourceRule, shouldCancel?: () => boolean): Promise<SourceProbeResult> {
  const base: string = rule.searchUrl.trim().replace(/\/manifest\.json$/i, '').replace(/\/+$/, '');
  const manifestUrl: string = `${base}/manifest.json`;
  const startMs: number = Date.now();
  try {
    const res: RawProbeResponse = await probeHttpRequest(
      manifestUrl,
      'GET',
      undefined,
      'application/json,*/*;q=0.8',
      false,
      false,
      shouldCancel
    );
    const latencyMs: number = Math.max(0, Date.now() - startMs);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return {
        ruleId: rule.id,
        ok: false,
        latencyMs,
        statusLabel: `HTTP ${res.statusCode}`,
        detailCode: 'http',
        httpStatus: res.statusCode
      };
    }
    const parsedOrErr: Object | SourceProbeResult = parseJsonOrFail(rule.id, res.body, latencyMs);
    if (typeof (parsedOrErr as SourceProbeResult).statusLabel === 'string' &&
      typeof (parsedOrErr as SourceProbeResult).ruleId === 'string' &&
      typeof (parsedOrErr as SourceProbeResult).ok === 'boolean') {
      return parsedOrErr as SourceProbeResult;
    }
    const parsed: Object = parsedOrErr;
    const valid: boolean = parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed) &&
      (typeof (parsed as Record<string, Object>)['id'] === 'string' ||
        typeof (parsed as Record<string, Object>)['name'] === 'string');
    if (valid) {
      return { ruleId: rule.id, ok: true, latencyMs, statusLabel: `可用 · ${latencyMs}ms`, detailCode: 'ok' };
    }
    return { ruleId: rule.id, ok: false, latencyMs, statusLabel: `解析 0 条 · ${latencyMs}ms`, detailCode: 'empty' };
  } catch (err) {
    return mapProbeError(rule.id, err as Object, Math.max(0, Date.now() - startMs));
  }
}

async function probeRss(rule: BtSourceRule, shouldCancel?: () => boolean): Promise<SourceProbeResult> {
  const targetUrl: string | undefined = rule.latestUrl ?? buildRssSearchUrl(rule.searchUrl, 'a');
  if (targetUrl === undefined) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: '无法连接', detailCode: 'error' };
  }
  const startMs: number = Date.now();
  try {
    const res: RawProbeResponse = await probeHttpRequest(
      targetUrl,
      'GET',
      undefined,
      'application/rss+xml,application/atom+xml,application/xml,text/xml;q=0.9,*/*;q=0.8',
      false,
      false,
      shouldCancel
    );
    const latencyMs: number = Math.max(0, Date.now() - startMs);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return {
        ruleId: rule.id,
        ok: false,
        latencyMs,
        statusLabel: `HTTP ${res.statusCode}`,
        detailCode: 'http',
        httpStatus: res.statusCode
      };
    }
    const sample: string = res.body.slice(0, 8192);
    const isXml: boolean = /<rss\b|<feed\b|<channel\b|<item\b|<entry\b/i.test(sample);
    if (isXml) {
      return { ruleId: rule.id, ok: true, latencyMs, statusLabel: `可用 · ${latencyMs}ms`, detailCode: 'ok' };
    }
    return { ruleId: rule.id, ok: false, latencyMs, statusLabel: `解析 0 条 · ${latencyMs}ms`, detailCode: 'empty' };
  } catch (err) {
    return mapProbeError(rule.id, err as Object, Math.max(0, Date.now() - startMs));
  }
}

async function probeJson(rule: BtSourceRule, shouldCancel?: () => boolean): Promise<SourceProbeResult> {
  const isKnabenPost: boolean = rule.jsonAdapter === 'knaben' &&
    KNABEN_POST_URL_RE.test(rule.searchUrl) &&
    !rule.searchUrl.includes('{keyword}');
  const targetUrl: string | undefined = isKnabenPost
    ? rule.searchUrl
    : (rule.latestUrl ?? buildRssSearchUrl(rule.searchUrl, 'a'));
  if (targetUrl === undefined) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: '无法连接', detailCode: 'error' };
  }
  const startMs: number = Date.now();
  try {
    const res: RawProbeResponse = isKnabenPost
      ? await probeHttpRequest(
        targetUrl,
        'POST',
        JSON.stringify({ query: 'test', size: 1, order_by: 'date', order_direction: 'desc' }),
        'application/json,*/*;q=0.8',
        false,
        false,
        shouldCancel
      )
      : await probeHttpRequest(
        targetUrl,
        'GET',
        undefined,
        'application/json,*/*;q=0.8',
        false,
        false,
        shouldCancel
      );
    const latencyMs: number = Math.max(0, Date.now() - startMs);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return {
        ruleId: rule.id,
        ok: false,
        latencyMs,
        statusLabel: `HTTP ${res.statusCode}`,
        detailCode: 'http',
        httpStatus: res.statusCode
      };
    }
    const parsedOrErr: Object | SourceProbeResult = parseJsonOrFail(rule.id, res.body, latencyMs);
    if (typeof (parsedOrErr as SourceProbeResult).statusLabel === 'string' &&
      typeof (parsedOrErr as SourceProbeResult).ruleId === 'string' &&
      typeof (parsedOrErr as SourceProbeResult).ok === 'boolean') {
      return parsedOrErr as SourceProbeResult;
    }
    const parsed: Object = parsedOrErr;
    if (parsed !== null && typeof parsed === 'object') {
      return { ruleId: rule.id, ok: true, latencyMs, statusLabel: `可用 · ${latencyMs}ms`, detailCode: 'ok' };
    }
    return { ruleId: rule.id, ok: false, latencyMs, statusLabel: `解析 0 条 · ${latencyMs}ms`, detailCode: 'empty' };
  } catch (err) {
    return mapProbeError(rule.id, err as Object, Math.max(0, Date.now() - startMs));
  }
}

async function probeMacCms(
  rule: BtSourceRule,
  allowHttp: boolean,
  shouldCancel?: () => boolean
): Promise<SourceProbeResult> {
  const normalized: string | undefined = normalizeMacCmsApiUrl(rule.searchUrl);
  if (normalized === undefined) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: '配置无效', detailCode: 'error' };
  }
  const listUrl: string | undefined = buildMacCmsListUrl(normalized);
  if (listUrl === undefined) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: '地址无效', detailCode: 'error' };
  }
  if (listUrl.toLowerCase().startsWith('http://') && !allowHttp) {
    return { ruleId: rule.id, ok: false, latencyMs: 0, statusLabel: 'HTTP 明文', detailCode: 'http-confirm' };
  }
  const startMs: number = Date.now();
  try {
    const res: RawProbeResponse = await probeHttpRequest(
      listUrl,
      'GET',
      undefined,
      'application/json,text/plain,*/*;q=0.8',
      allowHttp,
      false,
      shouldCancel
    );
    const latencyMs: number = Math.max(0, Date.now() - startMs);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return {
        ruleId: rule.id,
        ok: false,
        latencyMs,
        statusLabel: `HTTP ${res.statusCode}`,
        detailCode: 'http',
        httpStatus: res.statusCode
      };
    }
    const parsedOrErr: Object | SourceProbeResult = parseJsonOrFail(rule.id, res.body, latencyMs);
    if (typeof (parsedOrErr as SourceProbeResult).statusLabel === 'string' &&
      typeof (parsedOrErr as SourceProbeResult).ruleId === 'string' &&
      typeof (parsedOrErr as SourceProbeResult).ok === 'boolean') {
      return parsedOrErr as SourceProbeResult;
    }
    const rec: Record<string, Object> = parsedOrErr as Record<string, Object>;
    const list: Object | undefined = rec['list'];
    if (Array.isArray(list)) {
      return {
        ruleId: rule.id,
        ok: true,
        latencyMs,
        statusLabel: `可用 · ${latencyMs}ms`,
        detailCode: 'ok',
        itemCount: list.length
      };
    }
    return { ruleId: rule.id, ok: false, latencyMs, statusLabel: '格式异常', detailCode: 'error' };
  } catch (err) {
    return mapProbeError(rule.id, err as Object, Math.max(0, Date.now() - startMs));
  }
}

export class SourceProbeService {
  private static readonly activeAborts: Set<() => void> = new Set<() => void>();

  static registerActiveAbort(abort: () => void): void {
    SourceProbeService.activeAborts.add(abort);
  }

  static unregisterActiveAbort(abort: () => void): void {
    SourceProbeService.activeAborts.delete(abort);
  }

  static cancelActiveProbes(): void {
    const aborts: Array<() => void> = Array.from(SourceProbeService.activeAborts);
    SourceProbeService.activeAborts.clear();
    for (let i: number = 0; i < aborts.length; i++) {
      aborts[i]();
    }
  }

  static probeRule(
    rule: BtSourceRule,
    allowHttp: boolean = false,
    shouldCancel?: () => boolean
  ): Promise<SourceProbeResult> {
    if (rule.factoryId === 'web-selector') {
      return probeWebSelector(rule, allowHttp, shouldCancel);
    }
    if (rule.factoryId === 'maccms') {
      return probeMacCms(rule, allowHttp, shouldCancel);
    }
    if (rule.factoryId === 'stremio') {
      return probeStremio(rule, shouldCancel);
    }
    if (rule.factoryId === 'rss') {
      return probeRss(rule, shouldCancel);
    }
    return probeJson(rule, shouldCancel);
  }

  static async probeRules(
    rules: ReadonlyArray<BtSourceRule>,
    onResult: (result: SourceProbeResult) => void,
    isCancelled: () => boolean,
    concurrency: number = 4
  ): Promise<void> {
    if (rules.length === 0 || isCancelled()) {
      return;
    }
    let cursor: number = 0;
    const workerCount: number = Math.min(Math.max(1, Math.floor(concurrency)), rules.length);
    const runWorker = async (): Promise<void> => {
      while (!isCancelled()) {
        const idx: number = cursor;
        cursor += 1;
        if (idx >= rules.length) {
          return;
        }
        const rule: BtSourceRule = rules[idx];
        const result: SourceProbeResult = await SourceProbeService.probeRule(rule, false, isCancelled);
        if (isCancelled()) {
          SourceProbeService.cancelActiveProbes();
          return;
        }
        onResult(result);
      }
    };
    const workers: Array<Promise<void>> = [];
    for (let i: number = 0; i < workerCount; i++) {
      workers.push(runWorker());
    }
    await Promise.all(workers);
  }
}
