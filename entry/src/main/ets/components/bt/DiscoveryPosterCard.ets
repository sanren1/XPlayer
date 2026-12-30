import { SymbolGlyphModifier } from '@kit.ArkUI';
import { fileUri } from '@kit.CoreFileKit';
import { MaterialLevelOption } from '../../data/PreferencesModel';
import { DiscoveryWorkItem, OwnedBadgeKind } from '../../media/AggregateDiscoveryModel';
import { WatchMarkStatus } from '../../media/WatchMarkModel';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { immersiveMenuMaterial } from '../GlassSurface';

function badgeLabel(badge: OwnedBadgeKind): string {
  if (badge === 'both') return '本地·服务器';
  if (badge === 'local') return '本地';
  if (badge === 'server') return '服务器';
  return '';
}

function metaLabel(rating: number | undefined, year: number | undefined): string {
  const parts: Array<string> = [];
  if (rating !== undefined && Number.isFinite(rating) && rating > 0) {
    parts.push(`${rating.toFixed(1)} 分`);
  }
  if (year !== undefined && Number.isInteger(year) && year > 0) {
    parts.push(`${year}`);
  }
  return parts.join(' · ');
}

/** 2:3 discovery poster card with owned badge, 2-line title, and compact rating/year caption. */
@Component
export struct DiscoveryPosterCard {
  work: DiscoveryWorkItem = { key: '', category: 'anime', title: '' };
  @Prop title: string = '';
  @Prop @Watch('resolveCover') posterUrl: string | undefined = undefined;
  @Prop @Watch('resolveCover') tmdbPosterPath: string | undefined = undefined;
  @Prop @Watch('syncBadge') badge: OwnedBadgeKind = 'none';
  @Consume('ownedSnapshotVersion') @Watch('syncBadge') private snapshotVersion: number = 0;
  @Consume('watchMarkVersion') private watchMarkVersion: number = 0;
  @Prop watchStatus: WatchMarkStatus | undefined = undefined;
  @Prop useWatchStatusProp: boolean = false;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;
  @StorageLink('xp_material_level') private materialLevel: MaterialLevelOption = 'adaptive';
  @Prop rating: number | undefined = undefined;
  @Prop year: number | undefined = undefined;
  @State private currentBadge: OwnedBadgeKind = 'none';
  @State private resolvedFilePath: string = '';
  @State private tapping: boolean = false;
  resolveBadge: (() => OwnedBadgeKind) | undefined = undefined;
  resolveWatchStatus: ((key: string) => WatchMarkStatus | undefined) | undefined = undefined;
  onSetWatchStatus: ((work: DiscoveryWorkItem, status: WatchMarkStatus | undefined) => void) | undefined = undefined;
  resolvePoster: (posterPath: string) => Promise<string | undefined> = async (): Promise<string | undefined> => undefined;
  resolveRemotePoster: ((posterUrl: string) => Promise<string | undefined>) | undefined = undefined;
  peekPosterPath: ((cacheKey: string) => string | undefined) | undefined = undefined;
  onTap: () => void = () => {};

  private alive: boolean = false;
  private resolveSeq: number = 0;
  private lastCoverKey: string = '';

  aboutToAppear(): void {
    this.alive = true;
    this.syncBadge();
    this.resolveCover();
  }

  private syncBadge(): void {
    if (this.snapshotVersion >= 0 && this.resolveBadge !== undefined) {
      this.currentBadge = this.resolveBadge();
    } else {
      this.currentBadge = this.badge;
    }
  }

  private currentWatchStatus(): WatchMarkStatus | undefined {
    if (this.useWatchStatusProp) {
      return this.watchStatus;
    }
    if (this.watchMarkVersion < 0 || this.resolveWatchStatus === undefined || this.work.key.length === 0) {
      return undefined;
    }
    return this.resolveWatchStatus(this.work.key);
  }

