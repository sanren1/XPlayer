import { AttributeUpdater, UIContext } from '@kit.ArkUI';
import { Motion } from '../theme/Motion';

export class TouchFeedback extends AttributeUpdater<CommonAttribute> {
  private readonly ui: UIContext;
  private readonly enabled: boolean;
  private pointer: number | undefined = undefined;

  constructor(ui: UIContext, enabled: boolean = true) {
    super();
    this.ui = ui;
    this.enabled = enabled;
  }

  initializeModifier(instance: CommonAttribute): void {
    if (!this.enabled) return;
    instance.onTouch((event: TouchEvent): void => this.track(event));
  }

  private track(event: TouchEvent): void {
    const target = this.attribute;
    if (target === undefined) return;
    let point: TouchObject | undefined = event.changedTouches[0];
    if (event.type === TouchType.Down) {
      if (point === undefined) return;
      if (this.pointer !== undefined) {
        if (event.touches.length > 1) return;
        this.pointer = undefined;
        target.radialGradient(undefined);
        target.scale({ x: 1, y: 1 });
      }
      if (AppStorage.get<boolean>('xp_material_enabled') === false ||
        AppStorage.get<string>('xp_material_level') === 'smooth') return;
      this.pointer = point.id;
    }
    if (this.pointer === undefined) return;
    if (event.changedTouches.length > 1 && point?.id !== this.pointer) {
      point = event.changedTouches.find((touch: TouchObject): boolean => touch.id === this.pointer);
    }
    if (event.type === TouchType.Cancel || (event.type === TouchType.Up &&
      (point?.id === this.pointer || event.touches.length === 0))) {
      this.pointer = undefined;
      target.radialGradient(undefined);
      this.ui.animateTo({ curve: Motion.springQuick }, (): void => {
        target.scale({ x: 1, y: 1 });
      });
      return;
    }
    if (point === undefined || point.id !== this.pointer) return;
    const width = Number(event.target.area.width);
    const height = Number(event.target.area.height);
    if (!(width > 0 && height > 0)) return;
    const x = Math.max(0, Math.min(width, point.x));
    const y = Math.max(0, Math.min(height, point.y));
    const radius = Math.min(88, Math.max(32, height * 1.2));
    target.radialGradient({ center: [x, y], radius: radius, colors: [['#38FFFFFF', 0], ['#00FFFFFF', 1]] });
    // A moving pivot pulls the surface towards the finger without changing layout or hit testing.
    const scale: ScaleOptions = { x: 1 - Math.min(0.05, 4 / width), y: 1 - Math.min(0.06, 4 / height),
      centerX: x, centerY: y };
    if (event.type === TouchType.Down) {
      this.ui.animateTo({ curve: Motion.springQuick }, (): void => { target.scale(scale); });
    } else {
      target.scale(scale);
    }
  }
}
