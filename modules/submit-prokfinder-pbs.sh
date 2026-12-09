#!/usr/bin/env bash
#
# submit-prokfinder-pbs.sh - Prokfinder module (run-on-cluster): execution on a cluster with the PBS queue manager
#
# Writes a PBS submission script (.pbs) that loads the environment modules of the cluster and runs
# main-prokfinder.sh with the given arguments, then sends it to the queue with qsub. It is called by
# "main-prokfinder.sh run-on-cluster [resources] <sub-commands>" and can also be run directly.
#
# Usage:
#   submit-prokfinder-pbs.sh [--job-queue Q] [--job-memory RAM] [--job-cpus N] [--job-walltime T] [--cluster-profile FILE]
#                            [--dry-run] -- <main-prokfinder.sh arguments>   submit a Prokfinder run
#   submit-prokfinder-pbs.sh --test [--dry-run]                                         submit a short job that only
#                                                                                       checks the modules and programs
#
# The .pbs script and the job log are written to <results_dir>/PBS-JOBS/ (<results_dir> = the -o option of
# Prokfinder, default ./prokfinder-results). The job runs in the folder from where it was submitted.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROKFINDER_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
# shellcheck source=../lib/common.sh
source "${SCRIPT_DIR}/../lib/common.sh"

# ---------- Cluster profile and minimum resources ----------
# Queues, limits, defaults and modules of the cluster are in a profile (cluster-profile.tsv of this installation, or the
# file of --cluster-profile); only what the programs need is here. The minimum resources of a job (not of --test):
# download-wf needs more RAM than the search: CheckM2 used 17.3 GB with 166 genomes in its normal mode
# (PF_CHECKM2_MIN_MEMORY_GB); from MIN_MEM_GB_DOWNLOAD up to that, it runs with --lowmem (a warning); with less, the job
# could be killed by PBS
PROFILE="${PROKFINDER_ROOT}/cluster-profile.tsv"
MIN_CPUS=4
MIN_MEM_GB=4
MIN_MEM_GB_DOWNLOAD=8

usage() {
    cat << EOF
Usage:
  $(basename "$0") [--job-queue <q>] [--job-memory <ram>] [--job-cpus <n>] [--job-walltime <HH:MM:SS>]
      [--cluster-profile <file>] [--dry-run] -- <arguments>
  $(basename "$0") --test [--dry-run]
  (usually called through: prokfinder run-on-cluster [options] <sub-commands>)

Writes a PBS submission script that loads the cluster modules (the ones of the cluster profile; without busco unless
download-wf has --run-busco; only the search modules when download-wf is not run) and runs Prokfinder, and submits it
with qsub. The job runs Prokfinder with --cpus and --memory equal to the CPUs and the RAM of the job; the global --cpus
and --memory given after '--' are ignored (with a warning).

Options:
  --job-queue <queue>        Submission queue (see below; default: the one of the cluster profile)
  --job-memory <ram>         RAM of the job: 20gb, 20000mb or only the number in GB (default: of the cluster profile, and
                             ${PF_GTDBTK_ANI_MIN_MEMORY_GB}gb with download-wf; at least ${MIN_MEM_GB}gb, and ${PF_GTDBTK_ANI_MIN_MEMORY_GB}gb with download-wf, whose GTDB-Tk ANI has no
                             low-memory mode; below ${PF_CHECKM2_MIN_MEMORY_GB}gb CheckM2 runs with --lowmem, slower). The programs
                             get the RAM in whole GB, rounded down
  --job-cpus <n>             CPUs of the job (default: of the cluster profile; at least ${MIN_CPUS})
  --job-walltime <HH:MM:SS>  Maximum run time of the job (default: of the queue)
  --cluster-profile <file>   Cluster profile: queues, limits, defaults and modules (default: cluster-profile.tsv of this
                             installation; the format is in its header)
  --test                     Submit a short job that only loads the modules and prints the version/help of every
                             program (the TEST values of the cluster profile: loading the modules takes long)
  --dry-run                  Only write the .pbs script (do not submit it)
  -h, --help                 Show this help message
EOF
    if pf_profile_check "${PROFILE}" 2>/dev/null; then
        local QUEUE
        printf '\nQueues of the cluster profile %s (%s; one node per job):\n' "${PROFILE}" "$(pf_profile_value "${PROFILE}" NAME)"
        for QUEUE in $(pf_profile_queues "${PROFILE}" | tr ',' ' '); do
            printf '  %-11s RAM %s-%s MB, up to %s CPUs, walltime up to %s:00:00 (default %s)\n' "${QUEUE}" \
                "$(pf_profile_queue "${PROFILE}" "${QUEUE}" min_mb)" "$(pf_profile_queue "${PROFILE}" "${QUEUE}" max_mb)" \
                "$(pf_profile_queue "${PROFILE}" "${QUEUE}" max_cpus)" "$(pf_profile_queue "${PROFILE}" "${QUEUE}" max_walltime_hours)" \
                "$(pf_profile_queue "${PROFILE}" "${QUEUE}" default_walltime)"
        done
    fi
    exit "${1:-0}"
}

