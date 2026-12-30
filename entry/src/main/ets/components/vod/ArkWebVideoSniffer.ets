import { webview } from '@kit.ArkWeb';
import { recordDiagnostic } from '../../diagnostics/DiagnosticLog';
import { resolveRelativeHttpUrl } from '../../media/HtmlXPathCore';
import {
  classifySniffedMediaUrl,
  extractWrappedMediaUrl,
  isPrivateOrLoopbackHost,
  sanitizeVodHeaders,
  sanitizeVodStreamUrl
} from '../../media/VodModel';
import { DEFAULT_BROWSER_UA } from '../../media/WebSelectorClient';

export interface VodSniffRequest {
  readonly id: string;
  readonly pageUrl: string;
  readonly userAgent?: string;
  readonly referer?: string;
  readonly allowHttp?: boolean;
  readonly allowPrivateHost?: boolean;
  readonly timeoutMs?: number;
  readonly useLegacyParser?: boolean;
}

export interface VodSniffResult {
  readonly streamUrl: string;
  readonly headers?: Record<string, string>;
  readonly format: 'hls' | 'mp4' | 'other';
}

interface DomProbePayload {
  media?: string;
  iframes?: Array<string>;
}

interface PendingJsCandidate {
  readonly url: string;
  readonly format: 'hls' | 'mp4' | 'other';
  readonly pageUrl: string;
  readonly epoch: number;
}

function sniffFormatPriority(format: 'hls' | 'mp4' | 'other'): number {
  if (format === 'hls') return 3;
  if (format === 'mp4') return 2;
  return 1;
}

const DEFAULT_SNIFF_TIMEOUT_MS: number = 15000;
const DOM_FALLBACK_DELAY_MS: number = 1500;
const DOM_RETRY_DELAYS_MS: ReadonlyArray<number> = [DOM_FALLBACK_DELAY_MS, 3500, 6500];
const DOM_BACKUP_DELAY_MS: number = 4500;
const JS_REPORT_DEFER_MS: number = 150;
const MAX_IFRAME_DEPTH: number = 2;
const AD_IFRAME_RE: RegExp = /(?:doubleclick|googlesyndication|googleads|cnzz|hm\.baidu|analytics|tongji|stat\.|popad|banner|comment|disqus)/i;
const PLAYER_IFRAME_RE: RegExp = /(?:player|play|dp|m3u8|jx|embed|vod|video|stream|iframe)/i;

const SNIFF_INIT_SCRIPT: string = `(function(){if(window.__xplayerHooked){return;}window.__xplayerHooked=true;var mediaRe=/(?:\.(?:m3u8|mp4|flv|mkv|webm|mov|m4s|mpd)(?:[?#&]|$)|m3u8|mp4|hls|manifest|playlist|player|video|vod|stream|url=|src=|play=|vid=)/i;function report(u){try{if(typeof u==='string'&&u.length>0&&mediaRe.test(u)&&window.__xplayerSniff&&typeof window.__xplayerSniff.report==='function'){window.__xplayerSniff.report(u);}}catch(e){}}try{if(typeof window.fetch==='function'){var origFetch=window.fetch;window.fetch=function(input,init){try{var u=typeof input==='string'?input:(input&&typeof input.url==='string'?input.url:'');if(u){report(u);}}catch(e){}return origFetch.apply(this,arguments);};}}catch(e){}try{if(window.XMLHttpRequest&&window.XMLHttpRequest.prototype){var origOpen=window.XMLHttpRequest.prototype.open;window.XMLHttpRequest.prototype.open=function(method,url){try{if(typeof url==='string'){report(url);}else if(url&&typeof url.toString==='function'){report(url.toString());}}catch(e){}return origOpen.apply(this,arguments);};}}catch(e){}try{var desc=Object.getOwnPropertyDescriptor(window.HTMLMediaElement.prototype,'src');if(desc&&typeof desc.set==='function'){Object.defineProperty(window.HTMLMediaElement.prototype,'src',{configurable:true,enumerable:desc.enumerable,get:desc.get,set:function(val){try{if(typeof val==='string'){report(val);}}catch(e){}return desc.set.call(this,val);}});}}catch(e){}})();`;

