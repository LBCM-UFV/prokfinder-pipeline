#!/usr/bin/env bash
#
# prokfinder-singularity.sh - runs Prokfinder from its image with Singularity or Apptainer, with the same command line
# as main-prokfinder.sh:
#
#     docker/prokfinder-singularity.sh --image ~/containers/prokfinder.sif setup
#     docker/prokfinder-singularity.sh --image docker://jprocha2005/prokfinder:latest search-genomes -T 45:80
#
# The first arguments, before the Prokfinder sub-command, can be:
#   --image <sif|docker://...>   the image (default: docker://jprocha2005/prokfinder:latest, converted at every use:
#                                better to run "singularity pull prokfinder.sif docker://jprocha2005/prokfinder:latest")
#   --engine singularity|apptainer   the program (default: singularity if it exists, otherwise apptainer)
#
# Folders bound in the container (at the same paths, so every path of the command line keeps working): the current
# folder, the reference databases folder (--refdb-dir, or $HOME/prokfinder-refdb), the folder of -o/--output-dir, and the
# folders of CHECKM2DB and GTDBTK_DATA_PATH when they are set. The environment of the host (NCBI_API_KEY, CHECKM2DB...)
# is passed by Singularity itself. On a cluster where the program is a module, "module load" is tried when it is not in
# the PATH (module name: PROKFINDER_ENGINE_MODULE, default: the name of the program).

set -euo pipefail

IMAGE="docker://jprocha2005/prokfinder:latest"
ENGINE=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --image)  [[ $# -ge 2 ]] || { echo "ERROR: --image needs a value." >&2; exit 1; }
                  IMAGE="$2"; shift 2 ;;
        --engine) [[ $# -ge 2 ]] || { echo "ERROR: --engine needs a value." >&2; exit 1; }
                  ENGINE="$2"; shift 2 ;;
        *)        break ;;
    esac
done

# The program: chosen, or the first one found (a module is loaded when the cluster has one)
load_module_for() {
    local NAME="$1" FILE
    if ! type module >/dev/null 2>&1; then
        for FILE in /etc/profile.d/modules.sh /etc/profile.d/lmod.sh /usr/share/lmod/lmod/init/bash; do
            # shellcheck disable=SC1090
            if [[ -r "${FILE}" ]]; then source "${FILE}"; break; fi
        done
    fi
    if type module >/dev/null 2>&1; then
        module load "${PROKFINDER_ENGINE_MODULE:-${NAME}}" >/dev/null 2>&1 || true
    fi
}
if [[ -z "${ENGINE}" ]]; then
    for CANDIDATE in singularity apptainer; do
        command -v "${CANDIDATE}" >/dev/null 2>&1 && { ENGINE="${CANDIDATE}"; break; }
    done
    ENGINE="${ENGINE:-singularity}"
fi
case "${ENGINE}" in
    singularity|apptainer) ;;
    *) echo "ERROR: --engine must be singularity or apptainer (got '${ENGINE}')." >&2; exit 1 ;;
esac
command -v "${ENGINE}" >/dev/null 2>&1 || load_module_for "${ENGINE}"
command -v "${ENGINE}" >/dev/null 2>&1 \
    || { echo "ERROR: ${ENGINE} was not found. Load its module (e.g., module load ${ENGINE}) or install it." >&2; exit 1; }
if [[ "${IMAGE}" != *://* && ! -f "${IMAGE}" ]]; then
    echo "ERROR: image not found: ${IMAGE}. Create it with: ${ENGINE} pull prokfinder.sif docker://jprocha2005/prokfinder:latest" >&2
    exit 1
fi

# Prints the absolute path of a file or folder (it does not need to exist)
abs_path() {
    case "$1" in
        /*) echo "$1" ;;
        *)  echo "${PWD}/$1" ;;
    esac
}

REFDB=""
RESULTS=""
ARGS=("$@")
for (( I = 0; I < ${#ARGS[@]}; I++ )); do
    case "${ARGS[$I]}" in
        --refdb-dir)     REFDB="${ARGS[$((I + 1))]:-}" ;;
        --refdb-dir=*)   REFDB="${ARGS[$I]#*=}" ;;
        -o|--output-dir) RESULTS="${ARGS[$((I + 1))]:-}" ;;
        --output-dir=*)  RESULTS="${ARGS[$I]#*=}" ;;
    esac
done

BINDS=("${PWD}")
if [[ -n "${REFDB}" ]]; then
    REFDB="$(abs_path "${REFDB}")"
    mkdir -p "${REFDB}"
    BINDS+=("${REFDB}")
else
    mkdir -p "${HOME}/prokfinder-refdb"
    BINDS+=("${HOME}/prokfinder-refdb")
fi
if [[ -n "${RESULTS}" ]]; then
    RESULTS="$(abs_path "${RESULTS}")"
    if [[ "${RESULTS}" != "${PWD}"/* ]]; then
        mkdir -p "${RESULTS}"
        BINDS+=("${RESULTS}")
    fi
fi
[[ -z "${CHECKM2DB:-}" ]] || BINDS+=("$(dirname "$(abs_path "${CHECKM2DB}")")")
[[ -z "${GTDBTK_DATA_PATH:-}" ]] || BINDS+=("$(abs_path "${GTDBTK_DATA_PATH}")")

BIND_ARG="$(IFS=','; echo "${BINDS[*]}")"

# The UFV cluster defines SINGULARITY_HOME, which breaks the default home of the container
unset SINGULARITY_HOME APPTAINER_HOME

exec "${ENGINE}" exec --bind "${BIND_ARG}" --pwd "${PWD}" "${IMAGE}" prokfinder "$@"
