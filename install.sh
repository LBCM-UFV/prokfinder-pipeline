#!/usr/bin/env bash
#
# install.sh - installs the "prokfinder" command in the PATH of the user
#
# Normal mode: a symbolic link <prefix>/bin/prokfinder -> <this repository>/main-prokfinder.sh (a "git pull" updates the
# tool). Container mode: a small wrapper in the same place that runs Prokfinder from its Docker or Singularity/Apptainer
# image (docker/prokfinder-docker.sh or docker/prokfinder-singularity.sh).
#
# Usage:
#   bash install.sh [--prefix <dir>] [--add-to-path] [--rc <file>]
#   bash install.sh --container docker|singularity|apptainer [--image <image>] [--prefix <dir>] [--add-to-path]
#   bash install.sh --uninstall [--prefix <dir>] [--rc <file>]

set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
MAIN_SCRIPT="${REPO_DIR}/main-prokfinder.sh"
# shellcheck source=lib/common.sh
source "${REPO_DIR}/lib/common.sh"

TOOL_NAME="prokfinder"
DEFAULT_DOCKER_IMAGE="jprocha2005/prokfinder:latest"
# First line of the wrappers written by this script: it is how a file is recognized as ours (never overwritten or
# removed otherwise)
WRAPPER_MARKER="# prokfinder-container-wrapper"
# Markers of the block written in the shell configuration file
BLOCK_BEGIN="# >>> prokfinder PATH >>>"
BLOCK_END="# <<< prokfinder PATH <<<"

PREFIX="${HOME}/.local"
RC_FILE=""
ADD_TO_PATH=0
UNINSTALL=0
CONTAINER_ENGINE=""
CONTAINER_IMAGE=""

usage() {
    cat << EOF
Usage: bash install.sh [options]

Installs the "${TOOL_NAME}" command: a link in <prefix>/bin to ${MAIN_SCRIPT}
(or, with --container, a wrapper that runs Prokfinder from a container image).
EOF
    pf_help_box "Options" << EOF
  -p, --prefix <dir>       Installation prefix; the command is <dir>/bin/${TOOL_NAME} (default: \$HOME/.local;
                           for all users: sudo bash install.sh --prefix /usr/local)
  -a, --add-to-path        When <prefix>/bin is not in the PATH, add it in the shell configuration file (a block
                           between markers; running it twice does not repeat the block)
  -r, --rc <file>          Shell configuration file to edit (default: ~/.bashrc, or ~/.zshrc for zsh)
  -c, --container <engine> Install a wrapper that runs the image with docker, singularity or apptainer instead of a link
  -i, --image <image>      Image of the wrapper: a Docker image name (default: ${DEFAULT_DOCKER_IMAGE}) or, with
                           singularity/apptainer, a .sif file or a docker:// address
  -u, --uninstall          Remove the link or wrapper and the PATH block (backup: <file>.bak-prokfinder)
  -h, --help               Show this help message
EOF
    cat << EOF

Examples:
  bash install.sh --add-to-path
  bash install.sh --container singularity --image ~/containers/prokfinder.sif
  bash install.sh --uninstall
EOF
}

install_error() {
    log "error" "$1" >&2
    echo "Use: bash install.sh -h" >&2
    exit 1
}

# Whether a path was created by this script: a symbolic link to a Prokfinder script, or a wrapper with the marker
is_ours() {
    local FILE="$1" FIRST_LINES=""
    if [[ -L "${FILE}" ]]; then
        [[ "$(readlink "${FILE}")" == */main-prokfinder.sh ]]
    elif [[ -f "${FILE}" ]]; then
        FIRST_LINES="$(awk 'NR <= 3' "${FILE}")"
        [[ "${FIRST_LINES}" == *"${WRAPPER_MARKER}"* ]]
    else
        return 1
    fi
}

in_path() {
    case ":${PATH}:" in
        *":$1:"*) return 0 ;;
        *)        return 1 ;;
    esac
}

has_block() {
    [[ -f "${RC_FILE}" ]] && grep -qF "${BLOCK_BEGIN}" "${RC_FILE}"
}

