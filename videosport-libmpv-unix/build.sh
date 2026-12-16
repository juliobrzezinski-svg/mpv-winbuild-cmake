#!/usr/bin/env bash
# videoSport: builds an LGPL libmpv for Linux x86_64 (libmpv.so.2) or macOS arm64/x86_64 (libmpv.2.dylib), with
# the OpenGL render API that the app uses on those systems (src/videosport/video/gl_render.py). Counterpart of the
# Windows libmpv-2.dll (packages/mpv.cmake, workflow videosport-libmpv.yml): same mpv and FFmpeg commits, mpv
# -Dgpl=false, FFmpeg without --enable-gpl/--enable-version3/--enable-nonfree, no Lua/JavaScript, every library
# linked statically into libmpv (except the system libraries listed below), sources pinned in versions.sh.
#
# Linux (built on Ubuntu 22.04 => glibc 2.35+): render API OpenGL over EGL (Qt on X11 with xcb_egl or on Wayland);
# VAAPI through a DRM render node (mpv's X11 code is GPL-only and its Wayland code needs libwayland 1.23, newer than
# Ubuntu 24.04's: both are off, so libmpv does not depend on X11 or Wayland at all); NVDEC through the ffnvcodec
# headers (libcuda is opened at run time). Dynamic system libraries: glibc, libstdc++/libgcc_s, zlib, libEGL
# (glvnd), libasound, libpulse, fontconfig, freetype; plus libva.so.2 and libva-drm.so.2, built here and shipped
# next to libmpv (MIT; they load the system's VA-API drivers). RUNPATH $ORIGIN.
# macOS (MACOSX_DEPLOYMENT_TARGET, default 12.0): render API OpenGL (cocoa + gl-cocoa), VideoToolbox (videotoolbox-gl),
# CoreAudio/AVFoundation; Swift on (mpv's cocoa sources need it; no cocoa-cb, touchbar or media player). Only system
# frameworks and /usr/lib libraries (incl. the Swift runtime) are dynamic. Install name @rpath/libmpv.2.dylib.
#
# Usage: videosport-libmpv-unix/build.sh <workdir> <outdir>
#   <outdir>/package/<NAME>/  lib/, include/mpv/, licenses/, mpv-configuration.txt, README.txt, TOOLCHAIN.txt
#   <outdir>/sources/         one source archive per component, the recipe, components-<plat>.tsv
#   <outdir>/test/render_test (smoke test linked against the package; not part of the release)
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
    Linux-x86_64) PLAT=linux-x86_64; OSID=linux; JOBS=$(nproc) ;;
    Darwin-arm64) PLAT=macos-arm64; OSID=macos; JOBS=$(sysctl -n hw.ncpu) ;;
    Darwin-x86_64) PLAT=macos-x86_64; OSID=macos; JOBS=$(sysctl -n hw.ncpu) ;;
    *) echo "ERROR: unsupported platform $OS-$ARCH"; exit 1 ;;
esac
[[ "$OSID" == macos ]] && export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-12.0}
P=$W/prefix
S=$W/src
B=$W/build
DATE=${BUILD_DATE:-$(date -u +%Y%m%d)}
NAME=${PKG_NAME:-libmpv-lgpl-$PLAT-${MPV_COMMIT:0:10}-$DATE}
PKG="$OUT/package/$NAME"
mkdir -p "$P/lib/pkgconfig" "$P/include" "$S" "$B" "$OUT/sources"
: > "$OUT/sources/components-$PLAT.tsv"

if [[ "$OSID" == linux ]]; then
    # our prefix first; the system .pc files stay visible for the libraries that remain dynamic
    export PKG_CONFIG_PATH="$P/lib/pkgconfig"
else
    export PKG_CONFIG_LIBDIR="$P/lib/pkgconfig"   # nothing from Homebrew may leak in
    command -v glibtoolize >/dev/null && export LIBTOOLIZE=glibtoolize   # Homebrew's libtool (autogen of zimg)
fi
export CFLAGS="-O2 -fPIC -I$P/include"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-L$P/lib"
MESON_COMMON=(--prefix="$P" --libdir=lib --buildtype=release --default-library=static -Db_staticpic=true)
CMAKE_COMMON=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$P" -DCMAKE_INSTALL_LIBDIR=lib
              -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF -DCMAKE_PREFIX_PATH="$P")

