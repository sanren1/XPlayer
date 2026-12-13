import { common } from '@kit.AbilityKit';
import fs from '@ohos.file.fs';
import { Anime4kPreset } from '../data/PreferencesModel';
import { anime4kShadersForPreset, joinMpvShaderList } from './Anime4kShaderManager';

/** Extracts bundled Anime4K v4 MIT GLSL shaders from rawfile into app cacheDir for libmpv. */
export class Anime4kShaderFiles {
  private readonly context: common.UIAbilityContext;
  private extractedDir: string | undefined = undefined;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async resolveShaderPaths(preset: Anime4kPreset): Promise<Array<string>> {
    const names: ReadonlyArray<string> = anime4kShadersForPreset(preset);
    if (names.length === 0) return [];
    const dir: string = await this.ensureExtracted(names);
    const cleanDir: string = dir.endsWith('/') ? dir.slice(0, -1) : dir;
    return names.map((name: string): string => `${cleanDir}/${name}`);
  }

  async resolveShaderList(preset: Anime4kPreset): Promise<string> {
    const names: ReadonlyArray<string> = anime4kShadersForPreset(preset);
    if (names.length === 0) return '';
    const dir: string = await this.ensureExtracted(names);
    return joinMpvShaderList(dir, names);
  }

  private async ensureExtracted(names: ReadonlyArray<string>): Promise<string> {
    const targetDir: string = `${this.context.cacheDir}/shaders/anime4k`;
    try {
      if (!fs.accessSync(targetDir)) {
        fs.mkdirSync(targetDir, true);
      }
    } catch (_) {
      try {
        fs.mkdirSync(targetDir, true);
      } catch (_) {
        // Directory already exists.
      }
    }
    for (const name of names) {
      const dstPath: string = `${targetDir}/${name}`;
      let valid: boolean = false;
      try {
        if (fs.accessSync(dstPath)) {
          const stat: fs.Stat = fs.statSync(dstPath);
          valid = stat.size > 0;
        }
      } catch (_) {
        valid = false;
      }
      if (valid) continue;
      const raw: Uint8Array = await this.context.resourceManager.getRawFileContent(`shaders/anime4k/${name}`);
      const exact: ArrayBuffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength);
      const file: fs.File = fs.openSync(dstPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(file.fd, exact);
      } finally {
        fs.closeSync(file);
      }
    }
    this.extractedDir = targetDir;
    return this.extractedDir;
  }
}
