import type { MaterialLevelOption } from '../../data/PreferencesModel';
import { Tokens } from '../../theme/Tokens';
import { recordPosterMetric } from '../../media/PosterMetrics';
import { FolderView } from '../../media/FolderBrowseModel';
import { mergeGroupsByTmdbId, PosterGroup } from '../../media/PosterAggregateModel';
import { PosterMatch } from '../../media/TmdbModel';
import { POSTER_LAYOUT_CACHE_VERSION, PosterLayoutSnapshot } from '../../data/PosterLayoutCacheModel';
import { PosterAggregator } from '../../media/PosterAggregateTask';
import type { VideoTileInfo } from './FolderContent';
import { PosterTile } from './PosterWall';
import { FolderTile } from './FolderTile';
import { VideoTile } from './VideoTile';
import { immersiveMenuMaterial } from '../GlassSurface';

@Observed
class PosterWallRow {
  readonly id: string;
  group: PosterGroup | undefined;
  posterFile: string | undefined;
  /** TMDB title in the poster language; the file-name title is used until it is known. */
  title: string | undefined;
  watchBadge: string | undefined;
  info: VideoTileInfo = { relativePath: '', subtitle: '', completed: false };

  constructor(id: string) {
    this.id = id;
  }
}

export class PosterWallDataSource implements IDataSource {
  private rows: Array<PosterWallRow> = [];
  private readonly listeners: Set<DataChangeListener> = new Set<DataChangeListener>();
  private readonly visible: Set<PosterWallRow> = new Set<PosterWallRow>();
  private readonly rowsByMatch: Map<string, Array<PosterWallRow>> = new Map<string, Array<PosterWallRow>>();
  private readonly posters: Map<string, string | undefined> = new Map<string, string | undefined>();
  private readonly titles: Map<string, string | undefined> = new Map<string, string | undefined>();
  private tiles: ReadonlyMap<string, VideoTileInfo> = new Map<string, VideoTileInfo>();
  private frame: number = -1;
  private scope: string = '';
  private readonly aggregator: PosterAggregator = new PosterAggregator();
  private readonly index: Map<string, number> = new Map<string, number>();
  private snapshot: PosterLayoutSnapshot | undefined = undefined;
  private readonly changedArtwork: Set<string> = new Set<string>();
  private rawGroups: Array<PosterGroup> = [];
  private lastMergedGroupCount: number = -1;
  private lastMergedSignature: string = '';
  private lastHydratedScope: string = '';
  private lastHydratedSnapshot: PosterLayoutSnapshot | undefined = undefined;
  private lastHydratedUpdatedAt: number = -1;
  private mergedInTransform: boolean = false;
  private aggregatingScope: string = '';
  private hasLiveGroups: boolean = false;
  private lastSearching: boolean = false;
  private groupTransform: ((groups: ReadonlyArray<PosterGroup>) => Array<PosterGroup>) | undefined = undefined;
  private onGroupsApplied: (() => void) | undefined = undefined;

  totalCount(): number { return this.rows.length; }
  getData(index: number): PosterWallRow { return this.rows[index]; }
  registerDataChangeListener(listener: DataChangeListener): void { this.listeners.add(listener); }
  unregisterDataChangeListener(listener: DataChangeListener): void { this.listeners.delete(listener); }

  setGroupTransform(transform: (groups: ReadonlyArray<PosterGroup>) => Array<PosterGroup>): void {
    this.groupTransform = transform;
  }

  setOnGroupsApplied(callback: () => void): void {
    this.onGroupsApplied = callback;
  }

  recordMergedGroups(groups: ReadonlyArray<PosterGroup>): void {
    this.mergedInTransform = true;
    this.lastMergedGroupCount = groups.length;
    this.lastMergedSignature = this.mergedSignature(groups);
  }

  private mergedSignature(groups: ReadonlyArray<PosterGroup>): string {
    if (groups.length === 0) return '';
    return groups.map((g: PosterGroup): string => {
      if (g.kind !== 'tv') return g.id;
      let count: number = 0;
      for (const s of g.seasons) count += s.episodes.length;
      return `${g.id}:${count}`;
    }).join('\u0001');
  }

