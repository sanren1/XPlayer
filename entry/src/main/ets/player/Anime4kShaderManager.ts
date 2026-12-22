/** Pure Anime4K v4 shader chain definitions; Node-testable. */

import type { Anime4kPreset } from '../data/PreferencesModel.ts';

export const ANIME4K_SHADER_FILES: ReadonlyArray<string> = [
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_S.glsl',
  'Anime4K_Restore_CNN_M.glsl',
  'Anime4K_Restore_CNN_Soft_M.glsl',
  'Anime4K_Upscale_CNN_x2_S.glsl',
  'Anime4K_Upscale_CNN_x2_M.glsl',
  'Anime4K_AutoDownscalePre_x2.glsl',
  'Anime4K_AutoDownscalePre_x4.glsl'
];

export function anime4kShadersForPreset(preset: Anime4kPreset | undefined): ReadonlyArray<string> {
  if (preset === 'fast') {
    return [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_S.glsl',
      'Anime4K_Upscale_CNN_x2_S.glsl'
    ];
  }
  if (preset === 'quality') {
    return [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_M.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_S.glsl'
    ];
  }
  if (preset === 'soft') {
    return [
      'Anime4K_Clamp_Highlights.glsl',
      'Anime4K_Restore_CNN_Soft_M.glsl',
      'Anime4K_Upscale_CNN_x2_M.glsl',
      'Anime4K_AutoDownscalePre_x2.glsl',
      'Anime4K_AutoDownscalePre_x4.glsl',
      'Anime4K_Upscale_CNN_x2_S.glsl'
    ];
  }
  return [];
}

export function anime4kLabel(preset: Anime4kPreset | undefined): string {
  if (preset === 'fast') return 'Anime4K 快速';
  if (preset === 'quality') return 'Anime4K 高清';
  if (preset === 'soft') return 'Anime4K 柔和';
  return '关闭';
}

export function joinMpvShaderList(baseDir: string, shaderNames: ReadonlyArray<string>): string {
  if (shaderNames.length === 0) return '';
  const cleanDir: string = baseDir.endsWith('/') ? baseDir.slice(0, -1) : baseDir;
  return shaderNames.map((name: string): string => `${cleanDir}/${name}`).join(':');
}