  private cardAccessibilityText(): string {
    const parts: Array<string> = [this.title];
    const status: WatchMarkStatus | undefined = this.currentWatchStatus();
    if (status === 'want') parts.push('想看');
    else if (status === 'watched') parts.push('看过');
    if (this.currentBadge !== 'none') parts.push(badgeLabel(this.currentBadge));
    return parts.join('，');
  }

  @Builder
  private cardContextMenu() {
    Menu() {
      if (this.currentWatchStatus() !== 'want') {
        MenuItem({
          content: '标记想看',
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.star_fill')).fontSize(16).fontColor([Tokens.accent])
        })
          .onClick((): void => {
            if (this.onSetWatchStatus !== undefined && this.work.key.length > 0) {
              this.onSetWatchStatus(this.work, 'want');
            }
          })
      } else {
        MenuItem({
          content: '取消想看',
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.xmark_circle_fill')).fontSize(16).fontColor([Tokens.textSecondary])
        })
          .onClick((): void => {
            if (this.onSetWatchStatus !== undefined && this.work.key.length > 0) {
              this.onSetWatchStatus(this.work, undefined);
            }
          })
      }
      if (this.currentWatchStatus() !== 'watched') {
        MenuItem({
          content: '标记看过',
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.checkmark_circle_fill')).fontSize(16).fontColor([Tokens.accent])
        })
          .onClick((): void => {
            if (this.onSetWatchStatus !== undefined && this.work.key.length > 0) {
              this.onSetWatchStatus(this.work, 'watched');
            }
          })
      } else {
        MenuItem({
          content: '取消看过',
          symbolStartIcon: new SymbolGlyphModifier($r('sys.symbol.xmark_circle_fill')).fontSize(16).fontColor([Tokens.textSecondary])
        })
          .onClick((): void => {
            if (this.onSetWatchStatus !== undefined && this.work.key.length > 0) {
              this.onSetWatchStatus(this.work, undefined);
            }
          })
      }
    }
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.resolveSeq += 1;
  }

  private resolveCover(): void {
    const remoteUrl: string | undefined = this.posterUrl;
    if (remoteUrl !== undefined && remoteUrl.length > 0) {
      if (this.resolveRemotePoster === undefined) {
        this.lastCoverKey = `raw:${remoteUrl}`;
        this.resolvedFilePath = '';
        return;
      }
      const key: string = `remote:${remoteUrl}`;
      if (key === this.lastCoverKey) return;
      this.lastCoverKey = key;
      const hit: string | undefined = this.peekPosterPath !== undefined ? this.peekPosterPath(key) : undefined;
      if (hit !== undefined && hit.length > 0) {
        this.resolveSeq += 1;
        this.resolvedFilePath = hit;
        return;
      }
      this.resolvedFilePath = '';
      const seq: number = ++this.resolveSeq;
      void this.resolveRemotePoster(remoteUrl).then((filePath: string | undefined): void => {
        if (!this.alive || this.resolveSeq !== seq) return;
        this.resolvedFilePath = filePath ?? '';
      }).catch((): void => {
        if (this.alive && this.resolveSeq === seq) this.resolvedFilePath = '';
      });
      return;
    }

    const path: string | undefined = this.tmdbPosterPath;
    if (path !== undefined && path.length > 0) {
      const key: string = `tmdb:${path}`;
      if (key === this.lastCoverKey) return;
      this.lastCoverKey = key;
      const hit: string | undefined = this.peekPosterPath !== undefined ? this.peekPosterPath(key) : undefined;
      if (hit !== undefined && hit.length > 0) {
        this.resolveSeq += 1;
        this.resolvedFilePath = hit;
        return;
      }
      this.resolvedFilePath = '';
      const seq: number = ++this.resolveSeq;
      void this.resolvePoster(path).then((filePath: string | undefined): void => {
        if (!this.alive || this.resolveSeq !== seq) return;
        this.resolvedFilePath = filePath ?? '';
      }).catch((): void => {
        if (this.alive && this.resolveSeq === seq) this.resolvedFilePath = '';
      });
      return;
    }

    this.lastCoverKey = '';
    this.resolvedFilePath = '';
  }

