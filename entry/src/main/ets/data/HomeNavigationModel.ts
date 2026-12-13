import type { BrowseLocation } from './PreferencesModel.ts';
import type { SavedServer } from './ServerModel.ts';
import type { SavedLocalFolder } from './LocalFolderModel.ts';
import { displayText } from './HomePageModel.ts';
import { aggregatePosterWall } from '../media/PosterAggregateModel.ts';
import type { PosterEpisode } from '../media/PosterAggregateModel.ts';
import { episodePlaybackTitle, episodeQueueFor } from '../media/TmdbDetailModel.ts';
import type { FolderView, VideoEntry } from '../media/FolderBrowseModel.ts';

export interface Crumb { readonly name: string; readonly path: string }
export interface PlaylistSlice { readonly items: ReadonlyArray<VideoEntry>; readonly index: number }

function localRoot(rootId: string): BrowseLocation {
  return { kind: 'local', rootId: rootId, path: '' };
}

export function resolveStartLocation(last: BrowseLocation | undefined, folders: ReadonlyArray<SavedLocalFolder>,
  servers: ReadonlyArray<SavedServer>): BrowseLocation | undefined {
  if (last !== undefined) {
    const alive: boolean = last.kind === 'local'
      ? folders.some((f: SavedLocalFolder) => f.uri === last.rootId)
      : servers.some((s: SavedServer) => s.id === last.rootId);
    if (alive) return last;
  }
  if (folders.length > 0) return localRoot(folders[0].uri);
  if (servers.length > 0) return { kind: 'server', rootId: servers[0].id, path: '/' };
  return undefined;
}

export function parentPath(path: string): string {
  const crumbs: Array<Crumb> = breadcrumb(path);
  return crumbs.length < 2 ? '' : crumbs[crumbs.length - 2].path;
}

export function parentLocation(location: BrowseLocation): BrowseLocation | undefined {
  if (breadcrumb(location.path).length === 0) return undefined;
  let parent: string = parentPath(location.path);
  if (location.kind === 'server' && parent === '') parent = '/';
  return { kind: location.kind, rootId: location.rootId, path: parent };
}

export function breadcrumb(path: string): Array<Crumb> {
  const lead: string = path.startsWith('/') ? '/' : '';
  const crumbs: Array<Crumb> = [];
  let acc: string = '';
  for (const name of path.split('/')) {
    if (name === '') continue;
    acc = acc === '' ? lead + name : acc + '/' + name;
    crumbs.push({ name: displayText(name), path: acc });
  }
  return crumbs;
}

export interface ContinueQueue extends PlaylistSlice {
  readonly titles?: ReadonlyArray<string>;
}

export function continueQueue(location: BrowseLocation, view: FolderView, path: string,
  children: ReadonlyMap<string, FolderView> = new Map<string, FolderView>()): ContinueQueue | undefined {
  for (const group of aggregatePosterWall(location.kind, location.rootId, location.path, view, children)) {
    for (const season of group.seasons) {
      const target = season.episodes.find((ep: PosterEpisode): boolean => ep.video.relativePath === path);
      if (target === undefined) continue;
      const episodes = episodeQueueFor(group.seasons, target);
      return { items: episodes.map((ep: PosterEpisode): VideoEntry => ep.video),
        index: episodes.indexOf(target), titles: episodes.map((ep: PosterEpisode): string => episodePlaybackTitle(group.title, ep)) };
    }
  }
  return undefined;
}

export function playlistFor(videos: ReadonlyArray<VideoEntry>, index: number): PlaylistSlice {
  if (videos.length === 0) return { items: videos, index: -1 };
  const i: number = Number.isFinite(index) ? Math.floor(index) : 0;
  return { items: videos, index: Math.min(Math.max(i, 0), videos.length - 1) };
}
