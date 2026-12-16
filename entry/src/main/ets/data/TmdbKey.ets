import { CredentialVault } from './CredentialVault';

// Fixed vault id; server ids are `srv-<time>`, so the alias never collides. The key is never stored in preferences.
const TMDB_KEY_ID: string = 'tmdb-api-key';

let cachedKey: string | undefined = undefined;
let keyLoaded: boolean = false;

export function peekTmdbKey(): string | undefined {
  return cachedKey;
}

export function isTmdbKeyLoaded(): boolean {
  return keyLoaded;
}

export async function loadTmdbKey(): Promise<string | undefined> {
  const value: string | undefined = await new CredentialVault().load(TMDB_KEY_ID);
  cachedKey = value;
  keyLoaded = true;
  return value;
}

export async function saveTmdbKey(key: string): Promise<boolean> {
  const saved: boolean = await new CredentialVault().save(TMDB_KEY_ID, key);
  if (saved) {
    cachedKey = key;
    keyLoaded = true;
  }
  return saved;
}

export async function clearTmdbKey(): Promise<boolean> {
  const removed: boolean = await new CredentialVault().remove(TMDB_KEY_ID);
  if (removed) {
    cachedKey = undefined;
    keyLoaded = true;
  }
  return removed;
}