log() { echo "::group::$*" 2>/dev/null || true; echo "=== $*"; }
endlog() { echo "::endgroup::" 2>/dev/null || true; }
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
var() { eval "printf '%s' \"\${$1:-}\""; }

# fetch <NAME>: fetch the pinned commit of component NAME (versions.sh) into $S/<name>, with its listed submodules,
# verify it and write the source archive (git content without .git, submodules included).
fetch() {
    local id=$1 name url ref commit dir got subs
    name=$(echo "$id" | tr 'A-Z_' 'a-z-')
    url=$(var "${id}_URL"); ref=$(var "${id}_REF"); commit=$(var "${id}_COMMIT"); subs=$(var "${id}_SUBMODULES")
    dir="$S/$name"
    rm -rf "$dir"; git init -q "$dir"
    if ! git -C "$dir" fetch -q --depth=1 "$url" "$commit" 2>/dev/null; then
        # servers that refuse fetching by commit: fetch the branch/tag history without blobs, then the commit
        git -C "$dir" fetch -q --filter=blob:none "$url" "$ref"
    fi
    got=$(git -C "$dir" rev-parse --verify -q "$commit^{commit}" || true)
    if [[ "$got" != "$commit" ]]; then echo "ERROR: $name: commit $commit not found at $url ($ref)"; exit 1; fi
    git -C "$dir" -c advice.detachedHead=false checkout -q "$commit"
    if [[ "$ref" == refs/tags/* ]]; then git -C "$dir" tag -f "${ref#refs/tags/}" "$commit" >/dev/null; fi
    for sub in $subs; do
        git -C "$dir" submodule update --init --depth 1 -- "$sub" 2>/dev/null \
            || git -C "$dir" submodule update --init -- "$sub"
    done
    local asset="src-$name-${commit:0:12}.tar.gz" tarflags=()
    tar --version 2>/dev/null | grep -q GNU && tarflags=(--sort=name --owner=0 --group=0 --numeric-owner --mtime=@0)
    (cd "$S" && tar ${tarflags[@]+"${tarflags[@]}"} --exclude=.git -cf - "$name") | gzip -9n > "$OUT/sources/$asset"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$url" "${ref#refs/*/}" "$commit" "$(var "${id}_LICENSE")" \
        "$asset" "$subs" >> "$OUT/sources/components-$PLAT.tsv"
}

# Static libraries in pkg-config: merge Requires.private/Libs.private into Requires/Libs, so that meson (which does
# not ask for --static) links their dependencies too.
pc_flatten() {
    python3 - "$P/lib/pkgconfig" <<'PY'
import pathlib, re, sys
for pc in pathlib.Path(sys.argv[1]).glob("*.pc"):
    if pc.name.startswith("libva"):
        continue  # shared libraries
    lines = pc.read_text().splitlines()
    fields, order, out = {}, [], []
    for line in lines:
        m = re.match(r"^(Requires|Requires\.private|Libs|Libs\.private):\s*(.*)$", line)
        if m:
            key = m.group(1).replace(".private", "")
            if key not in fields:
                fields[key] = []
                out.append("@" + key)
            fields[key].append(m.group(2).strip())
        else:
            out.append(line)
    text = []
    for line in out:
        if line.startswith("@"):
            key = line[1:]
            text.append(f"{key}: " + (", " if key == "Requires" else " ").join(v for v in fields[key] if v))
        else:
            text.append(line)
    pc.write_text("\n".join(text) + "\n")
PY
}

copy_licenses() { # copy_licenses <name> <dir>
    local name=$1 dir=$2 f found=0
    for f in "$dir"/LICENSE* "$dir"/LICENCE* "$dir"/COPYING* "$dir"/COPYRIGHT* "$dir"/README.ijg "$dir"/docs/FTL.TXT; do
        [[ -f "$f" ]] || continue
        cp "$f" "$PKG/licenses/$name-$(basename "$f" | sed -E 's/\.(txt|md|rst|TXT)$//').txt"; found=1
    done
    if [[ $found == 0 ]]; then
        echo "$name: no licence file in the source tree; the licence is stated in the source file headers (see the source archive)." \
            > "$PKG/licenses/$name-NOTE.txt"
    fi
}

meson_build() { # meson_build <name> [options...]
    local name=$1; shift
    meson setup "$B/$name" "$S/$name" "${MESON_COMMON[@]}" "$@"
    ninja -C "$B/$name" install
}

# ---------------------------------------------------------------------------------------------------------------
if [[ "$OSID" == linux ]]; then
    log "libva $LIBVA_REF (shared, shipped next to libmpv)"
    fetch LIBVA
    meson setup "$B/libva" "$S/libva" --prefix="$P" --libdir=lib --buildtype=release -Ddefault_library=shared \
        -Ddriverdir=/usr/lib/x86_64-linux-gnu/dri:/usr/lib64/dri:/usr/lib/dri:/usr/local/lib/dri \
        -Dwith_x11=no -Dwith_glx=no -Dwith_wayland=no -Ddisable_drm=false -Denable_docs=false
    ninja -C "$B/libva" install
    endlog

    log "libdrm $LIBDRM_REF (static)"
    fetch LIBDRM
    meson_build libdrm -Dintel=disabled -Dradeon=disabled -Damdgpu=disabled -Dnouveau=disabled -Dvmwgfx=disabled \
        -Domap=disabled -Dexynos=disabled -Dfreedreno=disabled -Dtegra=disabled -Dvc4=disabled -Detnaviv=disabled \
        -Dcairo-tests=disabled -Dman-pages=disabled -Dvalgrind=disabled -Dtests=false -Dinstall-test-programs=false
    endlog

    log "libdisplay-info $LIBDISPLAY_INFO_REF (static)"
    fetch LIBDISPLAY_INFO
    meson_build libdisplay-info
    endlog

    log "nv-codec-headers ${NVCODEC_COMMIT:0:12}"
    fetch NVCODEC
    make -C "$S/nvcodec" PREFIX="$P" install
    endlog
fi

log "dav1d ${DAV1D_COMMIT:0:12}"
fetch DAV1D
meson_build dav1d -Denable_tools=false -Denable_tests=false -Denable_examples=false
endlog

log "FFmpeg ${FFMPEG_COMMIT:0:12} (LGPL)"
fetch FFMPEG
if [[ "$OSID" == linux ]]; then
    ff_platform=(--enable-vaapi --enable-libdrm --enable-ffnvcodec --enable-nvdec --enable-cuvid)
else
    ff_platform=(--enable-videotoolbox --enable-audiotoolbox)
fi
mkdir -p "$B/ffmpeg"
pc_flatten
(cd "$B/ffmpeg" && "$S/ffmpeg/configure" --prefix="$P" \
    --pkg-config=pkg-config --pkg-config-flags=--static --extra-version=videosport \
    --enable-static --disable-shared --enable-pic \
    --disable-programs --disable-doc --disable-debug \
    --disable-autodetect --enable-pthreads --disable-network \
    --enable-zlib --enable-libdav1d "${ff_platform[@]}" \
    --extra-cflags="-I$P/include" --extra-ldflags="-L$P/lib" \
    || { tail -n 80 ffbuild/config.log; exit 1; })
if grep -qE '^CONFIG_(GPL|VERSION3|NONFREE)=yes' "$B/ffmpeg/ffbuild/config.mak"; then
    echo "ERROR: FFmpeg configured as GPL/version3/nonfree"; exit 1
fi
make -C "$B/ffmpeg" -j"$JOBS"
make -C "$B/ffmpeg" install
endlog

log "fribidi ${FRIBIDI_COMMIT:0:12}"
fetch FRIBIDI
meson_build fribidi -Ddocs=false -Dbin=false -Dtests=false
endlog

if [[ "$OSID" == macos ]]; then
    log "freetype ${FREETYPE_COMMIT:0:12}"
    fetch FREETYPE
    cmake -S "$S/freetype" -B "$B/freetype" "${CMAKE_COMMON[@]}" -DFT_DISABLE_ZLIB=ON -DFT_DISABLE_BZIP2=ON \
        -DFT_DISABLE_PNG=ON -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON
    cmake --build "$B/freetype" --target install
    endlog
fi

log "harfbuzz ${HARFBUZZ_COMMIT:0:12}"
fetch HARFBUZZ
meson_build harfbuzz -Dfreetype=enabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dicu=disabled \
    -Dintrospection=disabled -Dtests=disabled -Ddocs=disabled -Dutilities=disabled
endlog

log "libass ${LIBASS_COMMIT:0:12}"
fetch LIBASS
pc_flatten
if [[ "$OSID" == linux ]]; then ass_fonts=(-Dfontconfig=enabled -Dcoretext=disabled)
else ass_fonts=(-Dfontconfig=disabled -Dcoretext=enabled); fi
meson_build libass "${ass_fonts[@]}" -Dlibunibreak=disabled -Drequire-system-font-provider=true \
    -Dtest=disabled -Dcompare=disabled -Dprofile=disabled -Dfuzz=disabled -Dcheckasm=disabled
endlog

log "lcms2 ${LCMS2_COMMIT:0:12}"
fetch LCMS2
(cd "$S/lcms2" && { [[ -x configure ]] || autoreconf -fi; } \
    && ./configure --prefix="$P" --enable-static --disable-shared --with-pic --without-jpeg --without-tiff \
    && make -j"$JOBS" && make install)
endlog

log "zimg ${ZIMG_COMMIT:0:12}"
fetch ZIMG
(cd "$S/zimg" && ./autogen.sh && ./configure --prefix="$P" --enable-static --disable-shared --with-pic \
    && make -j"$JOBS" && make install)
endlog

log "uchardet ${UCHARDET_COMMIT:0:12}"
fetch UCHARDET
cmake -S "$S/uchardet" -B "$B/uchardet" "${CMAKE_COMMON[@]}" -DBUILD_BINARY=OFF -DBUILD_STATIC=ON
cmake --build "$B/uchardet" --target install
endlog

log "libjpeg-turbo ${LIBJPEG_COMMIT:0:12}"
fetch LIBJPEG
cmake -S "$S/libjpeg" -B "$B/libjpeg" "${CMAKE_COMMON[@]}" -DENABLE_SHARED=OFF -DENABLE_STATIC=ON \
    -DWITH_TURBOJPEG=OFF -DWITH_TOOLS=OFF -DWITH_TESTS=OFF
cmake --build "$B/libjpeg" --target install
endlog

log "libplacebo ${LIBPLACEBO_COMMIT:0:12}"
fetch LIBPLACEBO
pc_flatten
meson_build libplacebo -Dvulkan=disabled -Dopengl=enabled -Dgl-proc-addr=disabled -Dd3d11=disabled \
    -Dglslang=disabled -Dshaderc=disabled -Dlcms=enabled -Dlibdovi=disabled -Dunwind=disabled -Dxxhash=disabled \
    -Ddemos=false -Dtests=false -Dbench=false -Dfuzz=false
endlog

log "mpv ${MPV_COMMIT:0:12} (libmpv, LGPL)"
fetch MPV
pc_flatten
mpv_common=(
    -Dlibmpv=true -Dcplayer=false -Dgpl=false -Dtests=false -Dfuzzers=false -Db_lto=false
    -Dlua=disabled -Djavascript=disabled -Dlibarchive=disabled -Dlibbluray=disabled -Ddvdnav=disabled
    -Dcdda=disabled -Ddvbin=disabled -Ddvda=disabled -Drubberband=disabled -Dvapoursynth=disabled
    -Dlibcurl=disabled -Dsdl2-gamepad=disabled -Dsdl2-audio=disabled -Dsdl2-video=disabled -Dopenal=disabled
    -Djack=disabled -Dsixel=disabled -Dcaca=disabled -Dsubrandr=disabled -Dcplugins=disabled
    -Dvulkan=disabled -Dshaderc=disabled -Dspirv-cross=disabled
    -Dmanpage-build=disabled -Dhtml-build=disabled -Dpdf-build=disabled
    -Dgl=enabled -Dplain-gl=enabled -Dlcms2=enabled -Duchardet=enabled -Dzimg=enabled -Djpeg=enabled
    -Diconv=enabled -Dlibavdevice=enabled -Dzlib=enabled
)
if [[ "$OSID" == linux ]]; then
    mpv_platform=(
        -Dx11=disabled -Dwayland=disabled -Degl=enabled -Ddrm=enabled -Dgbm=disabled -Degl-drm=disabled
        -Degl-x11=disabled -Degl-wayland=disabled -Ddmabuf-wayland=disabled -Dxv=disabled -Dvdpau=disabled
        -Dvaapi=enabled -Dvaapi-drm=enabled -Dvaapi-x11=disabled -Dvaapi-wayland=disabled
        -Dcuda-hwaccel=enabled -Dcuda-interop=enabled
        -Dalsa=enabled -Dpulse=enabled -Dpipewire=disabled -Doss-audio=disabled -Dsndio=disabled
        "-Dc_link_args=-L$P/lib -Wl,--exclude-libs,ALL -lstdc++"
    )
else
    mpv_platform=(
        -Dcocoa=enabled -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled -Dvideotoolbox-pl=disabled
        -Dcoreaudio=enabled -Davfoundation=enabled -Daudiounit=disabled -Degl=disabled
        # Swift is needed by mpv's cocoa sources (clipboard, app bridge); the Swift runtime is part of macOS
        -Dswift-build=enabled -Dmacos-cocoa-cb=disabled -Dmacos-media-player=disabled -Dmacos-touchbar=disabled
        # libmpv has Objective-C sources, so meson links it with the objc link arguments: give them to both
        "-Dc_link_args=-L$P/lib -Wl,-exported_symbol,_mpv_* -lc++"
        "-Dobjc_link_args=-L$P/lib -Wl,-exported_symbol,_mpv_* -lc++"
    )
fi
meson setup "$B/mpv" "$S/mpv" --prefix="$P" --libdir=lib --buildtype=release --default-library=shared \
    "${mpv_common[@]}" "${mpv_platform[@]}"
meson configure "$B/mpv" | grep -E '^\s+(gpl|x11|wayland|gl|egl|plain-gl|drm|vaapi|vaapi-drm|cuda-hwaccel|cuda-interop|cocoa|gl-cocoa|videotoolbox-gl|lua|javascript)\s' || true
ninja -C "$B/mpv"
endlog

# ---------------------------------------------------------------------------------------------------------------
log "package $NAME"
rm -rf "$PKG"; mkdir -p "$PKG/lib" "$PKG/include/mpv" "$PKG/licenses"
cp "$S/mpv/include/mpv/client.h" "$S/mpv/include/mpv/render.h" "$S/mpv/include/mpv/render_gl.h" \
    "$S/mpv/include/mpv/stream_cb.h" "$PKG/include/mpv/"
fail=0
if [[ "$OSID" == linux ]]; then
    LIB=libmpv.so.2
    cp "$(readlink -f "$B/mpv/libmpv.so.2")" "$PKG/lib/libmpv.so.2"
    cp "$(readlink -f "$P/lib/libva.so.2")" "$PKG/lib/libva.so.2"
    cp "$(readlink -f "$P/lib/libva-drm.so.2")" "$PKG/lib/libva-drm.so.2"
    for f in "$PKG"/lib/*.so.2; do strip --strip-unneeded "$f"; patchelf --set-rpath '$ORIGIN' "$f"; done
    ln -s libmpv.so.2 "$PKG/lib/libmpv.so"
    echo "--- NEEDED (system libraries a Linux desktop has, plus the bundled libva) ---"
    allowed='^(libc\.so\.6|libm\.so\.6|libmvec\.so\.1|libpthread\.so\.0|libdl\.so\.2|librt\.so\.1|ld-linux-x86-64\.so\.2|libz\.so\.1|libstdc\+\+\.so\.6|libgcc_s\.so\.1|libEGL\.so\.1|libva\.so\.2|libva-drm\.so\.2|libdrm\.so\.2|libasound\.so\.2|libpulse\.so\.0|libfontconfig\.so\.1|libfreetype\.so\.6)$'
    for f in "$PKG"/lib/*.so.2; do
        readelf -d "$f" | awk -F'[][]' '/\(NEEDED\)/{print $2}' | sort -u > "$W/needed.txt"
        echo "$(basename "$f"): $(tr '\n' ' ' < "$W/needed.txt")"
        if grep -vE "$allowed" "$W/needed.txt"; then echo "ERROR: unexpected dependency of $(basename "$f")"; fail=1; fi
        echo "  newest glibc symbol: $(objdump -T "$f" | grep -oE 'GLIBC_[0-9.]+' | sort -uV | tail -1)"
    done
    if readelf -d "$PKG/lib/libmpv.so.2" | grep -q 'libdrm\.so'; then echo "ERROR: libdrm must be static in libmpv"; fail=1; fi
    echo "--- exported symbols (only mpv_*) ---"
    nm -D --defined-only "$PKG/lib/libmpv.so.2" | awk '{print $NF}' \
        | grep -vE '^(mpv_|_init$|_fini$|_edata$|_end$|__bss_start$)' > "$W/exports.txt" || true
    if [[ -s "$W/exports.txt" ]]; then head -20 "$W/exports.txt"; echo "ERROR: libmpv exports more than mpv_*"; fail=1; fi
else
    LIB=libmpv.2.dylib
    cp "$B/mpv/libmpv.2.dylib" "$PKG/lib/libmpv.2.dylib"
    install_name_tool -id @rpath/libmpv.2.dylib "$PKG/lib/libmpv.2.dylib"
    strip -x "$PKG/lib/libmpv.2.dylib"
    ln -s libmpv.2.dylib "$PKG/lib/libmpv.dylib"
    echo "--- dylib dependencies (only macOS system libraries) ---"
    otool -L "$PKG/lib/libmpv.2.dylib" | tail -n +2 | awk '{print $1}' | grep -v '^@rpath/libmpv' | tee "$W/needed.txt"
    if grep -vE '^(/usr/lib/|/System/Library/Frameworks/)' "$W/needed.txt"; then echo "ERROR: non-system library"; fail=1; fi
    otool -l "$PKG/lib/libmpv.2.dylib" | grep -A3 LC_BUILD_VERSION | grep minos || true
    echo "--- exported symbols (only _mpv_* and the Swift symbols of mpv's own module) ---"
    nm -gU "$PKG/lib/libmpv.2.dylib" | awk '{print $NF}' > "$W/exports-all.txt"
    echo "_mpv_*: $(grep -c '^_mpv_' "$W/exports-all.txt" || true); Swift (_\$s...): $(grep -c '^_\$s' "$W/exports-all.txt" || true)"
    # Swift extension methods of mpv (module "swift") are exported by swiftc; two-level namespace keeps them local
    # to libmpv. Anything else (e.g. _av_*, _ass_*, _pl_*) would mean a static library leaks its symbols.
    grep -vE '^(_mpv_|_\$s)' "$W/exports-all.txt" > "$W/exports.txt" || true
    if [[ -s "$W/exports.txt" ]]; then head -20 "$W/exports.txt"; echo "ERROR: libmpv exports more than _mpv_* and Swift symbols"; fail=1; fi
fi

echo "--- licence (strings in the library) ---"
strings -a "$PKG/lib/$LIB" > "$W/lib-strings.txt"
{ echo "# strings extracted from $LIB (mpv meson options and FFmpeg configure line)"
  grep -E -- '^ ?(-D[a-z0-9_-]+=|--enable-|--disable-|--prefix=|--arch=|--extra-version=)' "$W/lib-strings.txt" || true
  echo; echo "# meson configure (mpv features)"
  meson introspect --buildoptions "$B/mpv" > "$W/mpv-options.json"
  python3 -c 'import json, sys
for o in json.load(open(sys.argv[1])):
    if o["section"] == "user":
        print(o["name"] + "=" + str(o["value"]))' "$W/mpv-options.json"
} > "$PKG/mpv-configuration.txt"
grep -q -- '-Dgpl=false' "$W/lib-strings.txt" || { echo "ERROR: -Dgpl=false not found in $LIB"; fail=1; }
for bad in --enable-gpl --enable-version3 --enable-nonfree; do
    if grep -q -- "$bad" "$W/lib-strings.txt"; then echo "ERROR: $bad in $LIB"; fail=1; fi
done
grep -q 'LGPL version 2.1 or later' "$W/lib-strings.txt" && echo "FFmpeg licence string: LGPL version 2.1 or later" \
    || { echo "ERROR: FFmpeg licence string not LGPL 2.1+"; fail=1; }

copy_licenses mpv "$S/mpv"
copy_licenses ffmpeg "$S/ffmpeg"
for c in libplacebo libass harfbuzz fribidi dav1d lcms2 zimg uchardet libjpeg; do copy_licenses "$c" "$S/$c"; done
for sub in $LIBPLACEBO_SUBMODULES; do copy_licenses "libplacebo-$(basename "$sub")" "$S/libplacebo/$sub"; done
copy_licenses zimg-graphengine "$S/zimg/graphengine"
if [[ "$OSID" == linux ]]; then
    for c in libva libdrm libdisplay-info nvcodec; do copy_licenses "$c" "$S/$c"; done
else
    copy_licenses freetype "$S/freetype"
fi
{
    echo "Platform: $PLAT"
    echo "Compiler: $(cc --version | head -1)"
    if [[ "$OSID" == linux ]]; then
        echo "Build system: $(. /etc/os-release && echo "$PRETTY_NAME"), $(ldd --version | head -1)"
        echo "Dynamic system libraries: glibc, libstdc++/libgcc_s, zlib, libEGL, libasound, libpulse, fontconfig, freetype;"
        echo "bundled next to libmpv: libva.so.2 and libva-drm.so.2 (MIT, built from the pinned source; RUNPATH \$ORIGIN)."
    else
        echo "Build system: macOS $(sw_vers -productVersion), SDK $(xcrun --show-sdk-version), MACOSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET"
        echo "Dynamic system libraries: macOS frameworks and /usr/lib (libSystem, libc++, libz, libiconv, Swift runtime)."
    fi
    echo "meson $(meson --version), $(cmake --version | head -1)"
} > "$PKG/TOOLCHAIN.txt"
cat > "$PKG/README.txt" <<EOF
videoSport libmpv ($PLAT) - own LGPL build of mpv ${MPV_COMMIT:0:10} (v0.42.0-94, same code as the Windows
libmpv-2.dll), built by the videosport-libmpv-unix.yml workflow of
https://github.com/juliobrzezinski-svg/mpv-winbuild-cmake (branch videosport-lgpl, directory videosport-libmpv-unix/).
Licence: GNU LGPL version 2.1 or later (mpv with -Dgpl=false; FFmpeg ${FFMPEG_COMMIT:0:9} built without
--enable-gpl/--enable-version3/--enable-nonfree). Statically linked third-party libraries and their licences:
licenses/. Build options: mpv-configuration.txt. Toolchain: TOOLCHAIN.txt.
libmpv must stay a separate, replaceable shared library. The complete corresponding source (each component at the
exact commit used, plus the recipe) is published as assets of the same GitHub Release; see SOURCES.md there.
EOF
endlog

log "render test (built only; the workflow runs it)"
mkdir -p "$OUT/test"
if [[ "$OSID" == linux ]]; then
    cc -O1 "$HERE/render_test.c" -I"$PKG/include" -L"$PKG/lib" -lmpv -lEGL -o "$OUT/test/render_test"
else
    cc -O1 "$HERE/render_test.c" -I"$PKG/include" -L"$PKG/lib" -lmpv -framework OpenGL \
        -Wl,-rpath,"$PKG/lib" -o "$OUT/test/render_test"
fi
endlog

log "sources"
REV=$(git -C "$RECIPE_ROOT" rev-parse --short=12 HEAD)
git -C "$RECIPE_ROOT" archive --format=tar --prefix="videosport-libmpv-unix-recipe-$REV/" HEAD videosport-libmpv-unix \
    .github/workflows/videosport-libmpv-unix.yml | gzip -9n > "$OUT/sources/src-recipe-videosport-libmpv-unix-$REV.tar.gz"
echo "recipe $(git -C "$RECIPE_ROOT" rev-parse HEAD)" > "$OUT/sources/recipe-commit.txt"
endlog

[[ $fail == 0 ]] || { echo "SOME PACKAGE CHECKS FAILED"; exit 1; }
echo "done: $PKG"
