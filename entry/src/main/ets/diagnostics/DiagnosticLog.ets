import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  beginDiagnosticCorrelation,
  beginDiagnosticSession,
  clearDiagnosticEvents,
  currentDiagnosticCorrelationId,
  DiagnosticEvent,
  DiagnosticEventInput,
  recentDiagnosticEvents,
  recordDiagnostic,
  setDiagnosticWriter
} from './DiagnosticLogModel';

const DIAGNOSTIC_DOMAIN: number = 0xD026;
const DIAGNOSTIC_TAG: string = 'XPlayerDiag';
const NO_TEXT: string = 'none';

function text(value: string | undefined): string {
  return value ?? NO_TEXT;
}

function number(value: number | undefined): number {
  return value ?? -1;
}

function writeToHiLog(event: DiagnosticEvent): void {
  const format: string = 'event=%{public}s code=%{public}s correlation=%{public}s session=%{public}s ' +
    'generation=%{public}d engine=%{public}s protocol=%{public}s state=%{public}s platformCode=%{public}d ' +
    'quantity=%{public}d secondaryQuantity=%{public}d measurement=%{public}s reason=%{public}s';
  const args: Array<Object> = [event.category, event.eventCode, event.correlationId, event.sessionId,
    number(event.controllerGeneration), text(event.engine), text(event.protocol), text(event.state),
    number(event.platformCode), number(event.quantity), number(event.secondaryQuantity),
    text(event.measurement), text(event.reasonCode)];
  if (event.level === 'error') hilog.error(DIAGNOSTIC_DOMAIN, DIAGNOSTIC_TAG, format, ...args);
  else if (event.level === 'warn') hilog.warn(DIAGNOSTIC_DOMAIN, DIAGNOSTIC_TAG, format, ...args);
  else if (event.level === 'debug') hilog.debug(DIAGNOSTIC_DOMAIN, DIAGNOSTIC_TAG, format, ...args);
  else hilog.info(DIAGNOSTIC_DOMAIN, DIAGNOSTIC_TAG, format, ...args);
}

setDiagnosticWriter(writeToHiLog);

export {
  beginDiagnosticCorrelation,
  beginDiagnosticSession,
  clearDiagnosticEvents,
  currentDiagnosticCorrelationId,
  DiagnosticEvent,
  DiagnosticEventInput,
  recentDiagnosticEvents,
  recordDiagnostic
};