add_path_block() {
    local BIN_DIR="$1" BIN_DIR_RC="$1"
    if has_block; then
        log "message" "${RC_FILE} already has the ${TOOL_NAME} block."
        return 0
    fi
    # A folder inside HOME is written with $HOME (portable)
    [[ "${BIN_DIR}" != "${HOME}"/* ]] || BIN_DIR_RC="\$HOME${BIN_DIR#"${HOME}"}"
    cat >> "${RC_FILE}" << EOF

${BLOCK_BEGIN}
# Added by ${REPO_DIR}/install.sh (remove it with: bash install.sh --uninstall)
case ":\$PATH:" in
  *":${BIN_DIR_RC}:"*) ;;
  *) export PATH="${BIN_DIR_RC}:\$PATH" ;;
esac
${BLOCK_END}
EOF
    log "message" "Block added to ${RC_FILE}. Open a new terminal or run: source ${RC_FILE}"
}

remove_path_block() {
    if ! has_block; then
        log "message" "No ${TOOL_NAME} block found in ${RC_FILE}."
        return 0
    fi
    cp "${RC_FILE}" "${RC_FILE}.bak-prokfinder"
    # Deletes the lines between the markers (included) and the blank line just before them
    awk -v b="${BLOCK_BEGIN}" -v e="${BLOCK_END}" '
        $0 == b { if (n > 0 && out[n] == "") n--; skip = 1; next }
        skip    { if ($0 == e) skip = 0; next }
                { out[++n] = $0 }
        END     { for (i = 1; i <= n; i++) print out[i] }
    ' "${RC_FILE}.bak-prokfinder" > "${RC_FILE}"
    log "message" "Block removed from ${RC_FILE} (backup: ${RC_FILE}.bak-prokfinder)."
}

# Writes the wrapper <file> that runs the container script of the repository with the image
write_wrapper() {
    local DEST="$1" ENGINE="$2" IMAGE="$3" SCRIPT
    case "${ENGINE}" in
        docker) SCRIPT="${REPO_DIR}/docker/prokfinder-docker.sh" ;;
        *)      SCRIPT="${REPO_DIR}/docker/prokfinder-singularity.sh" ;;
    esac
    rm -f "${DEST}"
    {
        echo '#!/usr/bin/env bash'
        echo "${WRAPPER_MARKER}"
        echo "# Written by ${REPO_DIR}/install.sh (${ENGINE}): runs Prokfinder from the image. Remove it with: bash install.sh --uninstall"
        if [[ "${ENGINE}" == "docker" ]]; then
            printf 'exec %q --image %q "$@"\n' "${SCRIPT}" "${IMAGE}"
        else
            printf 'exec %q --engine %q --image %q "$@"\n' "${SCRIPT}" "${ENGINE}" "${IMAGE}"
        fi
    } > "${DEST}"
    chmod +x "${DEST}"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -p|--prefix)      [[ $# -ge 2 ]] || install_error "$1 needs a folder."
                          PREFIX="$2"; shift 2 ;;
        -a|--add-to-path) ADD_TO_PATH=1; shift ;;
        -r|--rc)          [[ $# -ge 2 ]] || install_error "$1 needs a file."
                          RC_FILE="$2"; shift 2 ;;
        -c|--container)   [[ $# -ge 2 ]] || install_error "$1 needs docker, singularity or apptainer."
                          CONTAINER_ENGINE="$2"; shift 2 ;;
        -i|--image)       [[ $# -ge 2 ]] || install_error "$1 needs an image."
                          CONTAINER_IMAGE="$2"; shift 2 ;;
        -u|--uninstall)   UNINSTALL=1; shift ;;
        -h|--help)        usage; exit 0 ;;
        *)                install_error "Unknown option: $1" ;;
    esac
done

PREFIX="${PREFIX%/}"
BIN_DIR="${PREFIX}/bin"
LINK="${BIN_DIR}/${TOOL_NAME}"
if [[ -z "${RC_FILE}" ]]; then
    case "$(basename "${SHELL:-bash}")" in
        zsh) RC_FILE="${HOME}/.zshrc" ;;
        *)   RC_FILE="${HOME}/.bashrc" ;;
    esac
fi

if [[ "${UNINSTALL}" -eq 1 ]]; then
    if [[ -e "${LINK}" || -L "${LINK}" ]]; then
        if is_ours "${LINK}"; then
            rm -f "${LINK}"
            log "message" "Removed: ${LINK}"
        else
            log "warning" "${LINK} was not created by this install.sh: not removed."
        fi
    else
        log "message" "Nothing to remove in ${LINK}."
    fi
    remove_path_block
    log "message" "Uninstall finished."
    exit 0
fi

mkdir -p "${BIN_DIR}" 2>/dev/null || install_error "Could not create ${BIN_DIR} (use another --prefix, or sudo)."
[[ -w "${BIN_DIR}" ]] || install_error "No permission to write in ${BIN_DIR} (use another --prefix, or sudo)."
if [[ ( -e "${LINK}" || -L "${LINK}" ) ]] && ! is_ours "${LINK}"; then
    install_error "${LINK} already exists and was not created by this install.sh. Remove it or use another --prefix."
fi

if [[ -n "${CONTAINER_ENGINE}" ]]; then
    case "${CONTAINER_ENGINE}" in
        docker)
            CONTAINER_IMAGE="${CONTAINER_IMAGE:-${DEFAULT_DOCKER_IMAGE}}" ;;
        singularity|apptainer)
            if [[ -z "${CONTAINER_IMAGE}" ]]; then
                CONTAINER_IMAGE="docker://${DEFAULT_DOCKER_IMAGE}"
                log "warning" "No --image: using ${CONTAINER_IMAGE} (the image is converted at every use)."
                log "warning" "Better: ${CONTAINER_ENGINE} pull prokfinder.sif ${CONTAINER_IMAGE} and install with --image /path/prokfinder.sif"
            elif [[ "${CONTAINER_IMAGE}" != *://* ]]; then
                CONTAINER_IMAGE="$(readlink -m "${CONTAINER_IMAGE}")"
                [[ -f "${CONTAINER_IMAGE}" ]] || log "warning" "Image not found (yet): ${CONTAINER_IMAGE}"
            fi ;;
        *)  install_error "Invalid --container engine '${CONTAINER_ENGINE}' (use docker, singularity or apptainer)." ;;
    esac
    command -v "${CONTAINER_ENGINE}" >/dev/null 2>&1 \
        || log "warning" "'${CONTAINER_ENGINE}' is not in the PATH now (on a cluster, load its module before using prokfinder)."
    write_wrapper "${LINK}" "${CONTAINER_ENGINE}" "${CONTAINER_IMAGE}"
    log "message" "Wrapper written: ${LINK} (${CONTAINER_ENGINE}, image: ${CONTAINER_IMAGE})"
else
    [[ -f "${MAIN_SCRIPT}" ]] || install_error "Main script not found: ${MAIN_SCRIPT}"
    chmod +x "${MAIN_SCRIPT}"
    rm -f "${LINK}"
    ln -s "${MAIN_SCRIPT}" "${LINK}"
    log "message" "Link created: ${LINK} -> ${MAIN_SCRIPT}"
fi

if in_path "${BIN_DIR}"; then
    RESOLVED="$(command -v "${TOOL_NAME}" 2>/dev/null || true)"
    if [[ -n "${RESOLVED}" && "${RESOLVED}" != "${LINK}" ]]; then
        log "warning" "Another '${TOOL_NAME}' comes first in the PATH: ${RESOLVED} (see: type -a ${TOOL_NAME})"
    fi
    log "message" "${BIN_DIR} is in the PATH. Test with: ${TOOL_NAME} -h"
elif [[ "${ADD_TO_PATH}" -eq 1 ]]; then
    add_path_block "${BIN_DIR}"
else
    log "warning" "${BIN_DIR} is not in the PATH. Run again with --add-to-path, or add this line to ${RC_FILE}:"
    log "warning" "  export PATH=\"${BIN_DIR}:\$PATH\""
fi
log "message" "If '${TOOL_NAME}' does not work in your terminal, run: type -a ${TOOL_NAME} (an alias or function has priority over the PATH)"
