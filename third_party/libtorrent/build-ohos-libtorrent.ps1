[CmdletBinding()]
param(
  [string]$SdkNative = 'E:/Software/DevEco Studio/sdk/default/openharmony/native',
  [int]$Jobs = 4
)

$ErrorActionPreference = 'Stop'
$lock = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'source-lock.json') | ConvertFrom-Json
$scratch = Join-Path $PSScriptRoot 'build'
$install = Join-Path $scratch 'install/ohos-arm64'
$SdkNative = (Resolve-Path -LiteralPath $SdkNative).Path
$cmake = Join-Path $SdkNative 'build-tools/cmake/bin/cmake.exe'
$ninja = Join-Path $SdkNative 'build-tools/cmake/bin/ninja.exe'
$toolchain = Join-Path $SdkNative 'build/cmake/ohos.toolchain.cmake'
$readelf = Join-Path $SdkNative 'llvm/bin/llvm-readelf.exe'
foreach ($path in $cmake, $ninja, $toolchain, $readelf) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "OpenHarmony SDK file missing: $path" }
}

New-Item -ItemType Directory -Force -Path $scratch | Out-Null
foreach ($source in $lock.sources) {
  $archive = Join-Path $scratch $source.archiveFile
  if (-not (Test-Path -LiteralPath $archive)) {
    $download = "$archive.download"
    try {
      & curl.exe --fail --location --max-time 240 -H 'Accept: application/octet-stream' --output $download $source.archiveUrl
      if ($LASTEXITCODE -ne 0) { throw "$($source.name) download failed ($LASTEXITCODE)." }
      if ((Get-FileHash -LiteralPath $download).Hash -ne $source.archiveSha256) {
        throw "$($source.name) download does not match the locked SHA-256."
      }
      Move-Item -LiteralPath $download -Destination $archive
    } finally {
      if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download }
    }
  }
  $hash = (Get-FileHash -LiteralPath $archive).Hash.ToLowerInvariant()
  if ($hash -ne $source.archiveSha256) { throw "SHA-256 mismatch for $($source.archiveFile): $hash" }
  Write-Output "Verified $($source.name) $($source.version) SHA-256: $hash"

  $members = @()
  if ($source.name -eq 'Boost') { $members = "$($source.directory)/boost", "$($source.directory)/LICENSE_1_0.txt" }
  & tar.exe -xf $archive -C $scratch @members
  if ($LASTEXITCODE -ne 0) { throw "$($source.name) extraction failed ($LASTEXITCODE)." }
}

$libtorrent = $lock.sources[0]
$libtorrentSrc = Join-Path $scratch $libtorrent.directory
$boost = Join-Path $scratch $lock.sources[1].directory
$libressl = $lock.sources[2]
$libresslSrc = Join-Path $scratch $libressl.directory
$libresslBuild = Join-Path $scratch "ohos-arm64-$($libressl.directory)"
$sslOptions = @(
  '-S', $libresslSrc, '-B', $libresslBuild, '-G', 'Ninja',
  "-DCMAKE_MAKE_PROGRAM=$ninja", "-DCMAKE_TOOLCHAIN_FILE=$toolchain",
  "-DOHOS_ARCH=$($lock.target.abi)", "-DOHOS_COMPATIBLE_SDK_VERSION=$($lock.target.apiLevel)",
  '-DOHOS_STL=c++_static', "-DCMAKE_INSTALL_PREFIX=$install", '-DCMAKE_BUILD_TYPE=MinSizeRel',
  '-DBUILD_SHARED_LIBS=OFF', '-DCMAKE_POSITION_INDEPENDENT_CODE=ON',
  '-DLIBRESSL_APPS=OFF', '-DLIBRESSL_TESTS=OFF'
)
& $cmake @sslOptions
if ($LASTEXITCODE -ne 0) { throw "LibreSSL configuration failed ($LASTEXITCODE)." }
& $cmake --build $libresslBuild --parallel $Jobs
if ($LASTEXITCODE -ne 0) { throw "LibreSSL build failed ($LASTEXITCODE)." }
& $cmake --install $libresslBuild
if ($LASTEXITCODE -ne 0) { throw "LibreSSL install failed ($LASTEXITCODE)." }

# OpenHarmony sandboxes AF_NETLINK (NETLINK_ROUTE), just like Android API >= 24.
# Without this patch, enum_net_interfaces()/enum_routes() return empty and
# expand_unspecified_address() erases 0.0.0.0/[::], leaving zero listen sockets.
$configHpp = Join-Path $libtorrentSrc 'include/libtorrent/config.hpp'
$configText = Get-Content -Raw -LiteralPath $configHpp
if ($configText -notmatch '__OHOS__') {
  $oldBlock = "#endif // API >= 24`r`n`r`n#else // ANDROID"
  $newBlock = "#endif // API >= 24`r`n`r`n#elif defined __OHOS__`r`n#undef TORRENT_USE_NETLINK`r`n#undef TORRENT_USE_IFADDRS`r`n#define TORRENT_USE_NETLINK 0`r`n#define TORRENT_USE_IFADDRS 1`r`n`r`n#else // ANDROID"
  if ($configText.Contains($oldBlock)) {
    $configText = $configText.Replace($oldBlock, $newBlock)
  } else {
    $oldBlockLf = "#endif // API >= 24`n`n#else // ANDROID"
    $newBlockLf = "#endif // API >= 24`n`n#elif defined __OHOS__`n#undef TORRENT_USE_NETLINK`n#undef TORRENT_USE_IFADDRS`n#define TORRENT_USE_NETLINK 0`n#define TORRENT_USE_IFADDRS 1`n`n#else // ANDROID"
    if (-not $configText.Contains($oldBlockLf)) { throw "Failed to patch config.hpp for __OHOS__." }
    $configText = $configText.Replace($oldBlockLf, $newBlockLf)
  }
  Set-Content -LiteralPath $configHpp -Value $configText -NoNewline
}

