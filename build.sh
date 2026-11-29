#!/usr/bin/env bash
# Builds Kura's trimmed, static, LGPL v3 ffmpeg for one target, from the
# sources pinned in versions.sh, into dist/.
#
# Usage: ./build.sh linux64|win64
#        ./build.sh sources    (only download and check the sources)
set -euo pipefail
cd "$(dirname "$0")"
. ./versions.sh

TARGET=${1:?usage: build.sh linux64|win64|sources}
ROOT=$PWD
SOURCES=$ROOT/sources
JOBS=$(nproc)

# Everything Kura's ffmpeg.rs and ugoira.rs use, and nothing else. The lavfi
# device, testsrc and the wrapped_avframe decoder (which reads the device's
# frames) are only for Kura's own tests.
PROTOCOLS=file,pipe
DEMUXERS=mov,matroska,concat,image2,image_jpeg_pipe,image_png_pipe,gif
DECODERS=h264,hevc,vp8,vp9,libdav1d,mpeg4,mjpeg,png,gif,aac,mp3float,opus,vorbis,flac,alac,ac3,eac3,pcm_s16le,pcm_s24le,pcm_f32le,wrapped_avframe
PARSERS=h264,hevc,vp8,vp9,av1,mpeg4video,mjpeg,png,gif,aac,mpegaudio,opus,vorbis,flac,ac3
ENCODERS=png,libvpx_vp9,wrapped_avframe,pcm_s16le
MUXERS=image2pipe,webm,null,framemd5
# The webm muxer runs VP9 through this, but configure doesn't select it.
BSFS=vp9_superframe
FILTERS=scale,format,null,alphamerge,transpose,hflip,vflip,rotate,aformat,aresample,anull,ebur128,testsrc
INDEVS=lavfi

# Downloads one source into sources/ unless it's already there, and checks
# it against its pinned sha256 either way.
fetch() {
  local file=$SOURCES/$1 url=$2 sha256=$3
  mkdir -p "$SOURCES"
  if [ ! -f "$file" ]; then
    curl -fsSL --retry 3 -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  if ! echo "$sha256  $file" | sha256sum -c --quiet -; then
    rm -f "$file"
    echo "checksum mismatch for $1 (deleted; rerun to download it again)" >&2
    exit 1
  fi
}

fetch "ffmpeg-$FFMPEG_VERSION.tar.xz" "$FFMPEG_URL" "$FFMPEG_SHA256"
fetch "libvpx-$LIBVPX_VERSION.tar.gz" "$LIBVPX_URL" "$LIBVPX_SHA256"
fetch "dav1d-$DAV1D_VERSION.tar.xz" "$DAV1D_URL" "$DAV1D_SHA256"
fetch "zlib-$ZLIB_VERSION.tar.xz" "$ZLIB_URL" "$ZLIB_SHA256"
[ "$TARGET" = sources ] && exit 0

case $TARGET in
  linux64)
    CROSS=
    EXE=
    VPX_TARGET=x86_64-linux-gcc
    FFMPEG_TARGET=(--enable-pthreads)
    ;;
  win64)
    CROSS=x86_64-w64-mingw32-
    EXE=.exe
    VPX_TARGET=x86_64-win64-gcc
    FFMPEG_TARGET=(--enable-cross-compile "--cross-prefix=$CROSS" --target-os=mingw32 --arch=x86_64 --enable-w32threads)
    ;;
  *)
    echo "unknown target: $TARGET" >&2
    exit 1
    ;;
esac

BUILD=$ROOT/build/$TARGET
PREFIX=$BUILD/prefix
rm -rf "$BUILD"
mkdir -p "$BUILD/src" "$ROOT/dist"
for archive in "ffmpeg-$FFMPEG_VERSION.tar.xz" "libvpx-$LIBVPX_VERSION.tar.gz" \
  "dav1d-$DAV1D_VERSION.tar.xz" "zlib-$ZLIB_VERSION.tar.xz"; do
  tar -xf "$SOURCES/$archive" -C "$BUILD/src"
done
cd "$BUILD/src"

# Only the libraries built here, never the build machine's.
export PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig
unset PKG_CONFIG_PATH

echo "== zlib $ZLIB_VERSION"
(
  cd "zlib-$ZLIB_VERSION"
  env ${CROSS:+CHOST=${CROSS%-}} ./configure --static --prefix="$PREFIX"
  make -j"$JOBS"
  make install
)

