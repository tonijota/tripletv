#!/usr/bin/env bash
# Builds tvtunnel (tool/tunnel, the app's WireGuard tunnel) where each
# platform build picks it up:
#   windows → tool/tunnel/out/windows/tvtunnel.exe   (CMake installs it)
#   linux   → tool/tunnel/out/linux/tvtunnel         (CMake installs it)
#   android → android/app/src/main/jniLibs/<abi>/libtvtunnel.so
# Usage: tool/build_tunnel.sh [windows|linux|android]...   (default: all)
# GO=<go binary> picks the toolchain (Go 1.24+).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
go="${GO:-go}"
src="$root/tool/tunnel"
targets=("$@")
[ ${#targets[@]} -eq 0 ] && targets=(windows linux android)

build() { # GOOS GOARCH GOARM out
  echo "tvtunnel: $1/$2 -> ${4#$root/}"
  mkdir -p "$(dirname "$4")"
  (cd "$src" && CGO_ENABLED=0 GOOS=$1 GOARCH=$2 GOARM=$3 "$go" build -trimpath -ldflags "-s -w" -o "$4" .)
}

for t in "${targets[@]}"; do
  case "$t" in
    windows) build windows amd64 "" "$src/out/windows/tvtunnel.exe" ;;
    linux) build linux amd64 "" "$src/out/linux/tvtunnel" ;;
    android)
      # Static Linux binaries run on Android; the .so name makes the installer
      # extract them to nativeLibraryDir, where they may be executed.
      jni="$root/android/app/src/main/jniLibs"
      build linux arm64 "" "$jni/arm64-v8a/libtvtunnel.so"
      build linux arm 7 "$jni/armeabi-v7a/libtvtunnel.so"
      build linux amd64 "" "$jni/x86_64/libtvtunnel.so"
      ;;
    *) echo "unknown target $t" >&2; exit 2 ;;
  esac
done
