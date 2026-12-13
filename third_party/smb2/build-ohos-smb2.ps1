[CmdletBinding()]
param(
  [string]$SdkNative = 'E:/Software/DevEco Studio/sdk/default/openharmony/native'
)

$ErrorActionPreference = 'Stop'
$lock = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'source-lock.json') | ConvertFrom-Json
$scratch = Join-Path $PSScriptRoot 'build'
$sourceName = "libsmb2-$($lock.source.commit)"
$archive = Join-Path $scratch "$sourceName.tar.gz"
$sourceDir = Join-Path $scratch $sourceName
$buildDir = Join-Path $scratch "ohos-arm64-$($lock.source.commit)"
$installDir = Join-Path $scratch 'install/ohos-arm64'
$SdkNative = (Resolve-Path -LiteralPath $SdkNative).Path
$cmake = Join-Path $SdkNative 'build-tools/cmake/bin/cmake.exe'
$ninja = Join-Path $SdkNative 'build-tools/cmake/bin/ninja.exe'
$toolchain = Join-Path $SdkNative 'build/cmake/ohos.toolchain.cmake'
$readelf = Join-Path $SdkNative 'llvm/bin/llvm-readelf.exe'
foreach ($path in $cmake, $ninja, $toolchain, $readelf) {
  if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    throw "OpenHarmony native SDK file missing: $path"
  }
}

New-Item -ItemType Directory -Force -Path $scratch | Out-Null
if (-not (Test-Path -LiteralPath $archive)) {
  $download = "$archive.download"
  try {
    & curl.exe --fail --location --max-time 120 --output $download $lock.source.archiveUrl
    if ($LASTEXITCODE -ne 0) { throw "libsmb2 source download failed ($LASTEXITCODE)." }
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $download).Hash -ne $lock.source.archiveSha256) {
      throw 'Downloaded libsmb2 source does not match the locked SHA-256.'
    }
    Move-Item -LiteralPath $download -Destination $archive
  } finally {
    if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download }
  }
}

$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash.ToLowerInvariant()
if ($hash -ne $lock.source.archiveSha256) {
  throw "libsmb2 source SHA-256 mismatch for ${archive}: expected $($lock.source.archiveSha256), got $hash."
}
Write-Output "Verified $($lock.tag) source SHA-256: $hash"
& tar.exe -xf $archive -C $scratch
if ($LASTEXITCODE -ne 0) { throw "libsmb2 source extraction failed ($LASTEXITCODE)." }

$options = @(
  '-S', $sourceDir, '-B', $buildDir, '-G', 'Ninja',
  "-DCMAKE_MAKE_PROGRAM=$ninja", "-DCMAKE_TOOLCHAIN_FILE=$toolchain",
  "-DOHOS_ARCH=$($lock.target.abi)",
  "-DOHOS_COMPATIBLE_SDK_VERSION=$($lock.target.apiLevel)",
  "-DCMAKE_INSTALL_PREFIX=$installDir", '-DCMAKE_BUILD_TYPE=MinSizeRel',
  '-DBUILD_SHARED_LIBS=OFF', '-DCMAKE_POSITION_INDEPENDENT_CODE=ON',
  '-DENABLE_EXAMPLES=OFF', '-DENABLE_LIBKRB5=OFF', '-DENABLE_GSSAPI=OFF'
)
& $cmake @options
if ($LASTEXITCODE -ne 0) { throw "libsmb2 CMake configure failed ($LASTEXITCODE)." }
& $cmake --build $buildDir --parallel 2
if ($LASTEXITCODE -ne 0) { throw "libsmb2 build failed ($LASTEXITCODE)." }
& $cmake --install $buildDir
if ($LASTEXITCODE -ne 0) { throw "libsmb2 install failed ($LASTEXITCODE)." }

$library = Join-Path $installDir 'lib/libsmb2.a'
$include = Join-Path $installDir 'include'
$elfHeaders = & $readelf -h $library
if ($LASTEXITCODE -ne 0) { throw "libsmb2 ELF header inspection failed ($LASTEXITCODE)." }
$machines = $elfHeaders -match '^\s*Machine:'
if (-not $machines -or ($machines -notmatch '^\s*Machine:\s+AArch64\s*$')) {
  throw 'libsmb2 archive must contain AArch64 ELF objects.'
}

$symbols = & $readelf -Ws $library
if ($LASTEXITCODE -ne 0) { throw "libsmb2 symbol inspection failed ($LASTEXITCODE)." }
foreach ($symbol in 'smb2_init_context', 'smb2_connect_share', 'smb2_share_enum_async',
    'smb2_opendir', 'smb2_stat', 'smb2_open', 'smb2_pread', 'smb2_close', 'smb2_destroy_context') {
  if (-not ($symbols -match "\sFUNC\s+GLOBAL\s+\S+\s+\d+\s+$symbol\s*$")) {
    throw "libsmb2 archive is missing a definition for $symbol."
  }
}
foreach ($header in 'libsmb2.h', 'smb2.h', 'libsmb2-dcerpc-srvsvc.h') {
  if (-not (Test-Path -LiteralPath (Join-Path $include "smb2/$header") -PathType Leaf)) {
    throw "libsmb2 public header missing: smb2/$header"
  }
}
Write-Output "AArch64 static archive: $library"
Write-Output "Public include root: $include"
