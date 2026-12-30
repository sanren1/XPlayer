import type { MediaItem } from './MediaItem';
import type { OpenedMediaSource } from './OpenedMediaSourceContract';
import {
  VodProgressMeta,
  VodStreamCandidate,
  sanitizeVodHeaders,
  sanitizeVodStreamUrl
} from './VodModel';

const LEASE_URI_PREFIX: string = 'vod-lease://';
const LEASE_URI_PATTERN: RegExp = /^vod-lease:\/\/(vod-lease-\d+)(?:\/(\d+))?$/;

export type VodStreamResolver = (candidate: VodStreamCandidate) => Promise<VodStreamCandidate>;

export interface VodActiveSniffRequest {
  readonly id: string;
  readonly pageUrl: string;
  readonly userAgent?: string;
  readonly referer?: string;
  readonly allowHttp?: boolean;
  readonly allowPrivateHost?: boolean;
  readonly timeoutMs?: number;
  readonly useLegacyParser?: boolean;
}

export interface VodActiveSniffResult {
  readonly streamUrl: string;
  readonly headers?: Record<string, string>;
  readonly format: 'hls' | 'mp4' | 'other';
}

export type VodActiveSnifferHandler = (request: VodActiveSniffRequest) => Promise<VodActiveSniffResult>;

export interface VodLeaseEpisode {
  readonly title: string;
  readonly displayTitle?: string;
  readonly durationMs?: number;
  readonly episodeLabel?: string;
  readonly seasonNumber?: number;
  readonly episodeNumber?: number;
  readonly alternatives: ReadonlyArray<VodStreamCandidate>;
  readonly initialCandidateId?: string;
  readonly allowHttp?: boolean;
  readonly allowPrivateHost?: boolean;
  readonly allowHttpForCandidate?: (candidate: VodStreamCandidate) => boolean;
  readonly allowPrivateHostForCandidate?: (candidate: VodStreamCandidate) => boolean;
  readonly resolveStream?: VodStreamResolver;
}

export interface VodLeaseHandle {
  readonly leaseId: string;
  readonly playlist: Array<MediaItem>;
  readonly initialIndex: number;
}

interface ParsedLeaseUri {
  readonly leaseId: string;
  readonly index: number;
}

function parseLeaseUri(uri: string): ParsedLeaseUri | undefined {
  const match: RegExpExecArray | null = LEASE_URI_PATTERN.exec(uri);
  if (match === null) return undefined;
  const leaseId: string = match[1];
  const rawIndex: string | undefined = match[2];
  const index: number = rawIndex === undefined ? 0 : Number(rawIndex);
  if (!Number.isSafeInteger(index) || index < 0) return undefined;
  return { leaseId, index };
}

class VodEpisodeSlot {
  readonly title: string;
  readonly displayTitle?: string;
  readonly durationMs?: number;
  readonly episodeLabel?: string;
  readonly seasonNumber?: number;
  readonly episodeNumber?: number;
  readonly allowHttp: boolean;
  readonly allowPrivateHost: boolean;
  private readonly allowHttpForCandidate?: (candidate: VodStreamCandidate) => boolean;
  private readonly allowPrivateHostForCandidate?: (candidate: VodStreamCandidate) => boolean;
  readonly resolveStream?: VodStreamResolver;
  alternatives: Array<VodStreamCandidate>;
  activeIndex: number;

  constructor(episode: VodLeaseEpisode) {
    this.title = episode.title;
    this.displayTitle = episode.displayTitle;
    this.durationMs = episode.durationMs;
    this.episodeLabel = episode.episodeLabel;
    this.seasonNumber = episode.seasonNumber;
    this.episodeNumber = episode.episodeNumber;
    this.allowHttp = episode.allowHttp === true;
    this.allowPrivateHost = episode.allowPrivateHost === true;
    this.allowHttpForCandidate = episode.allowHttpForCandidate;
    this.allowPrivateHostForCandidate = episode.allowPrivateHostForCandidate;
    this.resolveStream = episode.resolveStream;
    this.alternatives = episode.alternatives.slice();
    let idx: number = 0;
    if (episode.initialCandidateId !== undefined) {
      const found: number = this.alternatives.findIndex(
        (item: VodStreamCandidate): boolean => item.id === episode.initialCandidateId
      );
      if (found >= 0) idx = found;
    }
    this.activeIndex = idx;
  }

