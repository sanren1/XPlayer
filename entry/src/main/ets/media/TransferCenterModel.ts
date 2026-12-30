export interface CopyTransferView {
  readonly active: boolean;
  readonly name: string;
  readonly index: number;
  readonly count: number;
  readonly bytes: number;
  readonly total: number;
  readonly rateText: string;
  readonly etaText?: string;
  readonly cancelling: boolean;
  readonly paused?: boolean;
  readonly taskId?: string;
  readonly ownerKey?: string;
}

export const EMPTY_COPY_TRANSFER: CopyTransferView = {
  active: false, name: '', index: 0, count: 0, bytes: 0, total: 0, rateText: '', etaText: '', cancelling: false
};

export function isBtTransferActive(state: string): boolean {
  return state === 'queued' || state === 'downloading' || state === 'copying';
}

export function transferActiveCount(btActive: number, copy?: CopyTransferView): number {
  return btActive + (copy !== undefined && copy.active ? 1 : 0);
}

export function copyProgressText(copy: CopyTransferView): string {
  if (copy.cancelling) return '正在取消…';
  if (copy.paused === true) return '已暂停';
  if (copy.count === 0) return '正在准备…';
  const percent: string = copy.total > 0 ? `${Math.min(100, Math.floor(copy.bytes * 100 / copy.total))}%` : '正在复制';
  return [percent, `${copy.index}/${copy.count}`, copy.rateText, copy.etaText ?? ''].filter((part: string): boolean => part !== '').join(' · ');
}
