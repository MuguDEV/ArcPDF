#!/usr/bin/env bash
# Build ArcPDF APKs.
# Usage: tool/build_android.sh <debug|preview|preview-compressed|full> [extra flutter args]
#   debug              arm64-v8a debug APK
#   preview            arm64-v8a release APK, split per ABI, obfuscated
#   preview-compressed preview with ARCPDF_COMPRESS_NATIVE_LIBS=true
#   full               universal release APK and all three per-ABI release APKs
set -euo pipefail

mode="${1:-}"
if [[ -z "$mode" ]]; then
  echo "usage: $0 <debug|preview|preview-compressed|full> [flutter args]" >&2
  exit 2
fi
shift

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

release_flags=(--release --target-platform android-arm64 --split-per-abi
  --obfuscate --split-debug-info=build/symbols/preview)

case "$mode" in
  debug)
    ARCPDF_ABIS=arm64-v8a flutter build apk --debug --target-platform android-arm64 "$@"
    ;;
  preview)
    ARCPDF_ABIS=arm64-v8a flutter build apk "${release_flags[@]}" "$@"
    ;;
  preview-compressed)
    ARCPDF_ABIS=arm64-v8a ARCPDF_COMPRESS_NATIVE_LIBS=true \
      flutter build apk "${release_flags[@]}" "$@"
    ;;
  full)
    ARCPDF_ABIS=arm64-v8a,armeabi-v7a,x86_64 ORG_GRADLE_PROJECT_ARCPDF_UNIVERSAL_APK=true \
      flutter build apk --release --target-platform android-arm,android-arm64,android-x64 \
      --split-per-abi --obfuscate --split-debug-info=build/symbols/full "$@"
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