  hydrateFromSnapshot(scope: string, snapshot: PosterLayoutSnapshot): void {
    if (this.scope === scope && (this.hasLiveGroups || this.aggregatingScope === scope)) {
      return;
    }
    const sameUpdatedAt: boolean = snapshot.updatedAt !== undefined && snapshot.updatedAt === this.lastHydratedUpdatedAt;
    if (this.scope === scope && this.lastHydratedScope === scope &&
      (snapshot === this.lastHydratedSnapshot || (sameUpdatedAt && this.rawGroups.length === snapshot.groups.length))) {
      return;
    }
    if (this.scope !== scope) {
      this.aggregator.cancel();
      this.aggregatingScope = '';
      this.lastMergedGroupCount = -1;
      this.lastMergedSignature = '';
    }
    this.scope = scope;
    this.hasLiveGroups = false;
    this.resetArtwork();
    this.lastHydratedScope = scope;
    this.lastHydratedSnapshot = snapshot;
    this.lastHydratedUpdatedAt = snapshot.updatedAt ?? -1;
    for (const key of Object.keys(snapshot.posters)) {
      this.posters.set(key, snapshot.posters[key]);
    }
    for (const key of Object.keys(snapshot.titles)) {
      this.titles.set(key, snapshot.titles[key]);
    }
    this.rawGroups = snapshot.groups.slice();
    this.lastSearching = false;
    this.apply(this.rawGroups, false);
  }

  exportSnapshot(kind: 'local' | 'server', rootId: string, path: string): PosterLayoutSnapshot | undefined {
    if (this.rawGroups.length === 0 || this.scope !== `${rootId}|${path}`) return undefined;
    // Cache writes are debounced. Patch the pending records only at export, never while filtering.
    const previous: PosterLayoutSnapshot | undefined = this.snapshot;
    if (previous !== undefined && previous.groups === this.rawGroups && previous.kind === kind) {
      this.changedArtwork.forEach((key: string): void => {
        const file: string | undefined = this.posters.get(key);
        const title: string | undefined = this.titles.get(key);
        if (file) previous.posters[key] = file;
        if (title) previous.titles[key] = title;
      });
      this.changedArtwork.clear();
      previous.updatedAt = Date.now();
      return previous;
    }
    this.changedArtwork.clear();
    const posters: Record<string, string> = {};
    this.posters.forEach((file: string | undefined, key: string): void => {
      if (file !== undefined && file.length > 0) posters[key] = file;
    });
    const titles: Record<string, string> = {};
    this.titles.forEach((title: string | undefined, key: string): void => {
      if (title !== undefined && title.length > 0) titles[key] = title;
    });
    this.snapshot = {
      version: POSTER_LAYOUT_CACHE_VERSION,
      scopeKey: `${rootId}|${path}`,
      kind,
      rootId,
      path,
      updatedAt: Date.now(),
      groups: this.rawGroups,
      posters,
      titles
    };
    return this.snapshot;
  }

  hasMergeCandidate(matchOf: (key: string) => PosterMatch | undefined): boolean {
    if (this.rawGroups.length === 0) return false;
    const merged: Array<PosterGroup> = mergeGroupsByTmdbId(this.rawGroups, matchOf);
    if (this.lastMergedGroupCount >= 0) {
      return merged.length !== this.lastMergedGroupCount || this.mergedSignature(merged) !== this.lastMergedSignature;
    }
    let currentGroups: number = 0;
    for (const row of this.rows) {
      if (row.group !== undefined) currentGroups += 1;
    }
    return currentGroups !== merged.length;
  }

  private tilesPending: boolean = false;
  private reapplyPending: boolean = false;
  private reapplyDueAt: number = 0;

  private ensureFrame(): void {
    if (this.frame >= 0) return;
    this.frame = setTimeout((): void => {
      this.frame = -1;
      if (this.tilesPending) {
        this.tilesPending = false;
        this.rows.forEach((row: PosterWallRow): void => this.updateProgress(row));
      }
      if (this.reapplyPending) {
        if (Date.now() >= this.reapplyDueAt) {
          this.reapplyPending = false;
          this.reapplyDueAt = 0;
          if (this.rawGroups.length > 0) this.apply(this.rawGroups, this.lastSearching);
        } else {
          this.ensureFrame();
        }
      }
    }, 16);
  }

  reapplyGroups(): void {
    this.reapplyPending = false;
    this.reapplyDueAt = 0;
    if (this.rawGroups.length === 0) return;
    this.apply(this.rawGroups, this.lastSearching);
  }

  scheduleReapplyGroups(delayMs: number = 180): void {
    if (this.rawGroups.length === 0) return;
    if (!this.reapplyPending) {
      this.reapplyPending = true;
      this.reapplyDueAt = Date.now() + Math.max(0, delayMs);
    }
    this.ensureFrame();
  }

