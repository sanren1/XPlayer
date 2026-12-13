import type { BusinessError } from '@kit.BasicServicesKit';
import { recordDiagnostic } from '../diagnostics/DiagnosticLogModel';
import type { DiagnosticReason } from '../diagnostics/DiagnosticLogModel';

// LAN discovery diagnostics: stage enum, success/error, numeric platform code and counts only. Never addresses, names or packets.
export function discoveryCode(error: Object): number | undefined {
  const code: number = (error as BusinessError).code;
  return Number.isSafeInteger(code) ? code : undefined;
}

export function recordDiscovery(reasonCode: DiagnosticReason, ok: boolean, platformCode?: number, quantity?: number,
  secondaryQuantity?: number): void {
  recordDiagnostic({
    level: ok ? 'info' : 'warn', category: 'network', protocol: 'smb', eventCode: ok ? 'NETWORK_RESULT' : 'NETWORK_ERROR',
    state: ok ? 'success' : 'error', reasonCode, platformCode, quantity, secondaryQuantity
  });
}