const DOM_PROBE_SCRIPT: string = `(function(){var media='';var iframes=[];function isGoodUrl(u){return typeof u==='string'&&u.trim().length>0&&u.trim().toLowerCase().indexOf('blob:')!==0;}function decodeMacUrl(u,enc){if(typeof u!=='string'||!u){return '';}try{if(enc===1){return unescape(u);}if(enc===2){return unescape(atob(u));}}catch(e){}return u;}function checkPlayerObj(obj){if(!obj||typeof obj!=='object'){return '';}var enc=Number(obj.encrypt||0);var raw=obj.url||obj.play_url||obj.vurl||'';var dec=decodeMacUrl(raw,enc);if(isGoodUrl(dec)){return dec.trim();}var next=obj.url_next||'';if(isGoodUrl(next)){return '';}return '';}function scanDoc(doc){if(!doc){return '';}try{var vs=doc.querySelectorAll('video');for(var i=0;i<vs.length;i++){var v=vs[i];var c=v.currentSrc||v.getAttribute('src')||'';if(isGoodUrl(c)){return c.trim();}var ss=v.querySelectorAll('source');for(var j=0;j<ss.length;j++){var s=ss[j].getAttribute('src')||'';if(isGoodUrl(s)){return s.trim();}}try{v.muted=true;var p=v.play();if(p&&typeof p.catch==='function'){p.catch(function(){});}}catch(e){}}var os=doc.querySelectorAll('source');for(var k=0;k<os.length;k++){var u=os[k].getAttribute('src')||'';if(isGoodUrl(u)){return u.trim();}}}catch(e){}return '';}try{media=scanDoc(document);if(!media){media=checkPlayerObj(window.player_aaaa)||checkPlayerObj(window.player_data)||'';}var frames=document.querySelectorAll('iframe');var scored=[];for(var f=0;f<frames.length;f++){var fr=frames[f];if(!media){try{if(fr.contentDocument){media=scanDoc(fr.contentDocument);}}catch(e){}}var fsrc=fr.getAttribute('src')||fr.getAttribute('data-src')||'';if(!fsrc||fsrc==='about:blank'){continue;}var lower=fsrc.toLowerCase();if(lower.indexOf('javascript:')===0||lower.indexOf('data:')===0||lower.indexOf('blob:')===0){continue;}var rect={width:0,height:0};try{rect=fr.getBoundingClientRect();}catch(e){}var area=(rect.width||0)*(rect.height||0);var score=area;if(/(player|play|dp|m3u8|jx|embed|vod|video|stream)/i.test(lower)){score+=1000000;}scored.push({src:fsrc,score:score});}scored.sort(function(a,b){return b.score-a.score;});for(var m=0;m<scored.length&&m<5;m++){iframes.push(scored[m].src);}}catch(e){}return JSON.stringify({media:media,iframes:iframes});})();`;

class SniffJsBridge {
  private readonly onReport: (rawUrl: string) => void;

  constructor(onReport: (rawUrl: string) => void) {
    this.onReport = onReport;
  }

  report(rawUrl: string): void {
    this.onReport(rawUrl);
  }
}

@Component
export struct ArkWebVideoSniffer {
  @Prop @Watch('onRequestChanged') request: VodSniffRequest | undefined = undefined;
  onResolved: (requestId: string, result: VodSniffResult) => void = () => {};
  onError: (requestId: string, code: string) => void = () => {};

  private controller: webview.WebviewController = new webview.WebviewController();
  private timeoutTimer: number = -1;
  private domTimers: Array<number> = [];
  private backupDomTimer: number = -1;
  private jsReportTimer: number = -1;
  private settledId: string = '';
  private activeId: string = '';
  private disposed: boolean = false;
  private currentPageUrl: string = '';
  private navigationEpoch: number = 0;
  private iframeDepth: number = 0;
  private visitedUrls: Set<string> = new Set<string>();
  private pendingIframes: Array<string> = [];
  private pendingJsCandidate: PendingJsCandidate | undefined = undefined;
  private wrappedFallback: VodSniffResult | undefined = undefined;
  private sawBlockedHttp: boolean = false;
  private readonly sniffBridge: SniffJsBridge = new SniffJsBridge((rawUrl: string): void => {
    const req: VodSniffRequest | undefined = this.request;
    if (req !== undefined) {
      this.scheduleDeferredJsMatch(req, rawUrl);
    }
  });

  aboutToAppear(): void {
    this.disposed = false;
    this.onRequestChanged();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.clearTimers();
    this.stopController();
  }

