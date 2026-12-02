#!/usr/bin/env bash
set -Eeuo pipefail

# Build and install official Wine Staging 9.21 for yabridge.
# Script revision: 2026-07-12-v9-full-upstream-sha
#
# Target:
#   Ubuntu 26.04 amd64 container
#
# Result:
#   /opt/wine-staging-9.21   real installation
#   /opt/wine-9.21           stable symlink
#
# By default this creates a traditional shared WoW64 installation containing
# both the 64-bit and 32-bit Wine sides. Set ENABLE_32BIT=0 only when every
# Windows plugin you use is 64-bit.
#
# This script intentionally does NOT use `apt-get build-dep wine`. Ubuntu
# 26.04's Wine source package can temporarily have build dependencies that no
# longer match the binary archive, which makes APT's generated builddeps:wine
# package impossible to install.

WINE_VERSION="${WINE_VERSION:-9.21}"
INSTALL_PREFIX="${INSTALL_PREFIX:-/opt/wine-staging-${WINE_VERSION}}"
LINK_PREFIX="${LINK_PREFIX:-/opt/wine-${WINE_VERSION}}"
BUILD_ROOT="${BUILD_ROOT:-/tmp/build-wine-${WINE_VERSION}}"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '2')}"
ENABLE_32BIT="${ENABLE_32BIT:-1}"
KEEP_BUILD="${KEEP_BUILD:-0}"

# Ubuntu 26.04 uses GCC 15 by default. GCC 15 defaults C compilation to
# GNU C23, where bool/true/false are language keywords. Wine 9.21 predates
# that change and uses bool as an identifier, so force the language dialect
# Wine 9.21 was designed for. Apply the same dialect to native and MinGW PE
# compilation to avoid later C23-only failures elsewhere in the source tree.
WINE_CFLAGS="${WINE_CFLAGS:--O2 -g -std=gnu17}"
WINE_CXXFLAGS="${WINE_CXXFLAGS:--O2 -g -std=gnu++17}"

# Every Wine source input is supplied by the Containerfile from the local
# build context. This script performs no Wine/Wine-Staging/patch downloads.
SOURCE_DIR="${SOURCE_DIR:-/usr/local/src/wine-sources}"
WINE_SOURCE_ARCHIVE="${SOURCE_DIR}/wine-${WINE_VERSION}.tar.xz"
WINE_STAGING_ARCHIVE="${SOURCE_DIR}/wine-staging-v${WINE_VERSION}.tar.gz"
SOURCE_CHECKSUM_FILE="${SOURCE_DIR}/SHA256SUMS"

# Wine versions older than 10.2 need these two upstream Wine commits when
# built with binutils 2.44 or newer.
BINUTILS_PATCH_1_COMMIT="fd59962827a715d321f91c9bdb43f3e61f9ebbcb"
BINUTILS_PATCH_2_COMMIT="c9519f68ea04915a60704534ab3afec5ec1b8fd7"
PATCH_1_FILE="${SOURCE_DIR}/${BINUTILS_PATCH_1_COMMIT}.patch"
PATCH_2_FILE="${SOURCE_DIR}/${BINUTILS_PATCH_2_COMMIT}.patch"

log() {
    printf '\n==> %s\n' "$*" >&2
}

warn() {
    printf '\nWARNING: %s\n' "$*" >&2
}

die() {
    printf '\nERROR: %s\n' "$*" >&2
    exit 1
}

on_error() {
    local exit_code=$?
    printf '\nERROR: build-wine.sh failed at line %s.\n' \
        "${BASH_LINENO[0]:-unknown}" >&2
    exit "$exit_code"
}
trap on_error ERR

log "build-wine script revision: 2026-07-12-v9-full-upstream-sha"

[[ "$EUID" -eq 0 ]] ||
    die "Run this script as root. Containerfile RUN commands are root by default."

command -v dpkg >/dev/null 2>&1 ||
    die "This script requires an Ubuntu/Debian base image."

[[ "$(dpkg --print-architecture)" == "amd64" ]] ||
    die "This script currently supports only amd64 containers."

