# videoSport LGPL libmpv for Linux and macOS - pinned component versions.
# Where a component is also inside the Windows libmpv-2.dll, it uses THE SAME commit as release
# videosport-lgpl-543a8c2c59-20261116 (packages/*.cmake GIT_TAG; SOURCES.md of that release), so mpv, FFmpeg and
# the libraries are the same code on the three systems. Components only needed here are pinned to a release tag
# and its commit. Format: <NAME>_URL, <NAME>_REF (branch or tag the commit belongs to), <NAME>_COMMIT, <NAME>_LICENSE,
# <NAME>_OS (linux, macos or both).

MPV_URL=https://github.com/mpv-player/mpv.git
MPV_REF=refs/heads/master
MPV_COMMIT=543a8c2c59b9ea2f80e4992225b80a2b14b91346   # v0.42.0-94, same as Windows
MPV_LICENSE="LGPL-2.1-or-later (built with -Dgpl=false)"
MPV_OS=both

FFMPEG_URL=https://github.com/FFmpeg/FFmpeg.git
FFMPEG_REF=refs/heads/master
FFMPEG_COMMIT=4dbee3b24151e8d5449d7c2255c5a76ecbdea238   # N-128959-g4dbee3b24, same as Windows
FFMPEG_LICENSE="LGPL-2.1-or-later (built without --enable-gpl/--enable-version3/--enable-nonfree)"
FFMPEG_OS=both

# libplacebo with the submodules it needs (glad, jinja, markupsafe, fast_float; Vulkan-Headers only because its
# vulkan stubs include them), at the commits it pins.
LIBPLACEBO_URL=https://github.com/haasn/libplacebo.git
LIBPLACEBO_REF=refs/heads/master
LIBPLACEBO_COMMIT=e608e5b799b6515af2689fddbbed66ffae7b724c
LIBPLACEBO_LICENSE="LGPL-2.1-or-later (submodules: glad MIT, jinja/markupsafe BSD-3-Clause, fast_float Apache-2.0 OR BSL-1.0 OR MIT, Vulkan-Headers Apache-2.0 OR MIT: headers only, Vulkan itself disabled)"
LIBPLACEBO_OS=both
LIBPLACEBO_SUBMODULES="3rdparty/glad 3rdparty/jinja 3rdparty/markupsafe 3rdparty/fast_float 3rdparty/Vulkan-Headers"

LIBASS_URL=https://github.com/libass/libass.git
LIBASS_REF=refs/heads/master
LIBASS_COMMIT=21b5a54fceff49c126c201d4b51c6445287a5072
LIBASS_LICENSE="ISC"
LIBASS_OS=both

HARFBUZZ_URL=https://github.com/harfbuzz/harfbuzz.git
HARFBUZZ_REF=refs/heads/main
HARFBUZZ_COMMIT=5c815c315498fe2fd43174f7173dcab10b820bfa
HARFBUZZ_LICENSE="MIT-Modern-Variant"
HARFBUZZ_OS=both

FRIBIDI_URL=https://github.com/fribidi/fribidi.git
FRIBIDI_REF=refs/heads/master
FRIBIDI_COMMIT=15393e4937aa95bcf865d92143735746aeb654fa
FRIBIDI_LICENSE="LGPL-2.1-or-later"
FRIBIDI_OS=both

# macOS only: on Linux libass uses the system FreeType and Fontconfig (they must match the system's font setup).
FREETYPE_URL=https://github.com/freetype/freetype.git
FREETYPE_REF=refs/heads/master
FREETYPE_COMMIT=dbb00e529e69a2be629a9ef98498e4f9b188aab1
FREETYPE_LICENSE="FTL (dual FTL/GPL-2.0; used under FTL)"
FREETYPE_OS=macos

DAV1D_URL=https://code.videolan.org/videolan/dav1d.git
DAV1D_REF=refs/heads/master
DAV1D_COMMIT=9a03b544c0ad0edcf881441663b4f5492b819cde   # 1.5.4-69, same as Windows
DAV1D_LICENSE="BSD-2-Clause"
DAV1D_OS=both

LCMS2_URL=https://github.com/mm2/Little-CMS.git
LCMS2_REF=refs/heads/master
LCMS2_COMMIT=55c4c17b36a56d029fcd298b5aa4a97cfbe73f94
LCMS2_LICENSE="MIT"
LCMS2_OS=both

ZIMG_URL=https://github.com/sekrit-twc/zimg.git
ZIMG_REF=refs/heads/master
ZIMG_COMMIT=67e0603271c080e22c8429856dd4a8a56587e61e
ZIMG_LICENSE="WTFPL (submodule graphengine: WTFPL)"
ZIMG_OS=both
ZIMG_SUBMODULES="graphengine"

UCHARDET_URL=https://gitlab.freedesktop.org/uchardet/uchardet.git
UCHARDET_REF=refs/heads/master
UCHARDET_COMMIT=06029ec3340cdf6bf9a6a537dafb3f39eda0560e
UCHARDET_LICENSE="MPL-1.1 OR GPL-2.0-or-later OR LGPL-2.1-or-later (used under MPL-1.1)"
UCHARDET_OS=both

LIBJPEG_URL=https://github.com/libjpeg-turbo/libjpeg-turbo.git
LIBJPEG_REF=refs/heads/main
LIBJPEG_COMMIT=c699689da0f1dd3c9ecf84c3fbb8a4420e7c76d3
LIBJPEG_LICENSE="IJG AND BSD-3-Clause AND Zlib"
LIBJPEG_OS=both

# Linux only ---------------------------------------------------------------------------------------------------
NVCODEC_URL=https://github.com/FFmpeg/nv-codec-headers.git
NVCODEC_REF=refs/heads/master
NVCODEC_COMMIT=f2053071ea93137255b6dcf42e9b4c9e0965a44e   # same as Windows (headers only)
NVCODEC_LICENSE="MIT"
NVCODEC_OS=linux

# libva is shipped next to libmpv (shared, MIT) and looks for the system's VA-API drivers.
LIBVA_URL=https://github.com/intel/libva.git
LIBVA_REF=refs/tags/2.24.1
LIBVA_COMMIT=710eb465c6277ee2cac3e6948767b01eebe7e77a
LIBVA_LICENSE="MIT"
LIBVA_OS=linux

# libdrm and libdisplay-info: linked statically into libmpv (mpv's drm feature, needed by VAAPI in an LGPL build).
LIBDRM_URL=https://gitlab.freedesktop.org/mesa/drm.git
LIBDRM_REF=refs/tags/libdrm-2.4.129
LIBDRM_COMMIT=a8e5e10a873f67f557dc70e5407af4553f35edd9
LIBDRM_LICENSE="MIT"
LIBDRM_OS=linux

LIBDISPLAY_INFO_URL=https://gitlab.freedesktop.org/emersion/libdisplay-info.git
LIBDISPLAY_INFO_REF=refs/tags/0.4.0
LIBDISPLAY_INFO_COMMIT=c67a3e9bedb05ab61c7443704a1a107e76254595
LIBDISPLAY_INFO_LICENSE="MIT"
LIBDISPLAY_INFO_OS=linux