  private clearDomTimers(): void {
    for (let i: number = 0; i < this.domTimers.length; i++) {
      clearTimeout(this.domTimers[i]);
    }
    this.domTimers = [];
    if (this.backupDomTimer >= 0) {
      clearTimeout(this.backupDomTimer);
      this.backupDomTimer = -1;
    }
  }

  private clearTimers(): void {
    if (this.timeoutTimer >= 0) {
      clearTimeout(this.timeoutTimer);
      this.timeoutTimer = -1;
    }
    if (this.jsReportTimer >= 0) {
      clearTimeout(this.jsReportTimer);
      this.jsReportTimer = -1;
    }
    this.clearDomTimers();
  }

  private stopController(): void {
    try {
      this.controller.stop();
    } catch (_) {
      // Controller may not be attached yet or already destroyed.
    }
    try {
      this.controller.deleteJavaScriptRegister('__xplayerSniff');
    } catch (_) {
      // Proxy may not be registered yet or controller already destroyed.
    }
  }

  private resetPerRequestState(): void {
    this.navigationEpoch += 1;
    this.currentPageUrl = '';
    this.iframeDepth = 0;
    this.visitedUrls.clear();
    this.pendingIframes = [];
    this.pendingJsCandidate = undefined;
    this.wrappedFallback = undefined;
    this.sawBlockedHttp = false;
  }

  private onRequestChanged(): void {
    const req: VodSniffRequest | undefined = this.request;
    if (req !== undefined && this.activeId === req.id) {
      return;
    }
    this.clearTimers();
    this.stopController();
    this.resetPerRequestState();
    if (req === undefined) {
      this.activeId = '';
      this.settledId = '';
      return;
    }
    this.controller = new webview.WebviewController();
    this.activeId = req.id;
    this.settledId = '';
    const trimmedUrl: string = req.pageUrl.trim();
    const lowerUrl: string = trimmedUrl.toLowerCase();
    if (!lowerUrl.startsWith('https://') && !lowerUrl.startsWith('http://')) {
      this.failRequest(req.id, 'VOD_SNIFF_INVALID_URL');
      return;
    }
    if (lowerUrl.startsWith('http://') && req.allowHttp !== true) {
      this.failRequest(req.id, 'VOD_HTTP_CONFIRM_REQUIRED');
      return;
    }
    if (req.allowPrivateHost !== true && isPrivateOrLoopbackHost(trimmedUrl)) {
      this.failRequest(req.id, 'VOD_SNIFF_INVALID_URL');
      return;
    }
    this.currentPageUrl = trimmedUrl;
    this.visitedUrls.add(lowerUrl);
    recordDiagnostic({
      level: 'info',
      category: 'network',
      eventCode: 'NETWORK_REQUEST',
      state: 'pending',
      reasonCode: 'vod-sniff'
    });
    const timeoutMs: number = req.timeoutMs !== undefined && req.timeoutMs > 0
      ? Math.floor(req.timeoutMs)
      : DEFAULT_SNIFF_TIMEOUT_MS;
    this.timeoutTimer = setTimeout((): void => {
      this.timeoutTimer = -1;
      if (this.wrappedFallback !== undefined) {
        this.resolveHit(req.id, this.wrappedFallback);
        return;
      }
      this.failRequest(req.id, this.sawBlockedHttp ? 'VOD_HTTP_CONFIRM_REQUIRED' : 'VOD_SNIFF_TIMEOUT');
    }, timeoutMs);
  }

  private resolveHit(requestId: string, result: VodSniffResult): void {
    if (this.disposed || this.activeId !== requestId || this.settledId === requestId) return;
    this.settledId = requestId;
    this.clearTimers();
    setTimeout((): void => {
      this.stopController();
      if (this.disposed || this.activeId !== requestId || this.settledId !== requestId) return;
      recordDiagnostic({
        level: 'info',
        category: 'network',
        eventCode: 'NETWORK_RESULT',
        state: 'success',
        reasonCode: 'vod-sniff'
      });
      this.onResolved(requestId, result);
    }, 0);
  }

  private failRequest(requestId: string, code: string): void {
    if (this.disposed || this.activeId !== requestId || this.settledId === requestId) return;
    this.settledId = requestId;
    this.clearTimers();
    setTimeout((): void => {
      this.stopController();
      if (this.disposed || this.activeId !== requestId || this.settledId !== requestId) return;
      recordDiagnostic({
        level: 'warn',
        category: 'network',
        eventCode: 'NETWORK_ERROR',
        state: 'error',
        reasonCode: 'vod-sniff'
      });
      this.onError(requestId, code);
    }, 0);
  }

