import { Tokens } from '../../../theme/Tokens';
import { immersiveMenuMaterial } from '../../GlassSurface';

export interface SettingsChoice {
  readonly title: string;
  readonly options: Array<string>;
  readonly selected: number;
  readonly onSelect: (index: number) => void;
}

@Builder
export function settingsGroupHeader(title: string) {
  ListItem() {
    Text(title).fontSize(14).fontColor(Tokens.textSecondary)
      .width('100%').padding({ left: 16, top: 16, bottom: 8 })
  }
}

@Builder
export function mpvEngineNotice(onSwitchToMpv: () => void) {
  ListItem() {
    mpvEngineNoticeContent(onSwitchToMpv)
  }
}

@Builder
export function mpvEngineNoticeContent(onSwitchToMpv: () => void) {
  Row({ space: 12 }) {
    SymbolGlyph($r('sys.symbol.info_circle_fill')).fontSize(18).fontColor([Tokens.accent])
    Text('当前默认引擎为 AVPlayer，以下选项仅 MPV 生效')
      .fontSize(Tokens.fontCaption)
      .fontColor(Tokens.textSecondary)
      .layoutWeight(1)
    Text('切至 MPV')
      .fontSize(Tokens.fontCaption)
      .fontWeight(FontWeight.Medium)
      .fontColor(Tokens.accent)
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .constraintSize({ minHeight: Tokens.touchMin })
      .borderRadius(Tokens.radiusS)
      .backgroundColor(Tokens.accentSoft)
      .onClick((): void => onSwitchToMpv())
  }
  .width('100%')
  .padding({ left: 14, right: 12, top: 10, bottom: 10 })
  .margin({ top: 8 })
  .borderRadius(Tokens.radiusM)
  .backgroundColor(Tokens.card)
}

@Component
export struct SwitchRow {
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop isEnabled: boolean = true;
  @Link on: boolean;
  build() {
    ControlledSwitchRow({ title: this.title, detail: this.detail, isEnabled: this.isEnabled, on: this.on,
      onToggle: (value: boolean): void => { this.on = value; } })
  }
}

@Component
export struct ControlledSwitchRow {
  @Prop title: string = '';
  @Prop detail: string = '';
  @Prop isEnabled: boolean = true;
  @Prop on: boolean = false;
  onToggle: (value: boolean) => void = () => {};
  build() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(this.title).fontSize(Tokens.fontBody).fontColor(Tokens.text)
        if (this.detail !== '') {
          Text(this.detail).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.on })
        .selectedColor(Tokens.accentFill)
        .accessibilityText(this.title).onChange((value: boolean): void => { this.onToggle(value); })
    }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .opacity(this.isEnabled ? 1 : 0.45).enabled(this.isEnabled)
  }
}

@Component
export struct SelectRow {
  @Prop title: string = '';
  @Prop isEnabled: boolean = true;
  @Prop excludedIndices: number[] = [];
  options: Array<string> = [];
  usePage: boolean = false;
  @Link selectedIndex: number;
  onChoice: (choice: SettingsChoice) => void = () => {};
  @State private menuOpen: boolean = false;
  @State private active: boolean = false;
  @StorageLink('xp_material_enabled') private materialEnabled: boolean = true;

  private visibleIndices(): number[] {
    return this.options.map((_item: string, index: number): number => index)
      .filter((index: number): boolean => !this.excludedIndices.includes(index));
  }

