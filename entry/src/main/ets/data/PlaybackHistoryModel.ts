export const PLAYBACK_HISTORY_SCHEMA_VERSION: number = 1;
export const PLAYBACK_HISTORY_LIMIT: number = 50;

export interface VideoPlaybackPreferences {
  readonly audioTrackId?: string;
  /** null explicitly disables subtitles; an absent value leaves the media default. */
  readonly subtitleTrackId?: string | null;
  readonly subtitleDelayMs?: number;
  readonly subtitleScalePercent?: number;
  readonly audioDelayMs?: number;
}

export interface PlaybackHistoryRecord {
  readonly mediaId: string;
  readonly uri: string;
  readonly title: string;
  readonly positionMs: number;
  readonly durationMs: number | undefined;
  readonly completed: boolean;
  readonly lastPlayedAtMs: number;
  readonly preferences?: VideoPlaybackPreferences;
}

export interface PlaybackHistoryDecodeResult {
  readonly status: 'empty' | 'valid' | 'invalid';
  readonly record?: PlaybackHistoryRecord;
  readonly errorCode?: 'INVALID_JSON' | 'INVALID_RECORD' | 'UNSUPPORTED_SCHEMA';
}

export interface PlaybackHistoryListDecodeResult {
  readonly status: 'empty' | 'valid' | 'invalid';
  readonly records?: ReadonlyArray<PlaybackHistoryRecord>;
  readonly errorCode?: 'INVALID_JSON' | 'INVALID_RECORD' | 'UNSUPPORTED_SCHEMA';
}

export function isValidPlaybackHistoryRecord(record: PlaybackHistoryRecord): boolean {
  return record.mediaId.trim().length > 0 && record.uri.trim().length > 0 &&
    !record.uri.startsWith('preview://') && record.title.trim().length > 0 &&
    typeof record.completed === 'boolean' &&
    Number.isFinite(record.positionMs) && record.positionMs >= 0 &&
    Number.isFinite(record.lastPlayedAtMs) && record.lastPlayedAtMs >= 0 &&
    (record.durationMs === undefined ||
      (Number.isFinite(record.durationMs) && record.durationMs >= 0 && record.positionMs <= record.durationMs));
}

function playbackPreferences(value: Object | undefined): VideoPlaybackPreferences | undefined {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) return undefined;
  const data: Record<string, Object> = value as Record<string, Object>;
  const audio: Object | undefined = data['audioTrackId'];
  const subtitle: Object | undefined = data['subtitleTrackId'];
  const delay: Object | undefined = data['subtitleDelayMs'];
  const scale: Object | undefined = data['subtitleScalePercent'];
  const audioDelay: Object | undefined = data['audioDelayMs'];
  // mpv's embedded track IDs contain only a numeric track index after the opaque prefix.
  const audioTrackId: string | undefined = typeof audio === 'string' && /^mpv:audio:\d+$/.test(audio) ? audio : undefined;
  const subtitleTrackId: string | null | undefined = subtitle === null ? null :
    (typeof subtitle === 'string' && /^mpv:subtitle:\d+$/.test(subtitle) ? subtitle : undefined);
  const subtitleDelayMs: number | undefined = typeof delay === 'number' && delay >= -5000 && delay <= 5000 ? delay : undefined;
  const subtitleScalePercent: number | undefined = typeof scale === 'number' && scale >= 75 && scale <= 150 ? scale : undefined;
  const audioDelayMs: number | undefined = typeof audioDelay === 'number' && audioDelay >= -5000 && audioDelay <= 5000 ?
    Math.round(audioDelay / 50) * 50 : undefined;
  if (audioTrackId === undefined && subtitleTrackId === undefined && subtitleDelayMs === undefined &&
    subtitleScalePercent === undefined && audioDelayMs === undefined) return undefined;
  return { audioTrackId, subtitleTrackId, subtitleDelayMs, subtitleScalePercent,
    ...(audioDelayMs === undefined ? {} : { audioDelayMs }) };
}

/** Returns undefined for invalid input so callers cannot persist a fake record. */
export function encodePlaybackHistoryRecord(record: PlaybackHistoryRecord): string | undefined {
  if (!isValidPlaybackHistoryRecord(record)) return undefined;
  return JSON.stringify({
    schemaVersion: PLAYBACK_HISTORY_SCHEMA_VERSION,
    mediaId: record.mediaId,
    uri: record.uri,
    title: record.title,
    positionMs: record.positionMs,
    durationMs: record.durationMs === undefined ? null : record.durationMs,
    completed: record.completed,
    lastPlayedAtMs: record.lastPlayedAtMs,
    preferences: playbackPreferences(record.preferences)
  });
}