  private effectiveUserAgent(req: VodSniffRequest): string {
    const custom: string = req.userAgent !== undefined ? req.userAgent.trim() : '';
    return custom.length > 0 ? custom : DEFAULT_BROWSER_UA;
  }

  private mergeHeaders(
    req: VodSniffRequest,
    rawHeaderList: Array<Header> | undefined,
    fallbackRefererUrl?: string
  ): Record<string, string> | undefined {
    const merged: Record<string, string> = {};
    if (rawHeaderList !== undefined) {
      for (let i: number = 0; i < rawHeaderList.length; i++) {
        const entry: Header = rawHeaderList[i];
        if (entry.headerKey.length > 0 && entry.headerValue.length > 0) {
          merged[entry.headerKey] = entry.headerValue;
        }
      }
    }
    const hasReferer: boolean = Object.keys(merged).some(
      (k: string): boolean => k.trim().toLowerCase() === 'referer'
    );
    if (!hasReferer) {
      const fallbackReferer: string = fallbackRefererUrl !== undefined && fallbackRefererUrl.trim().length > 0
        ? fallbackRefererUrl.trim()
        : (req.referer !== undefined && req.referer.trim().length > 0
          ? req.referer.trim()
          : req.pageUrl.trim());
      merged['Referer'] = fallbackReferer;
    }
    const hasUserAgent: boolean = Object.keys(merged).some(
      (k: string): boolean => k.trim().toLowerCase() === 'user-agent'
    );
    if (!hasUserAgent) {
      merged['User-Agent'] = this.effectiveUserAgent(req);
    }
    return sanitizeVodHeaders(merged);
  }

  private recordWrappedFallback(
    req: VodSniffRequest,
    rawUrl: string,
    rawHeaderList?: Array<Header>
  ): void {
    const innerUrl: string | undefined = extractWrappedMediaUrl(rawUrl);
    if (innerUrl === undefined) return;
    const innerFormat: 'hls' | 'mp4' | 'other' | undefined = classifySniffedMediaUrl(innerUrl);
    if (innerFormat === undefined) return;
    if (innerUrl.toLowerCase().startsWith('http://') && req.allowHttp !== true) {
      this.sawBlockedHttp = true;
      return;
    }
    const validInner: string | undefined = sanitizeVodStreamUrl(
      innerUrl,
      req.allowHttp === true,
      req.allowPrivateHost === true
    );
    if (validInner === undefined) return;
    const headers: Record<string, string> | undefined = this.mergeHeaders(req, rawHeaderList, rawUrl);
    this.wrappedFallback = { streamUrl: validInner, headers, format: innerFormat };
  }

  private scheduleDeferredJsMatch(req: VodSniffRequest, rawUrl: string): void {
    if (this.disposed || this.activeId !== req.id || this.settledId === req.id) return;
    const capturePageUrl: string = this.currentPageUrl || req.pageUrl;
    const captureEpoch: number = this.navigationEpoch;
    const candidateUrl: string = resolveRelativeHttpUrl(capturePageUrl, rawUrl);
    if (candidateUrl.length === 0) return;
    const format: 'hls' | 'mp4' | 'other' | undefined = classifySniffedMediaUrl(candidateUrl);
    if (format === undefined) {
      this.recordWrappedFallback(req, candidateUrl);
      return;
    }
    if (candidateUrl.toLowerCase().startsWith('http://') && req.allowHttp !== true) {
      this.sawBlockedHttp = true;
      return;
    }
    const validUrl: string | undefined = sanitizeVodStreamUrl(
      candidateUrl,
      req.allowHttp === true,
      req.allowPrivateHost === true
    );
    if (validUrl === undefined) return;
    const existing: PendingJsCandidate | undefined = this.pendingJsCandidate;
    if (existing === undefined || existing.epoch !== captureEpoch ||
      sniffFormatPriority(format) > sniffFormatPriority(existing.format)) {
      this.pendingJsCandidate = {
        url: candidateUrl,
        format,
        pageUrl: capturePageUrl,
        epoch: captureEpoch
      };
    }
    if (this.jsReportTimer >= 0) return;
    const reqId: string = req.id;
    this.jsReportTimer = setTimeout((): void => {
      this.jsReportTimer = -1;
      const pending: PendingJsCandidate | undefined = this.pendingJsCandidate;
      this.pendingJsCandidate = undefined;
      if (this.disposed || this.activeId !== reqId || this.settledId === reqId) return;
      if (pending === undefined || pending.epoch !== this.navigationEpoch) return;
      const currentReq: VodSniffRequest | undefined = this.request;
      if (currentReq === undefined || currentReq.id !== reqId) return;
      this.tryMatchCandidateUrl(currentReq, pending.url, undefined, pending.pageUrl);
    }, JS_REPORT_DEFER_MS);
  }