  @Builder private menu() {
    Menu() {
      ForEach(this.visibleIndices(), (index: number) => {
        MenuItem({ content: this.options[index] }).selected(index === this.selectedIndex ||
          (index === 0 && this.excludedIndices.includes(this.selectedIndex))).selectIcon(true)
          .onClick((): void => { this.selectedIndex = index; this.menuOpen = false; })
      }, (index: number): string => index.toString())
    }
  }
  build() {
    Row({ space: 8 }) {
      Text(this.title)
        .fontSize(Tokens.fontBody)
        .fontColor(Tokens.text)
        .layoutWeight(1)
      Row({ space: 6 }) {
        Text(this.options[this.excludedIndices.includes(this.selectedIndex) ? 0 : this.selectedIndex] ?? '')
          .fontSize(Tokens.fontBody)
          .fontColor(Tokens.textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        SymbolGlyph(this.usePage || this.options.length > 6
          ? $r('sys.symbol.chevron_right')
          : $r('sys.symbol.chevron_down'))
          .fontSize(14)
          .fontColor([Tokens.textSecondary])
      }
      .alignItems(VerticalAlign.Center)
      .constraintSize({ maxWidth: '50%' })
      .bindMenu(this.menuOpen, this.menu, {
        placement: Placement.BottomRight,
        systemMaterial: immersiveMenuMaterial(this.materialEnabled),
        onDisappear: (): void => { this.menuOpen = false; }
      })
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .backgroundColor(this.active ? Tokens.separator : Color.Transparent)
    .opacity(this.isEnabled ? 1 : 0.45)
    .enabled(this.isEnabled)
    .onHover((isHover: boolean): void => { this.active = isHover; })
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) this.active = true;
      else if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.active = false;
    })
    .onClick((): void => {
      if (!this.usePage && this.options.length <= 6) this.menuOpen = true;
      else {
        const visibleIndices: number[] = this.visibleIndices();
        this.onChoice({
          title: this.title,
          options: visibleIndices.map((index: number): string => this.options[index]),
          selected: Math.max(0, visibleIndices.indexOf(this.selectedIndex)),
          onSelect: (index: number): void => { this.selectedIndex = visibleIndices[index]; }
        });
      }
    })
  }
}

@Component
export struct ListRow {
  @Prop title: string = '';
  @Prop trailing: string = '';
  @Prop detail: string = '';
  @Prop chevron: boolean = false;
  @Prop action: boolean = false;
  @Prop danger: boolean = false;
  @Prop isEnabled: boolean = true;
  @Prop interactive: boolean = true;
  @State private active: boolean = false;
  onTap: () => void = () => {};
  build() {
    Row({ space: 8 }) {
      Column({ space: 4 }) {
        Text(this.title).fontSize(Tokens.fontBody)
          .fontColor(this.action ? (this.danger ? Tokens.danger : Tokens.accent) : Tokens.text)
        if (this.detail !== '') {
          Text(this.detail).fontSize(Tokens.fontCaption).fontColor(Tokens.textSecondary)
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.trailing !== '') {
        Text(this.trailing).fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '45%' })
      }
      if (this.chevron) {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([Tokens.textSecondary])
      }
    }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .backgroundColor(this.interactive && this.active ? Tokens.separator : Color.Transparent)
      .opacity(this.isEnabled ? 1 : 0.45).enabled(this.isEnabled)
      .onHover((isHover: boolean): void => { if (this.interactive) this.active = isHover; })
      .onTouch((e: TouchEvent): void => {
        if (!this.interactive) return;
        if (e.type === TouchType.Down) this.active = true;
        else if (e.type === TouchType.Up || e.type === TouchType.Cancel) this.active = false;
      })
      .onClick((): void => { if (this.interactive) this.onTap(); })
  }
}

@Component
export struct SliderRow {
  @Prop title: string = '';
  @Prop unit: string = '';
  @Prop isEnabled: boolean = true;
  @Link value: number;
  min: number = 0;
  max: number = 6;
  step: number = 1;
  build() {
    Column() {
      Row() {
        Text(this.title).fontSize(Tokens.fontBody).fontColor(Tokens.text).layoutWeight(1)
        Text(this.unit === '' ? `${this.value}` : `${this.value} ${this.unit}`)
          .fontSize(Tokens.fontBody).fontColor(Tokens.textSecondary)
      }.width('100%')
      Slider({ value: this.value, min: this.min, max: this.max, step: this.step })
        .accessibilityText(this.title)
        .onChange((value: number): void => { this.value = value; })
    }.width('100%').padding({ left: 16, right: 16, top: 10, bottom: 6 })
      .opacity(this.isEnabled ? 1 : 0.45).enabled(this.isEnabled)
  }
}
