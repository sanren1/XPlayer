/** Removes what one copy job left behind: its own .part files and the directories it created, only if now empty. */

/** Best effort: every error is swallowed so cleanup never masks the copy's own failure. */
export async function cleanupCopyJob(
  temporaries: string[],
  directories: string[],
  exists: (path: string) => Promise<boolean>,
  unlink: (path: string) => Promise<void>,
  list: (path: string) => Promise<string[]>,
  rmdir: (path: string) => Promise<void>
): Promise<void> {
  for (const path of temporaries) {
    try { if (await exists(path)) await unlink(path); } catch { /* keep going */ }
  }
  // Created order reversed: children first. The emptiness check matters because rmdir may be recursive.
  for (const path of [...directories].reverse()) {
    try { if ((await list(path)).length === 0) await rmdir(path); } catch { /* keep going */ }
  }
}
