export type PlayerKeyAction =
  | 'toggle-play'
  | 'seek-back'
  | 'seek-forward'
  | 'volume-up'
  | 'volume-down'
  | 'speed-down'
  | 'speed-up'
  | 'screenshot'
  | 'cycle-subtitle'
  | 'cycle-audio'
  | 'cycle-aspect'
  | 'escape';

// HarmonyOS @kit.InputKit KeyCode constants (kept numeric so pure Node tests run without kit runtime).
export const KEYCODE_DPAD_UP: number = 2012;
export const KEYCODE_DPAD_DOWN: number = 2013;
export const KEYCODE_DPAD_LEFT: number = 2014;
export const KEYCODE_DPAD_RIGHT: number = 2015;
export const KEYCODE_A: number = 2017;
export const KEYCODE_F: number = 2022;
export const KEYCODE_L: number = 2028;
export const KEYCODE_S: number = 2035;
export const KEYCODE_SPACE: number = 2050;
export const KEYCODE_ESCAPE: number = 2070;
export const KEYCODE_LEFT_BRACKET: number = 2071;
export const KEYCODE_RIGHT_BRACKET: number = 2072;

export function resolvePlayerKeyAction(keyCode: number, shift: boolean = false): PlayerKeyAction | undefined {
  if (shift && keyCode === KEYCODE_SPACE) return 'toggle-play';
  switch (keyCode) {
    case KEYCODE_SPACE: return 'toggle-play';
    case KEYCODE_DPAD_LEFT: return 'seek-back';
    case KEYCODE_DPAD_RIGHT: return 'seek-forward';
    case KEYCODE_DPAD_UP: return 'volume-up';
    case KEYCODE_DPAD_DOWN: return 'volume-down';
    case KEYCODE_LEFT_BRACKET: return 'speed-down';
    case KEYCODE_RIGHT_BRACKET: return 'speed-up';
    case KEYCODE_S: return 'screenshot';
    case KEYCODE_L: return 'cycle-subtitle';
    case KEYCODE_A: return 'cycle-audio';
    case KEYCODE_F: return 'cycle-aspect';
    case KEYCODE_ESCAPE: return 'escape';
    default: return undefined;
  }
}
