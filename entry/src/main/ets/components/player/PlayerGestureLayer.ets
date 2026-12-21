import {
  canSeekByGesture,
  classifyTapZone,
  DEFAULT_CONTROL_SLIDER_PERCENT,
  clampZoomScale,
  horizontalSeekOffsetMs,
  isSystemEdgeGuard,
  TapZone,
  verticalSlidePercent
} from '../../player/PlayerUiModel';

type ActiveDragKind = 'none' | 'seek' | 'brightness' | 'volume' | 'pan';

@Component
export struct PlayerGestureLayer {
  @Prop locked: boolean = false;
  @Prop gesturesEnabled: boolean = true;
  @Prop durationMs: number = 0;
  @Prop positionMs: number = 0;
  @Prop brightnessPercent: number | undefined = undefined;
  @Prop volumePercent: number | undefined = undefined;
  @Prop volumeMaxPercent: number = 100;
  @Prop zoomScale: number = 1;
  @Prop topInsetVp: number = 0;
  @Prop bottomInsetVp: number = 0;
  @Prop leftInsetVp: number = 0;
  @Prop rightInsetVp: number = 0;
  @Prop seekBarActive: boolean = false;
  @Prop bottomGuardVp: number = 0;
  onZoom: (scale: number, centerX: number, centerY: number) => void = () => {};
  onZoomEnd: () => void = () => {};
  onPan: (x: number, y: number) => void = () => {};

  onSingleTap: () => void = () => {};
  onDoubleTap: (zone: TapZone) => void = () => {};
  onLongPressStart: () => void = () => {};
  onLongPressEnd: () => void = () => {};
  onSeekStart: () => void = () => {};
  onSeekPreview: (targetMs: number, offsetMs: number) => void = () => {};
  onSeekCommit: (targetMs: number) => void = () => {};
  onSeekCancel: () => void = () => {};
  onBrightnessPreview: (percent: number) => void = () => {};
  onVolumePreview: (percent: number) => void = () => {};
  onGestureEnd: () => void = () => {};

  private areaWidth: number = 0;
  private areaHeight: number = 0;
  private dragKind: ActiveDragKind = 'none';
  private startPosMs: number = 0;
  private startBrightness: number = DEFAULT_CONTROL_SLIDER_PERCENT;
  private startVolume: number = DEFAULT_CONTROL_SLIDER_PERCENT;
  private lastSeekTargetMs: number = 0;
  private lastBrightnessPct: number = -1;
  private lastVolumePct: number = -1;
  private startZoom: number | undefined = undefined;
  private panStartX: number = 0;
  private panStartY: number = 0;
  private downInEdge: boolean = false;

  private finishPinch(): void {
    if (this.startZoom === undefined) return;
    this.startZoom = undefined;
    this.onZoomEnd();
  }

  private canRunGestures(): boolean {
    return !this.locked && this.gesturesEnabled;
  }

  private inEdgeGuard(x: number, y: number): boolean {
    if (this.bottomGuardVp > 0 && this.areaHeight > 0 && y >= this.areaHeight - this.bottomGuardVp) return true;
    return isSystemEdgeGuard(x, y, this.areaWidth, this.areaHeight, 24, this.topInsetVp, this.bottomInsetVp,
      this.leftInsetVp, this.rightInsetVp);
  }

  private recordTouchDown(event: TouchEvent): void {
    if (event.type === TouchType.Down && event.touches.length > 0) {
      this.downInEdge = this.inEdgeGuard(event.touches[0].x, event.touches[0].y);
    }
  }