  private imageSource(): string | undefined {
    if (this.resolvedFilePath.length > 0) {
      return fileUri.getUriFromPath(this.resolvedFilePath);
    }
    if (this.posterUrl !== undefined && this.posterUrl.length > 0 && this.resolveRemotePoster === undefined) {
      return this.posterUrl;
    }
    return undefined;
  }

  build() {
    Column({ space: Tokens.space2 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.imageSource() !== undefined) {
          Image(this.imageSource() as string)
            .sourceSize({ width: 342, height: 513 })
            .draggable(false)
            .interpolation(ImageInterpolation.High)
            .width('100%')
            .height('100%')
            .objectFit(ImageFit.Cover)
            .borderRadius(Tokens.radiusM)
            .clip(true)
            .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: Curve.EaseOut }))
        } else {
          Column() {
            SymbolGlyph($r('sys.symbol.video_fill'))
              .fontSize(32)
              .fontColor([Tokens.textSecondary])
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }
        if (this.currentWatchStatus() !== undefined || this.currentBadge !== 'none') {
          Row() {
            if (this.currentWatchStatus() === 'want') {
              Row({ space: 2 }) {
                SymbolGlyph($r('sys.symbol.star_fill')).fontSize(11).fontColor(['#FFD166'])
                Text('想看')
                  .fontSize(Tokens.fontCaption)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .maxLines(1)
              }
              .padding({ left: 6, right: Tokens.space2, top: 3, bottom: 3 })
              .backgroundColor(Tokens.scrim)
              .borderRadius(Tokens.radiusS)
              .alignItems(VerticalAlign.Center)
            } else if (this.currentWatchStatus() === 'watched') {
              Row({ space: 2 }) {
                SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(11).fontColor([Tokens.accentOnDark])
                Text('看过')
                  .fontSize(Tokens.fontCaption)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .maxLines(1)
              }
              .padding({ left: 6, right: Tokens.space2, top: 3, bottom: 3 })
              .backgroundColor(Tokens.scrim)
              .borderRadius(Tokens.radiusS)
              .alignItems(VerticalAlign.Center)
            }
            Blank()
            if (this.currentBadge !== 'none') {
              Text(badgeLabel(this.currentBadge))
                .fontSize(Tokens.fontCaption)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .padding({ left: Tokens.space2, right: Tokens.space2, top: 3, bottom: 3 })
                .backgroundColor(Tokens.scrim)
                .borderRadius(Tokens.radiusS)
                .maxLines(1)
            }
          }
          .width('100%')
          .padding(Tokens.space2)
          .alignItems(VerticalAlign.Center)
          .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .aspectRatio(2 / 3)
      .backgroundColor(Tokens.surface)
      .borderRadius(Tokens.radiusM)
      .clip(true)

      Column({ space: 2 }) {
        Text(this.title)
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.text)
          .fontWeight(FontWeight.Medium)
          .lineHeight(18)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (metaLabel(this.rating, this.year).length > 0) {
          Text(metaLabel(this.rating, this.year))
            .fontSize(Tokens.fontCaption)
            .fontColor(Tokens.textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .accessibilityText(this.cardAccessibilityText())
    .scale({ x: this.tapping ? 0.97 : 1, y: this.tapping ? 0.97 : 1 })
    .animation({ curve: Motion.springQuick })
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) this.tapping = true;
      else if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.tapping = false;
    })
    .focusable(true)
    .hoverEffect(HoverEffect.Highlight)
    .onClick((): void => this.onTap())
    .bindContextMenuByResponseType(this.cardContextMenu, ResponseType.LongPress, {
      preview: MenuPreviewMode.NONE,
      systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel)
    })
    .bindContextMenuByResponseType(this.cardContextMenu, ResponseType.RightClick, {
      systemMaterial: immersiveMenuMaterial(this.materialEnabled, this.materialLevel)
    })
  }
}