  activeCandidate(): VodStreamCandidate | undefined {
    if (this.alternatives.length === 0) return undefined;
    const idx: number = this.activeIndex >= 0 && this.activeIndex < this.alternatives.length ? this.activeIndex : 0;
    return this.alternatives[idx];
  }

  setActiveCandidate(candidateId: string): boolean {
    const idx: number = this.alternatives.findIndex(
      (item: VodStreamCandidate): boolean => item.id === candidateId
    );
    if (idx < 0) return false;
    this.activeIndex = idx;
    return true;
  }

  nextAlternative(): VodStreamCandidate | undefined {
    if (this.alternatives.length <= 1) return undefined;
    const nextIdx: number = (this.activeIndex + 1) % this.alternatives.length;
    return this.alternatives[nextIdx];
  }

  updateCandidate(updated: VodStreamCandidate): void {
    const idx: number = this.alternatives.findIndex(
      (item: VodStreamCandidate): boolean => item.id === updated.id
    );
    if (idx >= 0) {
      this.alternatives[idx] = updated;
    }
  }

  isHttpAllowed(candidate: VodStreamCandidate): boolean {
    if (this.allowHttpForCandidate !== undefined) {
      return this.allowHttpForCandidate(candidate) === true;
    }
    return this.allowHttp;
  }

  isPrivateHostAllowed(candidate: VodStreamCandidate): boolean {
    if (this.allowPrivateHostForCandidate !== undefined) {
      return this.allowPrivateHostForCandidate(candidate) === true;
    }
    return this.allowPrivateHost;
  }
}

class VodPlaybackLease {
  private readonly slots: Array<VodEpisodeSlot>;
  private readonly progressMeta?: VodProgressMeta;
  private closed: boolean = false;

  constructor(episodes: ReadonlyArray<VodLeaseEpisode>, progressMeta?: VodProgressMeta) {
    this.slots = episodes.map((ep: VodLeaseEpisode): VodEpisodeSlot => new VodEpisodeSlot(ep));
    this.progressMeta = progressMeta;
  }

  slotAt(index: number): VodEpisodeSlot | undefined {
    if (this.closed) return undefined;
    return this.slots[index];
  }

  progressMetaAt(index: number): VodProgressMeta | undefined {
    if (this.closed || this.progressMeta === undefined) return undefined;
    const slot: VodEpisodeSlot | undefined = this.slots[index];
    if (slot === undefined) return this.progressMeta;
    const active: VodStreamCandidate | undefined = slot.activeCandidate();
    return {
      workKey: this.progressMeta.workKey,
      sourceId: active?.sourceId ?? this.progressMeta.sourceId,
      sourceName: active?.sourceName ?? this.progressMeta.sourceName,
      sourceKind: active?.sourceKind ?? this.progressMeta.sourceKind,
      title: this.progressMeta.title,
      episodeLabel: slot.episodeLabel ?? this.progressMeta.episodeLabel,
      seasonNumber: slot.seasonNumber ?? active?.seasonNumber ?? this.progressMeta.seasonNumber,
      episodeNumber: slot.episodeNumber ?? active?.episodeNumber ?? this.progressMeta.episodeNumber,
      imdbId: this.progressMeta.imdbId,
      mediaCategory: this.progressMeta.mediaCategory,
      thumbPath: this.progressMeta.thumbPath,
      posterUrl: this.progressMeta.posterUrl,
      tmdbPosterPath: this.progressMeta.tmdbPosterPath
    };
  }