case "$ENABLE_32BIT" in
    0|1) ;;
    *) die "ENABLE_32BIT must be either 0 or 1." ;;
esac

if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release

    if [[ "${ID:-}" != "ubuntu" || "${VERSION_ID:-}" != "26.04" ]]; then
        warn "Designed for Ubuntu 26.04; detected ${PRETTY_NAME:-unknown distribution}."
    fi
fi

export DEBIAN_FRONTEND=noninteractive

if [[ "$ENABLE_32BIT" == "1" ]]; then
    log "Enabling Ubuntu's i386 architecture"
    dpkg --add-architecture i386
fi

log "Updating APT package indexes"
apt-get update

# Tools required to patch and compile the official Wine source. The MinGW
# cross-compilers let Wine build PE-format DLLs instead of relying entirely on
# Unix-format fallback modules.
build_packages=(
    autoconf
    automake
    autopoint
    bison
    build-essential
    ca-certificates
    flex
    g++
    gcc
    gettext
    libtool
    make
    nasm
    patch
    pkg-config
    python3
    xz-utils
    gcc-mingw-w64-i686
    gcc-mingw-w64-x86-64
    g++-mingw-w64-i686
    g++-mingw-w64-x86-64
)

if [[ "$ENABLE_32BIT" == "1" ]]; then
    build_packages+=(
        gcc-multilib
        g++-multilib
        libc6-dev-i386
    )
fi

log "Installing compiler and source-build tools"
apt-get install -y --no-install-recommends "${build_packages[@]}"

log "Host compiler: $(gcc --version | head -n 1)"
log "Wine C flags: ${WINE_CFLAGS}"
log "Wine C++ flags: ${WINE_CXXFLAGS}"

# These are the development libraries relevant to yabridge plugin hosting:
# X11 GUI embedding, fonts, audio, networking/TLS, OpenGL/Vulkan rendering,
# image resources, XML manifests, and colour management.
#
# They are deliberately explicit. Optional Wine facilities unrelated to audio
# plugins (scanner, camera, smartcard, CAPI/ISDN, ODBC, OpenCL, etc.) are not
# pulled into this container build.
multiarch_dev_packages=(
    libasound2-dev
    libdbus-1-dev
    libfontconfig-dev
    libfreetype-dev
    libgl-dev
    libgnutls28-dev
    libjpeg-turbo8-dev
    liblcms2-dev
    libpng-dev
    libpulse-dev
    libtiff-dev
    libvulkan-dev
    libx11-dev
    libxcomposite-dev
    libxcursor-dev
    libxext-dev
    libxfixes-dev
    libxi-dev
    libxinerama-dev
    libxrandr-dev
    libxrender-dev
    libxxf86vm-dev
    libxml2-dev
    libxslt1-dev
    zlib1g-dev
)

native_dev_packages=()
foreign_dev_packages=()

for package in "${multiarch_dev_packages[@]}"; do
    native_dev_packages+=("${package}:amd64")

    if [[ "$ENABLE_32BIT" == "1" ]]; then
        foreign_dev_packages+=("${package}:i386")
    fi
done

log "Installing 64-bit Wine libraries needed by yabridge"
apt-get install -y --no-install-recommends "${native_dev_packages[@]}"

if [[ "$ENABLE_32BIT" == "1" ]]; then
    log "Installing matching 32-bit Wine libraries"
    apt-get install -y --no-install-recommends "${foreign_dev_packages[@]}"
fi

# These improve compatibility but are not required for yabridge itself. Install
# them when available; do not abort the entire build merely because one is
# absent or temporarily uninstallable in Ubuntu's archive.
optional_multiarch_packages=(
    libcups2-dev
    libglu1-mesa-dev
    libgphoto2-dev
    libgstreamer1.0-dev
    libgstreamer-plugins-base1.0-dev
    libkrb5-dev
    libldap-dev
    libopenal-dev
    libpcap0.8-dev
    libpcsclite-dev
    libsdl2-dev
    libudev-dev
    libusb-1.0-0-dev
    libv4l-dev
    libxkbfile-dev
    libxmu-dev
)

