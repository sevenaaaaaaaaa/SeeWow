# 本地构建集成内置在线资源的 Windows Release 完整包。
# 用法：在仓库根目录或 apps/seewow 目录运行：
#   pwsh apps/seewow/tool/build_windows.ps1
$ErrorActionPreference = "Stop"

$AppDir = Split-Path -Parent $PSScriptRoot
$RepoRoot = Split-Path -Parent (Split-Path -Parent $AppDir)
Set-Location $AppDir

$PackPath = Join-Path $AppDir "assets/sources/builtin_sources.json"
if (-not (Test-Path $PackPath)) {
  throw "找不到内置源包：$PackPath"
}

$Pubspec = Get-Content (Join-Path $AppDir "pubspec.yaml") -Raw
if ($Pubspec -notmatch 'version:\s*([0-9]+\.[0-9]+\.[0-9]+)') {
  throw "无法从 pubspec.yaml 解析版本号"
}
$Version = $Matches[1]
$Commit = (git rev-parse --short HEAD 2>$null)
if (-not $Commit) { $Commit = "local" }
$Stamp = "$Commit $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm'))"

$BuildDir = Join-Path $AppDir "build"
New-Item -ItemType Directory -Force -Path $BuildDir | Out-Null
$DefinesPath = Join-Path $BuildDir "windows_bundled_defines.json"
@{
  SEEWOW_VERSION = $Version
  SEEWOW_BUILD_STAMP = $Stamp
} | ConvertTo-Json | Set-Content -Path $DefinesPath -Encoding UTF8

flutter pub get
flutter build windows --release "--dart-define-from-file=$DefinesPath"

$ReleaseDir = Join-Path $AppDir "build/windows/x64/runner/Release"
$BundledPack = Join-Path $ReleaseDir "data/flutter_assets/assets/sources/builtin_sources.json"
if (-not (Test-Path $BundledPack)) {
  throw "构建产物缺少内置在线源包：$BundledPack"
}

$DistDir = Join-Path $RepoRoot "dist"
New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
$ZipPath = Join-Path $DistDir "SeeWow-windows-$Version-bundled.zip"
if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
Compress-Archive -Path (Join-Path $ReleaseDir "*") -DestinationPath $ZipPath

Write-Host "Windows 集成在线资源完整包已生成：$ZipPath"
