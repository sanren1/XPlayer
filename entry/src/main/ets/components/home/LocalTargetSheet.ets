import { fileUri, statfs } from '@kit.CoreFileKit';
import { SavedLocalFolder } from '../../data/LocalFolderModel';
import { formatSize } from '../../data/MediaInfoModel';
import { Tokens } from '../../theme/Tokens';
import { GroupCard, RowDivider } from '../GroupCard';
import { ListRow } from '../ListRow';
import { SheetDialog } from '../SheetDialog';

@CustomDialog
export struct LocalTargetSheet {
  controller: CustomDialogController = new CustomDialogController({ builder: undefined });
  folders: Array<SavedLocalFolder> = [];
  currentPath: string = '';
  @State private freeSpace: Map<string, string> = new Map<string, string>();
  private paths: Map<string, string> = new Map<string, string>();
  private visible: boolean = false;
  title: string = '复制到本地';
  onSelect: (uri?: string) => void = () => {};
  onClose: () => void = () => {};

  aboutToAppear(): void {
    this.visible = true;
    for (const folder of this.folders) {
      if (folder.status !== 'authorization-lost') void this.loadSpace(folder.uri);
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async loadSpace(uri: string): Promise<void> {
    try {
      const path = new fileUri.FileUri(uri).path.replace(/\/+$/, '') || '/';
      this.paths.set(uri, path);
      const bytes = await statfs.getFreeSize(path);
      if (this.visible) this.freeSpace.set(uri, '可用 ' + formatSize(bytes));
    } catch {
      // Some document providers cannot report free space. Selection still uses the original URI.
    }
  }

  private parentPath(uri: string): string | undefined {
    const path = this.paths.get(uri);
    if (!path) return undefined;
    return path.slice(0, path.lastIndexOf('/')) || '/';
  }

  build() {
    SheetDialog({
      title: this.title,
      panelMotion: true,
      onClose: (): void => { this.controller.close(); this.onClose(); }
    }) {
      if (this.currentPath !== '') {
        Text('当前目录  ' + this.currentPath)
          .fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
          .width('100%').copyOption(CopyOptions.InApp)
      }
      GroupCard() {
        ForEach(this.folders, (folder: SavedLocalFolder) => {
          Column() {
            ListRow({
              symbol: $r('sys.symbol.folder_fill'),
              title: this.paths.get(folder.uri) === this.currentPath ? '当前目录 · ' + folder.title : folder.title,
              detail: this.parentPath(folder.uri),
              selected: this.paths.get(folder.uri) === this.currentPath,
              trailing: folder.status === 'authorization-lost' ? '需重新授权' : this.freeSpace.get(folder.uri),
              onTap: (): void => this.select(folder.uri)
            })
          }.enabled(folder.status !== 'authorization-lost').opacity(folder.status === 'authorization-lost' ? 0.55 : 1)
          RowDivider()
        }, (folder: SavedLocalFolder) => `${folder.uri}|${folder.status}`)
        ListRow({
          symbol: $r('sys.symbol.folder_fill'),
          title: this.folders.some((folder: SavedLocalFolder): boolean => folder.status === 'authorization-lost')
            ? '选择目录或重新授权…' : '其他目录…',
          onTap: (): void => this.select()
        })
      }
    }
  }
  private select(uri?: string): void {
    this.controller.close();
    this.onSelect(uri);
  }
}