install_optional_package() {
    local package="$1"
    local architecture="$2"

    if apt-cache show "${package}:${architecture}" >/dev/null 2>&1; then
        if ! apt-get install -y --no-install-recommends \
            "${package}:${architecture}"; then
            warn "Skipping optional package ${package}:${architecture}."
        fi
    fi
}

log "Installing optional compatibility libraries when available"
for package in "${optional_multiarch_packages[@]}"; do
    install_optional_package "$package" amd64

    if [[ "$ENABLE_32BIT" == "1" ]]; then
        install_optional_package "$package" i386
    fi
done

log "Validating locally supplied Wine source inputs"

required_source_files=(
    "$WINE_SOURCE_ARCHIVE"
    "$WINE_STAGING_ARCHIVE"
    "$PATCH_1_FILE"
    "$PATCH_2_FILE"
    "$SOURCE_CHECKSUM_FILE"
)

for source_file in "${required_source_files[@]}"; do
    [[ -f "$source_file" ]] || die "Missing local source input: $source_file"
done

# Verify exactly the files listed by the host-side fetch script. Running from
# SOURCE_DIR makes the checksum file portable regardless of Containerfile path.
(
    cd "$SOURCE_DIR"
    sha256sum --check --strict SHA256SUMS
)

# Reject HTML/error responses and malformed archives before deleting any old
# build tree or beginning a long compilation.
tar -tf "$WINE_SOURCE_ARCHIVE" "wine-${WINE_VERSION}/configure" >/dev/null ||
    die "The local Wine archive does not contain wine-${WINE_VERSION}/configure."

tar -tzf "$WINE_STAGING_ARCHIVE" | awk '
    /\/staging\/patchinstall[.]py$/ { found = 1 }
    END { exit !found }
' || die "The local Wine Staging archive does not contain staging/patchinstall.py."

log "Extracting locally supplied Wine ${WINE_VERSION} source"
rm -rf "$BUILD_ROOT"
mkdir -p "$BUILD_ROOT"

tar -xf "$WINE_SOURCE_ARCHIVE" -C "$BUILD_ROOT"

SRC_DIR="$BUILD_ROOT/wine-${WINE_VERSION}"
STAGING_EXTRACT_DIR="$BUILD_ROOT/wine-staging-extract"
BUILD64_DIR="$BUILD_ROOT/build64"
BUILD32_DIR="$BUILD_ROOT/build32"

[[ -x "$SRC_DIR/configure" ]] ||
    die "The Wine source archive did not extract as expected."

log "Extracting locally supplied official Wine Staging v${WINE_VERSION} patchset"
mkdir -p "$STAGING_EXTRACT_DIR"
tar -xzf "$WINE_STAGING_ARCHIVE" -C "$STAGING_EXTRACT_DIR"

PATCHINSTALL_FILE="$(find "$STAGING_EXTRACT_DIR" \
    -type f -path '*/staging/patchinstall.py' -print -quit)"
[[ -n "$PATCHINSTALL_FILE" ]] ||
    die "Could not locate staging/patchinstall.py after extracting Wine Staging."
STAGING_DIR="$(dirname "$(dirname "$PATCHINSTALL_FILE")")"

log "Applying locally supplied official upstream Wine fixes for binutils 2.44+"

[[ -f "$PATCH_1_FILE" ]] ||
    die "Missing local patch: $PATCH_1_FILE"
[[ -f "$PATCH_2_FILE" ]] ||
    die "Missing local patch: $PATCH_2_FILE"

# Generated Git patches begin with an mbox-style From line. Reject HTML,
# JSON, anti-bot pages, empty files, and unrelated diffs before applying them.
for patch_file in "$PATCH_1_FILE" "$PATCH_2_FILE"; do
    [[ -s "$patch_file" ]] || die "Local patch is empty: $patch_file"
    grep -q '^From [0-9a-f]\{40\} ' "$patch_file" || {
        printf '\nLocal file was not a Git patch. First lines:\n' >&2
        sed -n '1,12p' "$patch_file" >&2 || true
        die "Invalid local patch: $patch_file"
    }
    grep -q '^diff --git ' "$patch_file" ||
        die "Local patch contains no Git diff: $patch_file"
