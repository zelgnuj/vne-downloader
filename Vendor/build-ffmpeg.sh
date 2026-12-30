#!/bin/bash
# Dựng Vendor/ffmpeg và Vendor/ffprobe: bản tĩnh, arm64, macOS 14+, có x264, MP3, AV1 (dav1d) và HTTPS.
# Dùng: Vendor/build-ffmpeg.sh <thư mục làm việc tạm>
set -euo pipefail
OUT="$(cd "$(dirname "$0")" && pwd)"; W="$1"; mkdir -p "$W"; cd "$W"
MIN="-mmacosx-version-min=14.0"; J="$(sysctl -n hw.ncpu)"; P="$W/prefix"
export MACOSX_DEPLOYMENT_TARGET=14.0
# Phiên bản và mã băm lấy theo công thức Homebrew.
FFMPEG_URL=https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz
FFMPEG_SHA=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
LAME_URL=https://downloads.sourceforge.net/project/lame/lame/4.1/lame-4.1.tar.gz
LAME_SHA=9e429838b6f7d222c1c8b13aba22adf51a3dbb5e85ef835a1a9dc3d17967bb11
DAV1D_URL=https://code.videolan.org/videolan/dav1d/-/archive/1.5.5/dav1d-1.5.5.tar.bz2
DAV1D_SHA=afc5378daba30eafd11d7b4f0ec863270d7b175f38393a2e1e0ff76f3a45c8b9
X264_REV=b35605ace3ddf7c1a5d67a2eb553f034aef41d55
get() { # url sha256 file
  [ -f "$3" ] || curl -fsSL "$1" -o "$3"
  echo "$2  $3" | shasum -a 256 -c - >/dev/null || { echo "Sai mã băm: $3" >&2; exit 1; }
  mkdir -p "src-$3"; tar xf "$3" -C "src-$3" --strip-components 1
}
get "$FFMPEG_URL" "$FFMPEG_SHA" ffmpeg.tar.xz &
get "$LAME_URL" "$LAME_SHA" lame.tar.gz &
get "$DAV1D_URL" "$DAV1D_SHA" dav1d.tar.bz2 &
(rm -rf x264; git clone -q https://code.videolan.org/videolan/x264.git x264; git -C x264 checkout -q "$X264_REV") &
for j in $(jobs -p); do wait "$j"; done

(cd x264; ./configure --prefix="$P" --enable-static --enable-pic --disable-cli --disable-opencl --extra-cflags="$MIN" --extra-ldflags="$MIN" >/dev/null; make -j"$J" >/dev/null 2>&1; make install >/dev/null)
(cd src-lame.tar.gz; export PKG_CONFIG_LIBDIR=/nonexistent; make distclean >/dev/null 2>&1 || true; ./configure --prefix="$P" --disable-shared --enable-static --disable-frontend --disable-decoder CFLAGS="-O3 $MIN" >/dev/null; make -j"$J" >/dev/null 2>&1; make install >/dev/null)
(cd src-dav1d.tar.bz2; uvx --with ninja meson setup build --prefix="$P" --libdir=lib --buildtype=release --default-library=static -Denable_tools=false -Denable_tests=false >/dev/null; uvx --with ninja meson install -C build >/dev/null)

cd src-ffmpeg.tar.xz
PKG_CONFIG_LIBDIR="$P/lib/pkgconfig" ./configure --cc=clang --arch=arm64 --pkg-config=pkg-config --pkg-config-flags=--static \
  --enable-gpl --enable-static --disable-shared --disable-autodetect --disable-doc --disable-debug --disable-ffplay \
  --enable-zlib --enable-securetransport --enable-videotoolbox --enable-audiotoolbox \
  --enable-libx264 --enable-libmp3lame --enable-libdav1d \
  --extra-cflags="$MIN -I$P/include" --extra-ldflags="$MIN -L$P/lib"
make -j"$J" ffmpeg ffprobe >make.log 2>&1 || { tail -30 make.log; exit 1; }
strip ffmpeg ffprobe
cp ffmpeg ffprobe "$OUT/"; cp COPYING.GPLv2 "$OUT/FFMPEG-LICENSE.txt"
echo "Xong: $OUT/ffmpeg"