export function decodePlaybackHistoryRecord(raw: string): PlaybackHistoryDecodeResult {
  if (raw.length === 0) return { status: 'empty' };
  try {
    const value: Object = JSON.parse(raw) as Object;
    const data: Record<string, Object> = value as Record<string, Object>;
    if (data['schemaVersion'] !== PLAYBACK_HISTORY_SCHEMA_VERSION) {
      return { status: 'invalid', errorCode: 'UNSUPPORTED_SCHEMA' };
    }
    const durationValue: Object | undefined = data['durationMs'];
    const record: PlaybackHistoryRecord = {
      mediaId: data['mediaId'] as string,
      uri: data['uri'] as string,
      title: data['title'] as string,
      positionMs: data['positionMs'] as number,
      durationMs: durationValue === null ? undefined : durationValue as number,
      completed: data['completed'] as boolean,
      lastPlayedAtMs: data['lastPlayedAtMs'] as number
    };
    if (typeof record.mediaId !== 'string' || typeof record.uri !== 'string' ||
      typeof record.title !== 'string' || typeof record.positionMs !== 'number' ||
      typeof record.completed !== 'boolean' ||
      typeof record.lastPlayedAtMs !== 'number' ||
      (durationValue !== null && typeof durationValue !== 'number') ||
      !isValidPlaybackHistoryRecord(record)) {
      return { status: 'invalid', errorCode: 'INVALID_RECORD' };
    }
    const preferences: VideoPlaybackPreferences | undefined = playbackPreferences(data['preferences']);
    return { status: 'valid', record: preferences === undefined ? record : { ...record, preferences } };
  } catch (_) {
    return { status: 'invalid', errorCode: 'INVALID_JSON' };
  }
}

export function encodePlaybackHistoryRecords(records: ReadonlyArray<PlaybackHistoryRecord>): string | undefined {
  if (records.length > PLAYBACK_HISTORY_LIMIT || records.some((record: PlaybackHistoryRecord): boolean =>
    !isValidPlaybackHistoryRecord(record))) return undefined;
  const unique: Array<PlaybackHistoryRecord> = [];
  for (const record of records) {
    if (unique.some((entry: PlaybackHistoryRecord): boolean => entry.mediaId === record.mediaId)) return undefined;
    unique.push(record);
  }
  const encodedRecords: Array<Object> = unique.map((record: PlaybackHistoryRecord): Object => ({
    mediaId: record.mediaId,
    uri: record.uri,
    title: record.title,
    positionMs: record.positionMs,
    durationMs: record.durationMs === undefined ? null : record.durationMs,
    completed: record.completed,
    lastPlayedAtMs: record.lastPlayedAtMs,
    preferences: playbackPreferences(record.preferences)
  }));
  return JSON.stringify({ schemaVersion: 2, records: encodedRecords });
}

export function decodePlaybackHistoryRecords(raw: string): PlaybackHistoryListDecodeResult {
  if (raw.length === 0) return { status: 'empty' };
  try {
    const data: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
    if (data['schemaVersion'] !== 2) return { status: 'invalid', errorCode: 'UNSUPPORTED_SCHEMA' };
    const rawRecords: Object | undefined = data['records'];
    if (!Array.isArray(rawRecords) || rawRecords.length > PLAYBACK_HISTORY_LIMIT) {
      return { status: 'invalid', errorCode: 'INVALID_RECORD' };
    }
    const records: Array<PlaybackHistoryRecord> = [];
    const ids: Set<string> = new Set<string>();
    for (const value of rawRecords) {
      if (value === null || value === undefined || typeof value !== 'object' || Array.isArray(value)) {
        continue;
      }
      const decoded: PlaybackHistoryDecodeResult = decodePlaybackHistoryRecord(JSON.stringify({
        schemaVersion: PLAYBACK_HISTORY_SCHEMA_VERSION,
        ...(value as Record<string, Object>)
      }));
      if (decoded.status !== 'valid' || decoded.record === undefined || ids.has(decoded.record.mediaId)) {
        continue;
      }
      ids.add(decoded.record.mediaId);
      records.push(decoded.record);
    }
    return { status: 'valid', records };
  } catch (_) {
    return { status: 'invalid', errorCode: 'INVALID_JSON' };
  }
}

export function upsertPlaybackHistory(records: ReadonlyArray<PlaybackHistoryRecord>,
  record: PlaybackHistoryRecord): Array<PlaybackHistoryRecord> {
  return [record, ...records.filter((item: PlaybackHistoryRecord): boolean => item.mediaId !== record.mediaId)]
    .slice(0, PLAYBACK_HISTORY_LIMIT);
}

export function removePlaybackHistoryRecord(records: ReadonlyArray<PlaybackHistoryRecord>,
  mediaId: string): Array<PlaybackHistoryRecord> {
  return records.filter((record: PlaybackHistoryRecord): boolean => record.mediaId !== mediaId);
}

/** One monotonic checkpoint gate; it never schedules a background timer. */
export class PlaybackCheckpointGate {
  private readonly intervalMs: number;
  private mediaId: string = '';
  private positionMs: number | undefined = undefined;

  constructor(intervalMs: number = 10000) {
    this.intervalMs = intervalMs;
  }

  shouldCheckpoint(record: PlaybackHistoryRecord): boolean {
    if (record.mediaId !== this.mediaId || this.positionMs === undefined) return true;
    return record.positionMs < this.positionMs || record.positionMs - this.positionMs >= this.intervalMs;
  }

  mark(record: PlaybackHistoryRecord): void {
    this.mediaId = record.mediaId;
    this.positionMs = record.positionMs;
  }

  reset(): void {
    this.mediaId = '';
    this.positionMs = undefined;
  }
}