  build() {
    if (!this.canRunGestures()) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .onAreaChange((_oldVal: Area, newVal: Area): void => {
          this.areaWidth = Number(newVal.width);
          this.areaHeight = Number(newVal.height);
        })
        .onTouch((event: TouchEvent): void => this.recordTouchDown(event))
        .gesture(
          TapGesture({ count: 1 }).onAction((): void => {
            if (!this.downInEdge) this.onSingleTap();
          })
        )
    } else {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Color.Transparent)
        .onAreaChange((_oldVal: Area, newVal: Area): void => {
          this.areaWidth = Number(newVal.width);
          this.areaHeight = Number(newVal.height);
        })
        .onTouch((event: TouchEvent): void => this.recordTouchDown(event))
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            PinchGesture({ fingers: 2, distance: 4 })
              .onActionStart((): void => { if (this.canRunGestures()) this.startZoom = this.zoomScale; })
              .onActionUpdate((event: GestureEvent): void => {
                if (this.startZoom !== undefined && this.canRunGestures()) this.onZoom(clampZoomScale(this.startZoom * event.scale), event.pinchCenterX, event.pinchCenterY);
              })
              .onActionEnd((): void => this.finishPinch())
              .onActionCancel((): void => this.finishPinch()),
            TapGesture({ count: 2 }).onAction((event: GestureEvent): void => {
              if (!this.canRunGestures() || this.downInEdge) return;
              const x: number = event.fingerList.length > 0 ? event.fingerList[0].localX : this.areaWidth / 2;
              const y: number = event.fingerList.length > 0 ? event.fingerList[0].localY : this.areaHeight / 2;
              if (this.inEdgeGuard(x, y)) return;
              this.onDoubleTap(classifyTapZone(x, this.areaWidth));
            }),
            TapGesture({ count: 1 }).onAction((): void => {
              if (!this.downInEdge) this.onSingleTap();
            }),
            LongPressGesture({ repeat: false, duration: 400 })
              .onAction((event: GestureEvent): void => {
                if (!this.canRunGestures() || this.downInEdge) return;
                const x: number = event.fingerList.length > 0 ? event.fingerList[0].localX : this.areaWidth / 2;
                const y: number = event.fingerList.length > 0 ? event.fingerList[0].localY : this.areaHeight / 2;
                if (this.inEdgeGuard(x, y)) return;
                this.onLongPressStart();
              })
              .onActionEnd((): void => {
                this.onLongPressEnd();
              })
              .onActionCancel((): void => {
                this.onLongPressEnd();
              }),
            PanGesture({ fingers: 2, direction: PanDirection.All, distance: 12 })
              .onActionStart((): void => {
                if (!this.canRunGestures() || this.zoomScale <= 1.01) return;
                this.dragKind = 'pan';
                this.panStartX = 0;
                this.panStartY = 0;
              })
              .onActionUpdate((event: GestureEvent): void => {
                if (this.dragKind !== 'pan') return;
                this.onPan(event.offsetX - this.panStartX, event.offsetY - this.panStartY);
                this.panStartX = event.offsetX;
                this.panStartY = event.offsetY;
              })
              .onActionEnd((): void => {
                if (this.dragKind === 'pan') this.onGestureEnd();
                this.dragKind = 'none';
              })
              .onActionCancel((): void => {
                if (this.dragKind === 'pan') this.onGestureEnd();
                this.dragKind = 'none';
              }),
            PanGesture({ fingers: 1, direction: PanDirection.All, distance: 12 })
              .onActionStart((event: GestureEvent): void => {
                this.dragKind = 'none';
                if (!this.canRunGestures() || this.downInEdge || this.seekBarActive) return;
                const x: number = event.fingerList.length > 0 ? event.fingerList[0].localX : this.areaWidth / 2;
                const y: number = event.fingerList.length > 0 ? event.fingerList[0].localY : this.areaHeight / 2;
                if (this.inEdgeGuard(x, y)) return;
                if (Math.abs(event.offsetX) >= Math.abs(event.offsetY)) {
                  if (!canSeekByGesture(this.durationMs)) return;
                  this.dragKind = 'seek';
                  this.startPosMs = this.positionMs;
                  this.lastSeekTargetMs = this.positionMs;
                  this.onSeekStart();
                } else if (x < this.areaWidth / 2) {
                  this.dragKind = 'brightness';
                  this.startBrightness = this.brightnessPercent ?? DEFAULT_CONTROL_SLIDER_PERCENT;
                  this.lastBrightnessPct = Math.round(this.startBrightness);
                } else {
                  this.dragKind = 'volume';
                  this.startVolume = this.volumePercent ?? DEFAULT_CONTROL_SLIDER_PERCENT;
                  this.lastVolumePct = Math.round(this.startVolume);
                }
              })
              .onActionUpdate((event: GestureEvent): void => {
                if (this.dragKind === 'none' || this.seekBarActive) return;
                if (this.dragKind === 'seek') {
                  const offsetMs: number = horizontalSeekOffsetMs(event.offsetX, this.areaWidth, this.durationMs);
                  const targetMs: number = Math.max(0, Math.min(this.durationMs, this.startPosMs + offsetMs));
                  this.lastSeekTargetMs = targetMs;
                  this.onSeekPreview(targetMs, targetMs - this.startPosMs);
                } else if (this.dragKind === 'pan') {
                  this.onPan(event.offsetX - this.panStartX, event.offsetY - this.panStartY);
                  this.panStartX = event.offsetX;
                  this.panStartY = event.offsetY;
                } else if (this.dragKind === 'brightness') {
                  const pct: number = verticalSlidePercent(this.startBrightness, event.offsetY, this.areaHeight);
                  if (pct !== this.lastBrightnessPct) {
                    this.lastBrightnessPct = pct;
                    this.onBrightnessPreview(pct);
                  }
                } else if (this.dragKind === 'volume') {
                  const pct: number = verticalSlidePercent(this.startVolume, event.offsetY, this.areaHeight, this.volumeMaxPercent);
                  if (pct !== this.lastVolumePct) {
                    this.lastVolumePct = pct;
                    this.onVolumePreview(pct);
                  }
                }
              })
              .onActionEnd((): void => {
                if (this.dragKind === 'seek') this.onSeekCommit(this.lastSeekTargetMs);
                if (this.dragKind !== 'none') this.onGestureEnd();
                this.dragKind = 'none';
              })
              .onActionCancel((): void => {
                if (this.dragKind === 'seek') this.onSeekCancel();
                if (this.dragKind !== 'none') this.onGestureEnd();
                this.dragKind = 'none';
              })
          )
        )
    }
  }
}
