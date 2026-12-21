import { readSettingsSource } from './settings-source.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const sidebar = readFileSync(new URL('../entry/src/main/ets/components/home/FloatingSidebar.ets', import.meta.url), 'utf8');
let at = -1;
for (const label of ['继续观看', '本地文件夹', '添加文件夹', '网络', '添加服务器', '设置']) {
  const i = sidebar.indexOf(label, at + 1);
  assert.ok(i > at, `FloatingSidebar: "${label}" missing or out of order`);
  at = i;
}
assert.ok(sidebar.includes('GlassSurface'), 'FloatingSidebar must use GlassSurface');
for (const old of ['最近打开', '本次选择']) assert.ok(!sidebar.includes(old), `FloatingSidebar must not contain ${old}`);
assert.ok(/gearshape_fill[\s\S]*?'设置'/.test(sidebar), '设置 must use gearshape_fill');
for (const t of ['onCollapse', '移除文件夹', '需要重新授权']) assert.ok(sidebar.includes(t), `FloatingSidebar must contain ${t}`);
assert.ok(/@Prop folders/.test(sidebar), 'FloatingSidebar must declare @Prop folders');
console.log('verify-home-ui OK');

{
  const dir = '../entry/src/main/ets/components/home/';
  const tile = readFileSync(new URL(dir + 'VideoTile.ets', import.meta.url), 'utf8');
  const content = readFileSync(new URL(dir + 'FolderContent.ets', import.meta.url), 'utf8');
  const folderTile = readFileSync(new URL(dir + 'FolderTile.ets', import.meta.url), 'utf8');
  assert.ok(tile.includes('aspectRatio(16 / 9)'), 'VideoTile: aspectRatio(16 / 9)');
  for (const t of ['EmptyState', '重新授权', '此文件夹里没有视频', '用 MPV 播放', '用 AVPlayer 播放', '标记为已看完', '标记为未看', '文件信息'])
    assert.ok(content.includes(t), `FolderContent must contain ${t}`);
  assert.match(content, /this\.status === 'error'[\s\S]*?if \(this\.isNetwork\)[\s\S]*?actionLabel: '重试', secondaryLabel: '编辑服务器'[\s\S]*?onAction: \(\) => this\.onRetry\(\), onSecondary: \(\) => this\.onEditServer\(\)[\s\S]*?else[\s\S]*?actionLabel: '回到根目录'/);
  assert.ok(content.includes('onRootFallback') && /exists/.test(content), 'FolderContent: onRootFallback when !exists');
  assert.ok(content.indexOf('FolderTile(') < content.indexOf('VideoTile('), 'subfolders render before videos');
  for (const [n, s] of [['VideoTile', tile], ['FolderTile', folderTile], ['FolderContent', content]])
    assert.ok(!s.includes('.border('), `${n} must not use .border(`);
  assert.ok(/@Watch\('pathChanged'\) path/.test(content), 'FolderContent: @Watch on path');
  for (const t of ['sortMenuShown', '没有匹配的视频']) assert.ok(content.includes(t), `FolderContent must contain ${t}`);
  // Server subfolder entry: loading state starts with the navigation; the enter transition runs when content arrives.
  const home = readFileSync(new URL('../entry/src/main/ets/pages/HomePage.ets', import.meta.url), 'utf8');
  assert.match(home, /if \(!keepView && \(!sameRoot \|\| loc\.kind === 'server'\)\) \{[^\n]*\s*this\.status = 'loading';\s*this\.rawView = EMPTY_VIEW;\s*this\.refreshView\(\);/, 'regular network navigation starts loading, in-place refresh keeps the view');
  assert.match(content, /@Prop @Watch\('statusChanged'\) status/, 'FolderContent: status watcher drives the enter transition');
  assert.match(content, /pathChanged\(\): void \{[\s\S]*?this\.enterPending = true;[\s\S]*?if \(this\.status !== 'loading'\) this\.playEnter\(\);/, 'FolderContent: path change only plays the transition when not loading');
  assert.match(content, /statusChanged\(\): void \{\s*this\.checkFallback\(\);\s*if \(this\.status === 'ready' && this\.enterPending\) this\.playEnter\(\);/, 'FolderContent: transition plays when content arrives');
  assert.match(content, /private playEnter\(\): void \{\s*this\.enterPending = false;[\s\S]*?Motion\.springList/, 'FolderContent: playEnter uses springList');
  console.log('verify-home-ui folder content OK');
}

{
  const sheet = readFileSync(new URL('../entry/src/main/ets/components/home/ServerSheet.ets', import.meta.url), 'utf8');
  const browser = readFileSync(new URL('../entry/src/main/ets/media/ServerBrowser.ets', import.meta.url), 'utf8');
  const entries = readFileSync(new URL('../entry/src/main/ets/components/home/HomeEntries.ets', import.meta.url), 'utf8');
  for (const t of ['请把账号填在用户名栏', 'CredentialVault', 'onSaved', 'onDeleted', '测试连接', '删除服务器'])
    assert.ok(sheet.includes(t), `ServerSheet must contain ${t}`);
  for (const t of ['needs-password', 'WebDavPlaybackLeaseRegistry.create', 'hasSupportedVideoSuffix', 'credentials.clear()'])
    assert.ok(browser.includes(t), `ServerBrowser must contain ${t}`);
  for (const [n, s] of [['ServerSheet', sheet], ['ServerBrowser', browser]])
    for (const m of s.matchAll(/recordDiagnostic\(([^)]*)\)/g))
      assert.ok(!/host|password|username/i.test(m[1]), `${n}: recordDiagnostic must not carry host/password/username`);
  for (const t of ['HTTP 会以明文传输数据与密码，仅在可信的局域网中使用', 'finally']) assert.ok(sheet.includes(t), `ServerSheet must contain ${t}`);
  assert.match(browser, /export type ServerTestResult = 'ok' \| 'auth-failed' \| 'unreachable'/);
  for (const errorType of ['WebDavCoreError', 'ReadOnlyNetworkError']) {
    assert.match(browser, new RegExp(`error instanceof ${errorType} && error\\.code === 'INVALID_CREDENTIALS'`));
  }
  assert.match(browser, /testServer\([\s\S]*?deniedCredentials\(error\) \? 'auth-failed' : notWebDav\(error\) \? 'not-webdav' :[\s\S]*?'unreachable'/);
  assert.match(browser, /private async connect\([\s\S]*?deniedCredentials\(error\) \? 'needs-password' : notWebDav\(error\) \? 'not-webdav' : 'unreachable'/);
  for (const t of ['Scroll()', 'showAlertDialog', '账号或密码不对', '无法连接，请检查地址或网络', '删除此服务器配置？'])
    assert.ok(sheet.includes(t), `ServerSheet must contain ${t}`);
  assert.match(sheet, /SelectRow\(\{ title: '协议', options: \['WebDAV', 'FTP', 'SMB', 'Jellyfin', 'Emby'\]/);
  assert.match(sheet, /this\.protocolIndex === 0\) \{\s*SegmentRow\(\{ title: '认证方式'/);
  assert.match(sheet, /this\.protocolIndex === 2\) \{\s*if \(this\.moreOpen\) \{\s*FormField\(\{ label: '域'/);
  assert.match(sheet, /if \(this\.protocolIndex === 1 \|\| \(this\.mode !== 'password' && \(this\.protocolIndex === 0 \|\| this\.isMediaServer\(\)\) && this\.schemeIndex === 0\)\)/);
  assert.ok(sheet.includes('FTP 会以明文传输数据与密码，仅在可信的局域网中使用'));
  assert.match(sheet, /if \(\(server\.scheme === 'ftp' \|\| \(this\.mode !== 'password' && server\.scheme === 'http'\)\) && !this\.plainConfirmed\) \{[\s\S]*?return undefined;/);
  for (const action of ['test', 'save']) {
    const method = sheet.slice(sheet.indexOf(`private async ${action}()`)).split(/\r?\n  }/)[0];
    assert.match(method, /this\.collect\(\);\s*if \(server === undefined \|\| this\.busy\) return;/,
      `${action} must stop before accessing credentials or testing without HTTP/FTP confirmation`);
  }
  assert.match(entries, /detail: serverProtocolLabel\(s\)/);
  assert.ok(!sheet.includes('confirmDelete'), 'deletion uses a system confirmation dialog');
  assert.ok(/private generation/.test(browser), 'ServerBrowser must have a generation counter');
  console.log('verify-home-ui servers OK');
}

{
  const panel = readSettingsSource();
  for (const t of ['默认播放引擎', 'MPV 解码方式', '保存观看记录', '播完自动下一集', '启用手势控制', 'ListItemGroup', 'SwitchRow', 'SelectRow', 'GPL-3.0', '开源组件', '@mpv-ohos/mpv-arkts', 'onClosed', 'KeyCode.KEYCODE_ESCAPE'])
    assert.ok(panel.includes(t), `SettingsPanel must contain ${t}`);
  assert.match(panel, /首选音轨（MPV）[\s\S]*?title: '第一优先', options: AUDIO_LANG_LABELS, selectedIndex: this\.audioLang0/);
  assert.match(panel, /首选字幕（MPV）[\s\S]*?if \(this\.subLang1 !== SUBTITLES_OFF\) \{\s*ListItem\(\) \{ SelectRow\(\{ title: '第三优先', options: SUB_FALLBACK_LABELS, selectedIndex: this\.subLang2/);
  assert.ok(!panel.includes('SegmentRow('), 'SettingsPanel uses SelectRow popup menus instead of inline SegmentRow');
  const icons = [...panel.matchAll(/this\.categoryItem\(\d, '[^']+', \$r\('sys\.symbol\.([a-z0-9_]+)'\)/g)].map((match) => match[1]);
  const filled = ['gearshape_fill', 'play_circle_fill', 'wand_and_stars_fill', 'text_dot_rectangle_fill', 'picture_fill', 'arrow_down_to_line_circle_fill', 'externaldrive_fill', 'info_circle_fill'];
  assert.deepEqual(icons, filled, 'native categories use eight rounded solid symbols');
  const selectRow = readFileSync(new URL('../entry/src/main/ets/components/settings/rows/NativeSettingsRows.ets', import.meta.url), 'utf8');
  assert.ok(selectRow.includes('bindMenu') && selectRow.includes('MenuItem'), 'SelectRow opens a popup selection menu');
  assert.match(panel, /ListRow\(\{ title: '@mpv-ohos\/mpv-arkts', trailing: 'MIT'(?:, interactive: false)? \}\)/);
  assert.match(panel, /mpv \/ FFmpeg \/ libplacebo.*LGPL-3\.0\+ \/ LGPL-2\.1\+/);
  assert.match(panel, /MATERIAL_LABELS: string\[\] = \['自适应', '流畅', '轻柔', '精美'\]/);
  assert.match(panel, /SwitchRow\(\{ title: '开启沉浸光感',[\s\S]*?on: this\.materialEnabled \}\)/);
  assert.doesNotMatch(panel, /detail: '见 THIRD_PARTY_NOTICES\.md'|代次|平台码/);
  assert.match(panel, /ListRow\(\{ title: '清空诊断'[^\n]*this\.confirmClearDiagnostics\(\)/);
  assert.match(panel, /confirmClearDiagnostics: \(\): void => \{\s*this\.openConfirmation\('清空诊断？'[^\n]*this\.clearDiagnostics\(\)/);
  assert.match(panel, /Navigation\(this\.stack\)[\s\S]*?\.navBarWidth\(216\)/);
  assert.match(panel, /NavigationMode.Split : NavigationMode.Stack/);
  assert.match(panel, /NavDestination\(\)[\s\S]*?\.title\(\{ builder: this\.panelTitle\.bind\(this, route\.title\)/);
  assert.ok(!panel.includes('FlexDirection.Row') && panel.includes('radius: this.embedded ? 0 : Tokens.radiusXL'));
  assert.ok(!panel.includes('完成'), 'SettingsPanel must not contain duplicate 完成 button');
  console.log('verify-home-ui settings OK');
}

{
  const { existsSync } = await import('node:fs');
  const page = readFileSync(new URL('../entry/src/main/ets/pages/HomePage.ets', import.meta.url), 'utf8');
  assert.ok(page.split('\n').length < 640, `HomePage.ets must stay under 640 lines (has ${page.split('\n').length})`);
  for (const t of ['FloatingSidebar', 'FolderContent', 'SettingsPanel', 'ServerSheet', 'resolveStartLocation', 'lastBrowse',
    'settings.defaultEngine', 'dockBreakpointVp', 'withPreferences', "@StorageLink('homeTopInsetVp')", 'pushNetworkPlaylist'])
    assert.ok(page.includes(t), `HomePage must contain ${t}`);
  assert.ok(readFileSync(new URL('../entry/src/main/ets/components/home/HomePlayback.ets', import.meta.url), 'utf8').includes('browser.leaseForPaths('), 'HomePlayback leases the directory');
  for (const t of ['HomeTheme', '最近打开', '本次选择', 'systemPanelOpen'])
    assert.ok(!page.includes(t), `HomePage must not contain ${t}`);
  assert.ok(!/:\s*AppPreferences\s*=\s*\{/.test(page), 'HomePage must not build an AppPreferences literal (use withPreferences)');
  assert.ok(!existsSync(new URL('../entry/src/main/ets/pages/Index.ets', import.meta.url)), 'pages/Index.ets must be deleted');
  assert.ok(!existsSync(new URL('../entry/src/main/ets/common/BuildProbe.ets', import.meta.url)), 'BuildProbe.ets must be deleted');
  console.log('verify-home-ui home page OK');
}

{
  const dir = '../entry/src/main/ets/';
  const page = readFileSync(new URL(dir + 'pages/HomePage.ets', import.meta.url), 'utf8');
  assert.ok(/@State private settingsVisible: boolean = false;/.test(page), 'settings panel must start closed');
  for (const f of ['components/home/FolderContent.ets'])
    assert.ok(/minHeight: '100%'/.test(readFileSync(new URL(dir + f, import.meta.url), 'utf8')), `${f}: Scroll content must fill the viewport (no vertical centring)`);
  console.log('verify-home-ui layout OK');
}

{
  const dir = '../entry/src/main/ets/components/home/';
  const rd = (f) => readFileSync(new URL(dir + f, import.meta.url), 'utf8');
  const video = rd('VideoTile.ets');
  for (const t of ['maxLines(1)', 'TextOverflow.Ellipsis'])
    assert.ok(video.includes(t), `VideoTile title must use ${t}`);
  assert.ok(rd('FolderTile.ets').includes('aspectRatio(16 / 9)'), 'FolderTile must share the 16:9 picture area');
  assert.ok(rd('FolderContent.ets').includes('layoutWeight(1)'), 'FolderContent title must take the remaining width');
  console.log('verify-home-ui tiles OK');
}

{
  const dir = '../entry/src/main/ets/';
  const rd = (f) => readFileSync(new URL(dir + f, import.meta.url), 'utf8');
  const narrow = rd('components/home/NarrowHome.ets');
  for (const t of ['BarPosition.End', '继续观看', '本地', '网络', '设置', 'clock_fill', 'folder_fill', 'externaldrive_fill', 'gearshape_fill'])
    assert.ok(narrow.includes(t), `NarrowHome must contain ${t}`);
  const page = rd('pages/HomePage.ets');
  assert.ok(page.includes('NarrowHome('), 'HomePage must render NarrowHome');
  assert.equal((narrow.match(/immersiveMenuMaterial\(this\.materialEnabled, this\.materialLevel\)/g) ?? []).length, 7, 'all narrow menus follow the shared material preference');
  assert.match(page, /await this\.loadHistory\(\);\s*if \(token !== this\.token\) return;\s*this\.narrowTab = tabForLocation\(start, this\.continueList\(\)\.length > 0\); this\.started = true;/, 'wait for history before selecting the initial tab');
  assert.match(page, /else if \(this\.started\) \{ this\.narrow\(\) \}/, 'the narrow tab does not render an intermediate selection');
  assert.match(page, /private async refreshCurrentLocation\(\)[\s\S]*?await this\.open\(loc, true\)[\s\S]*?finally \{\s*this\.refreshing = false/);
  assert.match(rd('components/home/FolderContent.ets'), /Refresh\(\{ refreshing: \$\$this\.pullRefreshing \}\)[\s\S]*?\.onRefreshing\(\(\): void => \{[\s\S]*?this\.onRefresh\(\)/);
  assert.match(rd('components/home/FolderContent.ets'), /this\.offlinePoster && this\.showingCachedPoster\(\)[\s\S]*?当前显示离线缓存[\s\S]*?Button\('重试'\)[^\n]*this\.onRefresh/);
  assert.match(page, /private selectRoot[\s\S]*?this\.narrowTab = kind === 'local' \? 'local' : 'network';\s*if \(!this\.docked\(\)\) this\.settingsVisible = false;/, 'opening a root from a narrow home hides settings');
  assert.ok(!/\w+:\s*this\.(narrowBrowser|folderContent|content|sidebar|narrow)\b(?!\()/.test(page), 'a parent @Builder passed to a child @BuilderParam must be wrapped in a closure (bare this.<builder> loses the parent this)');
  assert.match(page, /SettingsPanel\(\{[\s\S]*?embedded: !this\.docked\(\)/, 'the same SettingsPanel renders inline and as a popup');
  assert.ok(!narrow.includes('SettingsPanel('), 'resizing must preserve the active Navigation instance');
  assert.ok(!page.includes('overlayOpen'), 'the overlay sidebar is gone');
  const back = page.match(/onBackPress\(\): boolean \{([\s\S]*?)\n  \}/)[1];
  assert.ok(/closeTopLayer\(\)[\s\S]*?memoryOf/.test(back), 'onBackPress closes layers first, then steps up inside the narrow tab');
  const topLayer = page.match(/private closeTopLayer\(\): boolean \{([\s\S]*?)\n  \}/)[1];
  assert.match(topLayer, /this\.sheetVisible[\s\S]*?this\.infoPath[\s\S]*?this\.settingsVisible && this\.tryPopSettings\(\)[\s\S]*?this\.folderBack\?\.\(\)/,
    'back closes the top dialogs and settings before folder overlays underneath');
  assert.match(page, /private tryPopSettings[\s\S]*?this\.settingsStack\.size\(\) > \(this\.settingsSplit \? 1 : 0\)[\s\S]*?this\.settingsStack\.pop\(true\)[\s\S]*?if \(!this\.docked\(\)\) return false;[\s\S]*?this\.settingsVisible = false/,
    'back pops one settings route above the current layout root and closes only the popup at its root');
  assert.match(page, /onBackToList: \(\) => \{ if \(this\.narrowTab === 'settings'\) this\.settingsStack\.clear\(\)/, 'reselecting Settings clears its narrow route stack');
  assert.match(page, /onBack: \(\) => \{ this\.onBackPress\(\); \}/, 'folder toolbar and system back share the same navigation path');
  assert.match(narrow, /\.onTabBarClick\([\s\S]*?this\.tab === 'settings'[\s\S]*?this\.onBackToList\(\)/, 'reselecting Settings asks HomePage to return to its root');
  const folder = rd('components/home/FolderContent.ets');
  assert.match(folder, /closeLayer[\s\S]*?this\.copyTargetOpen[\s\S]*?this\.searchExpanded[\s\S]*?this\.closeSearch\(\)/, 'copy target closes before search');
  const panel = rd('components/settings/SettingsPanel.ets');
  assert.ok(panel.includes('embedded: boolean = false'), 'SettingsPanel.embedded defaults to false');
  assert.ok(panel.includes("this.panelTitle.bind(this, '设置')") && /if \(!this\.embedded\) \{\s*DialogCloseButton/.test(panel) &&
    /if \(!this\.embedded\) \{\s*Column\(\).*Tokens\.scrim/.test(panel), 'embedded skips the scrim and the close button');
  assert.ok(/private update\(patch[\s\S]*?pruneMemory/.test(page), 'every settings write prunes removed roots from tab memory');
  assert.ok(rd('components/home/NarrowHome.ets').includes('返回列表'), 'narrow browsing has a back-to-list control');
  console.log('verify-home-ui narrow OK');
}

{
  const dir = '../entry/src/main/ets/';
  const rd = (f) => readFileSync(new URL(dir + f, import.meta.url), 'utf8');
  const page = rd('pages/HomePage.ets');
  const area = page.match(/\.onAreaChange\(([\s\S]*?)\n    \}\)/)[1];
  assert.ok(/else if \(this\.started && this\.location === undefined\)[\s\S]*?this\.startLocation\(\)[\s\S]*?this\.open\(start\)/.test(area),
    'widening to docked with no location reopens the start location');
  assert.ok(page.includes('windowWidth: number = initialWidthVp()'), 'windowWidth starts from the display, not 0');
  assert.ok(rd('components/home/NarrowHome.ets').includes('.animationDuration(Motion.fadeNormal)'), 'NarrowHome keeps the tab transition');
  for (const f of ['VideoTile', 'FolderTile'])
    assert.ok(rd(`components/home/${f}.ets`).includes('TextOverflow.Ellipsis'), `${f}: overflowing titles ellipsize cleanly`);
  const ctl = rd('player/WindowSystemControls.ets');
  assert.ok(/HOME_SYSTEM_BAR_PROPERTIES_DARK/.test(ctl) && /setHomeColorMode/.test(ctl), 'home bar content follows the colour mode');
  assert.ok(/onConfigurationUpdate[\s\S]*?setHomeColorMode/.test(rd('entryability/EntryAbility.ets')), 'colour-mode change re-applies the home bar colour');
  console.log('verify-home-ui review fixes OK');
}

{
  const dir = '../entry/src/main/ets/components/';
  const rd = (f) => readFileSync(new URL(dir + f, import.meta.url), 'utf8');
  const fc = rd('home/FolderContent.ets');
  const htb = rd('home/HeaderTitleBar.ets');
  const msb = rd('home/MediaServerBrowseContent.ets');
  assert.ok(!htb.includes('.border('), 'HeaderTitleBar must not use .border(');
  assert.ok(htb.includes('TouchLightButton') && htb.includes("a11yLabel: '返回'") && htb.includes("a11yLabel: '显示侧栏'")
    && htb.includes('this.showBack ? HEADER_BAR_HEIGHT_VP : 0') && htb.includes('this.showSidebarButton ? HEADER_BAR_HEIGHT_VP : 0')
    && htb.includes('HitTestMode.None'),
    'HeaderTitleBar animates back and sidebar buttons in permanent slots');
  assert.ok(htb.includes('targetCapsuleWidth') && htb.includes('availableWidth') && htb.includes('measuredWidth')
    && htb.includes('textOpacity') && htb.includes('textOffsetX') && htb.includes('Motion.springQuick'),
    'HeaderTitleBar measures and spring-animates capsule width and directional text transition');
  assert.ok(msb.includes('HeaderTitleBar('), 'MediaServerBrowseContent shares HeaderTitleBar');
  assert.ok(/useCustomSecondLine: !this\.navigationOnly\(\) && breadcrumb\(this\.path\)\.length > 0/.test(fc)
    && /secondLine: \(\): void => \{ this\.crumbs\(\); \}/.test(fc),
    'FolderContent delegates title capsule to HeaderTitleBar and shows crumbs only below root');
  assert.ok(/private crumbs\(\)[\s\S]*?\.height\(LINE_VP\)/.test(fc) &&
    fc.slice(fc.indexOf('private crumbs()')).split('\n  }')[0].includes("Text('根目录')") &&
    fc.slice(fc.indexOf('private crumbs()')).split('\n  }')[0].includes('scrollEdge(Edge.Start)'),
    'crumbs: path row stays compact at LINE_VP with 根目录 pinned on the left');
  assert.ok(fc.includes('fadingEdge(true') && !fc.includes('measureText') && !fc.includes('textPx'), 'crumbs fade softly at the clipped edge; capsule width is native, not measured');
  const tools = fc.match(/private toolsCapsule\(\) \{([\s\S]*?)\n  }/)[1];
  const search = fc.match(/private searchCapsule\(\) \{([\s\S]*?)\n  }/)[1];
  assert.ok(search.includes('sys.symbol.magnifyingglass') && search.includes('Color.Transparent')
    && tools.includes('this.isCompactTools()') && tools.includes("'搜索视频'")
    && tools.includes("a11yLabel: '刷新'") && tools.includes('.rotate({ angle: this.refreshSpin })')
    && tools.includes("'排序'") && tools.includes("'切换布局'"), 'search and independent refresh/sort/layout buttons');
  assert.equal((tools.match(/this\.headerButton\(/g) ?? []).length, 4);
  assert.match(tools, /TouchLightButton\(\{\s*fixedWidth: HEADER_VP, fixedHeight: HEADER_VP, a11yLabel: '刷新'/);
  assert.match(tools, /if \(!this\.isNetwork \|\| this\.layoutNow\(\) === 'poster'\)[\s\S]*?\.bindMenu\(this\.sortMenuShown/);
  for (const name of ['FolderContent', 'PosterWallView', 'FloatingSidebar', 'NarrowHome']) {
    const source = rd('home/' + name + '.ets');
    assert.doesNotMatch(source, /MenuPreviewMode\.IMAGE/, name + ' should not duplicate pressed rows');
    const presses = source.match(/ResponseType\.LongPress, \{ preview: MenuPreviewMode\.NONE/g) ?? [];
    assert.ok(presses.length > 0);
    assert.equal(presses.length, (source.match(/ResponseType\.RightClick/g) ?? []).length);
  }
  assert.ok(/const HEADER_VP: number = Tokens\.space2 \+ TITLE_VP \+ LINE_VP/.test(fc) && /TITLE_VP: number = 20/.test(fc) && /LINE_VP: number = 24/.test(fc), 'capsule is 52vp');
  assert.equal(((fc + htb).match(/translucent: true/g) ?? []).length, 3, 'title, search and expanded search capsules use translucent glass');
  const gs = rd('GlassSurface.ets');
  assert.ok(gs.includes('translucent') && gs.includes('uiMaterial.ImmersiveStyle.THICK') && gs.includes('canUseMaterial') && gs.includes('app.color.xp_surface') && gs.includes('xp_glass_edge') && gs.includes('systemMaterial'), 'translucent glass: native material with solid fallback and edge');
  assert.equal(((fc + htb).match(/GlassSurface\(/g) ?? []).length, 5, 'three header surfaces, offline retry, and multi-select batchBar');
  const navigation = fc.match(/private headerButton\(.*\) \{([\s\S]*?)\n  \}/)[1];
  assert.match(navigation, /TouchLightButton\(\{ fixedWidth: HEADER_VP, fixedHeight: HEADER_VP, a11yLabel: label, onTap: action/);
  assert.doesNotMatch(navigation, /systemMaterial|GlassSurface/);
  const bar = fc.match(/private topBar\(\) \{([\s\S]*?)\n  \}/)[1];
  assert.match(bar, /HeaderTitleBar\(\{[\s\S]*?showBack: this\.showBack,[\s\S]*?showSidebarButton: this\.showSidebarButton,[\s\S]*?onBack: \(\): void => this\.onBack\(\),[\s\S]*?onShowSidebar: \(\): void => this\.onShowSidebar\(\)/);
  const bld = fc.slice(fc.indexOf('  build() {'));
  assert.ok(/status === 'loading' \|\| this\.view\.exists/.test(bld) && bld.includes('this.skeleton()') && !bld.includes('LoadingProgress'), 'loading keeps the header and shows placeholder cards');
  assert.ok(/private skeleton\(\)[\s\S]*?GridRow\([\s\S]*?aspectRatio\(16 \/ 9\)[\s\S]*?\.animation\(\{ duration: Motion\.fadeNormal/.test(fc), 'placeholder cards breathe at the fadeNormal pace');
  assert.ok(/GlassSurface\([\s\S]*?\.width\(this\.targetCapsuleWidth > 0 \? this\.targetCapsuleWidth : undefined\)[\s\S]*?\.animation\(\{ curve: Motion\.springQuick \}\)/.test(htb), 'title capsule width springs');
  assert.ok(/@Watch\('rootChanged'\) rootId/.test(fc) && /rootChanged\(\): void[\s\S]*?Motion\.fadeNormal/.test(fc), 'switching root cross-fades');
  assert.ok(/@State private widthVp: number = initialWidthVp\(\)/.test(fc), 'widthVp starts from the display, not a wide guess');
  assert.ok(fc.includes('toolsCapsule') && /zIndex\(1\)[\s\S]*?linearGradient[\s\S]*?this\.topBar\(\)/.test(fc) && /\.zIndex\(2\)/.test(fc), 'the top fade (zIndex 1) sits above the list and under the capsules (zIndex 2)');
  const narrow = rd('home/NarrowHome.ets');
  assert.ok(narrow.includes('HdsTabs(') && narrow.includes('barFloatingStyle') && narrow.includes('gradientMask') && narrow.includes('MaterialType.IMMERSIVE') && narrow.includes("from '@kit.UIDesignKit'") && (narrow.match(/\.tabBar\(this\.tabStyle/g) ?? []).length === 5, 'NarrowHome uses the system floating HdsTabs with five tabs');
  assert.ok(narrow.includes('onTabBarClick') && !narrow.includes('GlassSurface') && !narrow.includes('accentSoft'), 're-tap goes to the list; no hand-built bar in NarrowHome');
  const hp = readFileSync(new URL('../entry/src/main/ets/pages/HomePage.ets', import.meta.url), 'utf8');
  assert.ok(/windowHeight: number = initialHeightVp\(\)/.test(hp) && /windowHeight <= this\.windowWidth/.test(hp) && /windowHeight = Number\(area\.height\)/.test(hp) && hp.split('\n').length < 640, 'portrait (height > width) is narrow; HomePage under 640 lines');
  console.log('verify-home-ui floating capsules OK');
}

{
  const dir = '../entry/src/main/ets/';
  const rd = (f) => readFileSync(new URL(dir + f, import.meta.url), 'utf8');
  const loader = rd('components/home/MediaInfoLoader.ets');
  const page = rd('pages/HomePage.ets');
  assert.ok(loader.includes('ProbeScheduler') && /MAX_PROBES: number = 2/.test(loader) && loader.includes('reset()'), 'loader: ProbeScheduler, MAX_PROBES = 2, reset()');
  assert.ok(/loadMediaInfo\(\): void \{\s*if \(this\.status !== 'ready'/.test(page), 'loadMediaInfo starts with the status === ready guard');
  assert.ok(page.includes('this.loader.reset()') && /aboutToDisappear[\s\S]*?loader\.reset\(\)/.test(page), 'loader resets on open and on leaving the page');
  const tile = rd('components/home/VideoTile.ets');
  assert.ok(!/PixelMap|ImageSource|ImageKit/.test(tile) && tile.includes('Image(fileUri.getUriFromPath(this.thumbPath)).sourceSize({ width: 640, height: 360 })') && tile.includes('ImageInterpolation.High') && tile.includes('ImageFit.Cover'), 'VideoTile lets Image load the thumbnail file, no PixelMap');
  assert.match(tile, /Image\(fileUri[^\n]+\n\s*\.draggable\(false\)/, 'thumbnail must allow the tile long press');
  assert.match(tile, /Stack\(\{ alignContent: Alignment.BottomStart \}\)[\s\S]*?FormatBadge\(\{ tag: this.badge \}\)[\s\S]*?Text\(this.durationText\)/);
  assert.match(tile, /if \(this\.showProgressBar && \(this\.progress \?\? 0\) > 0\)[\s\S]*?\.width\('100%'\)\.height\(3\)/, 'thumbnail renders full-width bottom progress bar when enabled');
  assert.ok(!tile.includes("sys.symbol.more"), 'VideoTile relies on long-press context menu without inline more button');
  assert.ok(page.includes('leaseId?: string): void { this.loader.reset();'), 'push() stops probes before pushUrl');
  assert.match(page, /onPageShow\(\): void \{[\s\S]*?this\.loadMediaInfo\(\)/);
  assert.doesNotMatch(page, /onPageShow\(\): void \{[^}]*?this\.openPath\(this\.location\.path\)/, 'onPageShow must not reload server listings');
  assert.match(rd('components/home/FolderContent.ets'), /this\.isCompactTools\(\) && this\.searchExpanded/);
  assert.match(rd('components/home/NarrowHome.ets'), /GridRow\(\{ columns: this\.containerWidth >= 480 \? 3 : 2/);
  const fcInfo = rd('components/home/FolderContent.ets');
  assert.ok(fcInfo.includes('this.tileIndex.get(relativePath)') && !fcInfo.includes('tiles.find'), 'infoOf uses the tile index, not tiles.find');
  assert.equal((fcInfo.match(/\(v: VideoEntry\) => this\.entryKey\(v\.relativePath\)/g) ?? []).length, 2, 'list and grid key videos by their stable source entry');
  assert.match(fcInfo, /@State private tileIndex: Map<string, VideoTileInfo>/, 'updates to the tile index reach mounted cards');
  assert.ok(/count:\s*counts\.get\(/.test(rd('components/home/HomeEntries.ets')) && rd('components/home/MediaInfoLoader.ets').includes('directVideoCount(listing.relativePaths'), 'sidebar count comes from directVideoCount (spec: direct videos)');
  const ldr = rd('components/home/MediaInfoLoader.ets');
  assert.equal(ldr.split('this.onUpdate(uri)').length - 1, 2, 'loader notifies the page after a cache hit and after a probe');
  console.log('verify-home-ui media info OK');
}

// A ForEach keyed by id alone keeps the old row, so a late-arriving count never rendered on device.
assert.ok(sidebar.includes('${item.id}|${item.title}|${item.needsReauth}'), 'FloatingSidebar folder rows must be keyed by id, title and reauth state');

{
  const dlg = readFileSync(new URL('../entry/src/main/ets/components/home/FileInfoDialog.ets', import.meta.url), 'utf8');
  const hp = readFileSync(new URL('../entry/src/main/ets/pages/HomePage.ets', import.meta.url), 'utf8');
  const he = readFileSync(new URL('../entry/src/main/ets/components/home/HomeEntries.ets', import.meta.url), 'utf8');
  assert.ok(!dlg.includes('默认引擎') && !dlg.includes('engine'), 'FileInfoDialog must not show the default engine');
  for (const s of ['大小', '时长', '格式', '未知', '动态范围 / 色域', 'resolveColorTag', 'formatSize', 'formatDuration']) assert.ok(dlg.includes(s), `FileInfoDialog must contain ${s}`);
  assert.ok(/FileInfoDialog\(\{[^\n]*facts: infoFacts\(/.test(hp) && !/FileInfoDialog\([^\n]*engine/.test(hp), 'HomePage passes facts to FileInfoDialog');
  assert.ok(/facts: infoFacts\(this\.view\.videos, this\.infoPath, this\.location\?\.kind === 'local', this\.loader\.facts/.test(hp), 'HomePage picks probed facts for local, sizeFacts for network');
  assert.ok(/export function infoFacts\([\s\S]*?probed\.get\(uriOf\(relativePath\)\)[\s\S]*?sizeFacts\(/.test(he), 'HomeEntries.infoFacts: local -> probed, else sizeFacts');
}

{
  const dir = '../entry/src/main/ets/components/home/';
  for (const f of ['FloatingSidebar', 'NarrowHome']) {
    const s = readFileSync(new URL(dir + f + '.ets', import.meta.url), 'utf8');
    assert.equal((s.match(/\.swipeAction\(/g) ?? []).length, f === 'NarrowHome' ? 0 : 2, `${f}: sidebar keeps swipe actions; narrow cards fold them into the long-press menu`);
    assert.equal((s.match(/ResponseType\.LongPress/g) ?? []).length, 3, `${f} provides folder, server, and history removal menus`);
    assert.ok(f === 'FloatingSidebar' ? s.includes('${item.id}|${item.title}|${item.needsReauth}') : s.includes('(item: SidebarEntry) => item.id'), `${f} uses valid folder keys`);
  }
}

{
  const dir = '../entry/src/main/ets/components/home/';
  const fc = readFileSync(new URL(dir + 'FolderContent.ets', import.meta.url), 'utf8');
  const poster = readFileSync(new URL(dir + 'PosterWallView.ets', import.meta.url), 'utf8');
  assert.ok(fc.includes('.bindMenu(this.videoMenu(v.relativePath, v.name)') &&
    (fc.match(/bindContextMenuByResponseType\(this\.videoMenu/g) ?? []).length === 4, 'grid and list expose the video menu');
  assert.match(poster, /VideoTile\([\s\S]*?bindContextMenuByResponseType\(this\.menu\(this\.row\.group\)/);
  assert.match(fc, /menu: this\.posterMenu/);
  assert.match(fc, /private posterMenu[\s\S]*?this\.videoMenu\(g\.video\.relativePath, g\.video\.name\)/);
  assert.ok(!/[↑↓✓]/.test(fc), 'menu state uses icons');
  assert.ok(fc.includes('matchesQuery(') && fc.includes('isNetwork'), 'folders filtered; network hides recent');
  assert.ok(readFileSync(new URL(dir + 'VideoTile.ets', import.meta.url), 'utf8').includes('tileA11y(')
    && readFileSync(new URL(dir + 'FolderTile.ets', import.meta.url), 'utf8').includes('accessibilityText('), 'tiles readable');
}

{
  const ets = '../entry/src/main/ets/';
  const hist = readFileSync(new URL(ets + 'data/PlaybackHistory.ets', import.meta.url), 'utf8');
  const clear = hist.slice(hist.indexOf('clear('), hist.indexOf('private async loadWithoutWaiting'));
  assert.ok(hist.includes('clear(): Promise<PlaybackHistorySaveResult>') && clear.includes('writeTail.then(')
    && clear.includes("encodePlaybackHistoryRecords([])") && clear.includes('HISTORY_WRITE_FAILED'), 'PlaybackHistoryStore.clear via writeTail');
  const sp = readSettingsSource();
  for (const t of ['清除播放记录', '清除所有播放记录？', 'onHistoryCleared', '.clear()'])
    assert.ok(sp.includes(t), `SettingsPanel must contain ${t}`);
  assert.ok(!/clearHistory[\s\S]{0,400}withPreferences/.test(sp), 'clearing history must not touch preferences');
  assert.ok(readFileSync(new URL(ets + 'pages/HomePage.ets', import.meta.url), 'utf8').includes('onHistoryCleared'), 'HomePage passes onHistoryCleared');
}

// Renamed servers/folders must re-render: sidebar keys include title; NarrowHome resolves live props via current(item).
for (const f of ['FloatingSidebar.ets', 'NarrowHome.ets']) {
  const s = readFileSync(new URL(`../entry/src/main/ets/components/home/${f}`, import.meta.url), 'utf8');
  assert.ok(f === 'NarrowHome.ets' ? s.includes('this.current(item)') : !/\(item: SidebarEntry\) => item\.id\)/.test(s), `${f}: renamed entries must re-render`);
}

{
  const dir = '../entry/src/main/ets/components/';
  const narrow = readFileSync(new URL(dir + 'home/NarrowHome.ets', import.meta.url), 'utf8');
  const cards = narrow.match(/private cards\(kind: NarrowTab\) \{([\s\S]*?)\n  \}\n/)[1];
  assert.ok(cards.includes('FolderTile(') && cards.includes('GridRow(') && cards.includes('xs: 30, sm: 30, md: 20, lg: 15, xl: 15'), 'narrow local/network home shows FolderTile cards on the directory grid columns');
  assert.ok(cards.includes('需要重新授权') && cards.includes('.detail') && cards.includes('this.removeMenu(item.id)') && cards.includes('this.serverMenu(item.id)'), 'card captions and long-press menus keep every action');
  assert.doesNotMatch(narrow, /\.bind(?:Context)?Menu\([^)]*\?/, 'NarrowHome never passes a ternary expression to bindMenu/bindContextMenu');
  assert.doesNotMatch(narrow, /this\.cardMenuButton\(\s*(?:this\.|[^)]*\?)/, 'NarrowHome never eagerly evaluates a @Builder argument when calling cardMenuButton');
  assert.ok(cards.indexOf('GridRow(') < cards.indexOf('添加文件夹') && cards.includes('添加服务器'), 'add row sits below the cards');
  assert.ok(!narrow.includes("Button('+')"), 'the title row has no + button');
  const panel = readFileSync(new URL(dir + 'settings/SettingsPanel.ets', import.meta.url), 'utf8');
  assert.ok(panel.includes("this.panelTitle.bind(this, '设置')") && !readFileSync(new URL(dir + 'GlassSurface.ets', import.meta.url), 'utf8').includes('.shadow(') && panel.includes('.shadow(this.embedded ? undefined') && /radius: this\.embedded \? 0/.test(panel), 'embedded settings is a full page: 28 title, no radius, no shadow');
  assert.ok(panel.includes("this.embedded ? '100%' : '82%'"), 'wide settings floating panel keeps its 82% size');
  console.log('verify-home-ui narrow cards OK');
}
