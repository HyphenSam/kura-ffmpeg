#!/usr/bin/env bash
# Pins the newest release of FFmpeg and each library in versions.sh: checks
# the signature of every source that has one against the keys in keys/, then
# records its sha256. Writes what changed to update-summary.md; does nothing
# when everything is current.
#
# Usage: ./update.sh
set -euo pipefail
cd "$(dirname "$0")"
. ./versions.sh

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
CHANGES=()

# The newest tag of a git repository, of the form PREFIX then NUMBER(.NUMBER)*.
latest_tag() {
  git ls-remote --tags --refs "$1" |
    sed 's#.*refs/tags/##' |
    grep -E "^$2[0-9]+(\.[0-9]+)*$" |
    sed "s#^$2##" |
    sort -V | tail -1
}

# Downloads URL to WORK, checks its signature (URL.asc) against keys/KEY.asc
# unless KEY is empty, and prints its sha256.
pinned_sha256() {
  local url=$1 key=$2 file
  file=$WORK/$(basename "$url")
  curl -fsSL --retry 3 -o "$file" "$url"
  if [ -n "$key" ]; then
    curl -fsSL --retry 3 -o "$file.asc" "$url.asc"
    gpg --dearmor <"keys/$key.asc" >"$WORK/$key.gpg"
    gpgv --keyring "$WORK/$key.gpg" "$file.asc" "$file" >&2 ||
      { echo "bad signature on $url" >&2; exit 1; }
  fi
  sha256sum "$file" | cut -d' ' -f1
}

# Moves NAME (FFMPEG, LIBVPX, ...) to VERSION if it isn't there already.
bump() {
  local name=$1 version=$2 key=$3 label=$4 old url sha256
  old=${name}_VERSION
  old=${!old}
  [ "$version" = "$old" ] && return 0
  sed -i "s#^${name}_VERSION=.*#${name}_VERSION=$version#" versions.sh
  . ./versions.sh
  url=${name}_URL
  sha256=$(pinned_sha256 "${!url}" "$key")
  sed -i "s#^${name}_SHA256=.*#${name}_SHA256=$sha256#" versions.sh
  CHANGES+=("$label $old → $version")
}

OLD_FFMPEG=$FFMPEG_VERSION
bump FFMPEG "$(latest_tag https://git.ffmpeg.org/ffmpeg.git n)" ffmpeg FFmpeg
bump LIBVPX "$(latest_tag https://github.com/webmproject/libvpx.git v)" "" libvpx
bump DAV1D "$(latest_tag https://code.videolan.org/videolan/dav1d.git '')" dav1d dav1d
bump ZLIB "$(latest_tag https://github.com/madler/zlib.git v)" zlib zlib

if [ ${#CHANGES[@]} -eq 0 ]; then
  echo "Everything is current."
  exit 0
fi

# A new FFmpeg starts at k1; a library update alone is the next k.
if [ "$FFMPEG_VERSION" != "$OLD_FFMPEG" ]; then rev=1; else rev=$((REV + 1)); fi
sed -i "s#^REV=.*#REV=$rev#" versions.sh
. ./versions.sh

{
  echo "Updates the pinned sources for release $RELEASE:"
  echo
  printf -- '- %s\n' "${CHANGES[@]}"
  echo
  echo "Signatures were checked against \`keys/\` (libvpx has none; its archive is pinned by sha256)."
  echo "Merging this releases it. Then bump Kura's \`scripts/fetch-ffmpeg.mjs\` and run Kura's tests."
} >update-summary.md
cat update-summary.md