  private tryMatchCandidateUrl(
    req: VodSniffRequest,
    rawUrl: string,
    rawHeaderList?: Array<Header>,
    overridePageUrl?: string
  ): void {
    if (this.disposed || this.activeId !== req.id || this.settledId === req.id) return;
    const baseUrl: string = overridePageUrl !== undefined && overridePageUrl.trim().length > 0
      ? overridePageUrl.trim()
      : (this.currentPageUrl || req.pageUrl);
    const candidateUrl: string = resolveRelativeHttpUrl(baseUrl, rawUrl);
    if (candidateUrl.length === 0) return;
    const format: 'hls' | 'mp4' | 'other' | undefined = classifySniffedMediaUrl(candidateUrl);
    if (format === undefined) {
      this.recordWrappedFallback(req, candidateUrl, rawHeaderList);
      return;
    }
    if (candidateUrl.toLowerCase().startsWith('http://') && req.allowHttp !== true) {
      this.sawBlockedHttp = true;
      return;
    }
    const validUrl: string | undefined = sanitizeVodStreamUrl(
      candidateUrl,
      req.allowHttp === true,
      req.allowPrivateHost === true
    );
    if (validUrl === undefined) return;
    const headers: Record<string, string> | undefined = this.mergeHeaders(req, rawHeaderList, baseUrl);
    this.resolveHit(req.id, { streamUrl: validUrl, headers, format });
  }

  private loadWithHeaderFallback(req: VodSniffRequest, targetUrl: string, refererUrl?: string): void {
    const cleanedRef: Record<string, string> | undefined = refererUrl !== undefined && refererUrl.trim().length > 0
      ? sanitizeVodHeaders({ 'Referer': refererUrl.trim() })
      : undefined;
    const loadHeaders: Array<webview.WebHeader> = [];
    if (cleanedRef !== undefined && cleanedRef['Referer'] !== undefined) {
      loadHeaders.push({ headerKey: 'Referer', headerValue: cleanedRef['Referer'] });
    }
    try {
      if (loadHeaders.length > 0) {
        this.controller.loadUrl(targetUrl, loadHeaders);
      } else {
        this.controller.loadUrl(targetUrl);
      }
      this.scheduleBackupDomProbe(req);
    } catch (_) {
      try {
        this.controller.loadUrl(targetUrl);
        this.scheduleBackupDomProbe(req);
      } catch (_) {
        if (this.wrappedFallback !== undefined) {
          this.resolveHit(req.id, this.wrappedFallback);
        } else {
          this.failRequest(req.id, 'VOD_SNIFF_LOAD_FAILED');
        }
      }
    }
  }

  private tryNavigateNextIframe(req: VodSniffRequest): boolean {
    if (this.disposed || this.activeId !== req.id || this.settledId === req.id) return false;
    if (this.iframeDepth >= MAX_IFRAME_DEPTH) return false;
    while (this.pendingIframes.length > 0) {
      const candidate: string = this.pendingIframes.shift() as string;
      const lower: string = candidate.toLowerCase();
      if (this.visitedUrls.has(lower)) continue;
      if (lower.startsWith('http://') && req.allowHttp !== true) {
        this.sawBlockedHttp = true;
        continue;
      }
      if (!lower.startsWith('https://') && !lower.startsWith('http://')) continue;
      if (req.allowPrivateHost !== true && isPrivateOrLoopbackHost(candidate)) continue;
      const prevUrl: string = this.currentPageUrl || req.pageUrl;
      this.visitedUrls.add(lower);
      this.iframeDepth += 1;
      this.navigationEpoch += 1;
      this.pendingJsCandidate = undefined;
      if (this.jsReportTimer >= 0) {
        clearTimeout(this.jsReportTimer);
        this.jsReportTimer = -1;
      }
      this.currentPageUrl = candidate;
      this.clearDomTimers();
      this.loadWithHeaderFallback(req, candidate, prevUrl);
      return true;
    }
    return false;
  }

