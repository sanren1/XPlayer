import { fileIo } from '@kit.CoreFileKit';

function ensureDir(dir: string): void {
  try {
    if (!fileIo.accessSync(dir)) {
      fileIo.mkdirSync(dir, true);
    }
  } catch (_) {
    try {
      fileIo.mkdirSync(dir, true);
    } catch (_) {
      // Directory may already exist; writing mpv.conf will verify usability.
    }
  }
}

/**
 * Prepares the controlled internal mpv config directory and shader disk cache
 * under app cacheDir. Always overwrites mpv.conf so switching back from Vulkan
 * to OpenGL clears Vulkan-specific options. Returns undefined on any failure so
 * playback is never blocked.
 */
export function prepareMpvConfigDir(cacheDir: string, gpuContext: 'ohos' | 'ohosvk'): string | undefined {
  if (cacheDir.length === 0) return undefined;
  try {
    const cleanCacheDir: string = cacheDir.endsWith('/') ? cacheDir.slice(0, -1) : cacheDir;
    const configDir: string = `${cleanCacheDir}/mpv-config`;
    const shaderCacheDir: string = `${cleanCacheDir}/mpv-shader-cache`;
    ensureDir(configDir);
    ensureDir(shaderCacheDir);
    const lines: Array<string> = [
      'gpu-shader-cache=yes',
      `gpu-shader-cache-dir=${shaderCacheDir}`
    ];
    if (gpuContext === 'ohosvk') {
      lines.push('vulkan-async-compute=no');
      lines.push('vulkan-async-transfer=no');
      lines.push('swapchain-depth=3');
      lines.push('fbo-format=rgb10_a2');
    }
    const content: string = `${lines.join('\n')}\n`;
    const confPath: string = `${configDir}/mpv.conf`;
    const file: fileIo.File = fileIo.openSync(
      confPath,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY
    );
    try {
      fileIo.writeSync(file.fd, content);
    } finally {
      fileIo.closeSync(file);
    }
    return configDir;
  } catch (_) {
    return undefined;
  }
}
