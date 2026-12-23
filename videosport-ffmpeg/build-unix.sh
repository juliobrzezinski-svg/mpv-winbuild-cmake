#!/usr/bin/env bash
# videoSport: builds the same minimal GPL FFmpeg as build.sh (Windows), natively for Linux x86_64 and macOS
# (arm64 or x86_64, whichever the runner is): ffmpeg + ffprobe with every external library linked statically.
# Same pinned sources (versions.sh) and the same configure line as Windows, except for the platform parts:
#   - threads: --enable-pthreads instead of --enable-w32threads (--disable-autodetect drops both);
#   - Linux: glibc stays dynamic (built on Ubuntu 22.04 => glibc 2.35 or newer), so name resolution for the
#     network protocols works; libgcc is linked statically;
#   - macOS: libSystem stays dynamic (it cannot be linked statically); MACOSX_DEPLOYMENT_TARGET (default 12.0).
# --disable-autodetect also leaves out VideoToolbox, AudioToolbox, AVFoundation, SecureTransport (TLS), VAAPI,
# xcb, ALSA, etc.: no TLS and, like Windows, no hardware encoders/decoders on
# Linux. macOS has Apple's VideoToolbox and AudioToolbox (system frameworks, nothing is bundled) since 23-12-2026.
#
# Usage: videosport-ffmpeg/build-unix.sh <workdir> <outdir>
#   <outdir>/package/<NAME>/   ffmpeg, ffprobe, licenses/, README.txt, TOOLCHAIN.txt
#   <outdir>/sources/          one source archive per component + the recipe + SOURCES.md
# Linux needs: build-essential nasm meson ninja-build pkg-config make curl git python3 (see the workflow).
# macOS needs: Xcode command line tools + brew nasm meson ninja pkg-config.
set -euo pipefail
# macOS runs this with its bash 3.2: an empty array is expanded as ${a[@]+"${a[@]}"} (set -u).

HERE=$(cd "$(dirname "$0")" && pwd)
RECIPE_ROOT=$(cd "$HERE/.." && pwd)
# shellcheck source=versions.sh
source "$HERE/versions.sh"

W=$(mkdir -p "$1" && cd "$1" && pwd)
OUT=$(mkdir -p "$2" && cd "$2" && pwd)
OS=$(uname -s)
ARCH=$(uname -m)
case "$OS-$ARCH" in
    Linux-x86_64)
        PLAT=linux-x86_64; VPX_TARGET=x86_64-linux-gcc; JOBS=$(nproc)
        EXTRA_LDFLAGS="-static-libgcc" ;;
    Darwin-arm64)
        PLAT=macos-arm64; VPX_TARGET=arm64-darwin21-gcc; JOBS=$(sysctl -n hw.ncpu)
        EXTRA_LDFLAGS="" ;;
    Darwin-x86_64)
        PLAT=macos-x86_64; VPX_TARGET=x86_64-darwin21-gcc; JOBS=$(sysctl -n hw.ncpu)
        EXTRA_LDFLAGS="" ;;
    *) echo "ERROR: unsupported platform $OS-$ARCH"; exit 1 ;;
esac
HW_ARGS=()
if [[ "$OS" == Darwin ]]; then
    export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-12.0}
    # videoSport converts with the video chip (h264_videotoolbox) and falls back to libx264 by itself
    HW_ARGS=(--enable-videotoolbox --enable-audiotoolbox)
fi
P=$W/prefix
S=$W/src
DATE=${BUILD_DATE:-$(date -u +%Y%m%d)}
NAME=${PKG_NAME:-videosport-ffmpeg-n8.0.1-$PLAT-$DATE}
mkdir -p "$P/lib/pkgconfig" "$P/include" "$S" "$OUT/sources"

# Only our own static libraries are visible to pkg-config.
export PKG_CONFIG_LIBDIR="$P/lib/pkgconfig"
export PKG_CONFIG_PATH=""
export CFLAGS="-O2 -fPIC -I$P/include"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-L$P/lib"

