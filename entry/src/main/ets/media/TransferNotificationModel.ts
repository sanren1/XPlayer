import { formatSize } from '../data/MediaInfoModel.ts';
import { formatEta, formatRate } from './CopyRate.ts';

export type TransferSourceKind = 'copy' | 'bt';
export type TransferTaskPhase = 'preparing' | 'checking' | 'downloading' | 'copying' | 'saving';

export interface TransferSourceSnapshot {
  readonly kind: TransferSourceKind;
  readonly runningCount: number;
  readonly queuedCount: number;
  readonly title: string;
  readonly phase: TransferTaskPhase;
  readonly bytes: number;
  readonly total: number;
  readonly rateBps: number;
  readonly index?: number;
  readonly count?: number;
}

export interface TransferNotificationView {
  readonly title: string;
  readonly detail: string;
  readonly capsule: string;
  readonly percent: number;
  readonly totalActiveCount: number;
  readonly canCancelCopy: boolean;
}

function safeNonNegative(value: number): number {
  return Number.isFinite(value) && value > 0 ? value : 0;
}

function safeCount(value: number): number {
  return Number.isFinite(value) && value > 0 ? Math.floor(value) : 0;
}

function phaseTextForSingle(kind: TransferSourceKind, phase: TransferTaskPhase): string {
  switch (phase) {
    case 'checking': return '正在校验…';
    case 'saving': return '正在写入本地…';
    case 'downloading': return '正在下载…';
    case 'copying': return '正在复制…';
    case 'preparing': return kind === 'bt' ? '正在获取元数据…' : '正在准备…';
  }
}

function capsuleForSingle(kind: TransferSourceKind, phase: TransferTaskPhase): string {
  if (phase === 'checking') return '校验中';
  if (phase === 'saving') return '写入中';
  return kind === 'bt' ? '下载中' : '复制中';
}

function phaseSummaryForMultiple(active: ReadonlyArray<TransferSourceSnapshot>): string {
  let hasBt: boolean = false;
  let hasCopy: boolean = false;
  let allChecking: boolean = true;
  let allSaving: boolean = true;
  let allPreparing: boolean = true;
  for (let i: number = 0; i < active.length; i++) {
    const src: TransferSourceSnapshot = active[i];
    if (src.kind === 'bt') hasBt = true;
    else hasCopy = true;
    if (src.phase !== 'checking') allChecking = false;
    if (src.phase !== 'saving') allSaving = false;
    if (src.phase !== 'preparing') allPreparing = false;
  }
  if (allChecking) return '正在校验…';
  if (allSaving) return '正在写入本地…';
  if (allPreparing) return hasBt && !hasCopy ? '正在获取元数据…' : '正在准备…';
  if (hasBt && hasCopy) return '正在传输…';
  return hasBt ? '正在下载…' : '正在复制…';
}

/** Pure formatter for the unified BT + LAN transfer notification (Node-testable). */
export function formatTransferNotification(
  sources: ReadonlyArray<TransferSourceSnapshot>
): TransferNotificationView | undefined {
  const active: Array<TransferSourceSnapshot> = [];
  let totalRunning: number = 0;
  let totalQueued: number = 0;
  for (let i: number = 0; i < sources.length; i++) {
    const src: TransferSourceSnapshot = sources[i];
    const running: number = safeCount(src.runningCount);
    const queued: number = safeCount(src.queuedCount);
    if (running <= 0 && queued <= 0) continue;
    active.push(src);
    totalRunning += running;
    totalQueued += queued;
  }
  const totalActiveCount: number = totalRunning + totalQueued;
  if (totalActiveCount === 0) return undefined;

  if (totalActiveCount === 1) {
    const single: TransferSourceSnapshot = active[0];
    const fallbackTitle: string = single.kind === 'bt' ? 'BT 下载' : '复制到本地';
    const title: string = single.title.trim().length > 0 ? single.title : fallbackTitle;
    const capsule: string = capsuleForSingle(single.kind, single.phase);
    const bytes: number = safeNonNegative(single.bytes);
    const total: number = safeNonNegative(single.total);
    const rateBps: number = safeNonNegative(single.rateBps);
    const percent: number = total > 0 ? Math.min(99, Math.floor((bytes / total) * 100)) : 0;
    const rateText: string = formatRate(rateBps);
    const etaText: string = total > bytes ? formatEta(total - bytes, rateBps) : '';
    let detail: string;
    if (total > 0) {
      const parts: Array<string> = [`${percent}%`, `${formatSize(bytes)} / ${formatSize(total)}`];
      if (single.count !== undefined && single.count > 1 && single.index !== undefined && single.index > 0) {
        parts.push(`${Math.floor(single.index)}/${Math.floor(single.count)}`);
      }
      if (rateText !== '') parts.push(rateText);
      if (etaText !== '') parts.push(etaText);
      detail = parts.join(' · ');
    } else {
      const phaseText: string = phaseTextForSingle(single.kind, single.phase);
      detail = rateText !== '' ? `${phaseText} · ${rateText}` : phaseText;
    }
    return {
      title,
      detail,
      capsule,
      percent,
      totalActiveCount: 1,
      canCancelCopy: single.kind === 'copy'
    };
  }

  let totalBytes: number = 0;
  let totalSize: number = 0;
  let totalRateBps: number = 0;
  for (let i: number = 0; i < active.length; i++) {
    const src: TransferSourceSnapshot = active[i];
    totalBytes += safeNonNegative(src.bytes);
    totalSize += safeNonNegative(src.total);
    totalRateBps += safeNonNegative(src.rateBps);
  }
  const title: string = totalQueued > 0
    ? (totalRunning === 0 ? `等待传输 ${totalQueued} 项` : `正在传输 ${totalRunning} 项（等待 ${totalQueued} 项）`)
    : `正在传输 ${totalRunning} 项任务`;
  const percent: number = totalSize > 0 ? Math.min(99, Math.floor((totalBytes / totalSize) * 100)) : 0;
  const rateText: string = formatRate(totalRateBps);
  const etaText: string = totalSize > totalBytes ? formatEta(totalSize - totalBytes, totalRateBps) : '';
  let detail: string;
  if (totalSize > 0) {
    const parts: Array<string> = [`${percent}%`, `${formatSize(totalBytes)} / ${formatSize(totalSize)}`];
    if (rateText !== '') parts.push(rateText);
    if (etaText !== '') parts.push(etaText);
    detail = parts.join(' · ');
  } else {
    const summary: string = phaseSummaryForMultiple(active);
    detail = rateText !== '' ? `${summary} · ${rateText}` : summary;
  }
  return {
    title,
    detail,
    capsule: '传输中',
    percent,
    totalActiveCount,
    canCancelCopy: false
  };
}

/** Formats final notification text when all active transfer sources have finished. */
export function formatTransferResultText(copyResult?: string, btResult?: string): string {
  const c: string = copyResult !== undefined ? copyResult.trim() : '';
  const b: string = btResult !== undefined ? btResult.trim() : '';
  if (c.length > 0 && b.length > 0) {
    return c === b ? c : `${c} · ${b}`;
  }
  if (c.length > 0) return c;
  if (b.length > 0) return b;
  return '传输已结束';
}
