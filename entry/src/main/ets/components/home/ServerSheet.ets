import { KeyboardAvoidMode, UIContext } from '@kit.ArkUI';
import { Motion } from '../../theme/Motion';
import { Tokens } from '../../theme/Tokens';
import { GlassSurface } from '../GlassSurface';
import { SegmentRow } from '../SegmentRow';
import { SelectRow } from '../SelectRow';
import {
  cleanServerHost, clearedServerForm, defaultServerPort, getServerProtocol, initialPlainConfirmed, isValidSavedServer,
  parsePastedServerUrl, parseRemoteServerAddress, parseServerPortInput, plainConfirmKept
} from '../../data/ServerModel';
import type { PastedServerUrl, SavedServer, ServerAddress, ServerFormFields, ServerProtocol } from '../../data/ServerModel';
import { CredentialVault } from '../../data/CredentialVault';
import { encodeEndpointPath, parseWebDavAddress } from '../../media/WebDavCore';
import { NOT_WEBDAV_MESSAGE } from '../../media/ServerBrowser';
import type { ServerTestResult } from '../../media/ServerBrowser';
import type { WebDavEndpoint } from '../../media/WebDavCore';
import type { common } from '@kit.AbilityKit';
import { SmbDiscovery } from '../../media/SmbDiscovery';
import type { SmbDevice } from '../../media/SmbDiscovery';

export type ServerSheetMode = 'add' | 'edit' | 'password';

export async function removeServerCredential(serverId: string): Promise<void> {
  await new CredentialVault().remove(serverId);
}

export function confirmRemoveServer(ui: UIContext, onRemove: () => void): void {
  ui.showAlertDialog({
    message: '删除此服务器配置？',
    primaryButton: { value: '取消', action: () => {} },
    secondaryButton: { value: '删除', fontColor: Tokens.danger, action: onRemove }
  });
}

type DiscoveryState = 'idle' | 'searching' | 'done';

// The value is an @Prop so a state reset from the sheet (protocol switch) reaches the TextInput; typing echoes back unchanged.
@Component
struct FormField {
  label: string = '';
  @Prop value: string = '';
  hint: string = '';
  inputType: InputType = InputType.Normal;
  enterKey: EnterKeyType = EnterKeyType.Next;
  onChange: (v: string) => void = () => {};
  onSubmitAction: () => void = () => {};

  build() {
    Column({ space: Tokens.space1 }) {
      Text(this.label).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
      TextInput({ placeholder: this.hint, text: this.value })
        .type(this.inputType)
        .enterKeyType(this.enterKey)
        .fontSize(Tokens.fontBody)
        .fontColor(Tokens.text)
        .placeholderColor(Tokens.textSecondary)
        .backgroundColor(Tokens.bg)
        .height(Tokens.touchMin)
        .onChange(this.onChange)
        .onSubmit(() => this.onSubmitAction())
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }
}

// Owns the password: it goes to CredentialVault from here and never reaches the page; the page only sees SavedServer.
@Component
export struct ServerSheet {
  @StorageProp('homeTopInsetVp') private topInset: number = 0;
  @StorageProp('homeBottomInsetVp') private bottomInset: number = 0;
  @State private compactPanel: boolean = false;
  @Prop mode: ServerSheetMode = 'add';
  initial?: SavedServer;
  onSaved: (server: SavedServer) => void = () => {};
  onDeleted: (serverId: string) => void = () => {};
  onTest: (server: SavedServer, password: string) => Promise<ServerTestResult> = async (): Promise<ServerTestResult> => 'unreachable';
  onClose: () => void = () => {};
  onBackHandlerChanged: (handler: (() => void) | undefined) => void = () => {};
  @State name: string = '';
  @State @Watch('endpointEdited') host: string = '';
  @State @Watch('endpointEdited') port: string = '';
  @State path: string = '';
  @State username: string = '';
  @State password: string = '';
  @State private clearStoredPassword: boolean = false;
  @State authIndex: number = 0;
  @State @Watch('endpointEdited') schemeIndex: number = 1;
  @State @Watch('protocolChanged') protocolIndex: number = 0;
  @State domain: string = '';
  @State moreOpen: boolean = false;
  @State message: string = '';
  @State busy: boolean = false;
  @State messageIsError: boolean = false;
  @State plainConfirmed: boolean = false;
  @State devices: SmbDevice[] = [];
  @State private selectedDeviceName: string | undefined = undefined;
  @State discoveryState: DiscoveryState = 'idle';
  private discovery: SmbDiscovery = new SmbDiscovery();
  private endpointKey: string = '';
  private initialSnapshot: string = '';
  private nameEditedByUser: boolean = false;
  private readonly closeFromBack: () => void = (): void => this.requestClose(true);
  private previousKeyboardAvoidMode: KeyboardAvoidMode = KeyboardAvoidMode.OFFSET;

