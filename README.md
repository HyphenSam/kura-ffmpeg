# kura-ffmpeg

Trimmed, static FFmpeg builds for [Kura](https://github.com/HyphenSam/Kura), for 64-bit Linux and Windows. They hold only what Kura's `ffmpeg.rs` and `ugoira.rs` use, so a hostile file in someone's library can reach only a few decoders, and the sidecar is a fraction of a full build's size.

## What's in a build

FFmpeg's latest stable release, built under the LGPL v3 (`--enable-version3`, never `--enable-gpl` or `--enable-nonfree`), with `--disable-everything --disable-autodetect --disable-network` and then:

| | |
|---|---|
| Protocols | file, pipe |
| Demuxers | mov (MP4, AVIF), matroska (WebM), concat, image2, JPEG and PNG pipes, gif (ugoira frames) |
| Video decoders | H.264, HEVC, VP8, VP9, AV1 (dav1d), MPEG-4 Part 2, MJPEG, PNG, GIF |
| Audio decoders | AAC, MP3, Opus, Vorbis, FLAC, ALAC, AC-3, E-AC-3, PCM |
| Encoders | PNG (thumbnails), VP9 through libvpx (ugoira) |
| Muxers | image2pipe, webm (with the vp9_superframe bitstream filter it needs), null, framemd5 |
| Filters | scale, format, alphamerge, the rotation filters, ebur128 and the audio format filters it needs, testsrc |
| Devices | lavfi, which only Kura's tests use (`-f lavfi -i testsrc`) |

No ffprobe or ffplay. The libraries are libvpx (BSD-3-Clause, VP9 encoder only), dav1d (BSD-2-Clause) and zlib (zlib licence), all linked statically. Each archive holds `bin/ffmpeg` (or `ffmpeg.exe`), `licenses/` and `BUILD.txt`, which lists the exact sources and configure options.

The exact component lists are at the top of `build.sh`. When Kura starts using another codec, filter or format, add it there first.

## Releases

A release is named after its FFmpeg version and a build number, such as `v9.1-k1`. Each one has the archives for both platforms, the source archives they were built from (which the LGPL requires us to offer), and `SHA256SUMS`.

- **Once a month**, `update.yml` runs `update.sh`, which looks for newer releases of FFmpeg, libvpx, dav1d and zlib. It checks the GPG signature of each new source against `keys/` (libvpx publishes none, so its archive is pinned only by sha256), records the new versions and sha256s in `versions.sh`, and opens a pull request. That workflow's token can't start other workflows, so it dispatches `build.yml` on the branch itself.
- **Every push and pull request** builds both platforms on Ubuntu and runs `smoke/smoke.sh` against them, the Windows build on a Windows runner.
- **Merging into the default branch** publishes the release if `versions.sh` names one that doesn't exist yet. A change to `build.sh` alone publishes nothing, so bump `REV` in `versions.sh` with it.

A new FFmpeg version starts again at `k1`, and a library update alone moves to the next `k`. After a release, bump `RELEASE_TAG` and the sha256s in Kura's `scripts/fetch-ffmpeg.mjs` and run Kura's tests, which drive the real sidecar.

The update workflow needs **Settings → Actions → General → Allow GitHub Actions to create and approve pull requests** turned on.

If a source's signing key changes, `update.sh` fails. Check the new key against the project's own website before you add it to `keys/` (`gpg --export --export-options export-minimal --armor <fingerprint>`). The current keys are:

| Key | Fingerprint |
|---|---|
| `ffmpeg.asc`, FFmpeg release signing key | `FCF9 86EA 15E6 E293 A564 4F10 B432 2F04 D676 58D8` |
| `dav1d.asc`, VideoLAN release signing key | `65F7 C6B4 206B D057 A7EB 7378 7180 713B E58D 1ADC` |
| `zlib.asc`, Mark Adler | `5ED4 6A67 21D3 6558 7791 E2AA 783F CD8E 58BC AFBA` |

## Building locally

On Ubuntu 24.04 (or WSL):

```sh
sudo apt install build-essential nasm meson ninja-build mingw-w64 zip
./build.sh linux64    # or win64
smoke/smoke.sh build/linux64/package/*/bin/ffmpeg
```

Downloads go to `sources/` and are checked against `versions.sh` on every build.

## Licence

The scripts in this repository are MIT OR Apache-2.0, like Kura. The builds are FFmpeg under the GNU LGPL v3, with the libraries under their own licences, all in each archive's `licenses/`. The smoke test's files come from Kura's test fixtures.