  private runDomProbe(req: VodSniffRequest, allowIframeNavigate: boolean, epoch: number): void {
    if (this.disposed || this.activeId !== req.id || this.settledId === req.id) return;
    if (this.navigationEpoch !== epoch) return;
    const probePageUrl: string = this.currentPageUrl || req.pageUrl;
    try {
      this.controller.runJavaScript(DOM_PROBE_SCRIPT)
        .then((rawResult: string): void => {
          if (this.disposed || this.activeId !== req.id || this.settledId === req.id) return;
          if (this.navigationEpoch !== epoch) return;
          let payload: DomProbePayload | undefined = undefined;
          let current: Object = rawResult as Object;
          for (let pass: number = 0; pass < 2; pass++) {
            if (typeof current === 'string') {
              const trimmed: string = current.trim();
              if (trimmed.length === 0) break;
              try {
                current = JSON.parse(trimmed) as Object;
              } catch (_) {
                if (trimmed.startsWith('http://') || trimmed.startsWith('https://') || trimmed.startsWith('//')) {
                  this.tryMatchCandidateUrl(req, trimmed, undefined, probePageUrl);
                }
                return;
              }
            }
          }
          if (current !== null && typeof current === 'object') {
            payload = current as DomProbePayload;
          }
          if (payload === undefined) return;
          if (typeof payload.media === 'string' && payload.media.trim().length > 0 &&
            !payload.media.trim().toLowerCase().startsWith('blob:')) {
            this.tryMatchCandidateUrl(req, payload.media, undefined, probePageUrl);
            if (this.settledId === req.id) return;
          }
          if (this.iframeDepth < MAX_IFRAME_DEPTH && Array.isArray(payload.iframes)) {
            for (let i: number = 0; i < payload.iframes.length; i++) {
              const rawFrame: string = payload.iframes[i];
              if (typeof rawFrame !== 'string' || rawFrame.trim().length === 0) continue;
              const resolved: string = resolveRelativeHttpUrl(probePageUrl, rawFrame);
              if (resolved.length === 0) continue;
              const lower: string = resolved.toLowerCase();
              if (AD_IFRAME_RE.test(lower)) continue;
              if (this.visitedUrls.has(lower)) continue;
              if (this.pendingIframes.indexOf(resolved) >= 0) continue;
              if (req.useLegacyParser === true || PLAYER_IFRAME_RE.test(lower) || i === 0) {
                this.pendingIframes.push(resolved);
              }
            }
          }
          if (allowIframeNavigate && this.pendingIframes.length > 0 && this.wrappedFallback === undefined) {
            this.tryNavigateNextIframe(req);
          } else if (allowIframeNavigate && this.wrappedFallback !== undefined) {
            this.resolveHit(req.id, this.wrappedFallback);
          }
        })
        .catch((): void => {});
    } catch (_) {
      // Ignore script errors while page is tearing down.
    }
  }

  private scheduleBackupDomProbe(req: VodSniffRequest): void {
    if (this.backupDomTimer >= 0) {
      clearTimeout(this.backupDomTimer);
    }
    const epoch: number = this.navigationEpoch;
    this.backupDomTimer = setTimeout((): void => {
      this.backupDomTimer = -1;
      this.runDomProbe(req, true, epoch);
    }, DOM_BACKUP_DELAY_MS);
  }

  private scheduleDomFallback(req: VodSniffRequest): void {
    this.clearDomTimers();
    const epoch: number = this.navigationEpoch;
    for (let i: number = 0; i < DOM_RETRY_DELAYS_MS.length; i++) {
      const delay: number = DOM_RETRY_DELAYS_MS[i];
      const allowNav: boolean = i === 0 || i === DOM_RETRY_DELAYS_MS.length - 1;
      const timer: number = setTimeout((): void => {
        this.runDomProbe(req, allowNav, epoch);
      }, delay);
      this.domTimers.push(timer);
    }
  }