pbs_error() {
    log "error" "$1"
    echo "Use prokfinder run-on-cluster -h to see the options." >&2
    exit 1
}

TEST=0
DRY_RUN=0
JOB_QUEUE=""
JOB_MEMORY=""
JOB_CPUS=""
JOB_WALLTIME=""
MAIN_ARGS=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        --job-queue)       [[ $# -ge 2 ]] || pbs_error "Option $1 requires a value."; JOB_QUEUE="$2"; shift 2 ;;
        --job-memory)      [[ $# -ge 2 ]] || pbs_error "Option $1 requires a value."; JOB_MEMORY="$2"; shift 2 ;;
        --job-cpus)        [[ $# -ge 2 ]] || pbs_error "Option $1 requires a value."; JOB_CPUS="$2"; shift 2 ;;
        --job-walltime)    [[ $# -ge 2 ]] || pbs_error "Option $1 requires a value."; JOB_WALLTIME="$2"; shift 2 ;;
        --cluster-profile) [[ $# -ge 2 ]] || pbs_error "Option $1 requires a value."; PROFILE="$2"; shift 2 ;;
        --queue)           pbs_error "--queue does not exist anymore: use --job-queue." ;;
        --mem)             pbs_error "--mem does not exist anymore: use --job-memory." ;;
        --cpus)            pbs_error "--cpus of the job does not exist anymore: use --job-cpus (--cpus is now the global option of the CPUs of the programs)." ;;
        --walltime)        pbs_error "--walltime does not exist anymore: use --job-walltime." ;;
        --test)            TEST=1; shift ;;
        --dry-run)         DRY_RUN=1; shift ;;
        -h|--help)         usage 0 ;;
        --)                shift; MAIN_ARGS=("$@"); break ;;
        *)                 pbs_error "Unknown option: '$1'. The Prokfinder arguments must come after '--'." ;;
    esac
done

if [[ "${TEST}" -eq 0 && "${#MAIN_ARGS[@]}" -eq 0 ]]; then
    pbs_error "No Prokfinder arguments given (they must come after '--'), and --test was not used."
fi

pf_profile_check "${PROFILE}" || pbs_error "The cluster profile ${PROFILE} is not valid (see the messages above; the format is in the header of cluster-profile.tsv)."
PROFILE_NAME="$(pf_profile_value "${PROFILE}" NAME)"
PROKFINDER_PBS_JOB_NAME="$(pf_profile_value "${PROFILE}" JOB_NAME)"
PROKFINDER_PBS_MODULES="$(pf_profile_value "${PROFILE}" MODULES)"
PROKFINDER_PBS_OPTIONAL_MODULES="$(pf_profile_value "${PROFILE}" OPTIONAL_MODULES)"   # loaded if available (graphs of the final results)
PROKFINDER_PBS_SEARCH_MODULES="$(pf_profile_value "${PROFILE}" SEARCH_MODULES)"      # setup and search-genomes (no download-wf)
MODULE_INIT="$(pf_profile_value "${PROFILE}" MODULE_INIT)"

