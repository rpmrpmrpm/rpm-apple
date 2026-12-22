#!/usr/bin/env bash
#
# Builds RPMMediaC.xcframework: FFmpeg's libraries, Chromaprint and rpm's media module, as one static
# library per platform, for the RPMMedia package (RPM.iOS/Modules/RPMMedia).
#
#   scripts/build-ios-media.sh                   every slice: iPhone, iPhone simulator, macOS
#   scripts/build-ios-media.sh --slices macos    only macOS, enough for `swift test` on a Mac
#   scripts/build-ios-media.sh --release         also writes the zip for a GitHub release and its checksum
#
# Options: --work DIR (default .build-media in this repo) holds the downloads and the build trees.
#
# Writes RPM.iOS/Modules/RPMMedia/Binary/RPMMediaC.xcframework. Package.swift uses that folder when it
# exists, and the release download otherwise.
#
# The module's C files are in RPM.iOS/Modules/RPMMedia/native. They are copies of rpm-web/native, written
# by scripts/sync_media.py in the rpm repo, together with ffmpeg-components.txt, the list of FFmpeg parts
# the browser and both phones are built with. The versions are pinned in scripts/tool-versions.txt.
#
# The build is LGPL 2.1 or later: no --enable-gpl, --enable-version3 or --enable-nonfree. The script reads
# the licence configure settled on and stops if it is anything else. --disable-autodetect keeps FFmpeg
# from linking a system framework (AudioToolbox, VideoToolbox, iconv) by accident.
#
# Chromaprint is built with FFmpeg's own FFT and without its internal resampler, as the browser build is,
# so the fingerprints equal the desktop's fpcalc.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PACKAGE="$REPO_ROOT/RPM.iOS/Modules/RPMMedia"
NATIVE="$PACKAGE/native"
# shellcheck source=tool-versions.txt
source "$SCRIPT_DIR/tool-versions.txt"
# shellcheck disable=SC1091
source "$NATIVE/ffmpeg-components.txt"

WORK="$REPO_ROOT/.build-media"
SLICES=all
RELEASE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --work) WORK="$2"; shift 2 ;;
    --slices) SLICES="$2"; shift 2 ;;
    --release) RELEASE=1; shift ;;
    *) echo "build-ios-media: unknown option $1" >&2; exit 1 ;;
  esac
done
case "$SLICES" in all|macos) ;; *) echo "build-ios-media: --slices is all or macos" >&2; exit 1 ;; esac
if [ "$RELEASE" = 1 ] && [ "$SLICES" != all ]; then
  echo "build-ios-media: a release needs every slice" >&2
  exit 1
fi
mkdir -p "$WORK"
WORK="$(cd "$WORK" && pwd)"

JOBS="$(sysctl -n hw.ncpu)"
sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }

# --- Sources --------------------------------------------------------------------------------------
SRC="$WORK/src"
mkdir -p "$SRC"
fetch() {
  local url="$1" file="$2" want="$3"
  if [ ! -f "$file" ]; then
    echo "build-ios-media: downloading $(basename "$file")"
    curl -fsSL --retry 3 -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  local got
  got="$(sha256 "$file")"
  if [ "$got" != "$want" ]; then
    echo "build-ios-media: $(basename "$file") has sha256 $got, tool-versions.txt pins $want" >&2
    exit 1
  fi
}
FFMPEG_ARCHIVE="$SRC/ffmpeg-$FFMPEG_VERSION.tar.xz"
CHROMA_ARCHIVE="$SRC/chromaprint-$CHROMAPRINT_VERSION.tar.gz"
fetch "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz" "$FFMPEG_ARCHIVE" "$FFMPEG_SHA256"
fetch "https://github.com/acoustid/chromaprint/releases/download/v$CHROMAPRINT_VERSION/chromaprint-$CHROMAPRINT_VERSION.tar.gz" \
  "$CHROMA_ARCHIVE" "$CHROMAPRINT_SHA256"

# FFmpeg and Chromaprint are built again when any of these change.
STAMP="$FFMPEG_VERSION $CHROMAPRINT_VERSION $DEMUXERS $MUXERS $DECODERS $ENCODERS $PARSERS $BSFS"

