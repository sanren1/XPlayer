import { fileUri, statfs } from '@kit.CoreFileKit';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { formatSize } from '../../data/MediaInfoModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { ListRow } from '../ListRow';
import { SheetDialog } from '../SheetDialog';
import { TouchFeedback } from '../TouchFeedback';

const USER_STORAGE_PREFIX: string = '/storage/Users/currentUser';

function normalizeDirPath(path: string): string {
  const trimmed: string = path.trim();
  if (trimmed.length === 0) return '';
  return trimmed.replace(/\/+$/, '') || '/';
}

function formatReadablePath(path: string): string {
  const normalized: string = normalizeDirPath(path);
  if (normalized === '') return '';
  if (normalized === USER_STORAGE_PREFIX) return '我的平板';
  if (normalized.startsWith(USER_STORAGE_PREFIX + '/')) {
    return '我的平板 / ' + normalized.slice(USER_STORAGE_PREFIX.length + 1).split('/').join(' / ');
  }
  return normalized;
}

@CustomDialog
export struct LocalTargetSheet {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  folders: Array<SavedLocalFolder> = [];
  currentPath: string = '';
  @State private freeSpace: Map<string, string> = new Map<string, string>();
  private paths: Map<string, string> = new Map<string, string>();
  private normalizedCurrentPath: string = '';
  private visible: boolean = false;
  title: string = '复制到本地';
  onSelect: (uri?: string) => void = () => {};
  onClose: () => void = () => {};

  aboutToAppear(): void {
    this.visible = true;
    this.normalizedCurrentPath = normalizeDirPath(this.currentPath);
    for (const folder of this.folders) {
      try {
        const path: string = normalizeDirPath(new fileUri.FileUri(folder.uri).path);
        if (path !== '') this.paths.set(folder.uri, path);
      } catch (_) {
        // Keep URI selection working even when FileUri conversion is unavailable.
      }
      if (folder.status !== 'authorization-lost') void this.loadSpace(folder.uri);
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async loadSpace(uri: string): Promise<void> {
    try {
      const path: string = this.paths.get(uri) ?? normalizeDirPath(new fileUri.FileUri(uri).path);
      if (path === '') return;
      this.paths.set(uri, path);
      const bytes: number = await statfs.getFreeSize(path);
      if (this.visible) this.freeSpace.set(uri, '可用 ' + formatSize(bytes));
    } catch {
      // Some document providers cannot report free space. Selection still uses the original URI.
    }
  }

  private isCurrentFolder(uri: string): boolean {
    if (this.normalizedCurrentPath === '') return false;
    return this.paths.get(uri) === this.normalizedCurrentPath;
  }

  private parentPath(uri: string): string | undefined {
    const path: string | undefined = this.paths.get(uri);
    if (!path) return undefined;
    const parent: string = path.slice(0, path.lastIndexOf('/')) || '/';
    return formatReadablePath(parent);
  }

  private hasLostFolder(): boolean {
    return this.folders.some((folder: SavedLocalFolder): boolean => folder.status === 'authorization-lost');
  }

  build() {
    SheetDialog({
      title: this.title,
      panelMotion: true,
      onClose: (): void => { this.controller.close(); this.onClose(); }
    }) {
      Column({ space: Tokens.space3 }) {
        if (this.normalizedCurrentPath !== '') {
          Row({ space: Tokens.space3 }) {
            SymbolGlyph($r('sys.symbol.folder_fill'))
              .fontSize(18)
              .fontColor([Tokens.accent])
            Column({ space: 2 }) {
              Text('当前目录')
                .fontSize(Tokens.fontCaption)
                .fontColor(Tokens.textSecondary)
              Text(formatReadablePath(this.normalizedCurrentPath))
                .fontSize(Tokens.fontBody)
                .fontColor(Tokens.text)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .copyOption(CopyOptions.InApp)
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space3, bottom: Tokens.space3 })
          .borderRadius(Tokens.radiusM)
          .backgroundColor(Tokens.card)
        }

        if (this.folders.length > 0) {
          GroupCard({ header: '已授权目录' }) {
            ForEach(this.folders, (folder: SavedLocalFolder, index: number) => {
              if (index > 0) RowDivider()
              Column() {
                ListRow({
                  symbol: $r('sys.symbol.folder_fill'),
                  title: folder.title,
                  detail: this.parentPath(folder.uri),
                  selected: this.isCurrentFolder(folder.uri),
                  checked: this.isCurrentFolder(folder.uri),
                  trailing: folder.status === 'authorization-lost'
                    ? '需重新授权'
                    : (this.freeSpace.get(folder.uri) ?? (this.isCurrentFolder(folder.uri) ? '当前' : undefined)),
                  onTap: (): void => this.select(folder.uri)
                })
              }
              .width('100%')
              .enabled(folder.status !== 'authorization-lost')
              .opacity(folder.status === 'authorization-lost' ? 0.55 : 1)
            }, (folder: SavedLocalFolder) => `${folder.uri}|${folder.status}`)
          }
        }

        GroupCard() {
          Row({ space: Tokens.space3 }) {
            SymbolGlyph($r('sys.symbol.plus_circle_fill'))
              .fontSize(20)
              .fontColor([Tokens.accent])
            Text(this.hasLostFolder() ? '选择其他目录或重新授权' : (this.folders.length > 0 ? '选择其他目录' : '选择本地目录'))
              .fontSize(Tokens.fontTitle)
              .fontWeight(FontWeight.Medium)
              .fontColor(Tokens.accent)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(16)
              .fontColor([Tokens.textSecondary])
          }
          .width('100%')
          .constraintSize({ minHeight: Tokens.touchMin })
          .padding({ left: Tokens.space4, right: Tokens.space4, top: Tokens.space2, bottom: Tokens.space2 })
          .borderRadius(Tokens.radiusM)
          .attributeModifier(new TouchFeedback(this.getUIContext()))
          .onClick((): void => this.select())
        }
      }
      .width('100%')
    }
  }

  private select(uri?: string): void {
    this.controller.close();
    this.onSelect(uri);
  }
}
