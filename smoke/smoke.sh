#!/usr/bin/env bash
# Runs a build the way Kura does (its ffmpeg.rs and ugoira.rs), on tiny files
# copied from Kura's test fixtures, and checks that what was left out stays
# out. Kura's own tests are the full check before it pins a new release.
#
# Usage: smoke/smoke.sh path/to/ffmpeg
set -euo pipefail
FFMPEG=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cp -r "$(dirname "$0")"/fixtures/. "$WORK"
# Relative names, so Git Bash never rewrites a path it hands ffmpeg.exe.
cd "$WORK"

ff() { "$FFMPEG" -hide_banner -nostdin -y "$@"; }
fail() {
  echo "FAIL: $*" >&2
  exit 1
}
pass() { echo "ok: $*"; }

# Bytes $2.. of file $1 as one hex string.
hex() { od -An -tx1 -j "$2" -N "$3" "$1" | tr -d ' \n'; }
# A PNG's size as WIDTHxHEIGHT and its colour type, from its IHDR chunk.
png_info() {
  [ "$(hex "$1" 0 8)" = 89504e470d0a1a0a ] || fail "$1 is not a PNG"
  echo "$((16#$(hex "$1" 16 4)))x$((16#$(hex "$1" 20 4))) type $((16#$(hex "$1" 25 1)))"
}
# Kura's LOCAL_ONLY and input_args.
input() { echo "-protocol_whitelist file -f $1 -i file:$2"; }

# Licence and configuration.
ff -L 2>&1 | grep -q "GNU Lesser General Public" || fail "not LGPL"
ff -L 2>&1 | grep -q "version 3" || fail "not version 3"
conf=$(ff -buildconf 2>&1)
grep -q -- --enable-version3 <<<"$conf" || fail "built without --enable-version3"
if grep -qE -- '--enable-(gpl|nonfree)' <<<"$conf"; then fail "built with GPL or nonfree parts"; fi
pass "LGPL v3, no GPL or nonfree parts"

# Only the file and pipe protocols, so nothing can reach the network.
others=$(ff -protocols 2>/dev/null | tr -d ' \r' | grep -vxE 'Supportedfileprotocols:|Input:|Output:|file|pipe' || true)
[ -z "$others" ] || fail "unexpected protocols: $others"
if ff -i http://127.0.0.1:9/x.mp4 -f null - 2>/dev/null; then fail "opened an http URL"; fi
pass "only file and pipe protocols"

# Video thumbnails: one frame, scaled into the box and rotated, as PNG.
scale="scale='min(300\,iw)':'min(300\,ih)':force_original_aspect_ratio=decrease"
frame() {
  # shellcheck disable=SC2046
  ff $(input "$1" "$2") -map 0:V:0 -frames:v 1 -vf "$scale" -f image2pipe -c:v png - >"$2.png" 2>"$2.log" ||
    fail "no frame from $2: $(tail -3 "$2.log")"
  png_info "$2.png"
}
[ "$(frame mov video.mp4)" = "96x64 type 2" ] || fail "video.mp4 frame: $(frame mov video.mp4)"
[ "$(frame matroska video.webm)" = "96x64 type 2" ] || fail "video.webm frame: $(frame matroska video.webm)"
[ "$(frame mov rotated.mp4)" = "64x96 type 2" ] || fail "rotated.mp4 frame: $(frame mov rotated.mp4)"
pass "H.264 and VP9 frames, rotated by the display matrix"

# AVIF stills: the colour and alpha streams merged, as RGBA PNG.
# shellcheck disable=SC2046
ff $(input mov alpha.avif) -filter_complex "[0:V:0][0:V:1]alphamerge" -frames:v 1 \
  -f image2pipe -c:v png -compression_level 1 - >alpha.png 2>alpha.log || fail "alpha.avif: $(tail -3 alpha.log)"
[ "$(png_info alpha.png)" = "64x48 type 6" ] || fail "alpha.avif: $(png_info alpha.png)"
pass "AV1 (AVIF) with alpha"

# Sound: the first audio stream's true peak.
peak() {
  # shellcheck disable=SC2046
  ff $(input mov "$1") -map 0:a:0 -af ebur128=peak=true:framelog=quiet -f null - 2>&1 |
    grep 'Peak:' | tail -1 | awk '{print $2}'
}
sound=$(peak audio.mp4)
[ -n "$sound" ] && [ "$sound" != -inf ] || fail "audio.mp4 peak: '$sound'"
[ "$(peak silent_audio.mp4)" = -inf ] || fail "silent_audio.mp4 peak: '$(peak silent_audio.mp4)'"
pass "AAC peaks ($sound dBFS, and -inf for silence)"

# Ugoira: JPEG frames with their delays to VP9 WebM, then read back.
{
  echo "ffconcat version 1.0"
  printf "file '%s'\noption framerate 1000\nduration %s\n" \
    ugoira/000000.jpg 100ms ugoira/000001.jpg 50ms ugoira/000002.jpg 250ms
  printf "file '%s'\noption framerate 1000\n" ugoira/000002.jpg
} >frames.ffconcat
ff -protocol_whitelist file -f concat -safe 0 -i file:frames.ffconcat -fps_mode vfr \
  -c:v libvpx-vp9 -crf 20 -b:v 0 -row-mt 1 -vf scale=out_range=tv -pix_fmt yuv420p -an \
  -fflags +bitexact -f webm file:ugoira.webm 2>ugoira.log || fail "ugoira: $(tail -3 ugoira.log)"
# shellcheck disable=SC2046
frames=$(ff $(input matroska ugoira.webm) -c copy -f framemd5 - 2>/dev/null | grep -vc '^#' || true)
[ "$frames" -ge 3 ] || fail "ugoira.webm has $frames frames"
pass "ugoira to VP9 WebM ($frames frames)"

# Kura's own tests make inputs with the lavfi device.
ff -f lavfi -i testsrc=size=64x48:rate=10 -frames:v 3 -f null - 2>/dev/null || fail "lavfi testsrc"
pass "lavfi testsrc"

echo "all smoke tests passed"
