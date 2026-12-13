import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { VIDEO_SUFFIXES } from './LocalFolderRepository';
import { beginDiagnosticCorrelation, recordDiagnostic } from '../diagnostics/DiagnosticLog';

/** Narrow platform boundary for a user-initiated video selection. */
export interface MediaPickerAdapter {
  pickOneVideo(context: common.UIAbilityContext): Promise<string | undefined>;
}

export class DocumentViewPickerAdapter implements MediaPickerAdapter {
  async pickOneVideo(context: common.UIAbilityContext): Promise<string | undefined> {
    beginDiagnosticCorrelation();
    recordDiagnostic({ level: 'info', category: 'picker', eventCode: 'PICKER_REQUEST', state: 'pending' });
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['Video|' + VIDEO_SUFFIXES.join(',')];
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    try {
      const uris: Array<string> = await documentPicker.select(options);
      if (uris.length === 0 || uris[0].length === 0) {
        recordDiagnostic({ level: 'info', category: 'picker', eventCode: 'PICKER_CANCEL', state: 'cancelled' });
        return undefined;
      }
      recordDiagnostic({ level: 'info', category: 'picker', eventCode: 'PICKER_RESULT', state: 'success' });
      return uris[0];
    } catch (_) {
      recordDiagnostic({ level: 'warn', category: 'picker', eventCode: 'PICKER_ERROR', state: 'error' });
      throw new Error('VIDEO_PICKER_FAILED');
    }
  }
}
