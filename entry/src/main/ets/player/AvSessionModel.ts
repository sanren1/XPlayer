export type AvSessionPlayState = 'initial' | 'prepare' | 'play' | 'pause' | 'buffering' | 'stop' | 'error';

export function mapPhaseToAvSessionState(phase: string): AvSessionPlayState {
  switch (phase) {
    case 'opening': case 'ready': return 'prepare';
    case 'playing': return 'play';
    case 'paused': return 'pause';
    case 'buffering': return 'buffering';
    case 'ended': case 'stopped': case 'released': return 'stop';
    case 'error': return 'error';
    default: return 'initial';
  }
}

export function sanitizeAvSessionAssetId(mediaId: string): string {
  let hash: number = 0x811c9dc5;
  for (let i: number = 0; i < mediaId.length; i++) {
    hash = Math.imul(hash ^ mediaId.charCodeAt(i), 0x01000193);
  }
  return `xp-${(hash >>> 0).toString(16).padStart(8, '0')}`;
}

export function safeAvSessionTitle(title: string): string {
  const label: string = title.trim();
  return label === '' || /[\\/\x00-\x1f\x7f]/.test(label) ? 'XPlayer' : label.slice(0, 128);
}
