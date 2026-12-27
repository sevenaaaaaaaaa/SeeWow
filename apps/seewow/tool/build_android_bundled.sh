#!/bin/bash
# 本地构建集成内置在线资源的 Android Release 预览包（不上 GitHub Release）。
# 用法：
#   bash apps/seewow/tool/build_android_bundled.sh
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
  "$version" "$stamp" > build/android_bundled_defines.json

flutter pub get
flutter build apk --release --android-skip-build-dependency-validation \
  --dart-define-from-file=build/android_bundled_defines.json

apk="build/app/outputs/flutter-apk/app-release.apk"
[[ -f "$apk" ]] || { echo "找不到 APK：$apk" >&2; exit 1; }
if ! unzip -l "$apk" | grep -q 'assets/flutter_assets/assets/sources/builtin_sources.json'; then
  echo "构建产物缺少内置在线源包：$apk" >&2
  exit 1
fi

out="$repo_root/dist/SeeWow-Android-$version-preview.apk"
mkdir -p "$repo_root/dist"
rm -f "$out" "$out.sha256"
cp "$apk" "$out"
unzip -tq "$out"
shasum -a 256 "$out" > "$out.sha256"
echo "$out"