# --- One architecture -----------------------------------------------------------------------------
# build_arch <sdk> <arch> <minimum version flag>: writes $WORK/<sdk>-<arch>/libRPMMediaC.a
build_arch() {
  local sdk="$1" arch="$2" minimum="$3"
  local dir="$WORK/$sdk-$arch" sysroot cc cxx
  sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
  cc="$(xcrun --sdk "$sdk" -f clang)"
  cxx="$(xcrun --sdk "$sdk" -f clang++)"
  local flags="-arch $arch $minimum -isysroot $sysroot"
  local prefix="$dir/prefix"

  if [ ! -f "$prefix/lib/libavformat.a" ] || [ "$(cat "$dir/stamp" 2>/dev/null)" != "$STAMP" ]; then
    rm -rf "$dir"
    mkdir -p "$dir"
    tar -xJf "$FFMPEG_ARCHIVE" -C "$dir"
    local asm=()
    # The x86_64 slices run only in the simulator and in tests on Intel Macs, where speed does not
    # matter, so they are built without FFmpeg's x86 assembly and need no nasm.
    [ "$arch" = x86_64 ] && asm=(--disable-x86asm)
    echo "build-ios-media: configuring FFmpeg for $sdk $arch"
    (
      cd "$dir/ffmpeg-$FFMPEG_VERSION"
      ./configure \
        --prefix="$prefix" \
        --enable-cross-compile --target-os=darwin --arch="$arch" \
        --cc="$cc" --cxx="$cxx" --sysroot="$sysroot" \
        --extra-cflags="$flags" --extra-ldflags="$flags" \
        --enable-static --disable-shared \
        --disable-autodetect --disable-debug --disable-doc --disable-programs \
        --disable-network --disable-avdevice --disable-avfilter --disable-swscale \
        --disable-everything \
        --enable-avformat --enable-avcodec --enable-swresample \
        --enable-protocol=file \
        --enable-zlib \
        --enable-demuxer="$DEMUXERS" \
        --enable-muxer="$MUXERS" \
        --enable-decoder="$DECODERS" \
        --enable-encoder="$ENCODERS" \
        --enable-parser="$PARSERS" \
        --enable-bsf="$BSFS" \
        ${asm[@]+"${asm[@]}"} \
        > "$dir/configure.log"

      # The licence is read from what configure wrote, not assumed from the flags above.
      local licence
      licence="$(grep -E '^#define FFMPEG_LICENSE ' config.h)"
      if [ "$licence" != '#define FFMPEG_LICENSE "LGPL version 2.1 or later"' ]; then
        echo "build-ios-media: configure settled on $licence, not LGPL 2.1 or later" >&2
        exit 1
      fi

      echo "build-ios-media: building FFmpeg for $sdk $arch"
      make -j"$JOBS" > "$dir/make.log" 2>&1
      make install >> "$dir/make.log" 2>&1
    )

    echo "build-ios-media: building Chromaprint for $sdk $arch"
    local chroma="$dir/chromaprint-$CHROMAPRINT_VERSION"
    tar -xzf "$CHROMA_ARCHIVE" -C "$dir"
    cat > "$chroma/config.h" <<'CONFIG'
#define HAVE_ROUND 1
#define HAVE_LRINTF 1
#define USE_SWRESAMPLE 1
#define USE_AVTX 1
CONFIG
    mkdir -p "$chroma/objects"
    local name
    for name in audio_processor chroma chroma_resampler chroma_filter spectrum fft fingerprinter image_builder \
                simhash silence_remover fingerprint_calculator fingerprint_compressor fingerprint_decompressor \
                fingerprinter_configuration fingerprint_matcher utils/base64 fft_lib_avtx chromaprint; do
      # shellcheck disable=SC2086
      "$cxx" $flags -O3 -std=c++14 -DHAVE_CONFIG_H -DCHROMAPRINT_NODLL -I"$chroma" -I"$chroma/src" -I"$prefix/include" \
        -c "$chroma/src/$name.cpp" -o "$chroma/objects/$(basename "$name").o"
    done
    rm -f "$prefix/lib/libchromaprint.a"
    xcrun ar rcs "$prefix/lib/libchromaprint.a" "$chroma"/objects/*.o
    cp "$chroma/src/chromaprint.h" "$prefix/include/"
    echo "$STAMP" > "$dir/stamp"
  fi

  # The module itself is compiled every time: it is small and it is what changes.
  echo "build-ios-media: compiling the media module for $sdk $arch"
  local objects="$dir/module"
  rm -rf "$objects"
  mkdir -p "$objects"
  local file
  for file in "$NATIVE"/*.c; do
    # shellcheck disable=SC2086
    "$cc" $flags -O3 -Wall -I"$prefix/include" -c "$file" -o "$objects/$(basename "$file").o"
  done
  for file in "$NATIVE"/*.cpp; do
    # shellcheck disable=SC2086
    # rpm_chroma.cpp reads through Chromaprint's own FFmpeg reader, so it needs Chromaprint's source tree.
    # That reader's header calls sprintf, which the SDK marks as deprecated.
    "$cxx" $flags -O3 -std=c++14 -Wno-deprecated-declarations -DHAVE_CONFIG_H -DCHROMAPRINT_NODLL -I"$prefix/include" -I"$NATIVE" \
      -I"$dir/chromaprint-$CHROMAPRINT_VERSION" -I"$dir/chromaprint-$CHROMAPRINT_VERSION/src" \
      -c "$file" -o "$objects/$(basename "$file").o"
  done
  rm -f "$dir/libRPMMediaC.a"
  xcrun libtool -static -no_warning_for_no_symbols -o "$dir/libRPMMediaC.a" "$objects"/*.o \
    "$prefix/lib/libavformat.a" "$prefix/lib/libavcodec.a" "$prefix/lib/libswresample.a" \
    "$prefix/lib/libavutil.a" "$prefix/lib/libchromaprint.a"
}

# --- Slices ---------------------------------------------------------------------------------------
# slice <name> <sdk> <minimum version flag> <arch>...: one library for the slice, with lipo when it
# holds more than one architecture.
LIBRARIES=()
slice() {
  local name="$1" sdk="$2" minimum="$3"
  shift 3
  local libs=() arch
  for arch in "$@"; do
    build_arch "$sdk" "$arch" "$minimum"
    libs+=("$WORK/$sdk-$arch/libRPMMediaC.a")
  done
  mkdir -p "$WORK/slices/$name"
  xcrun lipo -create "${libs[@]}" -output "$WORK/slices/$name/libRPMMediaC.a"
  LIBRARIES+=("$WORK/slices/$name/libRPMMediaC.a")
}

if [ "$SLICES" = all ]; then
  slice ios iphoneos -miphoneos-version-min=17.0 arm64
  slice simulator iphonesimulator -mios-simulator-version-min=17.0 arm64 x86_64
fi
slice macos macosx -mmacosx-version-min=14.0 arm64 x86_64

# --- The xcframework ------------------------------------------------------------------------------
HEADERS="$WORK/headers"
rm -rf "$HEADERS"
mkdir -p "$HEADERS"
cp "$NATIVE/rpm_media.h" "$HEADERS/"
cat > "$HEADERS/module.modulemap" <<'MAP'
module RPMMediaC {
    header "rpm_media.h"
    link "c++"
    link "z"
    export *
}
MAP

OUT="$PACKAGE/Binary"
mkdir -p "$OUT"
rm -rf "$OUT/RPMMediaC.xcframework"
ARGS=()
for lib in "${LIBRARIES[@]}"; do ARGS+=(-library "$lib" -headers "$HEADERS"); done
xcodebuild -create-xcframework "${ARGS[@]}" -output "$OUT/RPMMediaC.xcframework" >/dev/null
echo "build-ios-media: wrote $OUT/RPMMediaC.xcframework"
for lib in "${LIBRARIES[@]}"; do
  echo "  $(basename "$(dirname "$lib")"): $(( $(stat -f%z "$lib") / 1048576 )) MB"
done

if [ "$RELEASE" = 1 ]; then
  rm -f "$OUT/RPMMediaC.xcframework.zip"
  # --norsrc keeps macOS resource forks and extended attributes (a __MACOSX folder) out of the archive.
  (cd "$OUT" && ditto -c -k --norsrc --noextattr --keepParent RPMMediaC.xcframework RPMMediaC.xcframework.zip)
  echo "build-ios-media: wrote $OUT/RPMMediaC.xcframework.zip ($(( $(stat -f%z "$OUT/RPMMediaC.xcframework.zip") / 1048576 )) MB)"
  echo "build-ios-media: checksum $(swift package --package-path "$PACKAGE" compute-checksum "$OUT/RPMMediaC.xcframework.zip")"
fi
