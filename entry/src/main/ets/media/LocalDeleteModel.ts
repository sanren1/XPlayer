export function localDeletePath(basePath: string, relativePath: string): string | undefined {
  if (!basePath.startsWith('/') || basePath.endsWith('/') || relativePath.length === 0 || relativePath.startsWith('/')) return undefined;
  const segments: Array<string> = relativePath.split('/');
  if (segments.some((segment: string): boolean => segment.length === 0 || segment === '.' || segment === '..' || segment.indexOf('\u0000') >= 0)) return undefined;
  return `${basePath}/${segments.join('/')}`;
}