# Options of the Prokfinder run that the job needs to know; --cpus and --memory (global options) are removed from the
# arguments: the job always gets the values of the job
PROKFINDER_DIR="prokfinder-results"
GIVEN_CPUS=""
GIVEN_MEMORY=""
USES_GTDBTK_TREE=0
USES_DOWNLOAD=0
USES_BUSCO=0
JOB_MAIN_ARGS=()
for (( i = 0; i < ${#MAIN_ARGS[@]}; i++ )); do
    ARG="${MAIN_ARGS[$i]}"
    NEXT="${MAIN_ARGS[$((i + 1))]:-}"
    case "${ARG}" in
        -o|--output-dir)     PROKFINDER_DIR="${NEXT}" ;;
        --output-dir=*)      PROKFINDER_DIR="${ARG#*=}" ;;
        -p|--threads)        pbs_error "${ARG} does not exist anymore: the CPUs of the job are --job-cpus (the global --cpus is ignored with run-on-cluster)." ;;
        --cpus)              GIVEN_CPUS="${NEXT}"; i=$((i + 1)); continue ;;
        --cpus=*)            GIVEN_CPUS="${ARG#*=}"; continue ;;
        --memory)            GIVEN_MEMORY="${NEXT}"; i=$((i + 1)); continue ;;
        --memory=*)          GIVEN_MEMORY="${ARG#*=}"; continue ;;
        --use-gtdbtk-tree)   USES_GTDBTK_TREE=1 ;;
        download-wf)         USES_DOWNLOAD=1 ;;
        --run-busco)         USES_BUSCO=1 ;;
    esac
    JOB_MAIN_ARGS+=("${ARG}")
done
MAIN_ARGS=(${JOB_MAIN_ARGS[@]+"${JOB_MAIN_ARGS[@]}"})
unset JOB_MAIN_ARGS

# Resources of the job: the options, or the profile (a short test job has its own values)
if [[ "${TEST}" -eq 1 ]]; then
    JOB_QUEUE="$(pf_profile_value "${PROFILE}" TEST_QUEUE)"
    JOB_CPUS="$(pf_profile_value "${PROFILE}" TEST_CPUS)"
    JOB_MEMORY="$(pf_profile_value "${PROFILE}" TEST_MEMORY)"
    JOB_WALLTIME="$(pf_profile_value "${PROFILE}" TEST_WALLTIME)"
    PROKFINDER_PBS_JOB_NAME="$(pf_profile_value "${PROFILE}" TEST_JOB_NAME)"
fi
PROKFINDER_PBS_QUEUE="${JOB_QUEUE:-$(pf_profile_value "${PROFILE}" DEFAULT_QUEUE)}"
PROKFINDER_PBS_PPN="${JOB_CPUS:-$(pf_profile_value "${PROFILE}" DEFAULT_CPUS)}"
if [[ -n "${JOB_MEMORY}" ]]; then
    PROKFINDER_PBS_MEM="${JOB_MEMORY}"
elif [[ "${USES_DOWNLOAD}" -eq 1 ]]; then
    # download-wf needs more RAM than the default (the GTDB-Tk ANI, PF_GTDBTK_ANI_MIN_MEMORY_GB): without --job-memory,
    # the job asks for that minimum instead of stopping
    PROKFINDER_PBS_MEM="${PF_GTDBTK_ANI_MIN_MEMORY_GB}gb"
else
    PROKFINDER_PBS_MEM="$(pf_profile_value "${PROFILE}" DEFAULT_MEMORY_GB)gb"
fi

