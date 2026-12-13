import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { SubtitlePickerOutcome, TemporarySubtitlePicker } from '../player/TrackSubtitleModel';
import { fileNameOfUri } from './LocalSubtitleDiscovery';
import { beginDiagnosticCorrelation, recordDiagnostic } from '../diagnostics/DiagnosticLog';

/**
 * User-initiated subtitle picker boundary. The temporary URI exists only in
 * this stack frame and is immediately forwarded to the injected command port.
 */
export class DocumentViewSubtitlePicker implements TemporarySubtitlePicker {
  async pickAndForward(context: object, forward: (temporaryUri: string, fileName: string) => Promise<void>): Promise<SubtitlePickerOutcome> {
    beginDiagnosticCorrelation();
    recordDiagnostic({ level: 'info', category: 'picker', eventCode: 'PICKER_REQUEST', state: 'pending' });
    try {
      const abilityContext: common.UIAbilityContext = context as common.UIAbilityContext;
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = ['字幕文件|.srt,.ass,.ssa,.vtt'];
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(abilityContext);
      const selectedUris: Array<string> = await documentPicker.select(options);
      if (selectedUris.length === 0 || selectedUris[0].length === 0) {
        recordDiagnostic({ level: 'info', category: 'picker', eventCode: 'PICKER_CANCEL', state: 'cancelled' });
        return 'cancelled';
      }

      const temporaryUri: string = selectedUris[0];
      await forward(temporaryUri, fileNameOfUri(temporaryUri));
      recordDiagnostic({ level: 'info', category: 'picker', eventCode: 'PICKER_RESULT', state: 'success' });
      return 'forwarded';
    } catch (_) {
      recordDiagnostic({ level: 'warn', category: 'picker', eventCode: 'PICKER_ERROR', state: 'error' });
      return 'error';
    }
  }
}