  build() {
    Stack() {
      if (this.request !== undefined) {
        ForEach([this.request.id], (reqId: string) => {
          Web({
            src: '',
            controller: this.controller,
            incognitoMode: true
          })
            .width(360)
            .height(200)
            .opacity(0)
            .hitTestBehavior(HitTestMode.None)
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .databaseAccess(true)
            .imageAccess(false)
            .onlineImageAccess(false)
            .mixedMode(this.request?.allowHttp === true ? MixedMode.All : MixedMode.None)
            .mediaPlayGestureAccess(false)
            .javaScriptProxy({
              object: this.sniffBridge,
              name: '__xplayerSniff',
              methodList: ['report'],
              controller: this.controller
            })
            .runJavaScriptOnDocumentStart([
              { script: SNIFF_INIT_SCRIPT, scriptRules: ['*'] }
            ])
            .onControllerAttached((): void => {
              const req: VodSniffRequest | undefined = this.request;
              if (req === undefined || req.id !== reqId || this.settledId === req.id || this.disposed) return;
              try {
                this.controller.setAudioMuted(true);
              } catch (_) {
                recordDiagnostic({
                  level: 'warn',
                  category: 'network',
                  eventCode: 'NETWORK_ERROR',
                  state: 'error',
                  reasonCode: 'vod-sniff-mute'
                });
              }
              try {
                this.controller.setCustomUserAgent(this.effectiveUserAgent(req));
              } catch (_) {}
              this.loadWithHeaderFallback(req, req.pageUrl, req.referer);
            })
            .onLoadIntercept((event: OnLoadInterceptEvent): boolean => {
              const req: VodSniffRequest | undefined = this.request;
              if (req === undefined || req.id !== reqId || this.settledId === req.id) return true;
              const url: string = event.data.getRequestUrl().trim();
              const lower: string = url.toLowerCase();
              if (lower === 'about:blank' || lower.startsWith('blob:') || lower.startsWith('data:')) {
                return false;
              }
              if (!lower.startsWith('https://') && !lower.startsWith('http://')) {
                return true;
              }
              if (lower.startsWith('http://') && req.allowHttp !== true) {
                this.sawBlockedHttp = true;
                return true;
              }
              if (req.allowPrivateHost !== true && isPrivateOrLoopbackHost(url)) {
                return true;
              }
              return false;
            })
            .onInterceptRequest((event: OnInterceptRequestEvent): WebResourceResponse => {
              const req: VodSniffRequest | undefined = this.request;
              if (req !== undefined && req.id === reqId && this.settledId !== req.id) {
                const url: string = event.request.getRequestUrl();
                const headers: Array<Header> = event.request.getRequestHeader();
                this.tryMatchCandidateUrl(req, url, headers);
              }
              return null as ESObject;
            })
            .onResourceLoad((event: OnResourceLoadEvent): void => {
              const req: VodSniffRequest | undefined = this.request;
              if (req !== undefined && req.id === reqId && this.settledId !== req.id) {
                this.tryMatchCandidateUrl(req, event.url);
              }
            })
            .onErrorReceive((event: OnErrorReceiveEvent): void => {
              const req: VodSniffRequest | undefined = this.request;
              if (req === undefined || req.id !== reqId || this.settledId === req.id) return;
              if (!event.request.isMainFrame()) return;
              const errCode: number = event.error.getErrorCode();
              if (errCode === -3) return;
              if (errCode === -1) {
                if (this.sawBlockedHttp && this.iframeDepth === 0) {
                  this.failRequest(req.id, 'VOD_HTTP_CONFIRM_REQUIRED');
                }
                return;
              }
              if (this.wrappedFallback !== undefined) {
                this.resolveHit(req.id, this.wrappedFallback);
                return;
              }
              if (this.iframeDepth > 0 && this.tryNavigateNextIframe(req)) {
                return;
              }
              this.failRequest(
                req.id,
                this.sawBlockedHttp ? 'VOD_HTTP_CONFIRM_REQUIRED' : 'VOD_SNIFF_LOAD_FAILED'
              );
            })
            .onPageEnd((): void => {
              const req: VodSniffRequest | undefined = this.request;
              if (req === undefined || req.id !== reqId || this.settledId === req.id) return;
              this.scheduleDomFallback(req);
            });
        }, (reqId: string): string => reqId)
      }
    }
    .width(360)
    .height(200)
    .position({ x: -1000, y: -1000 })
    .opacity(0)
    .hitTestBehavior(HitTestMode.None)
  }
}