  async open(media: MediaItem, index: number): Promise<OpenedMediaSource> {
    if (this.closed) throw new Error('VOD_LEASE_CLOSED');
    const slot: VodEpisodeSlot | undefined = this.slots[index];
    if (slot === undefined) throw new Error('VOD_LEASE_INVALID');
    let candidate: VodStreamCandidate | undefined = slot.activeCandidate();
    if (candidate === undefined) throw new Error('VOD_STREAM_UNAVAILABLE');

    if (candidate.streamUrl === undefined || candidate.streamUrl.trim().length === 0) {
      if (slot.resolveStream === undefined) throw new Error('VOD_STREAM_UNAVAILABLE');
      const requestedCandidateId: string = candidate.id;
      const resolvedCandidate: VodStreamCandidate = await slot.resolveStream(candidate);
      if (this.closed) throw new Error('VOD_LEASE_CLOSED');
      slot.updateCandidate(resolvedCandidate);
      if (slot.activeCandidate()?.id !== requestedCandidateId) {
        throw new Error('VOD_CANDIDATE_SUPERSEDED');
      }
      candidate = resolvedCandidate;
    }

    const validUrl: string | undefined = sanitizeVodStreamUrl(
      candidate.streamUrl ?? '',
      slot.isHttpAllowed(candidate),
      slot.isPrivateHostAllowed(candidate)
    );
    if (validUrl === undefined) throw new Error('VOD_STREAM_URL_INVALID');

    const httpHeaders: Record<string, string> | undefined = sanitizeVodHeaders(candidate.headers);
    const opened: OpenedMediaSource = {
      media: {
        id: media.id,
        uri: validUrl,
        title: media.title,
        displayTitle: media.displayTitle,
        durationMs: media.durationMs
      },
      httpHeaders,
      closeFd: false
    };
    return opened;
  }

  close(): void {
    this.closed = true;
  }
}

/** Process-local handoff for online VOD playback sessions; keeps raw stream URLs and HTTP headers out of route state. */
export class VodPlaybackLeaseRegistry {
  private static readonly leases: Map<string, VodPlaybackLease> = new Map<string, VodPlaybackLease>();
  private static readonly sourceOwners: Map<OpenedMediaSource, VodPlaybackLease> =
    new Map<OpenedMediaSource, VodPlaybackLease>();
  private static nextId: number = 1;
  private static activeSniffer: VodActiveSnifferHandler | undefined = undefined;

  static registerActiveSniffer(handler: VodActiveSnifferHandler): void {
    VodPlaybackLeaseRegistry.activeSniffer = handler;
  }

  static unregisterActiveSniffer(handler?: VodActiveSnifferHandler): void {
    if (handler === undefined || VodPlaybackLeaseRegistry.activeSniffer === handler) {
      VodPlaybackLeaseRegistry.activeSniffer = undefined;
    }
  }

  static sniffWithActiveSniffer(request: VodActiveSniffRequest): Promise<VodActiveSniffResult> {
    const handler: VodActiveSnifferHandler | undefined = VodPlaybackLeaseRegistry.activeSniffer;
    if (handler === undefined) {
      return Promise.reject(new Error('VOD_SNIFFER_UNAVAILABLE'));
    }
    return handler(request);
  }

  static isLeaseUri(uri?: string): boolean {
    if (uri === undefined || uri.length === 0) return false;
    return LEASE_URI_PATTERN.test(uri);
  }

  static leaseIdOf(uri?: string): string | undefined {
    if (uri === undefined || uri.length === 0) return undefined;
    return parseLeaseUri(uri)?.leaseId;
  }

  static itemUri(leaseId: string, index: number): string {
    return `${LEASE_URI_PREFIX}${leaseId}/${index}`;
  }