  update(kind: 'local' | 'server', root: string, path: string, view: FolderView,
    children: ReadonlyMap<string, FolderView>, searching: boolean): void {
    const scope: string = `${root}|${path}`;
    if (scope !== this.scope) {
      this.scope = scope;
      this.rawGroups = [];
      this.lastMergedGroupCount = -1;
      this.lastMergedSignature = '';
      this.lastHydratedScope = '';
      this.lastHydratedSnapshot = undefined;
      this.lastHydratedUpdatedAt = -1;
      this.hasLiveGroups = false;
      this.lastSearching = false;
      this.resetArtwork();
      this.reapplyPending = false;
      this.reapplyDueAt = 0;
      this.tilesPending = false;
      clearTimeout(this.frame);
      this.frame = -1;
      this.rows = [];
      this.index.clear();
      this.rowsByMatch.clear();
      this.visible.clear();
      this.listeners.forEach((listener: DataChangeListener): void => listener.onDataReloaded());
    }
    this.aggregatingScope = scope;
    this.aggregator.submit({ kind, root, path, view, children }, (groups: Array<PosterGroup>): void => {
      if (this.aggregatingScope === scope) this.aggregatingScope = '';
      if (scope === this.scope) {
        this.rawGroups = groups;
        this.hasLiveGroups = groups.length > 0;
        this.lastSearching = searching;
        this.apply(groups, searching); // a result for a directory already left is dropped
        if (!searching) this.onGroupsApplied?.();
      }
    });
  }

  private apply(rawGroups: Array<PosterGroup>, searching: boolean): void {
    const start: number = Date.now();
    this.mergedInTransform = false;
    const groups: Array<PosterGroup> = this.groupTransform !== undefined ? this.groupTransform(rawGroups) : rawGroups;
    if (!this.mergedInTransform) {
      this.lastMergedGroupCount = rawGroups.length;
      this.lastMergedSignature = this.mergedSignature(rawGroups);
    }
    const recognized: Array<PosterGroup> = groups.filter((g: PosterGroup): boolean => g.kind === 'tv' || g.kind === 'movie');
    const folders: Array<PosterGroup> = groups.filter((g: PosterGroup): boolean => g.kind === 'unrecognized-folder');
    const videos: Array<PosterGroup> = groups.filter((g: PosterGroup): boolean => g.kind === 'unrecognized-video');
    // Applying the latest tile map here supersedes any pending progress refresh.
    this.tilesPending = false;
    if (!this.reapplyPending) {
      clearTimeout(this.frame);
      this.frame = -1;
    }
    this.rowsByMatch.clear();
    const reuse = (id: string): PosterWallRow => {
      const at: number | undefined = this.index.get(id);
      return at === undefined ? new PosterWallRow(id) : this.rows[at];
    };
    const next: Array<PosterWallRow> = [];
    const append = (g: PosterGroup): void => {
      const row: PosterWallRow = reuse(g.id);
      if (row.group !== g) row.group = g;
      if (g.kind === 'movie' || g.kind === 'tv') {
        const matches: Array<PosterWallRow> | undefined = this.rowsByMatch.get(g.matchKey);
        if (matches === undefined) this.rowsByMatch.set(g.matchKey, [row]);
        else matches.push(row);
      }
      this.updateArtwork(row);
      this.updateProgress(row);
      next.push(row);
    };
    recognized.forEach(append);
    if (recognized.length > 0 && folders.length + videos.length > 0) {
      next.push(reuse('other-files'));
    }
    folders.forEach(append);
    videos.forEach(append);
    if (next.length === 0 && searching) next.push(reuse('empty-search'));
    const reordered: boolean = next.length !== this.rows.length ||
      next.some((row: PosterWallRow, i: number): boolean => row !== this.rows[i]);
    this.rows = next;
    if (reordered) {
      this.index.clear();
      next.forEach((row: PosterWallRow, i: number): void => { this.index.set(row.id, i); });
      this.listeners.forEach((listener: DataChangeListener): void => listener.onDataReloaded());
    }
    recordPosterMetric('POSTER_BATCH_APPLY', Date.now() - start, next.length);
  }

  /** Groups of the `count` rows after `row`: the next screen worth of look-ups. */
  after(row: PosterWallRow, count: number): Array<PosterGroup> {
    const out: Array<PosterGroup> = [];
    const at: number | undefined = this.index.get(row.id);
    if (at === undefined) return out;
    for (let i: number = at + 1; i <= at + count && i < this.rows.length; i++) {
      const group: PosterGroup | undefined = this.rows[i].group;
      if (group !== undefined) out.push(group);
    }
    return out;
  }

  setVisible(row: PosterWallRow, visible: boolean): void {
    if (visible) this.visible.add(row);
    else this.visible.delete(row);
  }

  retryVisible(onVisible: (group: PosterGroup) => void): void {
    this.visible.forEach((row: PosterWallRow): void => {
      if (row.group !== undefined) onVisible(row.group);
    });
  }

