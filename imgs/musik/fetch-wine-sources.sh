#!/usr/bin/env bash
set -Eeuo pipefail

# Download every Wine source input needed by build-wine-9.21-yabridge-v9.sh.
# Run this on the host, from the Podman/Quadlet build-context directory.
# Existing files are reused. Set FORCE=1 to download fresh copies.

WINE_VERSION="${WINE_VERSION:-9.21}"
DEST_DIR="${1:-build/wine-sources}"
FORCE="${FORCE:-0}"

WINE_SOURCE_NAME="wine-${WINE_VERSION}.tar.xz"
WINE_STAGING_NAME="wine-staging-v${WINE_VERSION}.tar.gz"
PATCH_1_COMMIT="fd59962827a715d321f91c9bdb43f3e61f9ebbcb"
PATCH_2_COMMIT="c9519f68ea04915a60704534ab3afec5ec1b8fd7"
PATCH_1_NAME="${PATCH_1_COMMIT}.patch"
PATCH_2_NAME="${PATCH_2_COMMIT}.patch"
LEGACY_PATCH_1_NAME="fd59962827a715d321f91c9bdb43f3e61f9ebbc.patch"

WINE_SOURCE_URL="https://dl.winehq.org/wine/source/9.x/${WINE_SOURCE_NAME}"
WINE_STAGING_URL="https://github.com/wine-staging/wine-staging/archive/refs/tags/v${WINE_VERSION}.tar.gz"
PATCH_1_URL="https://github.com/wine-mirror/wine/commit/${PATCH_1_COMMIT}.patch"
PATCH_2_URL="https://github.com/wine-mirror/wine/commit/${PATCH_2_COMMIT}.patch"

log() {
    printf '\n==> %s\n' "$*" >&2
}

die() {
    printf '\nERROR: %s\n' "$*" >&2
    exit 1
}

on_error() {
    local exit_code=$?
    printf '\nERROR: fetch-wine-9.21-sources.sh failed at line %s.\n' \
        "${BASH_LINENO[0]:-unknown}" >&2
    exit "$exit_code"
}
trap on_error ERR

case "$FORCE" in
    0|1) ;;
    *) die "FORCE must be either 0 or 1." ;;
esac

for command_name in curl tar grep awk sha256sum mktemp; do
    command -v "$command_name" >/dev/null 2>&1 ||
        die "Required command not found: $command_name"
done

mkdir -p "$DEST_DIR"
DEST_DIR="$(cd "$DEST_DIR" && pwd -P)"

# v1 accidentally used a 39-character abbreviated SHA in the filename. GitHub
# still returned the correct full commit. Reuse that already-downloaded patch
# when its mbox header identifies the real 40-character commit.
legacy_patch_1="${DEST_DIR}/${LEGACY_PATCH_1_NAME}"
correct_patch_1="${DEST_DIR}/${PATCH_1_NAME}"
if [[ ! -e "$correct_patch_1" && -f "$legacy_patch_1" ]] &&
   grep -q "^From ${PATCH_1_COMMIT} " "$legacy_patch_1"; then
    log "Renaming previously downloaded first patch to its full commit SHA"
    mv -- "$legacy_patch_1" "$correct_patch_1"
fi

cleanup_files=()
cleanup() {
    if ((${#cleanup_files[@]})); then
        rm -f -- "${cleanup_files[@]}"
    fi
}
trap cleanup EXIT

download_file() {
    local url="$1"
    local destination="$2"
    local temporary

    if [[ "$FORCE" == "0" && -s "$destination" ]]; then
        log "Using existing $(basename "$destination")"
        return
    fi

    temporary="$(mktemp "${destination}.download.XXXXXX")"
    cleanup_files+=("$temporary")

    log "Downloading $(basename "$destination")"
    curl \
        --fail \
        --location \
        --retry 5 \
        --retry-all-errors \
        --connect-timeout 30 \
        --output "$temporary" \
        "$url"

    [[ -s "$temporary" ]] || die "Downloaded an empty file from $url"
    mv -f "$temporary" "$destination"
}

WINE_SOURCE_FILE="${DEST_DIR}/${WINE_SOURCE_NAME}"
WINE_STAGING_FILE="${DEST_DIR}/${WINE_STAGING_NAME}"
PATCH_1_FILE="${DEST_DIR}/${PATCH_1_NAME}"
PATCH_2_FILE="${DEST_DIR}/${PATCH_2_NAME}"

download_file "$WINE_SOURCE_URL" "$WINE_SOURCE_FILE"
download_file "$WINE_STAGING_URL" "$WINE_STAGING_FILE"
download_file "$PATCH_1_URL" "$PATCH_1_FILE"
download_file "$PATCH_2_URL" "$PATCH_2_FILE"

log "Validating downloaded source inputs"

tar -tf "$WINE_SOURCE_FILE" "wine-${WINE_VERSION}/configure" >/dev/null ||
    die "${WINE_SOURCE_NAME} is not the expected Wine ${WINE_VERSION} source archive. Rerun with FORCE=1."

tar -tzf "$WINE_STAGING_FILE" | awk '
    /\/staging\/patchinstall[.]py$/ { found = 1 }
    END { exit !found }
' || die "${WINE_STAGING_NAME} is not the expected Wine Staging archive. Rerun with FORCE=1."

validate_patch() {
    local patch_file="$1"
    local commit="$2"
    local expected_path="$3"

    [[ -s "$patch_file" ]] || die "Patch is empty: $patch_file"
    grep -q "^From ${commit} " "$patch_file" ||
        die "$(basename "$patch_file") is not commit ${commit}. Rerun with FORCE=1."
    grep -q "^diff --git a/${expected_path} b/${expected_path}$" "$patch_file" ||
        die "$(basename "$patch_file") does not modify ${expected_path}. Rerun with FORCE=1."
}

validate_patch "$PATCH_1_FILE" "$PATCH_1_COMMIT" 'dlls/ntdll/loader.c'
validate_patch "$PATCH_2_FILE" "$PATCH_2_COMMIT" 'tools/winebuild/import.c'

log "Writing SHA256SUMS"
(
    cd "$DEST_DIR"
    sha256sum \
        "$WINE_SOURCE_NAME" \
        "$WINE_STAGING_NAME" \
        "$PATCH_1_NAME" \
        "$PATCH_2_NAME" \
        > SHA256SUMS
    sha256sum --check --strict SHA256SUMS
)

cat >&2 <<RESULT

All Wine source inputs are stored locally in:
  ${DEST_DIR}

No file will be downloaded again unless it is missing or you run:
  FORCE=1 $0 ${DEST_DIR}
RESULT