done

# Verify both the upstream commit identity and the expected code changes. This
# is more robust than hashing GitHub's generated email headers while still
# preventing an unexpected document or unrelated patch from being applied.
grep -q "^From ${BINUTILS_PATCH_1_COMMIT} " "$PATCH_1_FILE" ||
    die "The first patch is not upstream commit ${BINUTILS_PATCH_1_COMMIT}."
grep -q '^diff --git a/dlls/ntdll/loader.c b/dlls/ntdll/loader.c$' "$PATCH_1_FILE" ||
    die "The first patch does not modify dlls/ntdll/loader.c as expected."
grep -q '^[-][[:space:]]*DWORD id;$' "$PATCH_1_FILE" ||
    die "The first patch is missing the expected DWORD-id removal."
grep -q '^[+][[:space:]]*INT_PTR id;$' "$PATCH_1_FILE" ||
    die "The first patch is missing the expected INT_PTR-id addition."

grep -q "^From ${BINUTILS_PATCH_2_COMMIT} " "$PATCH_2_FILE" ||
    die "The second patch is not upstream commit ${BINUTILS_PATCH_2_COMMIT}."
grep -q '^diff --git a/tools/winebuild/import.c b/tools/winebuild/import.c$' "$PATCH_2_FILE" ||
    die "The second patch does not modify tools/winebuild/import.c as expected."
grep -q '^+[[:space:]]*static void output_import_section' "$PATCH_2_FILE" ||
    die "The second patch is missing output_import_section()."
grep -q '\.data\$didat' "$PATCH_2_FILE" ||
    die "The second patch is missing the delay-import data section fix."

patch --directory="$SRC_DIR" --strip=1 --forward --dry-run < "$PATCH_1_FILE"
patch --directory="$SRC_DIR" --strip=1 --forward < "$PATCH_1_FILE"

patch --directory="$SRC_DIR" --strip=1 --forward --dry-run < "$PATCH_2_FILE"
patch --directory="$SRC_DIR" --strip=1 --forward < "$PATCH_2_FILE"

log "Applying all locally supplied official Wine Staging ${WINE_VERSION} patches"
python3 "$PATCHINSTALL_FILE" \
    DESTDIR="$SRC_DIR" \
    --all

mkdir -p "$BUILD64_DIR"

if [[ "$ENABLE_32BIT" == "1" ]]; then
    mkdir -p "$BUILD32_DIR"
fi

rm -rf "$INSTALL_PREFIX"

# Yabridge embeds plugin editors through X11/XWayland. This dedicated Wine
# build therefore disables Wine's native Wayland driver and explicitly requires
# the components that matter most for plugin GUIs.
common_configure_options=(
    "--prefix=${INSTALL_PREFIX}"
    "--disable-tests"
    "--without-wayland"
    "--with-alsa"
    "--with-fontconfig"
    "--with-freetype"
    "--with-gnutls"
    "--with-opengl"
    "--with-pulse"
    "--with-vulkan"
)

log "Configuring 64-bit Wine"
(
    cd "$BUILD64_DIR"

    env \
        CC="${CC:-gcc}" \
        CXX="${CXX:-g++}" \
        CFLAGS="$WINE_CFLAGS" \
        CXXFLAGS="$WINE_CXXFLAGS" \
        x86_64_CFLAGS="$WINE_CFLAGS" \
        x86_64_CXXFLAGS="$WINE_CXXFLAGS" \
        i386_CFLAGS="$WINE_CFLAGS" \
        i386_CXXFLAGS="$WINE_CXXFLAGS" \
        "$SRC_DIR/configure" \
            "${common_configure_options[@]}" \
            --enable-win64
)

grep -q -- '-std=gnu17' "$BUILD64_DIR/Makefile" ||
    die "The 64-bit Wine Makefile does not contain -std=gnu17."

log "Building 64-bit Wine with ${JOBS} parallel jobs"
make -C "$BUILD64_DIR" -j"$JOBS"

