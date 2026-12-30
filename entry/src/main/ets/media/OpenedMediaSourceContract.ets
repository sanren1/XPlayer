import { MediaItem } from './MediaItem';

/**
 * A per-open source lease. Byte ranges are measured in bytes. This is a new
 * controller contract; the existing P0 picker helper remains independent.
 */
export interface OpenedMediaSource {
  readonly media: MediaItem;
  /** Optional descriptor for fd-backed sources. Never persist this value. */
  readonly fd?: number;
  /** Byte offset within fd, when supplied. Defaults to zero. */
  readonly offset?: number;
  /** Byte length within fd, when supplied. Defaults to the source length. */
  readonly length?: number;
  /** Optional allowlisted HTTP headers for direct online streams (Referer / User-Agent / Origin). */
  readonly httpHeaders?: Record<string, string>;
  /** If true, the engine owns and closes fd after open is called, including failure. */
  readonly closeFd: boolean;
  /** Required when closeFd=true; omitted for resolver-owned leases. */
  readonly close?: () => void;
}
