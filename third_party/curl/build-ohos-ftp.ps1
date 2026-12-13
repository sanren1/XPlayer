[CmdletBinding()]
param(
  [switch]$VerifyOnly,
  [switch]$SkipPgp,
  [string]$SdkNative = 'E:\Software\DevEco Studio\sdk\default\openharmony\native'
)

$ErrorActionPreference = 'Stop'
$lockPath = Join-Path $PSScriptRoot 'source-lock.json'
$lock = Get-Content -LiteralPath $lockPath -Raw -Encoding UTF8 | ConvertFrom-Json
$sourceDir = Join-Path $PSScriptRoot 'source'
$archive = Join-Path $sourceDir 'curl-8.22.0.tar.xz'
$signature = Join-Path $sourceDir 'curl-8.22.0.tar.xz.asc'
$extractDir = Join-Path $sourceDir 'curl-8.22.0'
$buildDir = Join-Path $PSScriptRoot 'build\ohos-arm64-ftp'
$installDir = Join-Path $PSScriptRoot 'build\install\ohos-arm64-ftp'
$cmake = Join-Path $SdkNative 'build-tools\cmake\bin\cmake.exe'
$ninja = Join-Path $SdkNative 'build-tools\cmake\bin\ninja.exe'
$toolchain = Join-Path $SdkNative 'build\cmake\ohos.toolchain.cmake'
$llvmReadelf = Join-Path $SdkNative 'llvm\bin\llvm-readelf.exe'

function Require-File([string]$Path, [string]$Label) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "$Label not found: $Path" }
}

Require-File $cmake 'OHOS CMake'
Require-File $ninja 'OHOS Ninja'
Require-File $toolchain 'OHOS toolchain'
if ($SdkNative -notmatch 'openharmony[\\/]native$') { throw 'Refusing a non-OpenHarmony native SDK path.' }

New-Item -ItemType Directory -Force -Path $sourceDir,$buildDir,$installDir | Out-Null
$curl = (Get-Command curl.exe -ErrorAction SilentlyContinue).Source
if (-not (Test-Path -LiteralPath $archive)) {
  if ($VerifyOnly) { throw "Source archive missing; download is required: $($lock.source.archiveUrl)" }
  if (-not $curl) { throw 'curl.exe is required to download the official source archive.' }
  & $curl --fail --location --retry 3 --output $archive $lock.source.archiveUrl
  if ($LASTEXITCODE -ne 0) { throw "Official source download failed with exit code $LASTEXITCODE." }
}

$actualHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash.ToLowerInvariant()
if ($actualHash -ne $lock.source.archiveSha256) {
  throw "Source SHA-256 mismatch: expected $($lock.source.archiveSha256), got $actualHash."
}

if (-not $SkipPgp) {
  $gpg = Get-Command gpg.exe -ErrorAction SilentlyContinue
  if (-not $gpg) { throw 'PGP verification is required; gpg.exe is not installed. Use -SkipPgp only for a separately audited environment.' }
  if (-not (Test-Path -LiteralPath $signature)) {
    & $curl --fail --location --retry 3 --output $signature $lock.source.signatureUrl
    if ($LASTEXITCODE -ne 0) { throw "Official signature download failed with exit code $LASTEXITCODE." }
  }
  & $gpg.Source --verify $signature $archive
  if ($LASTEXITCODE -ne 0) { throw 'Official source signature verification failed.' }
}

if ($VerifyOnly) { Write-Output "source verified: $actualHash"; exit 0 }

if (-not (Test-Path -LiteralPath $extractDir)) {
  & tar.exe -xf $archive -C $sourceDir
  if ($LASTEXITCODE -ne 0) { throw 'tar extraction failed.' }
}

$options = @(
  '-S', $extractDir, '-B', $buildDir, '-G', 'Ninja',
  "-DCMAKE_TOOLCHAIN_FILE=$toolchain", '-DOHOS_ARCH=arm64-v8a', '-DOHOS_PLATFORM=24',
  '-DOHOS_PLATFORM_LEVEL=24', '-DOHOS_COMPATIBLE_SDK_VERSION=24', '-DCMAKE_BUILD_TYPE=MinSizeRel',
  "-DCMAKE_INSTALL_PREFIX=$installDir",
  '-DBUILD_CURL_EXE=OFF', '-DBUILD_EXAMPLES=OFF', '-DBUILD_LIBCURL_DOCS=OFF', '-DBUILD_MISC_DOCS=OFF',
  '-DBUILD_SHARED_LIBS=OFF', '-DBUILD_STATIC_LIBS=ON', '-DBUILD_TESTING=OFF',
  '-DCURL_ENABLE_SSL=OFF', '-DCURL_USE_GNUTLS=OFF', '-DCURL_USE_MBEDTLS=OFF', '-DCURL_USE_OPENSSL=OFF',
  '-DCURL_USE_RUSTLS=OFF', '-DCURL_USE_SCHANNEL=OFF', '-DCURL_USE_WOLFSSL=OFF',
  '-DCURL_USE_LIBPSL=OFF', '-DCURL_USE_LIBSSH=OFF', '-DCURL_USE_LIBSSH2=OFF', '-DCURL_ZLIB=OFF', '-DCURL_ZSTD=OFF',
  '-DENABLE_ARES=OFF', '-DENABLE_UNIX_SOCKETS=OFF', '-DUSE_NGHTTP2=OFF', '-DUSE_NGTCP2=OFF', '-DUSE_QUICHE=OFF',
  '-DCURL_DISABLE_DICT=ON', '-DCURL_DISABLE_FILE=ON', '-DCURL_DISABLE_GOPHER=ON', '-DCURL_DISABLE_HTTP=ON',
  '-DCURL_DISABLE_IMAP=ON', '-DCURL_DISABLE_LDAP=ON', '-DCURL_DISABLE_LDAPS=ON', '-DCURL_DISABLE_MQTT=ON',
  '-DCURL_DISABLE_POP3=ON', '-DCURL_DISABLE_PROXY=ON', '-DCURL_DISABLE_RTSP=ON', '-DCURL_DISABLE_SMTP=ON',
  '-DCURL_DISABLE_TELNET=ON', '-DCURL_DISABLE_TFTP=ON', '-DCURL_ENABLE_SMB=OFF', '-DCURL_CA_BUNDLE=none', '-DCURL_CA_PATH=none'
)
& $cmake @options
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed with exit code $LASTEXITCODE." }
& $cmake --build $buildDir --parallel 2
if ($LASTEXITCODE -ne 0) { throw "CMake build failed with exit code $LASTEXITCODE." }
& $cmake --install $buildDir
if ($LASTEXITCODE -ne 0) { throw "CMake install failed with exit code $LASTEXITCODE." }

$lib = Join-Path $installDir 'lib\libcurl.a'
Require-File $lib 'built libcurl archive'
Require-File $llvmReadelf 'OHOS llvm-readelf'
& $llvmReadelf -h $lib
& $llvmReadelf -Ws $lib | Select-String 'curl_easy_perform|Curl_ftp_connect|Curl_setup_conn' | Out-Host
Write-Output "built: $lib"