  aboutToAppear(): void {
    const context = this.getUIContext();
    this.previousKeyboardAvoidMode = context.getKeyboardAvoidMode();
    context.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE_WITH_CARET);
    const s: SavedServer | undefined = this.initial;
    if (s !== undefined) {
      this.protocolIndex = getServerProtocol(s) === 'ftp' ? 1 : getServerProtocol(s) === 'smb' ? 2 : 0;
      this.name = s.name;
      this.nameEditedByUser = true;
      this.schemeIndex = s.scheme === 'http' ? 0 : 1;
      this.host = s.host;
      this.port = s.port === undefined ? '' : `${s.port}`;
      this.path = s.path === '/' ? '' : s.path;
      this.username = s.username;
      this.authIndex = s.authType === 'digest' ? 1 : 0;
      this.domain = s.domain ?? '';
      this.moreOpen = this.domain.length > 0;
      this.plainConfirmed = initialPlainConfirmed(s);
    }
    this.endpointKey = this.currentKey();
    this.initialSnapshot = this.formSnapshot();
    this.onBackHandlerChanged(this.closeFromBack);
    this.syncDiscovery();
  }

  private formSnapshot(): string {
    return `${this.protocolIndex}|${this.name}|${this.schemeIndex}|${this.host}|${this.port}|${this.path}|${this.username}|${this.authIndex}|${this.domain}`;
  }

  private isDirty(): boolean {
    return this.clearStoredPassword || this.password.length > 0 || this.formSnapshot() !== this.initialSnapshot;
  }

  private requestClose(confirmIfDirty: boolean): void {
    if (this.busy) return;
    if (!confirmIfDirty || !this.isDirty()) { this.onClose(); return; }
    this.getUIContext().showAlertDialog({
      message: '放弃未保存的服务器配置？',
      primaryButton: { value: '继续编辑', action: () => {} },
      secondaryButton: { value: '放弃', fontColor: Tokens.danger, action: () => this.onClose() }
    });
  }

  aboutToDisappear(): void {
    this.onBackHandlerChanged(undefined);
    this.getUIContext().setKeyboardAvoidMode(this.previousKeyboardAvoidMode);
    this.discovery.stop();
  }

  private currentScheme(): string {
    return this.protocolIndex === 1 ? 'ftp' : this.protocolIndex === 2 ? 'smb' : this.schemeIndex === 1 ? 'https' : 'http';
  }

  private currentKey(): string {
    return `${this.currentScheme()}|${this.host.trim()}|${this.port.trim()}`;
  }

  // The plaintext confirmation only survives while scheme, host and port stay as confirmed.
  private endpointEdited(): void {
    const prev: string[] = this.endpointKey.split('|');
    const next: string[] = this.currentKey().split('|');
    if (!plainConfirmKept({ scheme: prev[0], host: prev[1], port: prev[2] }, { scheme: next[0], host: next[1], port: next[2] })) {
      this.plainConfirmed = false;
    }
    this.endpointKey = this.currentKey();
  }

  private protocolChanged(): void {
    const cleared: ServerFormFields = clearedServerForm();
    this.port = cleared.port;
    this.path = cleared.path;
    this.domain = cleared.domain;
    this.plainConfirmed = cleared.plainConfirmed;
    this.schemeIndex = 1;
    this.moreOpen = false;
    this.message = '';
    this.endpointKey = this.currentKey();
    this.syncDiscovery();
  }

  private syncDiscovery(): void {
    this.discovery.stop();
    this.devices = [];
    this.discoveryState = 'idle';
    if (this.protocolIndex !== 2 || this.mode === 'password') return;
    this.discoveryState = 'searching';
    this.discovery.start(this.getUIContext().getHostContext() as common.Context,
      (device: SmbDevice): void => {
        if (this.devices.some((d: SmbDevice): boolean => d.name === device.name)) return;
        this.devices = this.devices.concat([device]);
      },
      (name: string): void => { this.devices = this.devices.filter((d: SmbDevice): boolean => d.name !== name); },
      (): void => { this.discoveryState = 'done'; });
  }

