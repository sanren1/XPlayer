/** Persistent, engine-neutral description of a media item. */
export interface MediaItem {
  readonly id: string;
  readonly uri: string;
  readonly title: string;
  /** Optional metadata label for playback UI. The title remains the original file name. */
  readonly displayTitle?: string;
  /** Duration in milliseconds when known. */
  readonly durationMs?: number;
}
