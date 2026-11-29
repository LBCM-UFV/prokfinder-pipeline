#!/usr/bin/env bash
#
# make-lockfiles.sh - solves docker/env-*.yml and writes the explicit lockfiles that the Dockerfile installs
#
# Usage: docker/make-lockfiles.sh [-h] [<environment> ...]
#
# For each docker/env-<name>.yml, a micromamba container (the same image the Dockerfile starts from) solves the
# environment and writes docker/lock/<name>.linux-64.lock (micromamba env export --explicit --md5: exact package
# URLs, so every build of the image installs the same files). Run it again, and commit the lockfiles, after changing a
# version in an env-*.yml. Without arguments every environment is solved; with names (prokfinder, checkm2, busco,
# gtdbtk) only those are, so the other lockfiles keep their packages. Needs docker and internet; takes a few minutes.

set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    awk 'NR >= 3 && /^#/ { sub(/^# ?/, ""); print; next } NR > 3 { exit }' "${BASH_SOURCE[0]}"
    exit 0
fi

command -v docker >/dev/null 2>&1 || { echo "ERROR: docker was not found in the PATH." >&2; exit 1; }

MICROMAMBA_IMAGE="mambaorg/micromamba:1.5.10"
DOCKER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCK_DIR="${DOCKER_DIR}/lock"
mkdir -p "${LOCK_DIR}"

ENV_FILES=()
if [[ $# -eq 0 ]]; then
    ENV_FILES=("${DOCKER_DIR}"/env-*.yml)
else
    for ENV_NAME in "$@"; do
        [[ -f "${DOCKER_DIR}/env-${ENV_NAME}.yml" ]] \
            || { echo "ERROR: no docker/env-${ENV_NAME}.yml. Use -h to see the usage." >&2; exit 1; }
        ENV_FILES+=("${DOCKER_DIR}/env-${ENV_NAME}.yml")
    done
fi

for ENV_FILE in "${ENV_FILES[@]}"; do
    ENV_NAME="$(basename "${ENV_FILE}" .yml)"
    ENV_NAME="${ENV_NAME#env-}"
    LOCK_FILE="${LOCK_DIR}/${ENV_NAME}.linux-64.lock"
    echo "Solving ${ENV_NAME} ..."
    TEMP_LOCK="$(mktemp)"
    docker run --rm --platform linux/amd64 -v "${ENV_FILE}:/tmp/env.yml:ro" "${MICROMAMBA_IMAGE}" bash -c \
        'micromamba create -y -q -n lock -f /tmp/env.yml >&2 && micromamba env export -n lock --explicit --md5' \
        > "${TEMP_LOCK}"
    {
        echo "# Lockfile of docker/env-${ENV_NAME}.yml (docker/make-lockfiles.sh, ${MICROMAMBA_IMAGE}); do not edit by hand"
        cat "${TEMP_LOCK}"
    } > "${LOCK_FILE}"
    rm -f "${TEMP_LOCK}"
    echo "  wrote ${LOCK_FILE} ($(awk '/^https/ { n++ } END { print n + 0 }' "${LOCK_FILE}") packages)"
done
