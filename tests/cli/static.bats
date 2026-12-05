#!/usr/bin/env bats
#
# Static checks of the scripts: syntax, shellcheck, module headers, -h of every module and the catalog

setup() {
    load ../helpers/common
    pf_test_setup
}

bash_scripts() {
    printf '%s\n' "${PF_ROOT}/main-prokfinder.sh" "${PF_ROOT}/install.sh" "${PF_ROOT}/lib/common.sh" "${PF_ROOT}"/modules/*.sh "${PF_ROOT}"/docker/*.sh \
        "${PF_TESTS}/run-tests.sh" "${PF_TESTS}"/helpers/*.bash "${PF_TESTS}"/data/*.sh "${PF_TESTS}"/bin/fake-lib.bash \
        "${PF_TESTS}"/bin/{datasets,checkm2,busco,gtdbtk,skder}
}

@test "refdb-zenodo.tsv has a package for the table format of each database the code reads" {
    local DB FORMAT
    for DB in NCBI BACDIVE GTDB; do
        FORMAT="$(pf_var "PF_REFDB_FORMAT_${DB}")"
        run pf_eval "pf_registry_package '${PF_ROOT}/refdb-zenodo.tsv' ${DB} ${FORMAT}"
        [[ -n "${output}" ]] || { echo "no ${DB} package of the format ${FORMAT} in refdb-zenodo.tsv" >&2; return 1; }
    done
}

@test "bash -n: every script has a valid syntax" {
    local FILE
    while IFS= read -r FILE; do
        run bash -n "${FILE}"
        [[ "${status}" -eq 0 ]] || { echo "syntax error in ${FILE}: ${output}" >&2; return 1; }
    done < <(bash_scripts)
}

@test "shellcheck -S warning: no warning in the scripts" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    local -a FILES
    mapfile -t FILES < <(bash_scripts)
    run shellcheck -x -S warning "${FILES[@]}"
    assert_success
}

@test "every module has the header read by tools/build-catalog.py" {
    local FILE
    # (the Python and R helpers have it too; in the docstring of the .py it has no "# ")
    for FILE in "${PF_ROOT}"/modules/*.sh "${PF_ROOT}"/modules/*.py "${PF_ROOT}"/modules/*.R; do
        run awk 'NR == 3 { sub(/^# /, ""); print }' "${FILE}"
        [[ "${output}" == "$(basename "${FILE}") - Prokfinder module "* ]] \
            || { echo "line 3 of ${FILE} is not '<file> - Prokfinder module <step>: ...': ${output}" >&2; return 1; }
        run grep -cE '^(# )?Usage:' "${FILE}"
        [[ "${output}" -ge 1 ]] || { echo "${FILE} has no 'Usage:' block" >&2; return 1; }
    done
}

@test "-h of every module" {
    local FILE
    for FILE in "${PF_ROOT}"/modules/*.sh; do
        run bash "${FILE}" -h
        [[ "${status}" -eq 0 && "${output}" == *"Usage"* ]] \
            || { echo "${FILE} -h: status ${status}, output: ${output}" >&2; return 1; }
    done
}

@test "catalog.json is up to date (tools/build-catalog.py --check)" {
    command -v python3 >/dev/null 2>&1 || skip "python3 not installed"
    run python3 "${PF_ROOT}/tools/build-catalog.py" --check
    assert_success
}

@test "docker: every program of docker/env-*.yml has an exact version" {
    local FILE LINE
    for FILE in "${PF_ROOT}"/docker/env-*.yml; do
        while IFS= read -r LINE; do
            case "${LINE}" in
                bash|gawk|jq|curl|unzip|r-base) ;;                  # system tools: the lockfile fixes them
                *=[0-9]*) ;;
                *) echo "${FILE}: '${LINE}' has no exact version (name=x.y)" >&2; return 1 ;;
            esac
        done < <(awk '/^dependencies:/ { d = 1; next } d && /^  - / { sub(/^  - /, ""); sub(/[ \t]*#.*/, ""); print }' "${FILE}")
    done
}

@test "docker: each env-*.yml has a lockfile with the pinned programs (run docker/make-lockfiles.sh after changing one)" {
    local FILE NAME LOCK PIN PROGRAM VERSION
    for FILE in "${PF_ROOT}"/docker/env-*.yml; do
        NAME="$(basename "${FILE}" .yml)"
        NAME="${NAME#env-}"
        LOCK="${PF_ROOT}/docker/lock/${NAME}.linux-64.lock"
        [[ -f "${LOCK}" ]] || { echo "missing ${LOCK}" >&2; return 1; }
        [[ "$(awk '$0 == "@EXPLICIT"' "${LOCK}")" == "@EXPLICIT" ]] || { echo "${LOCK} is not an explicit lockfile" >&2; return 1; }
        while IFS= read -r PIN; do
            PROGRAM="${PIN%%=*}"
            VERSION="${PIN#*=}"
            case "${PROGRAM}" in python|r-base) continue ;; esac
            [[ -n "$(awk -v p="/${PROGRAM}-${VERSION}-" 'index($0, p) { print; exit }' "${LOCK}")" ]] \
                || { echo "${LOCK} does not have ${PROGRAM} ${VERSION} (env-${NAME}.yml changed?)" >&2; return 1; }
        done < <(awk '/^dependencies:/ { d = 1; next } d && /^  - .*=[0-9]/ { sub(/^  - /, ""); sub(/[ \t]*#.*/, ""); print }' "${FILE}")
    done
}

@test "docker/make-lockfiles.sh -h shows the usage" {
    run bash "${PF_ROOT}/docker/make-lockfiles.sh" -h
    assert_success
    [[ "${output}" == *"Usage"* ]]
}