############ CHECKING THE RESOURCES ############

# Prints the amount of memory in MB ("20gb" or "20" -> 20480, "24000mb" -> 24000); returns 1 if the format is invalid
mem_to_mb() {
    local VALUE="${1,,}"
    if [[ "${VALUE}" =~ ^([0-9]+)(gb|g)?$ ]]; then
        echo $(( BASH_REMATCH[1] * 1024 ))
    elif [[ "${VALUE}" =~ ^([0-9]+)(mb|m)$ ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        return 1
    fi
}

# Prints a walltime HH:MM:SS in hours (rounded up); returns 1 if the format is invalid
walltime_hours() {
    if [[ "$1" =~ ^([0-9]+):([0-5][0-9]):([0-5][0-9])$ ]]; then
        local SECONDS_TOTAL=$(( 10#${BASH_REMATCH[1]} * 3600 + 10#${BASH_REMATCH[2]} * 60 + 10#${BASH_REMATCH[3]} ))
        echo $(( (SECONDS_TOTAL + 3599) / 3600 ))
    else
        return 1
    fi
}

# Prints, separated by commas, the queues of the profile that accept this amount of RAM (MB)
queues_for_mem() {
    local QUEUE LIST=""
    for QUEUE in $(pf_profile_queues "${PROFILE}" | tr ',' ' '); do
        if (( $1 >= $(pf_profile_queue "${PROFILE}" "${QUEUE}" min_mb) && $1 <= $(pf_profile_queue "${PROFILE}" "${QUEUE}" max_mb) )); then
            LIST="${LIST:+${LIST},}${QUEUE}"
        fi
    done
    echo "${LIST}"
}

[[ "${PROKFINDER_PBS_PPN}" =~ ^[1-9][0-9]*$ ]] || pbs_error "--job-cpus must be a positive integer (got '${PROKFINDER_PBS_PPN}')."
MEM_MB="$(mem_to_mb "${PROKFINDER_PBS_MEM}")" || pbs_error "--job-memory must be like 20gb, 20000mb or 20 (GB) (got '${PROKFINDER_PBS_MEM}')."
# PBS needs the unit: a number alone is in GB
[[ "${PROKFINDER_PBS_MEM}" =~ ^[0-9]+$ ]] && PROKFINDER_PBS_MEM="${PROKFINDER_PBS_MEM}gb"
PROKFINDER_PBS_WALLTIME="${JOB_WALLTIME:-$(pf_profile_queue "${PROFILE}" "${PROKFINDER_PBS_QUEUE}" default_walltime)}"
[[ -n "${PROKFINDER_PBS_WALLTIME}" ]] || pbs_error "Unknown queue '${PROKFINDER_PBS_QUEUE}' in the cluster profile ${PROFILE_NAME}. It must be one of: $(pf_profile_queues "${PROFILE}")."
HOURS="$(walltime_hours "${PROKFINDER_PBS_WALLTIME}")" || pbs_error "--job-walltime must be HH:MM:SS (got '${PROKFINDER_PBS_WALLTIME}')."

# Limits of the queue (cluster profile)
Q_MIN_MB="$(pf_profile_queue "${PROFILE}" "${PROKFINDER_PBS_QUEUE}" min_mb)"
Q_MAX_MB="$(pf_profile_queue "${PROFILE}" "${PROKFINDER_PBS_QUEUE}" max_mb)"
Q_MAX_CPUS="$(pf_profile_queue "${PROFILE}" "${PROKFINDER_PBS_QUEUE}" max_cpus)"
Q_MAX_HOURS="$(pf_profile_queue "${PROFILE}" "${PROKFINDER_PBS_QUEUE}" max_walltime_hours)"
[[ -n "${Q_MAX_MB}" ]] || pbs_error "Unknown queue '${PROKFINDER_PBS_QUEUE}' in the cluster profile ${PROFILE_NAME}. It must be one of: $(pf_profile_queues "${PROFILE}")."
if (( MEM_MB > Q_MAX_MB )); then
    OTHER_QUEUES="$(queues_for_mem "${MEM_MB}")"
    pbs_error "Queue ${PROKFINDER_PBS_QUEUE} accepts at most ${Q_MAX_MB} MB of RAM per job (asked: ${PROKFINDER_PBS_MEM}).${OTHER_QUEUES:+ Queues that accept it: ${OTHER_QUEUES} (--job-queue).}"
fi
if (( MEM_MB < Q_MIN_MB )); then
    pbs_error "Queue ${PROKFINDER_PBS_QUEUE} is for jobs with at least ${Q_MIN_MB} MB of RAM (asked: ${PROKFINDER_PBS_MEM})."
fi
(( PROKFINDER_PBS_PPN <= Q_MAX_CPUS )) || pbs_error "Queue ${PROKFINDER_PBS_QUEUE} accepts at most ${Q_MAX_CPUS} CPUs (asked: ${PROKFINDER_PBS_PPN})."
(( HOURS <= Q_MAX_HOURS )) || pbs_error "Queue ${PROKFINDER_PBS_QUEUE} accepts a walltime of at most ${Q_MAX_HOURS}:00:00 (asked: ${PROKFINDER_PBS_WALLTIME})."

if [[ "${DRY_RUN}" -eq 0 ]] && ! command -v qsub >/dev/null 2>&1; then
    pbs_error "Execution on the cluster is not possible: the PBS command 'qsub' was not found. Run Prokfinder without run-on-cluster, or on a machine with PBS (use --dry-run to only write the .pbs script)."
fi

# Minimum resources: a job with less RAM or CPUs than the programs need is killed by PBS in the middle of the run
if [[ "${TEST}" -eq 0 ]]; then
    MIN_MEM="${MIN_MEM_GB}"
    [[ "${USES_DOWNLOAD}" -eq 0 ]] || MIN_MEM="${MIN_MEM_GB_DOWNLOAD}"
    (( PROKFINDER_PBS_PPN >= MIN_CPUS )) || pbs_error "--job-cpus must be at least ${MIN_CPUS} (asked: ${PROKFINDER_PBS_PPN})."
    (( MEM_MB >= MIN_MEM * 1024 )) || pbs_error "--job-memory must be at least ${MIN_MEM}gb$([[ "${USES_DOWNLOAD}" -eq 1 ]] && echo " for download-wf (CheckM2, even in its low-memory mode)") (asked: ${PROKFINDER_PBS_MEM})."
    # gtdbtk ani_rep has no low-memory mode: a job with less RAM is killed by PBS in the middle of the taxonomy step
    if [[ "${USES_DOWNLOAD}" -eq 1 ]] && (( MEM_MB < PF_GTDBTK_ANI_MIN_MEMORY_GB * 1024 )); then
        pbs_error "--job-memory must be at least ${PF_GTDBTK_ANI_MIN_MEMORY_GB}gb for download-wf (the GTDB-Tk ANI classification used 22 GB and was killed by PBS with 18 GB; asked: ${PROKFINDER_PBS_MEM}). Use, for example: run-on-cluster --job-memory 23gb"
    fi
    if [[ "${USES_DOWNLOAD}" -eq 1 ]] && (( MEM_MB < PF_CHECKM2_MIN_MEMORY_GB * 1024 )); then
        log "warning" "CheckM2 needs about ${PF_CHECKM2_MIN_MEMORY_GB}gb of RAM and the job asks for ${PROKFINDER_PBS_MEM}: it will run with --lowmem, which may take longer."
    fi
fi

# Without download-wf, only the modules of the genome search are loaded; the busco module (slow to load) only with --run-busco
if [[ "${TEST}" -eq 0 && "${USES_DOWNLOAD}" -eq 0 ]]; then
    PROKFINDER_PBS_MODULES="${PROKFINDER_PBS_SEARCH_MODULES}"
    PROKFINDER_PBS_OPTIONAL_MODULES=""
elif [[ "${TEST}" -eq 0 && "${USES_BUSCO}" -eq 0 ]]; then
    PROKFINDER_PBS_MODULES=" ${PROKFINDER_PBS_MODULES} "
    PROKFINDER_PBS_MODULES="${PROKFINDER_PBS_MODULES/ busco / }"
    PROKFINDER_PBS_MODULES="${PROKFINDER_PBS_MODULES# }"
    PROKFINDER_PBS_MODULES="${PROKFINDER_PBS_MODULES% }"
fi

# Prokfinder uses exactly the CPUs and the RAM of the job (PBS kills a job that uses more than it asked for). The global
# --cpus and --memory are not used with run-on-cluster: there is one source of values, the options of the job.
if [[ "${TEST}" -eq 0 ]]; then
    JOB_GB=$(( MEM_MB / 1024 ))
    if [[ -n "${GIVEN_CPUS}" || -n "${GIVEN_MEMORY}" ]]; then
        log "warning" "--cpus${GIVEN_CPUS:+ ${GIVEN_CPUS}}${GIVEN_CPUS:+${GIVEN_MEMORY:+ and }}${GIVEN_MEMORY:+--memory ${GIVEN_MEMORY}} ignored with run-on-cluster: the job has ${PROKFINDER_PBS_PPN} CPUs and ${PROKFINDER_PBS_MEM} of RAM (change them with --job-cpus and --job-memory)."
    fi
    MAIN_ARGS+=(--cpus "${PROKFINDER_PBS_PPN}" --memory "${JOB_GB}gb")
    if (( MEM_MB % 1024 != 0 )); then
        log "message" "The programs get ${JOB_GB} GB of the ${PROKFINDER_PBS_MEM} of the job (whole GB, rounded down)."
    fi
    if [[ "${USES_GTDBTK_TREE}" -eq 1 ]] && (( MEM_MB < 204800 )); then
        OTHER_QUEUES="$(queues_for_mem 262144)"
        log "warning" "--use-gtdbtk-tree needs more than 200 GB of RAM, but the job asks for ${PROKFINDER_PBS_MEM} in queue ${PROKFINDER_PBS_QUEUE}.${OTHER_QUEUES:+ Consider: run-on-cluster --job-queue ${OTHER_QUEUES%%,*} --job-memory 256gb}"
    fi
fi

mkdir -p "${PROKFINDER_DIR}/PBS-JOBS"
JOBS_DIR="$(absolute_path "${PROKFINDER_DIR}/PBS-JOBS")"
STAMP="$(date +%Y%m%d_%H%M%S)"
PBS_FILE="${JOBS_DIR}/${PROKFINDER_PBS_JOB_NAME}_${STAMP}.pbs"
JOB_LOG="${JOBS_DIR}/${PROKFINDER_PBS_JOB_NAME}_${STAMP}.log"

# A "prokfinder" environment module loaded at submission (shared installation of the laboratory, e.g., prokfinder/0.6.0):
# the job loads the same module; otherwise it uses the bin/ folder of this installation
PROKFINDER_LOADED_MODULE=""
IFS=':' read -ra LOADED_MODULES <<< "${LOADEDMODULES:-}"
for LOADED in ${LOADED_MODULES[@]+"${LOADED_MODULES[@]}"}; do
    if [[ "${LOADED}" == "prokfinder" || "${LOADED}" == prokfinder/* ]]; then
        PROKFINDER_LOADED_MODULE="${LOADED}"
        break
    fi
done
unset LOADED LOADED_MODULES

# Program settings of the current environment that are copied into the job, if set
# (NCBI_API_KEY is passed by qsub at submission and never written to the .pbs file)
EXPORT_VARS=(CHECKM2DB GTDBTK_DATA_PATH)

############ WRITING THE PBS SCRIPT ############

{
    cat << EOF
#!/usr/bin/env bash

#PBS -N ${PROKFINDER_PBS_JOB_NAME}
#PBS -l nodes=1:ppn=${PROKFINDER_PBS_PPN},mem=${PROKFINDER_PBS_MEM},walltime=${PROKFINDER_PBS_WALLTIME}
#PBS -q ${PROKFINDER_PBS_QUEUE}
#PBS -j oe
#PBS -o ${JOB_LOG}

# Written by Prokfinder (modules/submit-prokfinder-pbs.sh) on $(date +"%Y-%m-%d %H:%M:%S")
# Resources: change them with the options of "prokfinder run-on-cluster" (--job-queue, --job-cpus, --job-memory, --job-walltime)

# Change to the folder from where the job was submitted
cd "\${PBS_O_WORKDIR}" || exit 1

# PBS kills a job that uses more CPUs than it asked for: programs written in Go (datasets, dataformat) would start a
# thread per core of the node, so they are limited to the CPUs of the job
export GOMAXPROCS=${PROKFINDER_PBS_PPN}

# Resources of the job, shown in prokfinder.log
export PROKFINDER_JOB_RESOURCES="queue ${PROKFINDER_PBS_QUEUE}, ${PROKFINDER_PBS_PPN} CPUs, ${PROKFINDER_PBS_MEM} of RAM, walltime ${PROKFINDER_PBS_WALLTIME}"

# Enable and load the environment modules
source ${MODULE_INIT}
module load ${PROKFINDER_PBS_MODULES} || { echo "ERROR: could not load the modules: ${PROKFINDER_PBS_MODULES}" >&2; exit 1; }
EOF
    for MODULE in ${PROKFINDER_PBS_OPTIONAL_MODULES}; do
        echo "module load ${MODULE} 2>/dev/null || echo \"WARNING: optional module '${MODULE}' could not be loaded\" >&2"
    done
    echo

    if [[ "${TEST}" -eq 0 ]]; then
        # The "prokfinder" command: the module of a shared installation when it was loaded at submission, otherwise
        # the bin/ folder of this installation (a job does not read ~/.bashrc, so the PATH of the terminal is not there)
        echo "# The prokfinder command"
        if [[ -n "${PROKFINDER_LOADED_MODULE}" ]]; then
            echo "module load ${PROKFINDER_LOADED_MODULE} || { echo \"ERROR: could not load the module ${PROKFINDER_LOADED_MODULE}\" >&2; exit 1; }"
        else
            printf 'export PATH=%q:"${PATH}"\n' "${PROKFINDER_ROOT}/bin"
        fi
        echo 'command -v prokfinder >/dev/null 2>&1 || { echo "ERROR: prokfinder was not found in the job (PATH=${PATH})" >&2; exit 1; }'
        echo
        echo "# Program settings of the submission environment"
        for VAR in "${EXPORT_VARS[@]}"; do
            if [[ -n "${!VAR:-}" ]]; then
                printf 'export %s=%q\n' "${VAR}" "${!VAR}"
            fi
        done
        echo
    fi

    cat << 'EOF'
echo "Job ${PBS_JOBID:-?} (${PBS_JOBNAME:-?}) on $(hostname) - started $(date +"%Y-%m-%d %H:%M:%S")"
echo "Resources: ${PROKFINDER_JOB_RESOURCES}"
module list 2>&1
echo
EOF

    if [[ "${TEST}" -eq 1 ]]; then
        cat << 'EOF'
# Test: version and help of every program used by Prokfinder
STATUS=0
check() {
    local NAME="$1"
    shift
    echo "==================== ${NAME}: $* ===================="
    if ! command -v "${NAME}" >/dev/null 2>&1; then
        echo "MISSING: ${NAME} is not in the PATH"
        STATUS=1
        return 0
    fi
    "$@" 2>&1 | head -n 60
    echo
}
check seqkit seqkit version
check checkm2 checkm2 --version
check checkm2 checkm2 predict --help
check datasets datasets --version
check dataformat dataformat version
check taxonkit taxonkit version
check gtdbtk gtdbtk --version
check gtdbtk gtdbtk classify_wf --help
check skder skder --version
check skder skder --help
check cidder cidder --version
# (BUSCO runs with the python3 of its own environment, as Prokfinder runs it; see run_in_own_env in lib/common.sh)
check busco env PATH="$(dirname "$(command -v busco)"):${PATH}" busco --version
for PY in python3 "$(dirname "$(command -v skder)")/python3"; do
    printf '%-10s %s\n' "pyrodigal" "$("${PY}" -c 'import pyrodigal; print(pyrodigal.__version__)' 2>/dev/null || echo "not in ${PY}")"
done
check Rscript Rscript --version
for TOOL in jq gawk unzip curl md5sum; do
    printf '%-10s %s\n' "${TOOL}" "$(command -v "${TOOL}" || echo MISSING)"
done
echo "CHECKM2DB=${CHECKM2DB:-unset}"
echo "GTDBTK_DATA_PATH=${GTDBTK_DATA_PATH:-unset}"
echo "bash ${BASH_VERSION}"
echo "Finished $(date +"%Y-%m-%d %H:%M:%S") - status ${STATUS}"
exit "${STATUS}"
EOF
    else
        echo "# Prokfinder run"
        printf 'prokfinder'
        printf ' %q' "${MAIN_ARGS[@]}"
        echo
        cat << 'EOF'
STATUS=$?
echo "Finished $(date +"%Y-%m-%d %H:%M:%S") - exit status ${STATUS}"
exit "${STATUS}"
EOF
    fi
} > "${PBS_FILE}"

log "message" "PBS script written: ${PBS_FILE}"
log "message" "Resources: queue ${PROKFINDER_PBS_QUEUE}, ${PROKFINDER_PBS_PPN} CPUs, ${PROKFINDER_PBS_MEM}, walltime ${PROKFINDER_PBS_WALLTIME}"

if [[ "${DRY_RUN}" -eq 1 ]]; then
    log "message" "Option --dry-run: the job was not submitted. Submit it with: qsub ${PBS_FILE}"
    exit 0
fi

QSUB_ARGS=()
if [[ -n "${NCBI_API_KEY:-}" ]]; then
    QSUB_ARGS=(-v NCBI_API_KEY)
fi

JOB_ID="$(qsub ${QSUB_ARGS[@]+"${QSUB_ARGS[@]}"} "${PBS_FILE}")" || pbs_error "qsub refused the job (see the message above). The script was kept: ${PBS_FILE}"

# Every Prokfinder job submitted for this results folder is recorded, so that a new run in the same folder finds
# the jobs that may still be writing to it (main-prokfinder.sh checks them with qstat)
if [[ "${TEST}" -eq 0 ]]; then
    printf '%s\t%s\t%s\t%s\n' "${JOB_ID}" "$(date +"%Y-%m-%d %H:%M:%S")" "${PBS_FILE}" "${MAIN_ARGS[*]}" \
        >> "${JOBS_DIR}/$(pf_pbs_jobs_file_name)"
fi

RESULTS_LOG="$(absolute_path "${PROKFINDER_DIR}")/prokfinder.log"
log "message" "Job submitted: ${JOB_ID}"
log "message" "Follow it with: qstat -u ${USER:-$(whoami)}"
if [[ "${TEST}" -eq 0 ]]; then
    log "message" "Progress of the run (written while the job runs): ${RESULTS_LOG}"
    log "message" "  e.g., tail -f ${RESULTS_LOG}"
    log "message" "Messages of the job itself (written when it ends, also if it fails): ${JOB_LOG}"
else
    log "message" "Output of the test job (written when it ends): ${JOB_LOG}"
fi
