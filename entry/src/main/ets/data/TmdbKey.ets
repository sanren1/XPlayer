import { CredentialVault } from './CredentialVault';

// Fixed vault id; server ids are `srv-<time>`, so the alias never collides. The key is never stored in preferences.
const TMDB_KEY_ID: string = 'tmdb-api-key';

export async function loadTmdbKey(): Promise<string | undefined> {
  return new CredentialVault().load(TMDB_KEY_ID);
}

export async function saveTmdbKey(key: string): Promise<boolean> {
  return new CredentialVault().save(TMDB_KEY_ID, key);
}

export async function clearTmdbKey(): Promise<boolean> {
  return new CredentialVault().remove(TMDB_KEY_ID);
}
