import { recordDiagnostic } from '../diagnostics/DiagnosticLogModel';

export type PosterMetricCode = 'POSTER_AGGREGATION' | 'POSTER_AGG_WORKER' | 'POSTER_BATCH_APPLY' | 'POSTER_QUEUE_PEAK';

/** Numbers only: milliseconds (or a queue length) and an item count. No names, paths or keys. */
export function recordPosterMetric(eventCode: PosterMetricCode, quantity: number, secondary: number): void {
  recordDiagnostic({ level: 'debug', category: 'page', eventCode, quantity, secondaryQuantity: secondary });
}