  private pickDevice(device: SmbDevice): void {
    this.selectedDeviceName = device.name;
    if (!this.nameEditedByUser) this.name = device.name.trim().length > 0 ? device.name.trim() : device.host;
    this.host = device.host;
    this.port = device.port === 445 ? '' : `${device.port}`;
  }

  private deviceSelected(device: SmbDevice): boolean {
    const port: number | undefined | null = parseServerPortInput(this.port);
    return this.selectedDeviceName === device.name && this.host.trim() === device.host &&
      (port === undefined ? 445 : port) === device.port;
  }

  private onHostInput(v: string): void {
    const pasted: PastedServerUrl | undefined = parsePastedServerUrl(v, this.protocolIndex === 1 ? 'ftp' : this.protocolIndex === 2 ? 'smb' : 'webdav');
    if (pasted === undefined) {
      this.host = v;
      return;
    }
    this.host = pasted.host;
    this.port = pasted.port;
    if (this.protocolIndex !== 2) this.path = pasted.path;
    if (this.protocolIndex === 0 && (pasted.scheme === 'http' || pasted.scheme === 'https')) {
      this.schemeIndex = pasted.scheme === 'http' ? 0 : 1;
    }
  }

  private protocolLabel(): string {
    return this.protocolIndex === 1 ? 'FTP' : this.protocolIndex === 2 ? 'SMB' : 'WebDAV';
  }

  // Returns undefined and sets this.message when the form is invalid.
  private collect(): SavedServer | undefined {
    this.messageIsError = true;
    const server: SavedServer | undefined = this.mode === 'password' ? this.initial : this.collectSettings();
    if (server === undefined) return undefined;
    if ((server.scheme === 'ftp' || (this.mode !== 'password' && server.scheme === 'http')) && !this.plainConfirmed) {
      this.message = server.scheme === 'ftp' ? '请先确认 FTP 明文传输风险' : '请先确认 HTTP 明文传输风险';
      return undefined;
    }
    if ((server.scheme === 'ftp' || server.scheme === 'smb') && /[\r\n\0]/.test(this.password)) {
      this.message = '密码不能包含换行符或空字符';
      return undefined;
    }
    return server;
  }

  // SMB has no share to type: the root lists shares. A legacy server keeps the share it was saved with.
  private smbPath(): string {
    const s: SavedServer | undefined = this.initial;
    return s === undefined || s.share === undefined ? '/' : `/${encodeURIComponent(s.share)}${s.path === '/' ? '' : s.path}`;
  }

  private collectSettings(): SavedServer | undefined {
    const initial: SavedServer | undefined = this.initial;
    const protocol: ServerProtocol = this.protocolIndex === 1 ? 'ftp' : this.protocolIndex === 2 ? 'smb' : 'webdav';
    const host: string | undefined = cleanServerHost(this.host);
    if (host === undefined) {
      this.message = this.host.indexOf('@') >= 0 ? '请把账号填在用户名栏' : '请填写有效的主机';
      return undefined;
    }
    const port: number | undefined | null = parseServerPortInput(this.port);
    if (port === null) {
      this.message = '端口应为 1–65535';
      return undefined;
    }
    const rawPath: string = this.path.trim();
    const path: string = rawPath.length === 0 ? '' : rawPath.startsWith('/') ? rawPath : `/${rawPath}`;
    const scheme: string = this.currentScheme();
    const authority: string = `${scheme}://${host}${port === undefined ? '' : `:${port}`}`;
    let endpoint: ServerAddress | undefined;
    if (protocol === 'webdav') {
      try {
        const dav: WebDavEndpoint = parseWebDavAddress(`${authority}${path.length === 0 ? '/' : path}`);
        endpoint = { scheme: dav.scheme, host: dav.host, port: dav.port, path: encodeEndpointPath(dav.path) };
      } catch (_) {
        this.message = '请检查主机和路径';
        return undefined;
      }
    } else {
      endpoint = parseRemoteServerAddress(protocol,
        `${authority}${protocol === 'smb' ? this.smbPath() : path.length === 0 ? '/' : path}`);
      if (endpoint === undefined) {
        this.message = '请检查主机和路径';
        return undefined;
      }
    }
    const domain: string = protocol === 'smb' ? this.domain.trim() : '';
    const server: SavedServer = {
      id: initial !== undefined ? initial.id : `srv-${Date.now()}`,
      name: this.name.trim(),
      protocol: protocol,
      scheme: endpoint.scheme,
      host: endpoint.host,
      port: endpoint.port,
      path: endpoint.path,
      username: this.username.trim(),
      authType: protocol === 'webdav' && this.authIndex === 1 ? 'digest' : 'basic',
      share: endpoint.share,
      domain: domain.length > 0 ? domain : undefined
    };
    if (!isValidSavedServer(server)) {
      this.message = '请填写名称和有效的地址';
      return undefined;
    }
    if (server.username.length === 0 && this.password.length > 0) {
      this.message = '填写密码时需同时填写用户名';
      return undefined;
    }
    if (this.mode === 'add' && server.username.length > 0 && this.password.length === 0) {
      this.message = '填写用户名时需同时填写密码';
      return undefined;
    }
    return server;
  }