  forEachGroup(fn: (group: PosterGroup) => void): void {
    this.rows.forEach((row: PosterWallRow): void => {
      if (row.group !== undefined) fn(row.group);
    });
  }

  setTiles(tiles: ReadonlyMap<string, VideoTileInfo>): void {
    this.tiles = tiles;
    this.tilesPending = true;
    this.ensureFrame();
  }

  titleOf(key: string): string | undefined {
    return this.titles.get(key);
  }

  setArtwork(key: string, file: string | undefined, title: string | undefined): void {
    if (this.posters.get(key) === file && this.titles.get(key) === title) return;
    // A removed field must disappear from the next serialized record.
    if ((!file && this.posters.get(key) !== undefined) ||
      (!title && this.titles.get(key) !== undefined)) this.snapshot = undefined;
    if (this.snapshot !== undefined) this.changedArtwork.add(key);
    this.posters.set(key, file);
    this.titles.set(key, title);
    this.rowsByMatch.get(key)?.forEach((row: PosterWallRow): void => this.updateArtwork(row));
  }

  private resetArtwork(): void {
    this.snapshot = undefined;
    this.changedArtwork.clear();
    this.posters.clear();
    this.titles.clear();
    this.lastHydratedSnapshot = undefined;
    this.lastHydratedUpdatedAt = -1;
  }

  clearPosters(): void {
    this.resetArtwork();
    this.reapplyGroups();
  }

  /** A grouping still in flight belongs to a directory that is gone. */
  cancelAggregation(): void {
    this.aggregatingScope = '';
    this.reapplyPending = false;
    this.reapplyDueAt = 0;
    this.aggregator.cancel();
  }

  cancelFrame(): void {
    this.aggregatingScope = '';
    this.reapplyPending = false;
    this.reapplyDueAt = 0;
    this.tilesPending = false;
    this.aggregator.cancel();
    clearTimeout(this.frame);
    this.frame = -1;
    this.visible.clear();
  }

  private updateArtwork(row: PosterWallRow): void {
    const group: PosterGroup | undefined = row.group;
    if (group === undefined) return;
    const file: string | undefined = this.posters.get(group.matchKey);
    if (row.posterFile !== file) row.posterFile = file;
    const localized: string | undefined = this.titles.get(group.matchKey);
    const qualifier: string | undefined = group.titleQualifier;
    const title: string | undefined = localized !== undefined && qualifier !== undefined &&
      !localized.toLowerCase().includes(qualifier.toLowerCase()) ? `${localized}（${qualifier}）` : localized;
    if (row.title !== title) row.title = title;
  }

  private updateProgress(row: PosterWallRow): void {
    const group: PosterGroup | undefined = row.group;
    if (group === undefined) return;
    const path: string = group.video?.relativePath ?? group.seasons[0]?.episodes[0]?.video.relativePath ?? '';
    const info: VideoTileInfo | undefined = this.tiles.get(path);
    let badge: string | undefined = group.badge;
    if (group.kind === 'tv') {
      let total: number = 0, watched: number = 0;
      for (const season of group.seasons) {
        for (const episode of season.episodes) {
          total++;
          if (this.tiles.get(episode.video.relativePath)?.completed) watched++;
        }
      }
      if (watched > 0) badge = watched === total ? '已看完' : `已看 ${watched}/${total}`;
    } else if (group.kind === 'movie') {
      if (info?.completed) badge = '已看完';
      else if ((info?.progress ?? 0) > 0) badge = '观看中';
    }
    if (row.watchBadge !== badge) row.watchBadge = badge;
    if (info !== undefined && row.info !== info) row.info = info;
    else if (info === undefined && row.info.relativePath !== '') {
      row.info = { relativePath: '', subtitle: '', completed: false };
    }
  }
}

@Component
export struct PosterWallView {
  data: PosterWallDataSource = new PosterWallDataSource();
  @Prop widthVp: number = 0;
  @Prop topPadding: number = 0;
  onScrolled: (scrolled: boolean) => void = () => {};
  private readonly scroller: Scroller = new Scroller();
  @Prop bottomPadding: number = 0;
  @Prop openingVideoKey: string = '';
  onVisible: (g: PosterGroup) => void = () => {};
  onHidden: (g: PosterGroup) => void = () => {};
  onDetail: (g: PosterGroup, posterFile?: string) => void = () => {};
  onFolder: (path: string) => void = () => {};
  onPlay: (path: string) => void = () => {};
  @BuilderParam menu: (g: PosterGroup) => void;

  @Builder
  private cardMenu(g: PosterGroup) {
    this.menu(g)
  }

