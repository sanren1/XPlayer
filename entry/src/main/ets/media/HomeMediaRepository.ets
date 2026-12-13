import { MediaItem } from './MediaItem';

/** API 24 source groups are visual collections, not persistent folders. */
export type MediaSourceId = 'recent' | 'this-selection';
export type MediaLoadStatus = 'loading' | 'available' | 'empty' | 'unavailable' | 'permission-required' | 'error';

export interface MediaSourceInfo {
  readonly id: MediaSourceId;
  readonly title: string;
  readonly detail: string;
}

export interface MediaLoadResult {
  readonly sourceId: MediaSourceId;
  readonly status: MediaLoadStatus;
  readonly items: ReadonlyArray<MediaItem>;
  readonly message: string;
  readonly developmentPreview: boolean;
}

export interface MediaRepository {
  getSources(): ReadonlyArray<MediaSourceInfo>;
  load(sourceId: MediaSourceId): Promise<MediaLoadResult>;
  addPickedVideo(uri: string): void;
}

/** API 24 media-source boundary. It does not load or inspect media content. */
export interface MediaSource {
  readonly id: MediaSourceId;
  load(): Promise<MediaLoadResult>;
}

export const HOME_MEDIA_SOURCES: ReadonlyArray<MediaSourceInfo> = [
  { id: 'recent', title: '最近打开', detail: '应用内来源分组' },
  { id: 'this-selection', title: '本次选择', detail: '当前会话' }
];

export class RecentMediaSource implements MediaSource {
  readonly id: MediaSourceId = 'recent';
  private records: ReadonlyArray<MediaItem> = [];

  setRecords(records: ReadonlyArray<MediaItem>): void {
    this.records = records.slice();
  }

  async load(): Promise<MediaLoadResult> {
    return {
      sourceId: this.id,
      status: this.records.length > 0 ? 'available' : 'empty',
      items: this.records.slice(),
      message: this.records.length > 0 ? '' : '暂无最近播放记录。选择视频并开始播放后，它会出现在这里。',
      developmentPreview: false
    };
  }
}

export class SessionSelectionMediaSource implements MediaSource {
  readonly id: MediaSourceId = 'this-selection';
  private readonly selectedItems: MediaItem[] = [];
  private nextPickedId: number = 1;

  addPickedVideo(uri: string): void {
    if (uri.length === 0) return;
    const item: MediaItem = {
      id: `picked-session-${this.nextPickedId}`,
      uri,
      title: `已选择的视频 ${this.nextPickedId}`
    };
    this.nextPickedId += 1;
    this.selectedItems.unshift(item);
  }

  async load(): Promise<MediaLoadResult> {
    return {
      sourceId: this.id,
      status: this.selectedItems.length > 0 ? 'permission-required' : 'empty',
      items: this.selectedItems.slice(),
      message: this.selectedItems.length > 0 ? '选择器已返回项目；读取授权与 URI 有效性尚未在 API 24 设备验证。' : '使用系统文件选择器添加视频。',
      developmentPreview: false
    };
  }
}

export class HomeMediaRepository implements MediaRepository {
  private readonly sources: Map<MediaSourceId, MediaSource> = new Map<MediaSourceId, MediaSource>([
    ['recent', new RecentMediaSource()],
    ['this-selection', new SessionSelectionMediaSource()]
  ]);
  getSources(): ReadonlyArray<MediaSourceInfo> {
    return HOME_MEDIA_SOURCES;
  }

  setRecentRecords(records: ReadonlyArray<MediaItem>): void {
    const source: MediaSource | undefined = this.sources.get('recent');
    if (source instanceof RecentMediaSource) source.setRecords(records);
  }

  async load(sourceId: MediaSourceId): Promise<MediaLoadResult> {
    const source: MediaSource | undefined = this.sources.get(sourceId);
    if (source === undefined) {
      return { sourceId, status: 'unavailable', items: [], message: '此媒体来源当前不可用。', developmentPreview: false };
    }
    return source.load();
  }

  addPickedVideo(uri: string): void {
    const selectionSource: MediaSource | undefined = this.sources.get('this-selection');
    if (selectionSource instanceof SessionSelectionMediaSource) selectionSource.addPickedVideo(uri);
  }
}