  private async test(): Promise<void> {
    const server: SavedServer | undefined = this.collect();
    if (server === undefined || this.busy) return;
    this.busy = true;
    this.messageIsError = false;
    this.message = '正在连接…';
    let password: string = this.password;
    if (this.mode === 'edit' && password.length === 0 && !this.clearStoredPassword && server.username.length > 0) {
      const saved: string | undefined = await new CredentialVault().load(server.id);
      password = saved === undefined ? '' : saved;
    }
    let result: ServerTestResult;
    try {
      result = await this.onTest(server, password);
    } catch (_) {
      result = 'unreachable';
    } finally {
      this.busy = false;
    }
    this.messageIsError = result !== 'ok';
    this.message = result === 'ok' ? '连接成功' : result === 'auth-failed' ? '账号或密码不对' :
      result === 'not-webdav' ? NOT_WEBDAV_MESSAGE : result === 'share-not-found' ? '找不到共享' : '无法连接，请检查地址或网络';
  }

  private async save(): Promise<void> {
    const server: SavedServer | undefined = this.collect();
    if (server === undefined || this.busy) return;
    if (this.mode === 'password' && this.password.length === 0) {
      this.messageIsError = true;
      this.message = '请输入密码';
      return;
    }
    this.busy = true;
    const vault: CredentialVault = new CredentialVault();
    const clearStored: boolean = this.mode === 'edit' && this.clearStoredPassword && this.password.length === 0;
    const credentialUpdated: boolean = this.password.length > 0 ? await vault.save(server.id, this.password) :
      !clearStored || await vault.remove(server.id);
    if (!credentialUpdated) {
      this.busy = false;
      this.messageIsError = true;
      this.message = clearStored ? '无法清除已存密码' : '无法在系统中保存密码';
      return;
    }
    this.busy = false;
    this.password = '';
    this.onSaved(server);
  }

  private confirmRemoval(): void {
    if (this.busy) return;
    confirmRemoveServer(this.getUIContext(), (): void => { void this.performDelete(); });
  }

  private async performDelete(): Promise<void> {
    const initial: SavedServer | undefined = this.initial;
    if (initial === undefined || this.busy) return;
    this.busy = true;
    await new CredentialVault().remove(initial.id);
    this.onDeleted(initial.id);
  }

  @Builder
  private action(label: string, primary: boolean, onTap: () => void) {
    Text(label)
      .fontSize(Tokens.fontBody)
      .fontColor(primary ? Tokens.accent : Tokens.textSecondary)
      .opacity(this.busy ? 0.4 : 1)
      .enabled(!this.busy)
      .padding({ left: Tokens.space3, right: Tokens.space3 })
      .height(Tokens.touchMin)
      .onClick(() => { if (!this.busy) onTap(); })
  }