  private columns(): number {
    const width: number = this.widthVp - 2 * Tokens.space4;
    if (width < 480) return 3;
    if (width < 720) return 4;
    return width < 960 ? 5 : 6;
  }

  build() {
    Grid(this.scroller) {
      LazyForEach(this.data, (row: PosterWallRow) => {
        if (row.id === 'other-files' || row.id === 'empty-search') {
          GridItem() {
            Text(row.id === 'empty-search' ? '没有匹配的视频' : '其他文件')
              .fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).width('100%')
          }
          .columnStart(0)
          .columnEnd(this.columns() - 1)
        } else {
          GridItem() {
            PosterWallCard({
              row: row, openingVideoKey: this.openingVideoKey, onVisible: this.onVisible, onDetail: this.onDetail,
              onFolder: this.onFolder, onPlay: this.onPlay,
              menu: this.cardMenu.bind(this)
            })
          }
          .onVisibleAreaChange([0, 0.01], (visible: boolean, ratio: number): void => {
            this.data.setVisible(row, visible && ratio > 0);
            if (row.group === undefined) return;
            if (!visible || ratio <= 0) { this.onHidden(row.group); return; }
            this.onVisible(row.group);
            this.data.after(row, this.columns()).forEach((g: PosterGroup): void => this.onVisible(g));
          })
          .onDisAppear((): void => {
            this.data.setVisible(row, false);
            if (row.group !== undefined) this.onHidden(row.group);
          })
        }
      }, (row: PosterWallRow): string => row.id)
    }
    .columnsTemplate('1fr '.repeat(this.columns()).trim())
    .columnsGap(Tokens.space3)
    .rowsGap(Tokens.space3)
    .cachedCount(2, true)
    .clipContent(ContentClipMode.BOUNDARY)
    .padding({ left: Tokens.space4, right: Tokens.space4, top: this.topPadding, bottom: this.bottomPadding })
    .width('100%').height('100%')
    .onDidScroll(() => this.onScrolled(this.scroller.currentOffset().yOffset > 0))
    .scrollBar(BarState.Off)
  }
}

@Component
struct PosterWallCard {
  @ObjectLink row: PosterWallRow;
  @Prop openingVideoKey: string = '';
  onVisible: (g: PosterGroup) => void = () => {};
  onDetail: (g: PosterGroup, posterFile?: string) => void = () => {};
  onFolder: (path: string) => void = () => {};
  onPlay: (path: string) => void = () => {};
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @BuilderParam menu: (g: PosterGroup) => void;

  build() {
    if (this.row.group?.kind === 'tv' || this.row.group?.kind === 'movie') {
      PosterTile({
        title: this.row.title ?? this.row.group.title, episode: this.row.watchBadge, folder: this.row.group.folder !== undefined && this.row.group.video === undefined,
        groupId: this.row.group.id, posterFile: this.row.posterFile, thumbPath: this.row.info.thumbPath,
        onVisible: (): void => {},
        onTap: () => { if (this.row.group !== undefined) this.onDetail(this.row.group, this.row.posterFile); }
      })
        .bindContextMenuByResponseType(this.menu(this.row.group), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
        .bindContextMenuByResponseType(this.menu(this.row.group), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
    } else if (this.row.group?.folder !== undefined) {
      FolderTile({
        name: this.row.group.folder.name, folderCount: this.row.group.folder.folderCount ?? -1, videoCount: this.row.group.folder.videoCount,
        onTap: () => { if (this.row.group?.folder !== undefined) this.onFolder(this.row.group.folder.path); }
      })
        .bindContextMenuByResponseType(this.menu(this.row.group), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
        .bindContextMenuByResponseType(this.menu(this.row.group), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
    } else if (this.row.group?.video !== undefined) {
      Column() {
        VideoTile({
          title: this.row.group.video.name, subtitle: this.row.info.subtitle, badge: this.row.info.badge ?? '',
          audioBadge: this.row.info.audioBadge ?? '', durationText: this.row.info.durationText,
          thumbPath: this.row.info.thumbPath, progress: this.row.info.progress, completed: this.row.info.completed, showProgressBar: true,
          opening: this.openingVideoKey === this.row.group.video.relativePath,
          onTap: () => { if (this.row.group?.video !== undefined) this.onPlay(this.row.group.video.relativePath); }
        })
      }
      .bindContextMenuByResponseType(this.menu(this.row.group), ResponseType.LongPress, { preview: MenuPreviewMode.NONE, systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
      .bindContextMenuByResponseType(this.menu(this.row.group), ResponseType.RightClick, { systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel) })
    }
  }
}
