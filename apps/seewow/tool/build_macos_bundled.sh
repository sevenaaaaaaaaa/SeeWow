#!/bin/bash
# 本地构建集成内置在线资源的 macOS Release 完整包（与 tool/build_windows.ps1 对齐）。
# 用法：
#   bash apps/seewow/tool/build_macos_bundled.sh
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
repo_root="$(cd "$project_root/../.." && pwd)"
cd "$project_root"

pack="assets/sources/builtin_sources.json"
[[ -f "$pack" ]] || { echo "找不到内置源包：$pack" >&2; exit 1; }

version="$(sed -n 's/^version: \([0-9][0-9.]*\)+.*/\1/p' pubspec.yaml)"
[[ -n "$version" ]] || { echo 'pubspec.yaml 里读不到 version: x.y.z+n' >&2; exit 1; }
stamp="$(git rev-parse --short HEAD 2>/dev/null || echo nogit) $(date -u +%Y-%m-%dT%H:%M)"
mkdir -p build
printf '{"SEEWOW_VERSION":"%s","SEEWOW_BUILD_STAMP":"%s"}\n' \
  "$version" "$stamp" > build/bundled_defines.json

flutter pub get
flutter build macos --release --dart-define-from-file=build/bundled_defines.json

app="$(ls -d build/macos/Build/Products/Release/*.app 2>/dev/null | head -1)"
[[ -n "$app" ]] || { echo '找不到构建产物 .app' >&2; exit 1; }
pack_in_app="$(find "$app" -path '*flutter_assets/assets/sources/builtin_sources.json' -type f | head -1)"
[[ -n "$pack_in_app" ]] || {
  echo "构建产物缺少内置在线源包：$app" >&2
  exit 1
}

out="$repo_root/dist/SeeWow-macos-$version-bundled.zip"
mkdir -p "$repo_root/dist"
rm -f "$out" "$out.sha256"
ditto -c -k --norsrc --keepParent "$app" "$out"
python3 tool/check_macos_zip.py "$out"
shasum -a 256 "$out" > "$out.sha256"
echo "$out"