  @Builder
  private nearby() {
    Column({ space: Tokens.space1 }) {
      Row() {
        Text('附近的设备').fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).layoutWeight(1)
        Text(this.discoveryState === 'searching' ? '停止' : '重新搜索').fontSize(Tokens.fontCaption)
          .fontColor(Tokens.accent)
          .constraintSize({ minWidth: Tokens.touchMin })
          .textAlign(TextAlign.Center)
          .height(Tokens.touchMin)
          .onClick(() => {
            if (this.discoveryState === 'searching') {
              this.discovery.stop();
              this.discoveryState = 'idle';
            } else {
              this.syncDiscovery();
            }
          })
      }
      .width('100%')
      if (this.discoveryState === 'searching') {
        Row({ space: Tokens.space2 }) {
          LoadingProgress().width(18).height(18).color(Tokens.textSecondary)
          Text('正在搜索…').fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
        }
      } else if (this.discoveryState === 'done' && this.devices.length === 0) {
        Text('未发现设备，请手动填写').fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
      }
      ForEach(this.devices, (device: SmbDevice) => {
          Row({ space: Tokens.space2 }) {
            Text(device.name).fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(device.host).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary).maxLines(1)
            if (this.deviceSelected(device)) {
              SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(18).fontColor([Tokens.accent])
                .accessibilityLevel('no')
            }
          }
          .width('100%')
          .height(Tokens.touchMin)
          .padding({ left: Tokens.space2, right: Tokens.space2 })
          .borderRadius(Tokens.radiusM)
          .backgroundColor(this.deviceSelected(device) ? Tokens.accentSoft : Color.Transparent)
          .accessibilitySelected(this.deviceSelected(device))
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 8 }))
            .animation({ curve: Motion.springList }))
          .onClick(() => this.pickDevice(device))
        }, (device: SmbDevice) => device.name)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  build() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor(Tokens.scrim).onClick(() => this.requestClose(true))
        .transition(TransitionEffect.OPACITY.animation({ duration: Motion.fadeFast }))
      Column() {
        GlassSurface({ radius: Tokens.radiusL, opaquePanel: true }) {
          Column({ space: Tokens.space3 }) {
              Row() {
                Text(this.mode === 'add' ? '添加服务器'
                  : this.mode === 'edit' ? '编辑服务器'
                  : (this.name !== '' ? `输入密码 · ${this.name}` : '输入密码'))
                  .fontSize(Tokens.fontHeadline).fontColor(Tokens.text).layoutWeight(1)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Button({ type: ButtonType.Circle }) {
                  SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(18).fontColor([Tokens.textSecondary])
                }
                .width(Tokens.touchMin).height(Tokens.touchMin).backgroundColor(Color.Transparent)
                .accessibilityText('关闭')
                .enabled(!this.busy)
                .onClick(() => this.requestClose(true))
              }.width('100%').flexShrink(0)
              if (this.message.length > 0) {
                Text(this.message).fontSize(Tokens.fontCaption).fontColor(this.messageIsError ? Tokens.danger : Tokens.text)
                  .width('100%').flexShrink(0)
              }
              Scroll() {
                Column({ space: Tokens.space3 }) {
              if (this.mode === 'add') {
                SelectRow({ title: '协议', options: ['WebDAV', 'FTP', 'SMB'], selectedIndex: this.protocolIndex })
              } else if (this.mode === 'edit') {
                Row() {
                  Text('协议').fontSize(Tokens.fontTitle).fontColor(Tokens.text).layoutWeight(1)
                  Text(this.protocolLabel()).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
                }
                .width('100%')
                .height(Tokens.touchMin)
              }
              if (this.mode !== 'password') {
                FormField({ label: '名称', value: this.name, hint: '例如：家里的 NAS', onChange: (v: string): void => {
                  if (this.name !== v) this.nameEditedByUser = true;
                  this.name = v;
                } })
                if (this.protocolIndex === 2) {
                  this.nearby()
                }
                if (this.protocolIndex === 0) {
                  SegmentRow({ title: '连接', options: ['HTTP', 'HTTPS'], selectedIndex: this.schemeIndex })
                }
                FormField({ label: '主机', value: this.host, hint: '例如 nas.local', onChange: (v: string): void => { this.onHostInput(v); } })
                FormField({ label: '端口', value: this.port, hint: `${defaultServerPort(this.currentScheme())}`, inputType: InputType.Number,
                  onChange: (v: string): void => { this.port = v.replace(/[^0-9]/g, ''); } })
                if (this.protocolIndex !== 2) {
                  FormField({ label: '路径', value: this.path, hint: this.protocolIndex === 0 ? '例如 /dav' : '例如 /video',
                    onChange: (v: string): void => { this.path = v; } })
                }
                FormField({ label: '用户名', value: this.username, hint: '匿名访问请留空', onChange: (v: string): void => { this.username = v; } })
              }
              FormField({ label: '密码', value: this.password,
                hint: this.mode === 'edit' && !this.clearStoredPassword ? '留空则保持不变' : '', inputType: InputType.Password,
                enterKey: EnterKeyType.Done, onChange: (v: string): void => {
                  this.password = v;
                  if (v.length > 0) this.clearStoredPassword = false;
                },
                onSubmitAction: (): void => { void this.save(); } })
              if (this.mode === 'edit' && this.password.length === 0) {
                Row({ space: Tokens.space2 }) {
                  Text('保存时清除已存密码').fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.clearStoredPassword })
                    .accessibilityText('保存时清除已存密码')
                    .enabled(!this.busy)
                    .onChange((on: boolean): void => { this.clearStoredPassword = on; })
                }
                .width('100%').constraintSize({ minHeight: Tokens.touchMin })
              }
              if (this.mode !== 'password' && this.protocolIndex === 0) {
                SegmentRow({ title: '认证方式', options: ['Basic', 'Digest'], selectedIndex: this.authIndex })
              }
              if (this.mode !== 'password' && this.protocolIndex === 2) {
                if (this.moreOpen) {
                  FormField({ label: '域', value: this.domain, hint: '例如 WORKGROUP（可留空）', onChange: (v: string): void => { this.domain = v; } })
                } else {
                  Text('更多').fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
                    .constraintSize({ minWidth: Tokens.touchMin }).height(Tokens.touchMin)
                    .padding({ right: Tokens.space3 })
                    .onClick(() => { this.moreOpen = true; })
                }
              }
              if (this.protocolIndex === 1 || (this.mode !== 'password' && this.protocolIndex === 0 && this.schemeIndex === 0)) {
                Row({ space: Tokens.space2 }) {
                  Text(this.protocolIndex === 1 ? 'FTP 会以明文传输数据与密码，仅在可信的局域网中使用' :
                    'HTTP 会以明文传输数据与密码，仅在可信的局域网中使用').fontSize(Tokens.fontCaption)
                    .fontColor(Tokens.textSecondary).layoutWeight(1)
                  Toggle({ type: ToggleType.Switch, isOn: this.plainConfirmed })
                    .accessibilityText(this.protocolIndex === 1 ? '确认 FTP 明文传输风险' : '确认 HTTP 明文传输风险')
                    .onChange((on: boolean): void => { this.plainConfirmed = on; })
                }
                .width('100%')
              }
                }.width('100%').alignItems(HorizontalAlign.Start)
              }.width('100%').constraintSize({ maxHeight: 420 }).scrollBar(BarState.Auto).flexShrink(1)
              Row({ space: Tokens.space1 }) {
                if (this.mode === 'edit') {
                  Text('删除服务器').fontSize(Tokens.fontBody).fontColor(Tokens.danger)
                    .opacity(this.busy ? 0.4 : 1).enabled(!this.busy)
                    .height(Tokens.touchMin).padding({ left: Tokens.space2, right: Tokens.space3 })
                    .onClick(() => { if (!this.busy) this.confirmRemoval(); })
                }
                Blank()
                if (this.busy) {
                  LoadingProgress().width(20).height(20).color(Tokens.accent)
                }
                if (this.mode !== 'password') {
                  this.action('测试连接', false, () => { void this.test(); })
                }
                this.action('保存', true, () => { void this.save(); })
              }
              .width('100%').flexShrink(0)
          }
          .width('100%').constraintSize({ maxHeight: '100%' }).padding(Tokens.space4)
        }
      }
      .width('90%')
      .constraintSize({ maxWidth: 420, maxHeight: '85%' })
      .borderRadius(Tokens.radiusL)
      .clip(true)
        .transition(TransitionEffect.OPACITY.combine(this.compactPanel
          ? TransitionEffect.move(TransitionEdge.BOTTOM) : TransitionEffect.scale({ x: 0.94, y: 0.94 }))
          .animation({ curve: Motion.springPanel }))
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topInset + Tokens.space2, bottom: this.bottomInset + Tokens.space2 })
    .onAreaChange((_old: Area, area: Area) => { this.compactPanel = Number(area.width) < Number(area.height); })
  }
}