$sessionImpl = Join-Path $libtorrentSrc 'src/session_impl.cpp'
$sessionText = Get-Content -Raw -LiteralPath $sessionImpl
if ($sessionText -notmatch '__OHOS__') {
  $oldGuard = '#if defined TORRENT_ANDROID && __ANDROID_API__ >= 24'
  $newGuard = '#if (defined TORRENT_ANDROID && __ANDROID_API__ >= 24) || defined __OHOS__'
  if (-not $sessionText.Contains($oldGuard)) { throw "Failed to patch session_impl.cpp for __OHOS__." }
  $sessionText = $sessionText.Replace($oldGuard, $newGuard)
  Set-Content -LiteralPath $sessionImpl -Value $sessionText -NoNewline
}

$enumNet = Join-Path $libtorrentSrc 'src/enum_net.cpp'
$enumNetText = Get-Content -Raw -LiteralPath $enumNet
if ($enumNetText -notmatch '__OHOS__') {
  $oldEnumGuard = '#elif defined TORRENT_ANDROID && __ANDROID_API__ >= 24'
  $newEnumGuard = '#elif (defined TORRENT_ANDROID && __ANDROID_API__ >= 24) || defined __OHOS__'
  if (-not $enumNetText.Contains($oldEnumGuard)) { throw "Failed to patch enum_net.cpp for __OHOS__." }
  $enumNetText = $enumNetText.Replace($oldEnumGuard, $newEnumGuard)
  Set-Content -LiteralPath $enumNet -Value $enumNetText -NoNewline
}

$build = Join-Path $scratch "ohos-arm64-$($libtorrent.version)"
$options = @(
  '-S', $libtorrentSrc, '-B', $build, '-G', 'Ninja',
  "-DCMAKE_MAKE_PROGRAM=$ninja", "-DCMAKE_TOOLCHAIN_FILE=$toolchain",
  "-DOHOS_ARCH=$($lock.target.abi)", "-DOHOS_COMPATIBLE_SDK_VERSION=$($lock.target.apiLevel)",
  '-DOHOS_STL=c++_static', "-DCMAKE_INSTALL_PREFIX=$install", '-DCMAKE_BUILD_TYPE=MinSizeRel',
  '-DBUILD_SHARED_LIBS=OFF', '-DCMAKE_POSITION_INDEPENDENT_CODE=ON',
  '-Dencryption=ON', '-DCMAKE_DISABLE_FIND_PACKAGE_GnuTLS=ON',
  "-DOPENSSL_ROOT_DIR=$install", '-DOPENSSL_USE_STATIC_LIBS=ON',
  "-DOPENSSL_INCLUDE_DIR=$install/include",
  "-DOPENSSL_SSL_LIBRARY=$install/lib/libssl.a",
  "-DOPENSSL_CRYPTO_LIBRARY=$install/lib/libcrypto.a",
  '-Dbuild_tests=OFF', '-Dbuild_examples=OFF', '-Dbuild_tools=OFF', '-Dpython-bindings=OFF',
  '-DBoost_NO_BOOST_CMAKE=ON', "-DBoost_INCLUDE_DIR=$boost"
)
& $cmake @options
if ($LASTEXITCODE -ne 0) { throw "libtorrent configuration failed ($LASTEXITCODE)." }
& $cmake --build $build --parallel $Jobs
if ($LASTEXITCODE -ne 0) { throw "libtorrent build failed ($LASTEXITCODE)." }
& $cmake --install $build
if ($LASTEXITCODE -ne 0) { throw "libtorrent install failed ($LASTEXITCODE)." }

$include = Join-Path $install 'include'
Copy-Item -Recurse -Path (Join-Path $boost 'boost') -Destination $include -Force
$library = Join-Path $install 'lib/libtorrent-rasterbar.a'
$machines = (& $readelf -h $library) -match '^\s*Machine:'
if ($LASTEXITCODE -ne 0 -or -not $machines -or ($machines -notmatch '^\s*Machine:\s+AArch64\s*$')) {
  throw 'libtorrent archive must contain AArch64 ELF objects.'
}
$symbols = & $readelf -Ws --demangle $library
if ($LASTEXITCODE -ne 0 -or -not ($symbols -match '\sFUNC\s+GLOBAL\s+\S+\s+\d+\s+libtorrent::torrent_handle::have_piece\(')) {
  throw 'libtorrent archive is missing torrent_handle::have_piece.'
}
if (-not (Test-Path -LiteralPath (Join-Path $include 'libtorrent/session.hpp') -PathType Leaf)) {
  throw 'libtorrent public header session.hpp is missing.'
}
Write-Output "AArch64 static archive: $library"
Write-Output "Public include root: $include"