echo "== dav1d $DAV1D_VERSION"
DAV1D_CROSS=()
if [ -n "$CROSS" ]; then
  cat > "$BUILD/cross.txt" <<EOF
[binaries]
c = '${CROSS}gcc'
ar = '${CROSS}ar'
strip = '${CROSS}strip'
windres = '${CROSS}windres'

[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF
  DAV1D_CROSS=(--cross-file "$BUILD/cross.txt")
fi
meson setup dav1d-build "dav1d-$DAV1D_VERSION" "${DAV1D_CROSS[@]}" \
  --prefix="$PREFIX" --libdir=lib --buildtype=release --default-library=static \
  -Denable_tools=false -Denable_tests=false -Denable_examples=false -Denable_docs=false
ninja -C dav1d-build install

echo "== libvpx $LIBVPX_VERSION"
(
  cd "libvpx-$LIBVPX_VERSION"
  # Only the VP9 encoder: ffmpeg's own decoders read VP8 and VP9.
  CROSS=$CROSS ./configure --target="$VPX_TARGET" --prefix="$PREFIX" --as=nasm \
    --enable-static --disable-shared --disable-vp8 --disable-vp9-decoder \
    --disable-examples --disable-tools --disable-docs --disable-unit-tests
  make -j"$JOBS"
  make install
)

echo "== ffmpeg $FFMPEG_VERSION"
FFMPEG_CONFIGURE=(
  "${FFMPEG_TARGET[@]}"
  --enable-version3 --disable-autodetect --disable-everything
  --disable-network --disable-doc --disable-debug --disable-ffplay --disable-ffprobe
  --enable-static --disable-shared
  --pkg-config=pkg-config --pkg-config-flags=--static
  --extra-cflags="-I$PREFIX/include" --extra-ldflags="-L$PREFIX/lib" --extra-ldexeflags=-static
  --enable-zlib --enable-libdav1d --enable-libvpx
  --enable-protocol="$PROTOCOLS" --enable-demuxer="$DEMUXERS" --enable-decoder="$DECODERS"
  --enable-parser="$PARSERS" --enable-encoder="$ENCODERS" --enable-muxer="$MUXERS" --enable-bsf="$BSFS"
  --enable-filter="$FILTERS" --enable-indev="$INDEVS"
)
(
  cd "ffmpeg-$FFMPEG_VERSION"
  ./configure --prefix="$PREFIX" "${FFMPEG_CONFIGURE[@]}"
  make -j"$JOBS"
  make install
)

NAME=ffmpeg-$RELEASE-$TARGET
PACKAGE=$BUILD/package/$NAME
mkdir -p "$PACKAGE/bin" "$PACKAGE/licenses"/{ffmpeg,libvpx,dav1d,zlib}
cp "$PREFIX/bin/ffmpeg$EXE" "$PACKAGE/bin/"
cp "ffmpeg-$FFMPEG_VERSION"/{COPYING.LGPLv3,COPYING.GPLv3,LICENSE.md} "$PACKAGE/licenses/ffmpeg/"
cp "libvpx-$LIBVPX_VERSION"/{LICENSE,PATENTS} "$PACKAGE/licenses/libvpx/"
cp "dav1d-$DAV1D_VERSION/COPYING" "$PACKAGE/licenses/dav1d/"
cp "zlib-$ZLIB_VERSION/LICENSE" "$PACKAGE/licenses/zlib/"
cat > "$PACKAGE/BUILD.txt" <<EOF
FFmpeg $FFMPEG_VERSION for Kura ($NAME), licensed under the GNU LGPL v3.
Built by https://github.com/HyphenSam/kura-ffmpeg at release $RELEASE,
whose release page also holds every source archive below.

Sources:
  $FFMPEG_URL
    sha256 $FFMPEG_SHA256
  $LIBVPX_URL
    sha256 $LIBVPX_SHA256
  $DAV1D_URL
    sha256 $DAV1D_SHA256
  $ZLIB_URL
    sha256 $ZLIB_SHA256

FFmpeg configure options (after the libraries above are built by build.sh):
$(printf '  %s\n' "${FFMPEG_CONFIGURE[@]}" | sed "s#$PREFIX#<prefix>#g")
EOF

cd "$BUILD/package"
case $TARGET in
  linux64) tar -cJf "$ROOT/dist/$NAME.tar.xz" "$NAME" ;;
  win64) zip -qr "$ROOT/dist/$NAME.zip" "$NAME" ;;
esac
ls -l "$ROOT/dist"