log() { echo "::group::$*" 2>/dev/null || true; echo "=== $*"; }
endlog() { echo "::endgroup::" 2>/dev/null || true; }
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# fetch_git <dir> <url> <ref> <commit>: shallow fetch of the pinned commit, verified, plus a source archive.
fetch_git() {
    local dir=$1 url=$2 ref=$3 commit=$4 name
    name=$(basename "$dir")
    rm -rf "$dir"; git init -q "$dir"
    if ! git -C "$dir" fetch -q --depth=1 "$url" "$commit"; then
        git -C "$dir" fetch -q --depth=1 "$url" "$ref"
    fi
    local got
    got=$(git -C "$dir" rev-parse 'FETCH_HEAD^{commit}')
    if [[ "$got" != "$commit" ]]; then echo "ERROR: $name: expected $commit, got $got"; exit 1; fi
    git -C "$dir" -c advice.detachedHead=false checkout -q "$commit"
    if [[ "$ref" == refs/tags/* ]]; then git -C "$dir" tag "${ref#refs/tags/}" "$commit"; fi
    git -C "$dir" archive --format=tar --prefix="$name-${commit:0:12}/" "$commit" | gzip -9n \
        > "$OUT/sources/src-$name-${commit:0:12}.tar.gz"
}

# fetch_tarball <dir> <url> <sha256>: download, verify, extract, keep the original tarball as the source.
fetch_tarball() {
    local dir=$1 url=$2 sha=$3 file got
    file="$OUT/sources/src-$(basename "$url")"
    curl -fsSL --retry 3 -o "$file" "$url"
    got=$(sha256 "$file" | cut -d' ' -f1)
    if [[ "$got" != "$sha" ]]; then echo "ERROR: $(basename "$url"): expected sha256 $sha, got $got"; exit 1; fi
    rm -rf "$dir"; mkdir -p "$dir"
    tar -xzf "$file" -C "$dir" --strip-components=1
}

log "zlib $ZLIB_VERSION"
fetch_tarball "$S/zlib" "$ZLIB_TARBALL_URL" "$ZLIB_SHA256"
(cd "$S/zlib" && ./configure --static --prefix="$P" && make -j"$JOBS" && make install)
endlog

log "x264 ${X264_COMMIT:0:12}"
fetch_git "$S/x264" "$X264_URL" "$X264_REF" "$X264_COMMIT"
(cd "$S/x264" && ./configure --prefix="$P" \
    --enable-static --enable-pic --disable-cli --disable-opencl --enable-strip --bit-depth=all --chroma-format=all \
    && make -j"$JOBS" && make install)
endlog

log "libvpx $LIBVPX_REF"
fetch_git "$S/libvpx" "$LIBVPX_URL" "$LIBVPX_REF" "$LIBVPX_COMMIT"
vpx_as=(); [[ "$ARCH" == x86_64 ]] && vpx_as=(--as=nasm)
(cd "$S/libvpx" && ./configure --target="$VPX_TARGET" --prefix="$P" ${vpx_as[@]+"${vpx_as[@]}"} \
    --enable-static --disable-shared --enable-pic --enable-vp8 --enable-vp9 --enable-vp9-highbitdepth \
    --enable-runtime-cpu-detect --disable-examples --disable-tools --disable-docs --disable-unit-tests \
    && make -j"$JOBS" && make install)
endlog

log "opus $OPUS_VERSION"
fetch_tarball "$S/opus" "$OPUS_TARBALL_URL" "$OPUS_SHA256"
(cd "$S/opus" && ./configure --prefix="$P" --enable-static --disable-shared --with-pic \
    --disable-doc --disable-extra-programs \
    && make -j"$JOBS" && make install)
endlog

log "dav1d $DAV1D_REF"
fetch_git "$S/dav1d" "$DAV1D_URL" "$DAV1D_REF" "$DAV1D_COMMIT"
meson setup "$W/dav1d-build" "$S/dav1d" --prefix="$P" --libdir=lib \
    --buildtype=release --default-library=static -Db_staticpic=true \
    -Denable_tools=false -Denable_tests=false -Denable_examples=false
ninja -C "$W/dav1d-build" install
endlog

log "FFmpeg $FFMPEG_REF"
fetch_git "$S/ffmpeg" "$FFMPEG_URL" "$FFMPEG_REF" "$FFMPEG_COMMIT"
mkdir -p "$W/ffmpeg-build"
(cd "$W/ffmpeg-build" && "$S/ffmpeg/configure" \
    --prefix="$W/ffmpeg-install" \
    --pkg-config=pkg-config --pkg-config-flags=--static \
    --extra-version=videosport \
    --enable-gpl \
    --disable-autodetect --enable-pthreads ${HW_ARGS[@]+"${HW_ARGS[@]}"} \
    --enable-zlib --enable-libx264 --enable-libvpx --enable-libopus --enable-libdav1d \
    --disable-ffplay --disable-doc --disable-debug \
    --enable-static --disable-shared \
    --extra-cflags="-I$P/include" --extra-ldflags="-L$P/lib $EXTRA_LDFLAGS" \
    || { tail -n 80 ffbuild/config.log; exit 1; })
make -C "$W/ffmpeg-build" -j"$JOBS"
make -C "$W/ffmpeg-build" install
endlog

log "package $NAME"
PKG="$OUT/package/$NAME"
rm -rf "$PKG"; mkdir -p "$PKG/licenses"
cp "$W/ffmpeg-install/bin/ffmpeg" "$W/ffmpeg-install/bin/ffprobe" "$PKG/"
if [[ "$OS" == Linux ]]; then
    strip --strip-all "$PKG/ffmpeg" "$PKG/ffprobe"
    echo "--- shared library dependencies (must be glibc only) ---"
    for exe in "$PKG/ffmpeg" "$PKG/ffprobe"; do
        readelf -d "$exe" | awk -F'[][]' '/\(NEEDED\)/{print $2}' | sort -u | tee "$W/needed-$(basename "$exe").txt"
        if grep -vE '^(libc\.so\.6|libm\.so\.6|libmvec\.so\.1|libpthread\.so\.0|libdl\.so\.2|librt\.so\.1|ld-linux-x86-64\.so\.2)$' \
            "$W/needed-$(basename "$exe").txt"; then echo "ERROR: unexpected shared library in $exe"; exit 1; fi
        # newest glibc symbol version used (the baseline the binary needs)
        objdump -T "$exe" | grep -oE 'GLIBC_[0-9.]+' | sort -uV | tail -1 | sed "s|^|$(basename "$exe") needs |"
    done
else
    strip -x "$PKG/ffmpeg" "$PKG/ffprobe"
    echo "--- dylib dependencies (must be macOS system libraries only) ---"
    for exe in "$PKG/ffmpeg" "$PKG/ffprobe"; do
        otool -L "$exe" | tail -n +2 | awk '{print $1}' | sort -u | tee "$W/needed-$(basename "$exe").txt"
        if grep -vE '^(/usr/lib/|/System/Library/Frameworks/)' "$W/needed-$(basename "$exe").txt"; then
            echo "ERROR: non-system library in $exe"; exit 1
        fi
        otool -l "$exe" | grep -A3 -E 'LC_BUILD_VERSION|LC_VERSION_MIN_MACOSX' | grep -E 'minos|version' | head -2
    done
fi
cp "$S/ffmpeg/COPYING.GPLv2" "$PKG/licenses/FFmpeg-COPYING.GPLv2.txt"
cp "$S/ffmpeg/LICENSE.md"    "$PKG/licenses/FFmpeg-LICENSE.md"
cp "$S/x264/COPYING"         "$PKG/licenses/x264-COPYING.txt"
cp "$S/libvpx/LICENSE"       "$PKG/licenses/libvpx-LICENSE.txt"
cp "$S/libvpx/PATENTS"       "$PKG/licenses/libvpx-PATENTS.txt"
cp "$S/opus/COPYING"         "$PKG/licenses/opus-COPYING.txt"
cp "$S/dav1d/COPYING"        "$PKG/licenses/dav1d-COPYING.txt"
cp "$S/zlib/LICENSE"         "$PKG/licenses/zlib-LICENSE.txt"
{
    echo "Platform: $PLAT"
    echo "Compiler: $(cc --version | head -1)"
    if [[ "$OS" == Linux ]]; then
        echo "Build system: $(. /etc/os-release && echo "$PRETTY_NAME"), $(ldd --version | head -1)"
        echo "Runtime: glibc (dynamic); libgcc linked statically (GCC Runtime Library Exception)."
    else
        echo "Build system: macOS $(sw_vers -productVersion), SDK $(xcrun --show-sdk-version), MACOSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET"
        echo "Runtime: libSystem (dynamic, part of macOS)."
    fi
} > "$PKG/TOOLCHAIN.txt"
cat > "$PKG/README.txt" <<EOF
videoSport FFmpeg $FFMPEG_REF ($PLAT, external libraries static, GPL-2.0-or-later)

ffmpeg and ffprobe built by the videosport-ffmpeg-unix.yml workflow of
https://github.com/juliobrzezinski-svg/mpv-winbuild-cmake (branch videosport-lgpl, directory videosport-ffmpeg/,
script build-unix.sh), with the same sources and options as the Windows build.
Licence: GNU GPL version 2 or later (see licenses/FFmpeg-COPYING.GPLv2.txt) because of --enable-gpl and libx264.
External libraries (statically linked): libx264, libvpx, libopus, libdav1d, zlib; their licences are in licenses/.
Network protocols: FFmpeg's own tcp, udp, rtp, rtsp and http, without any TLS library (no https, rtsps or tls).
The complete corresponding source code (each component at the exact commit/tarball used, plus the build recipe)
is published as assets of the same GitHub Release; see SOURCES.md there. Toolchain: TOOLCHAIN.txt.
EOF
endlog

log "sources"
REV=$(git -C "$RECIPE_ROOT" rev-parse --short=12 HEAD)
git -C "$RECIPE_ROOT" archive --format=tar --prefix="videosport-ffmpeg-recipe-$REV/" HEAD videosport-ffmpeg \
    .github/workflows/videosport-ffmpeg.yml .github/workflows/videosport-ffmpeg-unix.yml \
    | gzip -9n > "$OUT/sources/src-recipe-videosport-ffmpeg-$REV.tar.gz"
{
    echo "# Corresponding source - videoSport FFmpeg $FFMPEG_REF for Linux and macOS"
    echo
    echo "Recipe: https://github.com/juliobrzezinski-svg/mpv-winbuild-cmake commit $(git -C "$RECIPE_ROOT" rev-parse HEAD)"
    echo "(videosport-ffmpeg/build-unix.sh, videosport-ffmpeg/versions.sh, .github/workflows/videosport-ffmpeg-unix.yml)."
    echo "Same components and commits as the Windows build (videosport-ffmpeg/build.sh). Toolchain of each binary:"
    echo "TOOLCHAIN.txt inside its package."
    echo
    echo "| Component | Repository / URL | Version | Commit / SHA-256 | Licence | Source asset |"
    echo "|---|---|---|---|---|---|"
    echo "| FFmpeg | $FFMPEG_URL | ${FFMPEG_REF#refs/*/} | $FFMPEG_COMMIT | $FFMPEG_LICENSE | src-ffmpeg-${FFMPEG_COMMIT:0:12}.tar.gz |"
    echo "| x264 | $X264_URL | ${X264_REF#refs/*/} branch | $X264_COMMIT | $X264_LICENSE | src-x264-${X264_COMMIT:0:12}.tar.gz |"
    echo "| libvpx | $LIBVPX_URL | ${LIBVPX_REF#refs/*/} | $LIBVPX_COMMIT | $LIBVPX_LICENSE | src-libvpx-${LIBVPX_COMMIT:0:12}.tar.gz |"
    echo "| opus | $OPUS_TARBALL_URL | $OPUS_VERSION | sha256 $OPUS_SHA256 | $OPUS_LICENSE | src-$(basename "$OPUS_TARBALL_URL") |"
    echo "| dav1d | $DAV1D_URL | ${DAV1D_REF#refs/*/} | $DAV1D_COMMIT | $DAV1D_LICENSE | src-dav1d-${DAV1D_COMMIT:0:12}.tar.gz |"
    echo "| zlib | $ZLIB_TARBALL_URL | $ZLIB_VERSION | sha256 $ZLIB_SHA256 | $ZLIB_LICENSE | src-$(basename "$ZLIB_TARBALL_URL") |"
    echo
    echo "Linux: glibc is linked dynamically (system library); libgcc statically (GPL-3.0 with the GCC Runtime"
    echo "Library Exception). macOS: libSystem is linked dynamically (system library)."
    echo
    echo "## SHA-256 of the source assets"
    echo '```'
    (cd "$OUT/sources" && sha256 src-*)
    echo '```'
} > "$OUT/sources/SOURCES.md"
endlog
echo "done: $PKG"
