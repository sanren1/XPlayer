# Third-party notices

This file records the native payload, license findings and source provenance for
XPlayer, including components referenced by the project.

## Bundled in the application binary

### Native file SBOM (historical debug build)

The table predates the BitTorrent module. See [BitTorrent](#bittorrent) for its
dependencies. Regenerate the inventory from each binary before distribution.

Sizes and SHA-256 digests were verified against the original package and the
`libs/arm64-v8a/` entries in the signed API 26 Debug HAP.

| Library | Bytes | SHA-256 | Origin and license |
|---|---:|---|---|
| `libmpv.so` | 35491168 | `672e98d497199a89e20893979ecec686dee1113bbe1b609c9a9266aa1679bd32` | OpenHarmony libmpv prebuild. See the embedded components below. |
| `libmpv_wrapper.so` | 443984 | `7ecd48d92861f2dad0310c3b716d00a396de376be7bbc54b24a9579a1f805928` | `@mpv-ohos/mpv-arkts@1.0.0` wrapper (MIT), with vendored [simdjson 4.6.1](https://github.com/simdjson/simdjson/blob/v4.6.1/LICENSE), Apache-2.0. |
| `libaki_jsbind.so` | 189992 | `10ef2c85cee19eee7fc1d123e7b4627ae3f8245d2590d1cc98817ce3b63d75a1` | [OpenHarmony AKI JSBind 1.2.26](https://github.com/mpv-ohos/mpv-arkts/tree/00290138c70daa92cacc32e067265d2530a9c7eb/mpv/src/main/cpp/third_party/aki), Apache-2.0. |
| `libc++_shared.so` | 1262504 | `388e0df23d7bfddc2ea01b4e87f8dc359e33df1a7a44705e0a672609ee45b2f9` | OpenHarmony C++ runtime, based on [LLVM libc++](https://github.com/llvm/llvm-project/blob/main/libcxx/LICENSE.TXT) (Apache-2.0 with LLVM exception). |
| `libxplayer_smb.so` | 681880 | `fe7c890eee274d789f5ef27fb3ae5718c02feda2d1e396fa52fa971de0323858` | XPlayer read-only SMB2/3 N-API module (`entry/src/main/cpp/`), statically linking [libsmb2 6.3.2](https://github.com/sahlberg/libsmb2/releases/tag/libsmb2-6.3.2), LGPL-2.1-or-later. |

The [mpv-arkts 1.0.0 build definition](https://github.com/mpv-ohos/mpv-arkts/blob/00290138c70daa92cacc32e067265d2530a9c7eb/mpv/src/main/cpp/CMakeLists.txt)
pins [libmpv build 20260715](https://github.com/mpv-ohos/libmpv-ohos-build/releases/tag/20260715),
archive SHA-256 `ac8b176dc4c86f4772d62ff530762ec187c3c46383bf2d476870d17dad806e5b`.
The published archive was downloaded and verified. Its `libmpv.so` matches the HAP entry byte for byte.
The [build recipe](https://github.com/mpv-ohos/libmpv-ohos-build/tree/1bab837e662ffa47ce51efd0720d3ed7c4988944)
contains the OpenHarmony scripts, dependency versions and libplacebo patches.

### Components embedded in libmpv

The binary reports `mpv v0.41.0-dev-g6edeee00a` with `-Dgpl=false`.
See the [OpenHarmony mpv revision](https://github.com/ErBWs/mpv/commit/6edeee00a).
[mpv's upstream copyright notice](https://github.com/mpv-player/mpv/blob/master/Copyright)
describes this as the build mode for excluding GPL-only files and using the LGPL-2.1-or-later code.

FFmpeg embeds the following configure options, with build-machine paths and compiler
arguments omitted:

```text
--arch=aarch64 --cpu=armv8-a --target-os=linux --enable-static --disable-shared
--enable-version3 --enable-pic --disable-doc --disable-programs --enable-cross-compile
--enable-libdav1d --enable-mbedtls --disable-vulkan --disable-devices --disable-avdevice
--disable-muxers --disable-encoders --enable-ohcodec --enable-encoder='png,mjpeg'
```

The configure string has `--enable-version3` and lacks `--enable-gpl` and
`--enable-nonfree`. These flags select **LGPL-3.0-or-later** under
[FFmpeg's licensing rules](https://ffmpeg.org/legal.html).

| Component | Version or evidence | Upstream license |
|---|---|---|
| FFmpeg | `n8.0` with OpenHarmony codec support | LGPL-3.0-or-later in this configuration |
| libplacebo | `v7.360.1-dirty`, with patches in the native build recipe | LGPL-2.1-or-later |
| dav1d | 1.5.1 | BSD-2-Clause |
| Mbed TLS | 3.6.4 | Apache-2.0 or GPL-2.0-or-later, per its upstream license |
| libass | 0.17.4 | ISC |

The native recipe also identifies libxml2, FriBidi, FreeType, HarfBuzz, Fontconfig,
dovi_tool, Little CMS, shaderc and its compiler dependencies, and Lua. See the
[pinned dependency versions](https://raw.githubusercontent.com/mpv-ohos/libmpv-ohos-build/1bab837e662ffa47ce51efd0720d3ed7c4988944/download/deps-version.sh).
The five-file SBOM describes the HAP entries. The sources and notices for the
components linked inside those entries require their own distribution records.

### Distribution materials

The flag and hash audit establishes the binary versions and license evidence above.
Before publishing the HAP, collect the matching source revisions, build scripts and
patches, and distribute the required notices and corresponding source alongside the
binary. Include the vendored AKI NOTICE and the sources for the OpenHarmony FFmpeg
and libplacebo patches. The shipped `libc++_shared.so` has ELF Build ID
`252d99223528097ecf4c584b7d12da122cd20ef9`, which differs from the local API 26 SDK
copy. Its exact toolchain revision and the Rust static dependencies pulled in by
dovi_tool still need to be recorded. See [GPL-3.0 section 6](https://www.gnu.org/licenses/gpl-3.0.html#section6)
and [FFmpeg's distribution checklist](https://ffmpeg.org/legal.html).

### `@mpv-ohos/mpv-arkts` MIT notice

```text
MIT License

Copyright (c) 2026 ErBW_s

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the " Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice (including the next paragraph) shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

### Anime4K v4.0.1 GLSL Shaders

- Source: <https://github.com/bloc97/Anime4K> (tag `v4.0.1`)
- License: **MIT**, Copyright (c) 2019-2021 bloc97
- Bundled in: `entry/src/main/resources/rawfile/shaders/anime4k/` (8 `.glsl` shader files for Fast S-tier, Quality M-tier, and Soft Mode B presets, extracted on demand to app cache for `libmpv` `glsl-shaders`), including:
  - `Anime4K_Clamp_Highlights.glsl`
  - `Anime4K_Restore_CNN_S.glsl`
  - `Anime4K_Restore_CNN_M.glsl`
  - `Anime4K_Restore_CNN_Soft_M.glsl` (36016 bytes, SHA-256 `a78a2c76898e08e09e442a9628c64208c26e8e15789649b8755223f009794c02`)
  - `Anime4K_Upscale_CNN_x2_S.glsl`
  - `Anime4K_Upscale_CNN_x2_M.glsl`
  - `Anime4K_AutoDownscalePre_x2.glsl`
  - `Anime4K_AutoDownscalePre_x4.glsl`

### Anitomy (anime/media filename parser port)

- Source: <https://github.com/erengy/anitomy>
- License: **MPL-2.0** (Mozilla Public License 2.0)
- Ported to: `entry/src/main/ets/media/AnitomyParser.ts` (pure TypeScript/ArkTS tokenizer and multi-pass element classifier for anime and media filenames).

## Pinned but not built

### curl 8.22.0 (planned FTP transport)

- Lock record: `third_party/curl/source-lock.json`
- License notes: `third_party/curl/licenses/README.md`
- Upstream license identifier: `curl` (MIT/X derivative)
- Source: <https://curl.se/download/curl-8.22.0.tar.xz>, tag `curl-8_22_0`
- Release signing key: `27ED EAF2 2F3A BCEB 50DB 9A12 5CC9 08FD B71E 12C2`

Pinned for an optional native FTP transport. The application uses ArkTS for FTP. No archive or
OHOS arm64 build artifact is present in the tree. Re-audit curl and its static-link
dependencies before enabling FTP in a distributed build.
`scripts/verify-network-n2-ftp-transport.mjs` reports this as `BLOCKED`.

## Referenced for design and architecture only

No code from these projects is copied into this repository. They informed the
architecture and interaction model; see `docs/requirements.md` chapter 23 for the per-project
breakdown of what was adopted and what was deliberately not.

| Project | License | Use |
|---|---|---|
| [NextPlayer](https://github.com/anilbeesetti/nextplayer) | GPL-3.0 | Early design reference for folder browsing, player controls and menu panels |
| [SweetVideo](https://github.com/Yebingiscn/SweetVideo) | GPL-3.0 | HarmonyOS player implementation reference |
| [dovi_tool](https://github.com/quietvoid/dovi_tool) | MIT | Dolby Vision RPU parsing reference |
| [Kazumi](https://github.com/ErBWs/Kazumi) | GPL-3.0 | MPV and Anime4K configuration reference |
| [Anime4K](https://github.com/bloc97/Anime4K) | MIT | Future shader chain; not implemented |
| [libsmb2-ohos](https://github.com/isaced/libsmb2-ohos) | LGPL-2.1 | Future SMB support; not enabled, not linked |
| [app-vlc-ohos](https://github.com/eclipse-oniro4openharmony/app-vlc-ohos) | GPL-2.0+ | OHCodec and vout/aout troubleshooting reference |

A local historical project, `NextPlayer_ohos`, was reviewed for reusable
lifecycle and playback patterns. Some of its approach — for example deriving the playback
phase from an owned play-intent flag plus mpv's `playback-restart` event — was reimplemented
in this codebase rather than copied. Where a pattern originated there, the source file
carries a comment saying so.

### NextPlayer (`anilbeesetti/nextplayer`) — early player design

Early XPlayer prototypes drew on the control placement and menu structure in NextPlayer's
`MediaPlayerScreen.kt` and `ControlsBottomView.kt`. The controls were implemented in ArkUI.
**No Kotlin code was copied.** The table records those initial design choices.

| Taken | Left behind |
|---|---|
| Three zones: top `Row`, centred transport keys, bottom `Column` | Jetpack Compose and Material 3 components |
| Top-right cluster of playlist / speed / track / subtitle | NextPlayer's episode-list semantics |
| Play key noticeably larger than its neighbours | `previous` / `next` semantics → `-10s` / `+10s` |
| Speed panel as a grid of presets | The `-` / `+` stepper and the 0.2–4.0 `Slider` |
| Panel expands out of the control that opened it | NextPlayer's full-screen `OverlayView` |

The early tablet layout used anchored popups (`bindPopup`) to keep the video visible
while a menu was open.

Both projects are GPL-3.0, so the licences are compatible and there would be no obstacle
even if verbatim reuse were ever needed.

### libsmb2

| Component | Version or evidence | Upstream license |
|---|---|---|
| [libsmb2](https://github.com/sahlberg/libsmb2) | 6.3.2, commit `40a99d7c83c9cc0e85d94eb42fa462041abf1d0f`, archive SHA-256 `4405e2ae2fc724b333399e6f0bc20306236fadeb222903e1d96d1f6fcc027478` (pinned in `third_party/smb2/source-lock.json`) | LGPL-2.1-or-later |

libsmb2 is built unmodified from the pinned archive by `third_party/smb2/build-ohos-smb2.ps1`
and linked statically into `libxplayer_smb.so`, which supports SMB2/SMB3 browsing, reads and deletion.
The complete corresponding source is the locked upstream archive plus the XPlayer sources in this repository.

License texts shipped in the app: `entry/src/main/resources/rawfile/licenses/libsmb2-LGPL-2.1.txt` (GNU LGPL 2.1)
and `entry/src/main/resources/rawfile/licenses/libsmb2-COPYING.txt` (upstream notice; a few libsmb2 files carry other permissive licenses).

SMB signing is negotiated but not required, and encryption is not requested, so XPlayer makes no "secure SMB" claim.

The `libxplayer_smb.so` size and SHA-256 above come from a debug build and change with every rebuild.

### BitTorrent

| Component | Version and source | Upstream license |
|---|---|---|
| libtorrent-rasterbar | [2.0.11](https://github.com/arvidn/libtorrent/releases/tag/v2.0.11) | BSD-3-Clause |
| Boost headers | [1.88.0](https://www.boost.org/releases/1.88.0/) | BSL-1.0 |
| LibreSSL | [3.9.2](https://github.com/libressl/portable/releases/tag/v3.9.2) | [Upstream copyright and license texts](entry/src/main/resources/rawfile/licenses/LibreSSL-COPYING.txt) |

`third_party/libtorrent/source-lock.json` records the source archives and SHA-256
checksums. The OpenHarmony arm64 build links libtorrent and its bundled
try_signal code, plus LibreSSL libssl and libcrypto, into `libxplayer_torrent.so` and uses Boost headers.
Their notices ship in `entry/src/main/resources/rawfile/licenses/`.

### Jellyfin / Emby protocol references

XPlayer's media server client (`entry/src/main/ets/media/MediaServerCore.ts`, `MediaServerClient.ets`, `MediaServerPlaybackLease.ets`, `MediaServerProgressSync.ets`) is implemented cleanly from scratch on `@ohos.net.http` with zero third-party network packages. API contract conventions, authentication headers, direct-stream URLs and playback reporting flows drew reference from:

| Project | Source | Upstream license | Reference scope |
|---|---|---|---|
| OHPG FinSdk & FinVideo | <https://github.com/OHPG/FinSdk> | GPL-3.0 | HarmonyOS ArkTS Jellyfin/Emby API structure and auth conventions |
| jellyfin-sdk-typescript | <https://github.com/jellyfin/jellyfin-sdk-typescript> | MPL-2.0 | Official OpenAPI routes, field naming and `MediaBrowser` auth header format |
| jellyfin-mpv-shim | <https://github.com/jellyfin/jellyfin-mpv-shim> | GPL-3.0 | Direct play (`static=true`) stream endpoint and `/Sessions/Playing/*` progress reporting |
