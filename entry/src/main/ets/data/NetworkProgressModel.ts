export interface NetworkProgressRecord {
  readonly key: string;
  readonly positionMs: number;
  readonly durationMs: number;
  readonly completed: boolean;
  readonly updatedAt: number;
}

export const NETWORK_PROGRESS_LIMIT: number = 200;

export function decodeNetworkProgress(raw: string): ReadonlyArray<NetworkProgressRecord> {
  if (raw.length === 0) return [];
  const parsed: Object = JSON.parse(raw) as Object;
  if (!Array.isArray(parsed)) throw new Error('NETWORK_PROGRESS_INVALID');
  const records: Array<NetworkProgressRecord> = [];
  for (const value of parsed) {
    if (value === null || typeof value !== 'object') throw new Error('NETWORK_PROGRESS_INVALID');
    const row: Record<string, Object> = value as Record<string, Object>;
    const keys: Array<string> = Object.keys(row).sort();
    if (keys.join(',') !== 'completed,durationMs,key,positionMs,updatedAt') throw new Error('NETWORK_PROGRESS_INVALID');
    if (typeof row['key'] !== 'string' || !/^[0-9a-f]{64}$/.test(row['key'] as string) ||
      typeof row['positionMs'] !== 'number' || !Number.isFinite(row['positionMs']) || row['positionMs'] < 0 ||
      typeof row['durationMs'] !== 'number' || !Number.isFinite(row['durationMs']) || row['durationMs'] < 0 ||
      typeof row['completed'] !== 'boolean' || typeof row['updatedAt'] !== 'number' || !Number.isFinite(row['updatedAt'])) {
      throw new Error('NETWORK_PROGRESS_INVALID');
    }
    records.push({ key: row['key'] as string, positionMs: row['positionMs'] as number,
      durationMs: row['durationMs'] as number, completed: row['completed'] as boolean,
      updatedAt: row['updatedAt'] as number });
  }
  return records;
}

export function upsertNetworkProgress(records: ReadonlyArray<NetworkProgressRecord>, value: NetworkProgressRecord):
  ReadonlyArray<NetworkProgressRecord> {
  const next: Array<NetworkProgressRecord> = records.filter((item: NetworkProgressRecord): boolean => item.key !== value.key);
  next.unshift(value);
  return next.slice(0, NETWORK_PROGRESS_LIMIT);
}
