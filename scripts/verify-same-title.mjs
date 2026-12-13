import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { buildChildFolderViews, buildFolderView } from '../entry/src/main/ets/media/FolderBrowseModel.ts';
import { aggregatePosterWall, mergeGroupsByTmdbId } from '../entry/src/main/ets/media/PosterAggregateModel.ts';
import { decodeMatches, parsedIdentity, resolvePosterMatch, scoredPosterMatches } from '../entry/src/main/ets/media/TmdbModel.ts';

const groupsOf = (files) => {
  const view = buildFolderView(files, '');
  return aggregatePosterWall('local', 'test', '', view, buildChildFolderViews(files, view.folders));
};
const candidate = (id, name, year, extra = {}) =>
  ({ id, name, title: name, release_date: year && `${year}-01-01`, first_air_date: year && `${year}-01-01`, poster_path: '/mock.jpg', ...extra });
const pick = (g, candidates, details = {}) => resolvePosterMatch(
  scoredPosterMatches(g.parsed.query, candidates, g.kind, [], g.parsed),
  g.parsed, async (match) => details[match.id]
);
const repeated = (folder, count) => Array.from({ length: count }, (_, i) => `/${folder}/S01E${String(i + 1).padStart(2, '0')}.mkv`);
const ids = (groups, items) => Promise.all(groups.map(async (g) => (await pick(g, items))?.id));

const alchemist = groupsOf(['/钢之炼金术师 (2003)/S01E01.mkv', '/钢之炼金术师 FA/S01E01.mkv']);
assert.equal(alchemist.length, 2);
assert.deepEqual((await ids(alchemist, [candidate(2, '钢之炼金术师 Brotherhood', 2009), candidate(1, '钢之炼金术师', 2003)])).sort(), [1, 2]);
const shameless = groupsOf(['/Shameless (US)/S01E01.mkv', '/Shameless (UK)/S01E01.mkv']);
assert.equal(shameless.length, 2);
assert.deepEqual(shameless.map((g) => g.parsed.hints.country).sort(), ['GB', 'US']);
assert.deepEqual((await ids(shameless, [candidate(3, 'Shameless', 2011, { origin_country: ['US'] }),
  candidate(4, 'Shameless', 2004, { origin_country: ['GB'] })])).sort(), [3, 4]);
const hunters = groupsOf(['/Hunter x Hunter (1999)/S01E01.mkv', '/Hunter x Hunter (2011)/S01E01.mkv']);
assert.deepEqual(await ids(hunters, [candidate(6, 'Hunter x Hunter', 2011), candidate(5, 'Hunter x Hunter', 1999)]), [5, 6]);
const show = groupsOf(Array.from({ length: 74 }, (_, i) => `/Show.${i < 10 ? 2003 : 2009}.E${String(i < 10 ? i + 1 : i - 9).padStart(2, '0')}.mkv`));
assert.deepEqual(show.map((g) => [g.parsed.year, g.parsed.hints.localEpisodes]), [[2003, 10], [2009, 64]]);
assert.deepEqual(await ids(show, [candidate(7, 'Show', 2003), candidate(8, 'Show', 2009)]), [7, 8]);
const fargo = groupsOf(['/Fargo.1996.mkv', '/Fargo/S01E01.mkv']);
assert.deepEqual(fargo.map((g) => g.kind).sort(), ['movie', 'tv']);
assert.deepEqual((await Promise.all(fargo.map(async (g) =>
  (await pick(g, [g.kind === 'movie' ? candidate(9, 'Fargo', 1996) : candidate(10, 'Fargo', 2014)]))?.id))).sort(), [10, 9]);
const bodies = groupsOf([...repeated('三体', 30), ...repeated('3 Body Problem', 8)]);
const details = { 11: { year: 2023, numberOfEpisodes: 30 }, 12: { year: 2024, numberOfEpisodes: 8 } };
for (const group of bodies) {
  const items = [candidate(11, group.parsed.query, 2023), candidate(12, group.parsed.query, 2024)];
  assert.equal((await pick(group, items, details))?.id, group.parsed.hints.localEpisodes === 30 ? 11 : 12);
}
const bsg = groupsOf(['/Battlestar Galactica (2004)/S01E01.mkv']);
assert.equal((await pick(bsg[0], [candidate(13, 'Battlestar Galactica', 1978), candidate(14, 'Battlestar Galactica', 2004)]))?.id, 14);
const titan = groupsOf(['/进击的巨人/S01E01.mkv']);
assert.equal((await pick(titan[0], [candidate(15, '进击的巨人', 2013)]))?.ambiguous, undefined);
const ambiguous = await pick(titan[0], [candidate(15, '进击的巨人', 2013), candidate(16, '进击的巨人', 2013)]);
assert.equal(ambiguous.id, 15);
assert.equal(decodeMatches(JSON.stringify([['item', ambiguous]])).get('item').ambiguous, true);
assert.notEqual(parsedIdentity(alchemist[0].parsed), parsedIdentity(alchemist[1].parsed));
const wall = readFileSync(new URL('../entry/src/main/ets/components/home/PosterWall.ets', import.meta.url), 'utf8');
assert.match(wall, /parsedIdentity\(p\) === parsedIdentity\(old\)/);
assert.equal(mergeGroupsByTmdbId(shameless, () => ({ id: 3, kind: 'tv', posterPath: '/mock.jpg' })).length, 2);

const namedRoots = groupsOf(['/Show Broadcast/Show.S01E01.mkv', '/Show Extended/Show.S01E02.mkv']);
assert.deepEqual(namedRoots.map((g) => g.parsed.qualifiedRoot), ['show broadcast', 'show extended']);
assert.equal(mergeGroupsByTmdbId(namedRoots, () => ({ id: 7, kind: 'tv', posterPath: '/mock.jpg' })).length, 2);
