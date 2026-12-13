export type LocalFolderAuthorizationStatus = 'ready' | 'authorization-lost';

/** Only the URI, a user-facing name, and the current authorization state are persisted. */
export interface SavedLocalFolder {
  readonly uri: string;
  readonly title: string;
  readonly status?: LocalFolderAuthorizationStatus;
}

export function isSavedLocalFolderStatus(value: Object | undefined): boolean {
  return value === undefined || value === 'ready' || value === 'authorization-lost';
}

export function isValidSavedLocalFolder(folder: SavedLocalFolder): boolean {
  return folder.uri.length > 0 && folder.title.length > 0 &&
    isSavedLocalFolderStatus(folder.status);
}

export function cloneSavedLocalFolders(folders: ReadonlyArray<SavedLocalFolder>): Array<SavedLocalFolder> {
  const result: Array<SavedLocalFolder> = [];
  for (const folder of folders) {
    if (isValidSavedLocalFolder(folder)) result.push({
      uri: folder.uri,
      title: folder.title,
      status: folder.status ?? 'ready'
    });
  }
  return result;
}
