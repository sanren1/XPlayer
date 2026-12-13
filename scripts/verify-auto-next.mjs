import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { AUTO_NEXT_SECONDS, autoNextState } from '../entry/src/main/ets/player/PlayerControlsModel.ts';

assert.equal(AUTO_NEXT_SECONDS, 3);
assert.equal(autoNextState(true, true), 'countdown');
assert.equal(autoNextState(true, false), 'end');
assert.equal(autoNextState(false, true), 'end');
assert.equal(autoNextState(false, false), 'end');

const page = readFileSync(new URL('../entry/src/main/ets/pages/PlayerPage.ets', import.meta.url), 'utf8');
const overlay = readFileSync(new URL('../entry/src/main/ets/components/player/PlayerOverlay.ets', import.meta.url), 'utf8');
const body = (src, re) => { const m = re.exec(src); assert.ok(m, String(re)); return src.slice(m.index, m.index + 2500); };

// the overlay timer is cleared whenever ended/autoNext change, and on dispose
assert.match(overlay, /@Prop @Watch\('syncAutoNext'\) ended/);
assert.match(overlay, /@Prop @Watch\('syncAutoNext'\) autoNext/);
assert.match(body(overlay, /syncAutoNext\(\): void \{/), /clearInterval\(this\.autoNextTimer\)[\s\S]*if \(!this\.ended \|\| !this\.autoNext\) return/);
assert.match(overlay, /aboutToDisappear\(\): void \{[^}]*clearInterval\(this\.autoNextTimer\)/);
// countdown end calls the existing next-episode action, never the page directly
assert.match(body(overlay, /syncAutoNext\(\): void \{/), /this\.onNext\(\)/);
// cancel paths: each one drops ended or autoNext
assert.match(page, /onReplay: \(\) => \{ this\.ended = false;/);
assert.match(page, /onTogglePlay: \(\) => \{ this\.ended = false;/);
assert.match(body(page, /handleTimelineSliderChange\(value/), /SliderChangeMode\.Begin\) \{\s*this\.ended = false/);
assert.match(body(page, /onPageHide\(\): void \{/), /this\.autoNext = false/);
assert.match(body(page, /private async switchPlaybackEngine/), /this\.autoNext = false/);
assert.match(body(page, /private async selectPlaylistIndex/), /this\.ended = false/);
assert.match(page, /onCancelAutoNext: \(\) => \{ this\.autoNext = false; \}/);
// handlePlaybackEnded no longer jumps by itself
assert.doesNotMatch(body(page, /private handlePlaybackEnded/), /movePlaylist/);
console.log('auto-next checks passed');
