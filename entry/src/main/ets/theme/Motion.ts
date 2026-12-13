import curves from '@ohos.curves';

export class Motion {
  static readonly springQuick = curves.springMotion(0.32, 0.86);
  static readonly springPanel = curves.springMotion(0.42, 0.88);
  static readonly springList = curves.springMotion(0.38, 0.90);
  static readonly fadeFast: number = 150;
  static readonly fadeNormal: number = 220;
}
