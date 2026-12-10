#!/usr/bin/env bash
# Packs build/linux/x64/release/bundle into an AppImage that carries libmpv and
# its dependencies (ffmpeg, libva...). Run on the oldest distro to support
# (Ubuntu 22.04): an AppImage runs there and on anything newer.
#   tool/package_appimage.sh <version> <output dir>
set -euo pipefail
version="$1"
out="$(realpath -m "$2")"
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
app="$work/AppDir"
tools="$work/tools"
mkdir -p "$app/usr/bin" "$tools" "$out"

# Flutter bundle as-is: the executable expects lib/ and data/ next to it.
cp -a "$root/build/linux/x64/release/bundle/." "$app/usr/bin/"

curl -fsSL -o "$tools/linuxdeploy" \
  https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-x86_64.AppImage
# appimagetool with the static runtime: the AppImage does not need libfuse2.
curl -fsSL -o "$tools/appimagetool" \
  https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
chmod +x "$tools/linuxdeploy" "$tools/appimagetool"
export APPIMAGE_EXTRACT_AND_RUN=1

convert "$root/assets/brand/logo_1024.png" -resize 256x256 "$work/tripletv.png"

# Copies into usr/lib every library the executable and the plugins need
# (libmpv.so.1 comes in as a dependency of the media_kit_video plugin),
# except the base system ones (glibc, GL, X11, GTK, ALSA...). libjack and libusb
# are on linuxdeploy's exclude list but not every desktop has them (ffmpeg's
# libavdevice links them), so they go in too.
"$tools/linuxdeploy" --appdir "$app" \
  --executable "$app/usr/bin/tripletv" \
  --deploy-deps-only "$app/usr/bin/lib" \
  --library "$(ldconfig -p | awk '/libjack.so.0 .*x86-64/ {print $NF; exit}')" \
  --library "$(ldconfig -p | awk '/libusb-1.0.so.0 .*x86-64/ {print $NF; exit}')" \
  --desktop-file "$root/linux/packaging/tripletv.desktop" \
  --icon-file "$work/tripletv.png"

mpv="$(cd "$app/usr/lib" && ls libmpv.so.* | head -n1)"
if [ -z "$mpv" ]; then echo "libmpv was not bundled" >&2; exit 1; fi
ln -sf "$mpv" "$app/usr/lib/libmpv.so"

rm -f "$app/AppRun"
install -m 755 "$root/linux/packaging/AppRun" "$app/AppRun"

ARCH=x86_64 VERSION="$version" "$tools/appimagetool" "$app" \
  "$out/tripletv-$version-linux-x86_64.AppImage"
rm -rf "$work"