  static create(
    episodes: ReadonlyArray<VodLeaseEpisode>,
    initialIndex: number,
    progressMeta?: VodProgressMeta
  ): VodLeaseHandle {
    const leaseId: string = `vod-lease-${VodPlaybackLeaseRegistry.nextId}`;
    VodPlaybackLeaseRegistry.nextId += 1;
    const lease: VodPlaybackLease = new VodPlaybackLease(episodes, progressMeta);
    VodPlaybackLeaseRegistry.leases.set(leaseId, lease);
    const playlist: Array<MediaItem> = [];
    for (let i: number = 0; i < episodes.length; i++) {
      const ep: VodLeaseEpisode = episodes[i];
      const title: string = ep.title.trim().length > 0 ? ep.title : `Episode ${i + 1}`;
      const displayTitle: string | undefined =
        ep.displayTitle !== undefined && ep.displayTitle.trim().length > 0 ? ep.displayTitle : undefined;
      const durationMs: number | undefined =
        ep.durationMs !== undefined && Number.isFinite(ep.durationMs) && ep.durationMs >= 0
          ? ep.durationMs
          : undefined;
      playlist.push({
        id: `vod:${leaseId}:${i}`,
        uri: VodPlaybackLeaseRegistry.itemUri(leaseId, i),
        title,
        displayTitle,
        durationMs
      });
    }
    const clampedIndex: number = episodes.length === 0
      ? 0
      : Math.max(0, Math.min(episodes.length - 1, Math.floor(initialIndex)));
    return { leaseId, playlist, initialIndex: clampedIndex };
  }

  static alternativesOf(uri: string): ReadonlyArray<VodStreamCandidate> {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return [];
    const slot: VodEpisodeSlot | undefined = VodPlaybackLeaseRegistry.leases.get(parsed.leaseId)?.slotAt(parsed.index);
    return slot !== undefined ? slot.alternatives.slice() : [];
  }

  static activeCandidateOf(uri: string): VodStreamCandidate | undefined {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return undefined;
    return VodPlaybackLeaseRegistry.leases.get(parsed.leaseId)?.slotAt(parsed.index)?.activeCandidate();
  }

  static setActiveCandidate(uri: string, candidateId: string): boolean {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return false;
    const slot: VodEpisodeSlot | undefined = VodPlaybackLeaseRegistry.leases.get(parsed.leaseId)?.slotAt(parsed.index);
    if (slot === undefined) return false;
    return slot.setActiveCandidate(candidateId);
  }

  static nextAlternativeOf(uri: string): VodStreamCandidate | undefined {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return undefined;
    return VodPlaybackLeaseRegistry.leases.get(parsed.leaseId)?.slotAt(parsed.index)?.nextAlternative();
  }

  static progressMetaOf(uri: string): VodProgressMeta | undefined {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(uri);
    if (parsed === undefined) return undefined;
    return VodPlaybackLeaseRegistry.leases.get(parsed.leaseId)?.progressMetaAt(parsed.index);
  }

  static async resolve(media: MediaItem): Promise<OpenedMediaSource> {
    const parsed: ParsedLeaseUri | undefined = parseLeaseUri(media.uri);
    if (parsed === undefined) throw new Error('VOD_LEASE_INVALID');
    const lease: VodPlaybackLease | undefined = VodPlaybackLeaseRegistry.leases.get(parsed.leaseId);
    if (lease === undefined) throw new Error('VOD_LEASE_EXPIRED');
    const opened: OpenedMediaSource = await lease.open(media, parsed.index);
    if (VodPlaybackLeaseRegistry.leases.get(parsed.leaseId) !== lease) {
      throw new Error('VOD_LEASE_CLOSED');
    }
    VodPlaybackLeaseRegistry.sourceOwners.set(opened, lease);
    return opened;
  }

  static releaseSource(source: OpenedMediaSource): boolean {
    const lease: VodPlaybackLease | undefined = VodPlaybackLeaseRegistry.sourceOwners.get(source);
    if (lease === undefined) return false;
    VodPlaybackLeaseRegistry.sourceOwners.delete(source);
    return true;
  }

  static close(leaseId: string): void {
    const lease: VodPlaybackLease | undefined = VodPlaybackLeaseRegistry.leases.get(leaseId);
    if (lease === undefined) return;
    VodPlaybackLeaseRegistry.leases.delete(leaseId);
    for (const opened of VodPlaybackLeaseRegistry.sourceOwners.keys()) {
      if (VodPlaybackLeaseRegistry.sourceOwners.get(opened) === lease) {
        VodPlaybackLeaseRegistry.sourceOwners.delete(opened);
      }
    }
    lease.close();
  }
}