if [[ "$ENABLE_32BIT" == "1" ]]; then
    log "Configuring the 32-bit side of the shared WoW64 build"
    (
        cd "$BUILD32_DIR"

        env \
            CC="${CC:-gcc} -m32" \
            CXX="${CXX:-g++} -m32" \
            CFLAGS="$WINE_CFLAGS" \
            CXXFLAGS="$WINE_CXXFLAGS" \
            x86_64_CFLAGS="$WINE_CFLAGS" \
            x86_64_CXXFLAGS="$WINE_CXXFLAGS" \
            i386_CFLAGS="$WINE_CFLAGS" \
            i386_CXXFLAGS="$WINE_CXXFLAGS" \
            PKG_CONFIG_PATH= \
            PKG_CONFIG_LIBDIR="/usr/lib/i386-linux-gnu/pkgconfig:/usr/lib32/pkgconfig:/usr/share/pkgconfig" \
            "$SRC_DIR/configure" \
                "${common_configure_options[@]}" \
                --build=i686-linux-gnu \
                --with-wine64="$BUILD64_DIR"
    )

    grep -q -- '-std=gnu17' "$BUILD32_DIR/Makefile" ||
        die "The 32-bit Wine Makefile does not contain -std=gnu17."

    log "Building 32-bit Wine with ${JOBS} parallel jobs"
    make -C "$BUILD32_DIR" -j"$JOBS"

    # In a traditional shared WoW64 installation, install both build trees into
    # the same prefix. Installing the 32-bit side first avoids its loader links
    # replacing the final 64-bit ones.
    log "Installing 32-bit Wine into ${INSTALL_PREFIX}"
    make -C "$BUILD32_DIR" install
fi

log "Installing 64-bit Wine into ${INSTALL_PREFIX}"
make -C "$BUILD64_DIR" install

ln -sfn "$INSTALL_PREFIX" "$LINK_PREFIX"

# The private Wine installation is normally found through PATH/WINELOADER.
# Register its Unix libraries too, so no LD_LIBRARY_PATH is required.
cat > "/etc/ld.so.conf.d/wine-${WINE_VERSION}.conf" <<LIBS
${INSTALL_PREFIX}/lib
${INSTALL_PREFIX}/lib64
LIBS

ldconfig

log "Verifying the installed Wine build"
installed_version="$("$LINK_PREFIX/bin/wine" --version)"
printf 'Installed: %s\n' "$installed_version"

[[ "$installed_version" == *"${WINE_VERSION}"* ]] ||
    die "Expected Wine ${WINE_VERSION}, got ${installed_version}."

# Wine Staging's patch installer changes the compiled Wine version string to
# include "(Staging)". The v9.21 `wine --patches` interface is not reliable as
# a noninteractive build-time verification command, so verify the installed
# staging identity directly without initializing a Wine prefix as root.
[[ "$installed_version" == *"(Staging)"* ]] ||
    die "Wine ${WINE_VERSION} installed, but its version string does not identify it as Wine Staging: ${installed_version}."

# Explicit command names are useful for diagnostics without replacing any
# distro-provided /usr/bin/wine installation.
ln -sfn "$LINK_PREFIX/bin/wine" /usr/local/bin/wine-yabridge
ln -sfn "$LINK_PREFIX/bin/wineserver" /usr/local/bin/wineserver-yabridge

if [[ "$KEEP_BUILD" != "1" ]]; then
    log "Removing Wine build sources"
    rm -rf "$BUILD_ROOT"
fi

rm -rf /var/lib/apt/lists/*

cat >&2 <<RESULT

Wine Staging ${WINE_VERSION} was built entirely from the locally supplied source bundle and installed successfully.

Set these in the Containerfile or musik.container environment:
  PATH=${LINK_PREFIX}/bin:\$PATH
  WINELOADER=${LINK_PREFIX}/bin/wine

After starting the rebuilt container as your normal user:
  wine --version
  wineserver -k || true
  yabridgectl sync --prune

Do not run wineboot in the Containerfile. Let your normal runtime user own and
initialize the Wine prefix.
RESULT
