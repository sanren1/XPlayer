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
    const relPaths: Array<string> = names.map((name: string): string => this.relativeShaderPath(name));
    const rootDir: string = await this.ensureExtracted(relPaths);
    const cleanDir: string = rootDir.endsWith('/') ? rootDir.slice(0, -1) : rootDir;
    return relPaths.map((relPath: string): string => `${cleanDir}/${relPath}`);
  }

  async resolveShaderList(preset: Anime4kPreset): Promise<string> {
    const names: ReadonlyArray<string> = anime4kShadersForPreset(preset);
    if (names.length === 0) return '';
    const relPaths: Array<string> = names.map((name: string): string => this.relativeShaderPath(name));
    const rootDir: string = await this.ensureExtracted(relPaths);
    return joinMpvShaderList(rootDir, relPaths);
  }

  private relativeShaderPath(name: string): string {
    return name.indexOf('/') >= 0 ? name : `anime4k/${name}`;
  }

  private ensureDir(dirPath: string): void {
    try {
      if (!fs.accessSync(dirPath)) {
        fs.mkdirSync(dirPath, true);
      }
    } catch (_) {
      try {
        fs.mkdirSync(dirPath, true);
      } catch (_) {
        // Directory already exists.
      }
    }
  }

  private async ensureExtracted(relPaths: ReadonlyArray<string>): Promise<string> {
    const rootDir: string = `${this.context.cacheDir}/shaders`;
    this.ensureDir(rootDir);
    for (const relPath of relPaths) {
      const dstPath: string = `${rootDir}/${relPath}`;
      const slashIndex: number = dstPath.lastIndexOf('/');
      if (slashIndex > 0) {
        this.ensureDir(dstPath.slice(0, slashIndex));
      }
      const raw: Uint8Array = await this.context.resourceManager.getRawFileContent(`shaders/${relPath}`);
      let valid: boolean = false;
      try {
        if (fs.accessSync(dstPath)) {
          const stat: fs.Stat = fs.statSync(dstPath);
          valid = stat.size === raw.byteLength;
        }
      } catch (_) {
        valid = false;
      }
      if (valid) continue;
      const exact: ArrayBuffer = raw.buffer.slice(raw.byteOffset, raw.byteOffset + raw.byteLength);
      const tmpPath: string = `${dstPath}.tmp-${Date.now()}`;
      const file: fs.File = fs.openSync(tmpPath, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      let closed: boolean = false;
      try {
        fs.writeSync(file.fd, exact);
        fs.closeSync(file);
        closed = true;
        fs.renameSync(tmpPath, dstPath);
      } catch (err) {
        if (!closed) {
          try {
            fs.closeSync(file);
          } catch (_) {
            // Best-effort close.
          }
        }
        try {
          fs.unlinkSync(tmpPath);
        } catch (_) {
          // Best-effort cleanup of temp file.
        }
        throw new Error(err instanceof Error ? err.message : 'Failed to extract shader file');
      }
    }
    this.extractedDir = rootDir;
    return this.extractedDir;
  }
}
