#!/usr/bin/env bash
#
# main-prokfinder.sh - Prokfinder: pipeline for downloading, curating and identifying genomes of cultivated and
# uncultivated prokaryotes.
#
# The command line is organized in sub-commands (run in this order when several are given):
#
#   setup            0. download-reference-db-ncbi.sh / -bacdive.sh / -gtdb.sh   reference databases
#   search-genomes   1. search-genomes-in-reference-db.sh                        genome selection (filters + AND/OR)
#   download-wf      2. download-selected-genomes-from-db.sh                     download (rehydration) of the genomes
#                    3. filter-low-quality-contigs-from-genomes.sh               small contigs removed, sorted, renamed
#                    4. evaluate-genome-structure-seqkit.sh                      structural filters (seqkit)
#                    5. predict-genes-pyrodigal.sh (+ .py)                       gene prediction, once per genome
#                    6. evaluate-genome-completeness.sh                          CheckM2 + BUSCO on the proteins
#                    7. assign-taxonomy-gtdb.sh                                  GTDB taxonomy (GTDB-Tk optional)
#                    8. build-taxonomic-dir-hierarchy.sh                         Domain/.../Species directory hierarchy
#                    9. dereplicate-genomes.sh                                   dereplication inside each taxon
#                   10. summarize-final-results.sh                               final tables and graphs
#                   11. export-genome-database.sh                                self-contained genome database
#   run-on-cluster   submit-prokfinder-pbs.sh: the other sub-commands run as a PBS job on a compute node
#
# This script only controls the execution: it reads the command line, checks the programs and the reference
# databases, creates the directory structure and calls the modules (folder modules/). Every step adds its columns to
# a single table, OUTPUT/GENOME-METADATA/genome-metadata.tsv (one row per genome), and can be re-executed: finished
# work is reused.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
MODULES_DIR="${SCRIPT_DIR}/modules"
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

PROKFINDER_VERSION="0.6.0"
PROG="$(basename "$0")"

############ HELP ############
#   The options are written in the boxes of pf_help_box (lib/common.sh): "  <option>  <description>" rows
#   (tools/build-catalog.py reads them for catalog.json).

help_global_options() {
    pf_help_box "Global options (anywhere in the command line)" << EOF
  -o, --output-dir <dir>   Output directory (default: ./prokfinder-results)
  --refdb-dir <dir>        Reference databases directory (default: \$HOME/prokfinder-refdb)
  --cpus <n>               CPUs used by the programs (default: 4; ignored with run-on-cluster: use --job-cpus)
  --memory <ram>           RAM the programs may use: 16gb, 16000mb or the number in GB (default: the RAM of the
                           computer; ignored with run-on-cluster: use --job-memory)
  --check                  Show which dependencies are installed and exit
  -h, --help               Show the help (of the sub-command, when given after it)
EOF
}

help_main() {
    cat << EOF
Usage: ${PROG} <sub-command> [options]
       ${PROG} --check

Prokfinder ${PROKFINDER_VERSION} - selection, download and curation of prokaryote genomes

EOF
    pf_help_box "Sub-commands (several can be given together; they run in this order)" << EOF
  setup            Installs the reference databases (NCBI, BacDive and GTDB). Run it once, before the others
  search-genomes   Selects the genomes that match the selection filters
  download-wf      Downloads the selected genomes, filters them by quality, assigns the GTDB taxonomy and removes
                   the redundant genomes
  run-on-cluster   Runs the other sub-commands as a job on a cluster (PBS)
EOF
    help_global_options
    cat << EOF

Examples:
  ${PROG} setup
  ${PROG} search-genomes -T 45:80 AND -O rod,coccus
  ${PROG} -o thermophiles search-genomes -T 45:80 AND -O rod,coccus download-wf --min-completeness 90
  ${PROG} run-on-cluster search-genomes --temp-growth 45:80 AND -i "hot spring"

Help of a sub-command: ${PROG} <sub-command> -h
EOF
}

help_setup() {
    cat << EOF
Usage: ${PROG} setup [options]

Installs the reference databases (NCBI, BacDive and GTDB) from Zenodo, downloads the NCBI taxonomy (taxdump)
and normalizes the NCBI TaxIDs of the tables against it. Without options, it does what is missing: installs the
databases, and downloads the taxdump and normalizes when that was not done yet; with everything ready, it only
reports it. The options below are alternatives (use one at most).

Zenodo: ${ZENODO_URL}

EOF
    pf_help_box "Options" << EOF
  --from-zenodo          Only installs or updates the databases from the latest Zenodo packages of the registry
                         (the TaxIDs must be normalized afterwards: run setup)
  --update-taxdump-file  Only downloads the current NCBI taxdump and normalizes the NCBI TaxIDs of the NCBI and
                         BacDive tables again (the taxdump changes every day)
  --from-source          Builds the NCBI, BacDive, and GTDB databases via API using their latest versions (replaces
                         the default Zenodo packages). Note: This performs a full update and may take several hours.
                         It does not download the taxdump: run setup afterwards
EOF
    help_global_options
}

help_search() {
    cat << EOF
Usage: ${PROG} search-genomes <filter> [AND|OR <filter> ...] [options]

Selects, in the NCBI tables, the genomes that match the selection filters.

EOF
    pf_help_box "How to write the filters" << EOF
  - Each flag below is a filter. Filters are joined with AND or OR: -T 45:80 AND --genome-size 1:4
  - Several values of one flag, separated by commas, match ANY value: --assembly-level complete,chromosome
  - Values with spaces go between quotes: -i "hot spring","hydrothermal vent"
  - Quoted parentheses group filters: -T 45:80 AND "(" -O rod OR -M anaerobe ")"
  - Ranges are <min>:<max>; one side may be empty: -T 45:80, -T 70:
  - List files (-A, -I, -f, -N, --gtdb-taxon-file) have one value per line; in a table (TSV), only the first
    column is read, and a header line is skipped (-A, -f, -N, --gtdb-taxon-file; -I must not have a header)
EOF
    pf_help_box "NCBI filters" << EOF
  -a, --accession <acc>                Accession with version (e.g., GCA_000005845.2). GenBank (GCA_) and RefSeq
                                       (GCF_) are different genomes: an accession of the other database is replaced
                                       by the one it is paired with (a GCF_ with -s genbank, a GCA_ with -s refseq);
                                       one without a pair is left out, with a warning
  -A, --accession-file <file>          List of accessions
  -t, --taxid <id>                     NCBI TaxID of any rank (e.g., 1239 selects every Bacillota genome); a strain
                                       or subspecies TaxID is replaced by its species
  -f, --taxid-file <file>              List of NCBI TaxIDs
  --ncbi-taxon <name>                  NCBI taxon name, any rank (e.g., Thermus); converted to its TaxID with
                                       taxonkit
  -N, --ncbi-taxon-file <file>         List of NCBI taxon names (e.g., Thermus aquaticus)
  -i, --isolation-source <text>        Text or regular expression (extended regex, case-insensitive) found in the
                                       isolation source (e.g., "hot spring", "hot ?springs?", "^soil$")
  -I, --isolation-source-file <file>   List of isolation sources (texts or regular expressions)
  -g, --genome-type <type>             isolate_genome, mag or sag (single-cell genome); a genome that is both a mag and
                                       a sag is a sag
  --genome-origin <origin>             isolate, environmental or unclassified. environmental: a genome of an
                                       environmental sample (in general of an organism never cultivated), resolved as
                                       a mag or as a sag; unclassified: a sag that may come from a culture or from the
                                       environment (the NCBI notes do not say); isolate: the genome of an isolate
  -G, --gc <min:max>                   GC content in % (e.g., 40:65)
  --genome-size <min:max>              Genome size in Mb (e.g., 1:4)
  --assembly-level <level>             contig, scaffold, chromosome or complete (complete genome)
EOF
    pf_help_box "BacDive filters (phenotype of the species: the mean of its strains)" << EOF
  -T, --temp-opt <min:max>             Optimal growth temperature in degrees C (e.g., 45:80)
  --temp-growth <min:max>              Growth temperature in degrees C (known for many more species than -T)
  -P, --ph-opt <min:max>               Optimal pH (e.g., 5.5:8.5)
  --ph-growth <min:max>                Growth pH
  -S, --salt-opt <min:max>             Optimal NaCl concentration in % (e.g., 0:5)
  --salt-growth <min:max>              Growth NaCl concentration in %
  -O, --cell-shape <shape>             rod, coccus, ovoid, curved, spiral, filament, pleomorphic or other
  -M, --oxygen <tolerance>             aerobe, anaerobe, facultative or microaerophile
  --gram-stain <result>                positive or negative
  --motility <yes|no>                  Motile cells
  --spore-formation <yes|no>           Forms spores
  --energy-source <source>             chemotroph or phototroph
  --electron-donor <donor>             lithotroph or organotroph
  --carbon-source <source>             autotroph or heterotroph
EOF
    pf_help_box "GTDB filters (the taxonomy used by Prokfinder is the GTDB one)" << EOF
  --gtdb-taxon <name>                  GTDB taxon name, any rank (e.g., g__Thermus, s__Thermus aquaticus or Thermus)
  --gtdb-taxon-file <file>             List of GTDB taxon names
EOF
    pf_help_box "Options" << EOF
  -s, --assembly-source <src>          NCBI table searched: genbank (default) or refseq
  --force-selection                    Search again, even if the filters did not change
  --force-search                       Ignore the invalid values and filters (with a warning) and search with the
                                       valid ones. Note: a filter left without valid values is removed
EOF
    help_global_options
    cat << EOF

Examples:
  ${PROG} search-genomes -T 45:80 AND -O rod,coccus AND --genome-size 1:4
  ${PROG} search-genomes --gtdb-taxon-file taxa.txt OR "(" --temp-growth 70: AND -i "hot spring","hydrothermal vent" ")"
  ${PROG} search-genomes --gtdb-taxon g__Thermus AND --assembly-level complete,chromosome -s refseq
  ${PROG} search-genomes --ncbi-taxon Thermus AND --genome-size 2:3.5
EOF
}

help_download() {
    cat << EOF
Usage: ${PROG} download-wf [options]

Downloads the genomes selected by search-genomes and curates them: removes the small contigs, evaluates their
structure (seqkit), predicts their genes once (Pyrodigal), evaluates their completeness (CheckM2, and BUSCO with --run-busco, on
the predicted proteins), assigns the GTDB taxonomy and removes the redundant genomes of each taxon. Writes the final
genomes, tables and graphs in the output directory (the same one used by search-genomes).

EOF
    pf_help_box "Download" << EOF
  -j, --download-threads <n>       Concurrent genome downloads, 1-30 (default: 10)
  --decompress                     Decompress the genome files (.fna); by default they stay compressed (.fna.gz)
EOF
    pf_help_box "Contig filtering" << EOF
  --min-contig-length <bp>         Contigs shorter than this are removed (default: 1000)
EOF
    pf_help_box "Structural evaluation (seqkit)" << EOF
  --max-contigs <n>                Maximum number of contigs (default: 1000)
  --max-n-bases <n>                Maximum number of ambiguous bases, N (default: 100000)
  --min-n50 <bp>                   Minimum N50 (default: 5000)
EOF
    pf_help_box "Gene prediction (Pyrodigal)" << EOF
  --predict-complete-genes         Pyrodigal always predicts every gene, complete or fragmented (GENOME-GENES/). With
                                   this option the complete genes (both ends inside their contig, partial=00) are also
                                   written, filtered from that prediction, to GENOME-GENES/ONLY-COMPLETE-GENES/ (off
                                   by default; always done with --derep-method cidder, which reads them)
EOF
    pf_help_box "Biological evaluation (CheckM2 and BUSCO)" << EOF
  --min-completeness <pct>         Minimum CheckM2 completeness (default: 75)
  --max-contamination <pct>        Maximum CheckM2 contamination (default: 5)
  --run-busco                      Also run BUSCO on the proteins of the genomes approved by CheckM2 (off by default;
                                   it is reported, not used as a filter)
  (CheckM2 needs about 18 GB of RAM; with less --memory it runs in its low-memory mode, which is slower)
EOF
    pf_help_box "Taxonomy (GTDB tables, then GTDB-Tk for the other genomes)" << EOF
  --use-gtdbtk-tree                Place in the GTDB tree (GTDB-Tk) the genomes that the ANI did not classify (needs
                                   much more RAM; on the cluster, the high_mem queue). Can be given in a new run with
                                   the same output directory: only the genomes not classified yet are placed
EOF
    pf_help_box "Dereplication (inside each taxon)" << EOF
  --derep-method <method>          skder (default): by genetic identity (ANI), for genome-wide properties and
                                   relationships between lineages; cidder: by gene repertoire (protein clusters of
                                   the complete genes), to sample the accessory genes of a taxon with few genomes
  --derep-ani <pct>                skDER only: ANI above which two genomes are redundant (default: 99.5)
  --derep-mode <mode>              skDER only: greedy (default) or dynamic (fewer representatives, but slower)
  --filter-mge                     Mask the mobile genetic elements (PhiSpy) before comparing the genomes
EOF
    pf_help_box "Export (OUTPUT/GENOME-DATABASE: genomes, proteins, genes, metadata, MD5)" << EOF
  --export-all-hq                  Export every genome that passed the quality filters (by default, only the
                                   representatives left by the dereplication)
EOF
    pf_help_box "Re-running" << EOF
  --force-curation                 Redo the curation from the downloaded genomes (by default, finished work is reused)
EOF
    help_global_options
    cat << EOF

Examples:
  ${PROG} download-wf --min-completeness 90 --max-contamination 2
  ${PROG} search-genomes -T 45:80 AND -O rod download-wf --derep-ani 99 --filter-mge
EOF
}

help_cluster() {
    cat << EOF
Usage: ${PROG} run-on-cluster [options] <sub-commands>

Runs the other sub-commands as a job on a cluster node, with the PBS queue manager.

EOF
    pf_help_box "Options" << EOF
  --job-queue <queue>       Submission queue (default: the one of the cluster profile). On the UFV cluster: qtime
                            (tests and short runs; walltime of at most 72:00:00), roteamento (common runs; at most
                            24024 MB of RAM per job) or high_mem (25 GB or more; e.g., --use-gtdbtk-tree)
  --job-memory <ram>        RAM of the job: 20gb, 20000mb or only the number in GB (default: 20gb, and
                            ${PF_GTDBTK_ANI_MIN_MEMORY_GB}gb with download-wf; at least 4gb, and ${PF_GTDBTK_ANI_MIN_MEMORY_GB}gb with download-wf). The programs
                            get this RAM in whole GB (--memory is ignored with run-on-cluster)
  --job-cpus <n>            CPUs of the job (default: 20; at least 4). The programs use all of them (--cpus is
                            ignored with run-on-cluster)
  --job-walltime <time>     Maximum run time of the job, HH:MM:SS (default: 2160:00:00; 72:00:00 with qtime)
  --cluster-profile <file>  Queues, limits, defaults and modules of the cluster (default: cluster-profile.tsv of
                            this installation, with the values of the UFV cluster)
  --test                    Submit only a short job that shows the version of every program
  --dry-run                 Only write the job script (do not submit it)
EOF
    help_global_options
    cat << EOF

Examples:
  ${PROG} run-on-cluster setup
  ${PROG} run-on-cluster --job-queue qtime --job-walltime 24:00:00 search-genomes -T 45:80 AND -O rod
  ${PROG} run-on-cluster --job-queue high_mem --job-memory 256gb --job-cpus 32 download-wf --use-gtdbtk-tree
  ${PROG} run-on-cluster --test
EOF
}

show_help() {
    case "$1" in
        setup)          help_setup ;;
        search-genomes) help_search ;;
        download-wf)    help_download ;;
        run-on-cluster) help_cluster ;;
        *)              help_main ;;
    esac
    exit 0
}

# Command line errors: only the error and a hint are printed (the help is shown only with -h/--help)
cli_error() {
    log "error" "$1"
    echo "Use ${PROG} ${2:+$2 }-h (or --help) to see the options." >&2
    exit 1
}

############ READING THE COMMAND LINE ############

SUBCOMMANDS=" setup search-genomes download-wf run-on-cluster "

# Options of each section: flags (no value) and options with a value
GLOBAL_FLAGS=" -h --help --check "
GLOBAL_VALUES=" -o --output-dir --refdb-dir --cpus --memory "
SETUP_FLAGS=" --from-source --from-zenodo --update-taxdump-file "
SETUP_VALUES=" "
SEARCH_FLAGS=" --force-selection --force-search "
SEARCH_VALUES=" -s --assembly-source "
SEARCH_FILTERS=" --gtdb-taxon --gtdb-taxon-file -a --accession -A --accession-file -t --taxid -f --taxid-file --ncbi-taxon -N --ncbi-taxon-file
 -i --isolation-source -I --isolation-source-file -g --genome-type --genome-origin -G --gc --genome-size --assembly-level
 -T --temp-opt -P --ph-opt -S --salt-opt --temp-growth --ph-growth --salt-growth -O --cell-shape -M --oxygen
 --gram-stain --motility --spore-formation --energy-source --electron-donor --carbon-source "
SEARCH_FILTERS="${SEARCH_FILTERS//$'\n'/ }"
DOWNLOAD_FLAGS=" --decompress --use-gtdbtk-tree --filter-mge --force-curation --run-busco --predict-complete-genes --export-all-hq "
DOWNLOAD_VALUES=" -j --download-threads --min-contig-length --max-contigs --max-n-bases --min-n50 --min-completeness
 --max-contamination --derep-method --derep-mode --derep-ani "
DOWNLOAD_VALUES="${DOWNLOAD_VALUES//$'\n'/ }"
CLUSTER_FLAGS=" --test --dry-run "
CLUSTER_VALUES=" --job-queue --job-memory --job-cpus --job-walltime --cluster-profile "

in_list() { [[ "$2" == *" $1 "* ]]; }

# Prints the sub-command that owns an option ("global" or nothing if unknown)
option_section() {
    if in_list "$1" "${GLOBAL_FLAGS}${GLOBAL_VALUES}"; then echo "global"
    elif in_list "$1" "${SETUP_FLAGS}${SETUP_VALUES}"; then echo "setup"
    elif in_list "$1" "${SEARCH_FLAGS}${SEARCH_VALUES}${SEARCH_FILTERS}"; then echo "search-genomes"
    elif in_list "$1" "${DOWNLOAD_FLAGS}${DOWNLOAD_VALUES}"; then echo "download-wf"
    elif in_list "$1" "${CLUSTER_FLAGS}${CLUSTER_VALUES}"; then echo "run-on-cluster"
    fi
}
takes_value() { in_list "$1" "${GLOBAL_VALUES}${SETUP_VALUES}${SEARCH_VALUES}${SEARCH_FILTERS}${DOWNLOAD_VALUES}${CLUSTER_VALUES}"; }
is_known_option() { [[ -n "$(option_section "$1")" ]]; }

# Defaults
PROKFINDER_DIR="prokfinder-results"
REFDB_DIR="${HOME}/prokfinder-refdb"
THREADS=4
MEMORY=""
CHECK_DEPS=0
FROM_SOURCE=0
FROM_ZENODO=0
UPDATE_TAXDUMP=0
REFDB_REGISTRY="${SCRIPT_DIR}/refdb-zenodo.tsv"
ZENODO_URL="https://$(pf_registry_value "${REFDB_REGISTRY}" HOST)/records/$(pf_registry_value "${REFDB_REGISTRY}" RECORD)"
OUTPUT_DIR_GIVEN=0
FORCE_SELECTION=0
ASSEMBLY_SOURCE="genbank"
DOWNLOAD_THREADS=10
DECOMPRESS=0
MIN_CONTIG_LENGTH=1000
QC_ARGS=()
USE_GTDBTK_TREE=0
RUN_BUSCO=0
PREDICT_COMPLETE_GENES=0
EXPORT_ALL_HQ=0
DEREP_METHOD="skder"
DEREP_MODE="greedy"
DEREP_ANI="99.5"
DEREP_SKDER_FLAGS_GIVEN=()   # --derep-mode / --derep-ani given (they are ignored with cidder)
FILTER_MGE=0
FORCE_CURATION=0
PBS_ARGS=()
declare -A RUN=()

# Selection filters: one id per filter (F1, F2...), its lines in the query file and the expression tokens
QUERY_LINES=()
EXPR_TOKENS=()
N_FILTERS=0
EXPR_PREV="start"     # start | filter | operator | open | close
EXPR_PREV_FLAG=""
EXPR_DEPTH=0

# Adds one value to the current filter (a value repeated in the same filter is added once)
declare -A VALUE_SEEN=()
add_value() {
    local LINE="FILTER"$'\t'"F${N_FILTERS}"$'\t'"$1"$'\t'"$2"
    [[ -z "${VALUE_SEEN[${LINE}]:-}" ]] || return 0
    VALUE_SEEN["${LINE}"]=1
    QUERY_LINES+=("${LINE}")
}
# Adds one value per comma-separated item
add_values_csv() {
    local ITEM
    local -a ITEMS
    IFS=',' read -ra ITEMS <<< "$2"
    for ITEM in "${ITEMS[@]}"; do
        ITEM="$(echo "${ITEM}" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
        [[ -z "${ITEM}" ]] || add_value "$1" "${ITEM}"
    done
}
# Adds one value per line of a list file: only the first column of a table (TAB-separated) is read, every \r is
# removed, the values are trimmed and empty lines are skipped. A first line that cannot be an accession (-A) is a
# header and is skipped (the header of --gtdb-taxon-file is found by the search module, with the GTDB tables).
add_values_file() {
    local LINE
    local N=0
    # A file that cannot be read makes the filter invalid (reported by the search module; see --force-search)
    if [[ ! -f "$2" || ! -r "$2" ]]; then
        QUERY_LINES+=("FILTER_ERROR"$'\t'"F${N_FILTERS}"$'\t'"$1"$'\t'"$2"$'\t'"list file not found or not readable")
        return 0
    fi
    while IFS= read -r LINE || [[ -n "${LINE}" ]]; do
        LINE="${LINE//$'\r'/}"
        LINE="${LINE%%$'\t'*}"
        LINE="${LINE#"${LINE%%[![:space:]]*}"}"
        LINE="${LINE%"${LINE##*[![:space:]]}"}"
        [[ -n "${LINE}" ]] || continue
        if [[ "${N}" -eq 0 ]] && { [[ "$1" == "ACCESSION" && ! "${LINE^^}" =~ ^GC[AF]_[0-9]+[.][0-9]+$ ]] \
                                   || [[ "$1" == "TAXID" && ! "${LINE}" =~ ^[0-9]+$ ]]; }; then
            log "warning" "First line of '$2' ('${LINE}') taken as a header and skipped."
            N=-1
            continue
        fi
        add_value "$1" "${LINE}"
        N=$((N < 0 ? 1 : N + 1))
    done < "$2"
    if [[ "${N}" -le 0 ]]; then
        QUERY_LINES+=("FILTER_ERROR"$'\t'"F${N_FILTERS}"$'\t'"$1"$'\t'"$2"$'\t'"no value found in the list file")
    fi
}

# A new filter: AND/OR must separate it from the previous filter
start_filter() {
    if [[ "${EXPR_PREV}" == "filter" || "${EXPR_PREV}" == "close" ]]; then
        cli_error "AND or OR is missing between ${EXPR_PREV_FLAG} and $1. Two filters must be joined with AND or OR (e.g., -T 45:80 AND -O rod)." search-genomes
    fi
    N_FILTERS=$((N_FILTERS + 1))
    EXPR_TOKENS+=("F${N_FILTERS}")
    QUERY_LINES+=("FILTER_FLAG"$'\t'"F${N_FILTERS}"$'\t'"$1")
    EXPR_PREV="filter"
    EXPR_PREV_FLAG="$1"
}

# Expression tokens: AND, OR, ( and )
expression_token() {
    local TOKEN="$1"
    case "${TOKEN}" in
        AND|OR)
            if [[ "${EXPR_PREV}" != "filter" && "${EXPR_PREV}" != "close" ]]; then
                cli_error "${TOKEN} must be between two selection filters (e.g., -T 45:80 ${TOKEN} -O rod)." search-genomes
            fi
            EXPR_PREV="operator"
            ;;
        "(")
            if [[ "${EXPR_PREV}" == "filter" || "${EXPR_PREV}" == "close" ]]; then
                cli_error "AND or OR is missing between ${EXPR_PREV_FLAG} and '('." search-genomes
            fi
            EXPR_DEPTH=$((EXPR_DEPTH + 1))
            EXPR_PREV="open"
            ;;
        ")")
            if [[ "${EXPR_PREV}" != "filter" && "${EXPR_PREV}" != "close" ]]; then
                cli_error "')' must close a group of filters (e.g., \"(\" -O rod OR -M anaerobe \")\")." search-genomes
            fi
            EXPR_DEPTH=$((EXPR_DEPTH - 1))
            [[ "${EXPR_DEPTH}" -ge 0 ]] || cli_error "')' without '('." search-genomes
            EXPR_PREV="close"
            EXPR_PREV_FLAG="')'"
            ;;
    esac
    EXPR_TOKENS+=("${TOKEN}")
}

COMMAND_LINE="$0 $*"
SECTION=""
JOB_ARGS=()   # the command line without the run-on-cluster sub-command and its options (for the PBS job)

while [[ $# -gt 0 ]]; do
    ARG="$1"

    # "--option=value" is accepted as "--option value"
    if [[ "${ARG}" == --*=* ]]; then
        shift
        set -- "${ARG%%=*}" "${ARG#*=}" "$@"
        ARG="$1"
    fi

    # Sub-commands
    if in_list "${ARG}" "${SUBCOMMANDS}"; then
        [[ -z "${RUN[${ARG}]:-}" ]] || cli_error "The sub-command ${ARG} was given more than once."
        RUN["${ARG}"]=1
        SECTION="${ARG}"
        [[ "${ARG}" == "run-on-cluster" ]] || JOB_ARGS+=("${ARG}")
        shift
        continue
    fi

    # AND, OR and parentheses (only between the filters of search-genomes)
    if [[ "${ARG^^}" == "AND" || "${ARG^^}" == "OR" || "${ARG}" == "(" || "${ARG}" == ")" ]]; then
        [[ "${SECTION}" == "search-genomes" ]] || cli_error "'${ARG}' is only used between the selection filters of search-genomes." "${SECTION}"
        TOKEN="${ARG}"
        [[ "${ARG}" == "(" || "${ARG}" == ")" ]] || TOKEN="${ARG^^}"
        expression_token "${TOKEN}"
        JOB_ARGS+=("${TOKEN}")
        shift
        continue
    fi

    if [[ "${ARG}" == "-h" || "${ARG}" == "--help" ]]; then
        show_help "${SECTION}"
    fi

    # Options that were renamed or removed (the message says which one to use)
    case "${ARG}" in
        --skip-busco) cli_error "--skip-busco does not exist anymore: BUSCO now runs only with download-wf --run-busco." "${SECTION}" ;;
        -p|--threads) cli_error "${ARG} does not exist anymore: use --cpus (the CPUs used by the programs)." "${SECTION}" ;;
        --queue)      cli_error "--queue does not exist anymore: use run-on-cluster --job-queue." "${SECTION}" ;;
        --mem)        cli_error "--mem does not exist anymore: use run-on-cluster --job-memory." "${SECTION}" ;;
        --walltime)   cli_error "--walltime does not exist anymore: use run-on-cluster --job-walltime." "${SECTION}" ;;
    esac

    OWNER="$(option_section "${ARG}")"
    if [[ -z "${OWNER}" ]]; then
        if [[ "${ARG}" == -* ]]; then
            cli_error "Unknown option: '${ARG}'." "${SECTION}"
        fi
        if [[ -z "${SECTION}" ]]; then
            cli_error "Unknown sub-command: '${ARG}'. Sub-commands: setup, search-genomes, download-wf, run-on-cluster."
        fi
        cli_error "Unexpected argument '${ARG}': it is neither an option nor the value of one. Several values of the same option are separated by commas, without spaces (e.g., --assembly-level complete,chromosome), each value with spaces between its own double quotes (e.g., -i \"hot spring\",geyser), and two filters are joined with AND or OR." "${SECTION}"
    fi
    if [[ "${OWNER}" != "global" && "${OWNER}" != "${SECTION}" ]]; then
        if [[ -z "${SECTION}" ]]; then
            cli_error "Option ${ARG} belongs to the sub-command ${OWNER}: write it after the sub-command (e.g., ${PROG} ${OWNER} ${ARG} ...)." "${OWNER}"
        fi
        cli_error "Option ${ARG} belongs to the sub-command ${OWNER}, not to ${SECTION}." "${OWNER}"
    fi

    VAL=""
    if takes_value "${ARG}"; then
        # The value is missing when the option is the last argument or is followed by another option or sub-command
        # (a negative number such as "-T -5:10" is a value, not an option)
        if [[ $# -lt 2 ]] || is_known_option "$2" || in_list "$2" "${SUBCOMMANDS}"; then
            cli_error "Option ${ARG} requires a value." "${OWNER/global/}"
        fi
        VAL="$2"
        shift 2
    else
        shift
    fi

    # Arguments kept for the PBS job (everything except the options of run-on-cluster)
    if [[ "${OWNER}" == "run-on-cluster" ]]; then
        PBS_ARGS+=("${ARG}" ${VAL:+"${VAL}"})
    else
        JOB_ARGS+=("${ARG}")
        takes_value "${ARG}" && JOB_ARGS+=("${VAL}")
    fi

    case "${ARG}" in
        # Global
        -o|--output-dir)              PROKFINDER_DIR="${VAL%/}"; OUTPUT_DIR_GIVEN=1 ;;
        --refdb-dir)                  REFDB_DIR="${VAL%/}" ;;
        --cpus)                       THREADS="${VAL}" ;;
        --memory)                     MEMORY="${VAL}" ;;
        --check)                      CHECK_DEPS=1 ;;
        # setup
        --from-source)                FROM_SOURCE=1 ;;
        --from-zenodo)                FROM_ZENODO=1 ;;
        --update-taxdump-file)        UPDATE_TAXDUMP=1 ;;
        # search-genomes: options
        -s|--assembly-source)         ASSEMBLY_SOURCE="${VAL,,}"; QUERY_LINES+=("ASSEMBLY_SOURCE"$'\t'"${VAL,,}") ;;
        --force-selection)            FORCE_SELECTION=1 ;;
        --force-search)               QUERY_LINES+=("FORCE_SEARCH"$'\t'"yes") ;;
        # search-genomes: filters
        --gtdb-taxon)                 start_filter "${ARG}"; add_values_csv GTDB_TAXON "${VAL}" ;;
        --gtdb-taxon-file)            start_filter "${ARG}"; add_values_file GTDB_TAXON_LIST "${VAL}" ;;
        -a|--accession)               start_filter "${ARG}"; add_values_csv ACCESSION "${VAL}" ;;
        -A|--accession-file)          start_filter "${ARG}"; add_values_file ACCESSION "${VAL}" ;;
        -i|--isolation-source)        start_filter "${ARG}"; add_values_csv ISOLATION_SOURCE "${VAL}" ;;
        -I|--isolation-source-file)   start_filter "${ARG}"; add_values_file ISOLATION_SOURCE "${VAL}" ;;
        -t|--taxid)                   start_filter "${ARG}"; add_values_csv TAXID "${VAL}" ;;
        -f|--taxid-file)              start_filter "${ARG}"; add_values_file TAXID "${VAL}" ;;
        --ncbi-taxon)                 start_filter "${ARG}"; add_values_csv TAXON_NAME "${VAL}" ;;
        -N|--ncbi-taxon-file)         start_filter "${ARG}"; add_values_file TAXON_NAME_LIST "${VAL}" ;;
        -g|--genome-type)             start_filter "${ARG}"; add_values_csv GENOME_TYPE "${VAL}" ;;
        --genome-origin)              start_filter "${ARG}"; add_values_csv GENOME_ORIGIN "${VAL}" ;;
        -G|--gc)                      start_filter "${ARG}"; add_value GC "${VAL}" ;;
        --genome-size)                start_filter "${ARG}"; add_value GENOME_SIZE "${VAL}" ;;
        --assembly-level)             start_filter "${ARG}"; add_values_csv ASSEMBLY_LEVEL "${VAL}" ;;
        -T|--temp-opt)                start_filter "${ARG}"; add_value BACDIVE_RANGE "temperature_opt=${VAL}" ;;
        -P|--ph-opt)                  start_filter "${ARG}"; add_value BACDIVE_RANGE "ph_opt=${VAL}" ;;
        -S|--salt-opt)                start_filter "${ARG}"; add_value BACDIVE_RANGE "halophily_opt=${VAL}" ;;
        --temp-growth)                start_filter "${ARG}"; add_value BACDIVE_RANGE "temperature_preference=${VAL}" ;;
        --ph-growth)                  start_filter "${ARG}"; add_value BACDIVE_RANGE "ph_preference=${VAL}" ;;
        --salt-growth)                start_filter "${ARG}"; add_value BACDIVE_RANGE "halophily_preference=${VAL}" ;;
        -O|--cell-shape)              start_filter "${ARG}"; add_value BACDIVE_CLASS "cell_shape=${VAL}" ;;
        -M|--oxygen)                  start_filter "${ARG}"; add_value BACDIVE_CLASS "oxygen_tolerance=${VAL}" ;;
        --gram-stain)                 start_filter "${ARG}"; add_value BACDIVE_CLASS "gram_stain=${VAL}" ;;
        --motility)                   start_filter "${ARG}"; add_value BACDIVE_CLASS "motility=${VAL}" ;;
        --spore-formation)            start_filter "${ARG}"; add_value BACDIVE_CLASS "spore_formation=${VAL}" ;;
        --energy-source)              start_filter "${ARG}"; add_value BACDIVE_CLASS "energy_source=${VAL}" ;;
        --electron-donor)             start_filter "${ARG}"; add_value BACDIVE_CLASS "electron_donor=${VAL}" ;;
        --carbon-source)              start_filter "${ARG}"; add_value BACDIVE_CLASS "carbon_source=${VAL}" ;;
        # download-wf
        -j|--download-threads)        DOWNLOAD_THREADS="${VAL}" ;;
        --decompress)                 DECOMPRESS=1 ;;
        --min-contig-length)          MIN_CONTIG_LENGTH="${VAL}" ;;
        --max-contigs|--max-n-bases|--min-n50|--min-completeness|--max-contamination) QC_ARGS+=("${ARG}" "${VAL}") ;;
        --use-gtdbtk-tree)            USE_GTDBTK_TREE=1 ;;
        --run-busco)                  RUN_BUSCO=1 ;;
        --predict-complete-genes)     PREDICT_COMPLETE_GENES=1 ;;
        --export-all-hq)              EXPORT_ALL_HQ=1 ;;
        --derep-method)               DEREP_METHOD="${VAL,,}" ;;
        --derep-mode)                 DEREP_MODE="${VAL,,}"; DEREP_SKDER_FLAGS_GIVEN+=("${ARG}") ;;
        --derep-ani)                  DEREP_ANI="${VAL}"; DEREP_SKDER_FLAGS_GIVEN+=("${ARG}") ;;
        --filter-mge)                 FILTER_MGE=1 ;;
        --force-curation)             FORCE_CURATION=1 ;;
    esac
done

# Reference databases (shared by every run and every results folder)
REF_DIR="${REFDB_DIR}"
NCBI_DIR="${REF_DIR}/NCBI"
BACDIVE_DIR="${REF_DIR}/BACDIVE"
GTDB_DIR="${REF_DIR}/GTDB"
SEARCH_CHECKPOINT="${PROKFINDER_DIR}/SEARCH-GENOMES-COMPLETED.txt"
SEARCH_ERRORS="${PROKFINDER_DIR}/SEARCH-GENOMES-ERRORS.tsv"   # invalid values and filters of the search
NOT_SELECTED_FILE=""   # accessions asked that were not selected (set when the results folder is known)

############ OTHER RUNS IN THE RESULTS FOLDER ############
#   Only one run may write to a results folder at a time. Before anything is written, Prokfinder looks for the jobs
#   submitted for the folder (PBS-JOBS/submitted-jobs.tsv) that are still queued or running, and for the run marked
#   in <results>/.prokfinder-running (a run outside PBS, e.g., on the login node). The user can cancel them
#   (qdel / kill) or use another results folder.

ACTIVE_JOBS=()      # "<job id> TAB <PBS state>" of the active jobs of this folder
ACTIVE_PROCESS=""   # a run outside PBS that is still writing to the folder
ACTIVE_PID=""       # its PID, when it runs on this host (so it can be stopped)
RUN_FILE="$(pf_run_file "${PROKFINDER_DIR}")"

# Usage: run_file_field <field>
run_file_field() { sed -n "s/^$1=//p" "${RUN_FILE}" 2>/dev/null | awk 'NR == 1'; }

find_active_runs() {
    local JOB REST STATE HOST PID RUN_JOB JOBS_FILE
    JOBS_FILE="${PROKFINDER_DIR}/PBS-JOBS/$(pf_pbs_jobs_file_name)"
    local -A SEEN=()
    ACTIVE_JOBS=()
    ACTIVE_PROCESS=""
    ACTIVE_PID=""
    # (the job running this script, if any, is not another run)
    SEEN["${PBS_JOBID:-none}"]=1
    if [[ -f "${JOBS_FILE}" ]] && command -v qstat >/dev/null 2>&1; then
        while IFS=$'\t' read -r JOB REST; do
            [[ -n "${JOB}" && -z "${SEEN[${JOB}]:-}" ]] || continue
            SEEN["${JOB}"]=1
            STATE="$(pf_job_state "${JOB}")"
            [[ -z "${STATE}" || "${STATE}" == "F" || "${STATE}" == "X" ]] || ACTIVE_JOBS+=("${JOB}"$'\t'"${STATE}")
        done < <(tail -n 50 "${JOBS_FILE}")
    fi
    [[ -f "${RUN_FILE}" ]] || return 0
    HOST="$(run_file_field host)"
    PID="$(run_file_field pid)"
    RUN_JOB="$(run_file_field job)"
    if [[ -n "${RUN_JOB}" ]]; then
        if [[ -z "${SEEN[${RUN_JOB}]:-}" ]]; then
            STATE="$(pf_job_state "${RUN_JOB}")"
            [[ -z "${STATE}" || "${STATE}" == "F" || "${STATE}" == "X" ]] || ACTIVE_JOBS+=("${RUN_JOB}"$'\t'"${STATE}")
        fi
    elif [[ "${HOST}" == "$(hostname)" ]]; then
        if [[ "${PID}" =~ ^[0-9]+$ && "${PID}" != "$$" ]] && kill -0 "${PID}" 2>/dev/null; then
            ACTIVE_PROCESS="PID ${PID} on ${HOST}, started on $(run_file_field started): $(run_file_field command)"
            ACTIVE_PID="${PID}"
        fi
    else
        ACTIVE_PROCESS="PID ${PID} on ${HOST} (it cannot be checked from $(hostname)), started on $(run_file_field started): $(run_file_field command)"
    fi
}

# Stops when another run is using the results folder, unless the user cancels it (only asked on a terminal)
resolve_active_runs() {
    local ENTRY ANSWER WAITED=0
    local -a JOB_IDS=()
    [[ "${#ACTIVE_JOBS[@]}" -gt 0 || -n "${ACTIVE_PROCESS}" ]] || return 0

    log "warning" "Another Prokfinder run is using the results folder $(absolute_path "${PROKFINDER_DIR}"):"
    for ENTRY in ${ACTIVE_JOBS[@]+"${ACTIVE_JOBS[@]}"}; do
        JOB_IDS+=("${ENTRY%%$'\t'*}")
        case "${ENTRY#*$'\t'}" in
            Q) log "warning" "  PBS job ${ENTRY%%$'\t'*} (queued)" ;;
            R) log "warning" "  PBS job ${ENTRY%%$'\t'*} (running)" ;;
            *) log "warning" "  PBS job ${ENTRY%%$'\t'*} (state ${ENTRY#*$'\t'})" ;;
        esac
    done
    [[ -z "${ACTIVE_PROCESS}" ]] || log "warning" "  run outside PBS: ${ACTIVE_PROCESS}"

    if [[ -n "${ACTIVE_PROCESS}" && -z "${ACTIVE_PID}" ]]; then
        cli_error "Two runs cannot write to the same results folder. Wait for the other run to finish or use another results folder (-o <dir>). If it is not running anymore, delete ${RUN_FILE}."
    fi

    if [[ -t 0 && -z "${PBS_JOBID:-}" ]]; then
        read -r -p "Cancel it (${JOB_IDS[*]:+qdel ${JOB_IDS[*]}}${ACTIVE_PID:+${JOB_IDS[*]:+, }kill ${ACTIVE_PID}}) and go on with this run? [y/N] " ANSWER || ANSWER=""
        if [[ "${ANSWER}" =~ ^[yYsS] ]]; then
            [[ "${#JOB_IDS[@]}" -eq 0 ]] || qdel "${JOB_IDS[@]}" || cli_error "qdel failed to cancel ${JOB_IDS[*]}."
            [[ -z "${ACTIVE_PID}" ]] || kill "${ACTIVE_PID}" 2>/dev/null || true
            # The cancelled runs take a few seconds to stop
            find_active_runs
            while [[ "${#ACTIVE_JOBS[@]}" -gt 0 || -n "${ACTIVE_PROCESS}" ]] && (( WAITED < 120 )); do
                sleep 3
                WAITED=$((WAITED + 3))
                find_active_runs
            done
            if [[ "${#ACTIVE_JOBS[@]}" -gt 0 || -n "${ACTIVE_PROCESS}" ]]; then
                cli_error "The other run did not stop after ${WAITED} s. Check it with qstat -u ${USER:-$(whoami)} and run Prokfinder again."
            fi
            log "message" "The other run was cancelled; going on with this one."
            return 0
        fi
    fi
    cli_error "Two runs cannot write to the same results folder. Cancel the other one (${JOB_IDS[*]:+qdel ${JOB_IDS[*]}}${ACTIVE_PID:+${JOB_IDS[*]:+, }kill ${ACTIVE_PID}}) or use another results folder (-o <dir>)."
}

# Runs that do not write to the results folder are not checked: run-on-cluster --dry-run/--test only write a
# .pbs script
CHECK_ACTIVE_RUNS=1
if [[ -n "${RUN[run-on-cluster]:-}" && ( "${PBS_ARGS[*]:-}" == *--dry-run* || "${PBS_ARGS[*]:-}" == *--test* ) ]]; then
    CHECK_ACTIVE_RUNS=0
fi

# State of the reference databases: REFDB_MISSING[<DB>] = 1 (not installed) or REFDB_OUTDATED[<DB>] = 1 (installed by
# an older Prokfinder, whose tables have another format)
declare -A REFDB_MISSING=()
declare -A REFDB_OUTDATED=()
# Normalization of the NCBI TaxIDs (normalize-ncbi-taxids.sh), checked only when the three databases are installed
# and current: TAXID_MISSING = 1 without its checkpoint; TAXID_DATE = the day it was made
TAXID_MISSING=0
TAXID_DATE=""
# Usage: refdb_dir_of NCBI|BACDIVE|GTDB
refdb_dir_of() {
    case "$1" in
        NCBI)    echo "${NCBI_DIR}" ;;
        BACDIVE) echo "${BACDIVE_DIR}" ;;
        GTDB)    echo "${GTDB_DIR}" ;;
    esac
}
check_refdb_state() {
    local DB DB_DIR FORMAT_VAR
    REFDB_MISSING=()
    REFDB_OUTDATED=()
    TAXID_MISSING=0
    TAXID_DATE=""
    for DB in NCBI BACDIVE GTDB; do
        DB_DIR="$(refdb_dir_of "${DB}")"
        FORMAT_VAR="PF_REFDB_FORMAT_${DB}"
        if [[ ! -f "$(pf_completed_marker "${DB_DIR}")" ]]; then
            REFDB_MISSING["${DB}"]=1
        elif ! pf_refdb_format_ok "${DB_DIR}" "${!FORMAT_VAR}"; then
            REFDB_OUTDATED["${DB}"]=1
        fi
    done
    if [[ "${#REFDB_MISSING[@]}" -eq 0 && "${#REFDB_OUTDATED[@]}" -eq 0 ]]; then
        if [[ -f "$(pf_taxid_marker "${NCBI_DIR}")" ]]; then
            TAXID_DATE="$(pf_taxid_marker_value "${NCBI_DIR}" date)"
        else
            TAXID_MISSING=1
        fi
    fi
}
check_refdb_state

############ DEPENDENCIES ############
#   setup and search-genomes (the genome search) only need the NCBI Datasets programs and taxonkit, besides common
#   Unix tools; download-wf (the rest of the pipeline) also needs the genome analysis programs. The lists below are
#   used both by the checks made before a run and by --check.

# <program>|<how to install it>
DEPS_SEARCH=(
    "datasets|conda install -c conda-forge ncbi-datasets-cli"
    "dataformat|conda install -c conda-forge ncbi-datasets-cli (installed together with datasets)"
    "taxonkit|conda install -c bioconda taxonkit (used by search-genomes to convert taxon names to TaxIDs)"
)
DEPS_DOWNLOAD=(
    "seqkit|conda install -c bioconda seqkit"
    "checkm2|conda install -c bioconda checkm2"
    "busco|conda install -c bioconda busco (only needed with download-wf --run-busco)"
    "skder|conda install -c bioconda skder (also installs cidder)"
)
PYRODIGAL_HINT="pip install pyrodigal (or conda install -c bioconda pyrodigal; it comes with skder)"
DEPS_OPTIONAL=(
    "gtdbtk|conda install -c bioconda gtdbtk (ANI of the genomes that are not in the GTDB tables; GTDB tree with download-wf --use-gtdbtk-tree)"
    "Rscript|conda install -c conda-forge r-base (graphs of the final results)"
)
# Unix tools used by setup and the other steps (usually already installed)
DEPS_SYSTEM=(awk sort gzip tar curl unzip md5sum jq gawk)

install_hint() {
    local ENTRY
    for ENTRY in "${DEPS_SEARCH[@]}" "${DEPS_DOWNLOAD[@]}" "${DEPS_OPTIONAL[@]}"; do
        if [[ "${ENTRY%%|*}" == "$1" ]]; then
            echo "${ENTRY#*|}"
            return 0
        fi
    done
    echo "install it with the package manager of the system (e.g., apt install $1) or with conda"
}

# Prints the first line printed by a program to get its version (the program runs from its own environment, see
# run_in_own_env)
tool_version() {
    local VERSION
    case "$1" in
        seqkit|dataformat|taxonkit) VERSION="$(run_in_own_env "$1" version 2>&1 | head -n 1)" || true ;;
        *)                          VERSION="$(run_in_own_env "$1" --version 2>&1 | head -n 1)" || true ;;
    esac
    [[ "${VERSION}" != "undefined" ]] || VERSION=""
    echo "${VERSION:-(version not reported)}"
}

# Prints what is wrong with CHECKM2DB / GTDBTK_DATA_PATH (nothing when they are fine)
checkm2db_problem() {
    if [[ -z "${CHECKM2DB:-}" ]]; then
        echo "CHECKM2DB is not set. It must be the path of the CheckM2 database file, e.g. export CHECKM2DB=/path/CheckM2_database/uniref100.KO.1.dmnd (download it with: checkm2 database --download; on the cluster, the checkm2 module sets it)."
    elif [[ ! -f "${CHECKM2DB}" || ! -r "${CHECKM2DB}" ]]; then
        echo "CHECKM2DB must point to the database file itself (uniref100.KO.1.dmnd); not found or not readable: ${CHECKM2DB}"
    fi
}
gtdbtk_data_problem() {
    if [[ -z "${GTDBTK_DATA_PATH:-}" || ! -d "${GTDBTK_DATA_PATH}" ]]; then
        echo "GTDBTK_DATA_PATH is not set or is not a folder. It must point to the GTDB-Tk reference package (on the cluster, the gtdbtk module sets it)."
    fi
}

# --check: lists the dependencies of the genome search and of the complete pipeline, and the reference databases
show_dependencies() {
    local GREEN="" RED="" YELLOW="" RESET="" ENTRY NAME TOOL DB
    local MISSING_SEARCH=0 MISSING_FULL=0 REFDB_NOTE=""
    local -a MISSING_SYSTEM=()
    if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
        GREEN=$'\033[1;32m'; RED=$'\033[1;31m'; YELLOW=$'\033[1;33m'; RESET=$'\033[0m'
    fi
    dep_ok()      { printf "  ${GREEN}%-9s${RESET} %-17s %s\n" "[OK]" "$1" "$2"; }
    dep_missing() { printf "  ${RED}%-9s${RESET} %-17s %s\n" "[MISSING]" "$1" "$2"; }
    dep_absent()  { printf "  ${YELLOW}%-9s${RESET} %-17s %s\n" "[--]" "$1" "$2"; }
    # Usage: program_line <program|hint> <dep_missing|dep_absent>; returns 1 when the program is not found
    program_line() {
        NAME="${1%%|*}"
        if command -v "${NAME}" >/dev/null 2>&1; then
            dep_ok "${NAME}" "$(tool_version "${NAME}")"
        else
            "$2" "${NAME}" "install: ${1#*|}"
            return 1
        fi
    }

    echo "Prokfinder ${PROKFINDER_VERSION} - dependencies"
    echo
    echo "Genome search (setup and search-genomes):"
    for ENTRY in "${DEPS_SEARCH[@]}"; do
        program_line "${ENTRY}" dep_missing || MISSING_SEARCH=$((MISSING_SEARCH + 1))
    done
    for TOOL in "${DEPS_SYSTEM[@]}"; do
        command -v "${TOOL}" >/dev/null 2>&1 || MISSING_SYSTEM+=("${TOOL}")
    done
    if [[ "${#MISSING_SYSTEM[@]}" -eq 0 ]]; then
        dep_ok "Unix tools" "${DEPS_SYSTEM[*]}"
    else
        dep_missing "Unix tools" "${MISSING_SYSTEM[*]} (install with the package manager of the system or with conda)"
        MISSING_SEARCH=$((MISSING_SEARCH + ${#MISSING_SYSTEM[@]}))
    fi

    echo
    echo "Complete pipeline (download-wf), in addition:"
    for ENTRY in "${DEPS_DOWNLOAD[@]}"; do
        program_line "${ENTRY}" dep_missing || MISSING_FULL=$((MISSING_FULL + 1))
    done
    PYTHON_PYRODIGAL="$(pf_python_with_pyrodigal)"
    if [[ -n "${PYTHON_PYRODIGAL}" ]]; then
        dep_ok "pyrodigal" "$("${PYTHON_PYRODIGAL}" -c 'import pyrodigal; print("pyrodigal", pyrodigal.__version__)') (${PYTHON_PYRODIGAL})"
    else
        dep_missing "pyrodigal" "install: ${PYRODIGAL_HINT}"
        MISSING_FULL=$((MISSING_FULL + 1))
    fi
    if [[ -z "$(checkm2db_problem)" ]]; then
        dep_ok "CHECKM2DB" "${CHECKM2DB}"
    else
        dep_missing "CHECKM2DB" "not set or not a file: path of the CheckM2 database (uniref100.KO.1.dmnd; download it with: checkm2 database --download)"
        MISSING_FULL=$((MISSING_FULL + 1))
    fi

    echo
    echo "Optional:"
    for ENTRY in "${DEPS_OPTIONAL[@]}"; do
        program_line "${ENTRY}" dep_absent || true
    done
    if [[ -z "$(gtdbtk_data_problem)" ]]; then
        dep_ok "GTDBTK_DATA_PATH" "${GTDBTK_DATA_PATH}"
    else
        dep_absent "GTDBTK_DATA_PATH" "not set (reference package of GTDB-Tk, needed by gtdbtk)"
    fi
    if [[ -n "${NCBI_API_KEY:-}" ]]; then
        dep_ok "NCBI_API_KEY" "set (datasets: up to 10 requests per second)"
    else
        dep_absent "NCBI_API_KEY" "not set (datasets: up to 5 requests per second)"
    fi

    echo
    echo "Reference databases (${REF_DIR}):"
    for DB in NCBI BACDIVE GTDB; do
        if [[ -n "${REFDB_MISSING[${DB}]:-}" ]]; then
            dep_absent "${DB}" "not installed"
            REFDB_NOTE=" (install the reference databases first: ${PROG} setup)"
        elif [[ -n "${REFDB_OUTDATED[${DB}]:-}" ]]; then
            dep_absent "${DB}" "installed by an older Prokfinder"
            REFDB_NOTE=" (update the reference databases first: ${PROG} setup)"
        else
            dep_ok "${DB}" "installed"
        fi
    done

    echo
    if [[ "${MISSING_SEARCH}" -eq 0 ]]; then
        echo "Genome search (setup, search-genomes): ${GREEN}ready${RESET}${REFDB_NOTE}"
    else
        echo "Genome search (setup, search-genomes): ${RED}${MISSING_SEARCH} missing${RESET}"
    fi
    if [[ $((MISSING_SEARCH + MISSING_FULL)) -eq 0 ]]; then
        echo "Complete pipeline (download-wf): ${GREEN}ready${RESET}"
    else
        echo "Complete pipeline (download-wf): ${RED}$((MISSING_SEARCH + MISSING_FULL)) missing${RESET}"
    fi
    if command -v qsub >/dev/null 2>&1 && ! command -v seqkit >/dev/null 2>&1; then
        echo "On the cluster, the programs are loaded by the environment modules of the job: use run-on-cluster --test."
    fi
    [[ $((MISSING_SEARCH + MISSING_FULL)) -eq 0 ]]
}

if [[ "${CHECK_DEPS}" -eq 1 ]]; then
    STATUS=0
    show_dependencies || STATUS=1
    exit "${STATUS}"
fi

############ CHECKING THE COMMAND LINE ############

if [[ "${#RUN[@]}" -eq 0 ]]; then
    cli_error "No sub-command given. Sub-commands: setup, search-genomes, download-wf, run-on-cluster."
fi
if [[ -n "${RUN[run-on-cluster]:-}" && "${#RUN[@]}" -eq 1 && "${PBS_ARGS[*]:-}" != *--test* ]]; then
    cli_error "run-on-cluster needs another sub-command to run on the cluster (setup, search-genomes and/or download-wf), or --test." run-on-cluster
fi

if [[ -n "${RUN[setup]:-}" ]]; then
    [[ $(( FROM_SOURCE + FROM_ZENODO + UPDATE_TAXDUMP )) -le 1 ]] \
        || cli_error "--from-source, --from-zenodo and --update-taxdump-file cannot be used together: each one does a different part of the setup." setup
    # (the TaxIDs of tables installed by these options are normalized afterwards: by setup or --update-taxdump-file)
    if [[ $(( FROM_SOURCE + FROM_ZENODO )) -gt 0 && ( -n "${RUN[search-genomes]:-}" || -n "${RUN[download-wf]:-}" ) ]]; then
        cli_error "setup --from-source and setup --from-zenodo do not normalize the NCBI TaxIDs, which search-genomes and download-wf need: run '${PROG} setup' (or '${PROG} setup --update-taxdump-file') after them, and then the other sub-commands." setup
    fi
fi

if [[ -n "${RUN[search-genomes]:-}" ]]; then
    [[ "${N_FILTERS}" -gt 0 ]] || cli_error "search-genomes needs at least one selection filter." search-genomes
    if [[ "${EXPR_PREV}" == "operator" || "${EXPR_PREV}" == "open" ]]; then
        cli_error "The selection filters cannot end with AND, OR or '('." search-genomes
    fi
    [[ "${EXPR_DEPTH}" -eq 0 ]] || cli_error "'(' without ')' in the selection filters." search-genomes
    [[ "${ASSEMBLY_SOURCE}" == "genbank" || "${ASSEMBLY_SOURCE}" == "refseq" ]] \
        || cli_error "Invalid -s/--assembly-source '${ASSEMBLY_SOURCE}'. Must be genbank or refseq." search-genomes
fi

[[ "${THREADS}" =~ ^[1-9][0-9]*$ ]] || cli_error "Invalid number of CPUs '--cpus ${THREADS}'. It must be a positive integer."
# RAM the programs may use (GB): --memory, or the RAM of the computer
if [[ -n "${MEMORY}" ]]; then
    MEMORY_GB="$(pf_memory_gb "${MEMORY}")" && [[ "${MEMORY_GB}" -ge 1 ]] \
        || cli_error "Invalid --memory '${MEMORY}'. It must be like 16gb, 16000mb or only the number in GB (at least 1 GB)."
else
    MEMORY_GB="$(pf_system_memory_gb)"
fi
# Inside a PBS job, the programs cannot use more CPUs than the job asked for (PBS kills the job)
if [[ -n "${PBS_JOBID:-}" && "${NCPUS:-}" =~ ^[1-9][0-9]*$ ]] && (( THREADS > NCPUS )); then
    log "warning" "--cpus ${THREADS} is larger than the CPUs of the PBS job (${NCPUS}); using ${NCPUS}."
    THREADS="${NCPUS}"
fi
if [[ -n "${RUN[download-wf]:-}" ]]; then
    if [[ ! "${DOWNLOAD_THREADS}" =~ ^[0-9]+$ ]] || (( DOWNLOAD_THREADS < 1 || DOWNLOAD_THREADS > 30 )); then
        cli_error "Invalid -j/--download-threads '${DOWNLOAD_THREADS}'. It must be an integer from 1 to 30." download-wf
    fi
    [[ "${MIN_CONTIG_LENGTH}" =~ ^[0-9]+$ ]] || cli_error "Invalid --min-contig-length '${MIN_CONTIG_LENGTH}'. It must be an integer." download-wf
    for (( I = 0; I < ${#QC_ARGS[@]}; I += 2 )); do
        case "${QC_ARGS[$I]}" in
            --max-contigs|--max-n-bases|--min-n50)
                [[ "${QC_ARGS[$((I + 1))]}" =~ ^[0-9]+$ ]] || cli_error "Invalid ${QC_ARGS[$I]} '${QC_ARGS[$((I + 1))]}'. It must be an integer." download-wf ;;
            *)
                if [[ ! "${QC_ARGS[$((I + 1))]}" =~ ^[0-9]+([.][0-9]+)?$ ]] || ! awk -v v="${QC_ARGS[$((I + 1))]}" 'BEGIN { exit !(v + 0 <= 100) }'; then
                    cli_error "Invalid ${QC_ARGS[$I]} '${QC_ARGS[$((I + 1))]}'. It must be a percentage from 0 to 100." download-wf
                fi ;;
        esac
    done
    [[ "${DEREP_MODE}" == "greedy" || "${DEREP_MODE}" == "dynamic" ]] \
        || cli_error "Invalid --derep-mode '${DEREP_MODE}'. Must be greedy or dynamic." download-wf
    [[ "${DEREP_METHOD}" == "skder" || "${DEREP_METHOD}" == "cidder" ]] \
        || cli_error "Invalid --derep-method '${DEREP_METHOD}'. Must be skder or cidder." download-wf
    if [[ "${DEREP_METHOD}" == "cidder" && "${#DEREP_SKDER_FLAGS_GIVEN[@]}" -gt 0 ]]; then
        log "warning" "${DEREP_SKDER_FLAGS_GIVEN[*]} ignored: they are options of skDER, and --derep-method is cidder."
    fi
    if [[ ! "${DEREP_ANI}" =~ ^[0-9]+([.][0-9]+)?$ ]] || ! awk -v v="${DEREP_ANI}" 'BEGIN { exit !(v + 0 > 0 && v + 0 <= 100) }'; then
        cli_error "Invalid --derep-ani '${DEREP_ANI}'. It must be a percentage greater than 0 and at most 100 (e.g., 99.5)." download-wf
    fi
fi

# Other runs using the results folder (they are dealt with after the command line is checked)
[[ "${CHECK_ACTIVE_RUNS}" -eq 0 ]] || find_active_runs

# The selection query is checked now, before anything is run (the search module has the rules of every filter)
make_temp_dir WORK_DIR
QUERY_TMP="${WORK_DIR}/genome-selection-query.txt"
if [[ -n "${RUN[search-genomes]:-}" ]]; then
    {
        echo "# Prokfinder genome selection query (${PROKFINDER_VERSION})"
        echo "# Command: ${COMMAND_LINE}"
        echo "# FILTER <TAB> <id> <TAB> <key> <TAB> <value>: lines with the same id are one filter (its values combined with OR)"
        printf '%s\n' "${QUERY_LINES[@]}"
        printf 'EXPRESSION\t%s\n' "${EXPR_TOKENS[*]}"
    } > "${QUERY_TMP}"
    # (the GTDB taxon names are checked with the GTDB tables of the reference folder, when it is installed; the
    # errors file is not written while another run uses the results folder)
    ERRORS_ARGS=(--errors-file "${SEARCH_ERRORS}")
    [[ "${#ACTIVE_JOBS[@]}" -eq 0 && -z "${ACTIVE_PROCESS}" ]] || ERRORS_ARGS=()
    bash "${MODULES_DIR}/search-genomes-in-reference-db.sh" -q "${QUERY_TMP}" --validate-only \
        --gtdb-dir "${GTDB_DIR}" --taxdump-dir "$(pf_ncbi_taxdump_dir "${NCBI_DIR}")" ${ERRORS_ARGS[@]+"${ERRORS_ARGS[@]}"} \
        || { echo "Use ${PROG} search-genomes -h (or --help) to see the options." >&2; exit 1; }
fi

# setup --from-source with databases already installed (from the sources or from Zenodo) is a full update: they are
# downloaded again from the sources. It takes hours, so it is confirmed on the terminal of the user (with
# run-on-cluster, here, before the job is submitted; the job, with no terminal, does not ask). The databases installed by a
# first setup --from-source that was interrupted (listed in <refdb>/.from-source-install.state) are not updated: the
# same command goes on with the ones that are missing.
SOURCE_INSTALL_STATE="${REF_DIR}/.from-source-install.state"
declare -A REFDB_FULL_UPDATE=()
if [[ -n "${RUN[setup]:-}" && "${FROM_SOURCE}" -eq 1 ]]; then
    for DB in NCBI BACDIVE GTDB; do
        if [[ -z "${REFDB_MISSING[${DB}]:-}" ]] && ! grep -qx "${DB}" "${SOURCE_INSTALL_STATE}" 2>/dev/null; then
            REFDB_FULL_UPDATE["${DB}"]=1
        fi
    done
fi
# Prints the warning about the full update (one line)
full_update_warning() {
    local DB SIZE
    local -a DBS=() DIRS=()
    for DB in NCBI BACDIVE GTDB; do
        [[ -z "${REFDB_FULL_UPDATE[${DB}]:-}" ]] || { DBS+=("${DB}"); DIRS+=("$(refdb_dir_of "${DB}")"); }
    done
    SIZE="$(du -shc "${DIRS[@]}" 2>/dev/null | awk 'END { print $1 }')" || SIZE="?"
    echo "setup --from-source with reference databases already installed is a full update: ${DBS[*]} will be downloaded again from their sources (NCBI, BacDive API, GTDB) and their tables rebuilt. It takes some hours, needs the network the whole time and free disk space for a second copy of each database (${SIZE:-?} now in ${REF_DIR}): the current database is replaced only when its new copy is complete."
}
# (inside a PBS job there is no terminal: run-on-cluster asked before submitting it)
if [[ "${#REFDB_FULL_UPDATE[@]}" -gt 0 && -z "${PBS_JOBID:-}" ]]; then
    if [[ -t 0 ]]; then
        log "warning" "$(full_update_warning)"
        read -r -p "Continue? [y/N] " ANSWER || ANSWER=""
        if [[ ! "${ANSWER}" =~ ^[yYsS] ]]; then
            log "message" "Full update cancelled: nothing was changed."
            exit 1
        fi
    else
        cli_error "$(full_update_warning) It must be confirmed on a terminal (run-on-cluster asks before submitting the job)." setup
    fi
fi

# search-genomes and download-wf need the reference databases installed by setup
if [[ -z "${RUN[setup]:-}" && ( -n "${RUN[search-genomes]:-}" || -n "${RUN[download-wf]:-}" ) ]]; then
    if [[ "${#REFDB_MISSING[@]}" -gt 0 ]]; then
        cli_error "Reference databases not found in ${REF_DIR} (missing: $(for DB in NCBI BACDIVE GTDB; do [[ -n "${REFDB_MISSING[${DB}]:-}" ]] && printf "%s " "${DB}"; done | sed "s/ $//")). Install them first with: ${PROG} setup (it can be given together with the other sub-commands, e.g., ${PROG} setup search-genomes ...)."
    fi
    if [[ "${#REFDB_OUTDATED[@]}" -gt 0 ]]; then
        cli_error "The reference databases in ${REF_DIR} were installed by an older version of Prokfinder (tables to update: $(for DB in NCBI BACDIVE GTDB; do [[ -n "${REFDB_OUTDATED[${DB}]:-}" ]] && printf "%s " "${DB}"; done | sed "s/ $//")). Update them with: ${PROG} setup (databases built from the sources are rebuilt from the files already downloaded; the ones from Zenodo are downloaded again as the new package)."
    fi
    if [[ "${TAXID_MISSING}" -eq 1 ]]; then
        cli_error "The NCBI TaxIDs of the reference databases in ${REF_DIR} were not normalized (the tables were installed or changed without the taxdump, or the normalization was interrupted). Run: ${PROG} setup (or ${PROG} setup --update-taxdump-file)."
    fi
    if [[ -n "${TAXID_DATE}" && "${TAXID_DATE}" < "$(date +%F)" ]]; then
        log "warning" "The NCBI TaxIDs were normalized on ${TAXID_DATE}, with the taxdump of that day. To use the current NCBI taxonomy, run: ${PROG} setup --update-taxdump-file"
    fi
fi

# setup --update-taxdump-file needs the databases installed and current (it only downloads the taxdump and normalizes)
if [[ -n "${RUN[setup]:-}" && "${UPDATE_TAXDUMP}" -eq 1 ]] && [[ "${#REFDB_MISSING[@]}" -gt 0 || "${#REFDB_OUTDATED[@]}" -gt 0 ]]; then
    cli_error "--update-taxdump-file needs the reference databases installed and current in ${REF_DIR}. Install or update them first with: ${PROG} setup" setup
fi

# download-wf works on the genomes selected by search-genomes (in this command or before, in the same results folder)
if [[ -n "${RUN[download-wf]:-}" && -z "${RUN[search-genomes]:-}" && ! -f "${SEARCH_CHECKPOINT}" ]]; then
    cli_error "download-wf needs the genomes selected by search-genomes, but ${SEARCH_CHECKPOINT} was not found. Run search-genomes first (it can be in the same command: ${PROG} search-genomes ... download-wf ...), with the same -o/--output-dir." download-wf
fi

# No -o: a new search in the default output directory, which already has the files of a previous run, can replace
# its results. It is confirmed on a terminal (with run-on-cluster, before the job is submitted; the job does not ask)
if [[ "${OUTPUT_DIR_GIVEN}" -eq 0 && "${CHECK_ACTIVE_RUNS}" -eq 1 && -z "${PBS_JOBID:-}" && -n "${RUN[search-genomes]:-}" \
        && -d "${PROKFINDER_DIR}" && -n "$(ls -A "${PROKFINDER_DIR}" 2>/dev/null)" ]]; then
    log "warning" "The default output directory $(absolute_path "${PROKFINDER_DIR}") already has the results of a previous run: running here again can replace them. Use -o <dir> to write somewhere else."
    if [[ -t 0 ]]; then
        read -r -p "Run in the same output directory? [y/N] " ANSWER || ANSWER=""
        if [[ ! "${ANSWER}" =~ ^[yYsS] ]]; then
            log "message" "Nothing was run. Choose another output directory with -o <dir>."
            exit 1
        fi
    fi
fi

# The command line is valid: another run using the results folder must be cancelled now (or this one stops)
[[ "${CHECK_ACTIVE_RUNS}" -eq 0 ]] || resolve_active_runs

############ EXECUTION ON THE CLUSTER (PBS) ############
#   With run-on-cluster the run is not made here: the command line without run-on-cluster is written into a PBS job
#   script and submitted with qsub. The job then runs this script on a compute node.

if [[ -n "${RUN[run-on-cluster]:-}" ]]; then
    PBS_STATUS=0
    if [[ "${PBS_ARGS[*]:-}" == *--test* ]]; then
        # (only the results folder is passed: the .pbs script and the job log go to its PBS-JOBS folder)
        bash "${MODULES_DIR}/submit-prokfinder-pbs.sh" ${PBS_ARGS[@]+"${PBS_ARGS[@]}"} -- -o "${PROKFINDER_DIR}" || PBS_STATUS=$?
    else
        bash "${MODULES_DIR}/submit-prokfinder-pbs.sh" ${PBS_ARGS[@]+"${PBS_ARGS[@]}"} -- "${JOB_ARGS[@]}" || PBS_STATUS=$?
    fi
    exit "${PBS_STATUS}"
fi

############ DIRECTORY STRUCTURE ############

OUTPUT_DIR="${PROKFINDER_DIR}/OUTPUT"
QUERY_FILE="${OUTPUT_DIR}/genome-selection-query.txt"
METADATA_DIR="${OUTPUT_DIR}/GENOME-METADATA"
METADATA="${METADATA_DIR}/genome-metadata.tsv"
GENOME_FILES_DIR="${OUTPUT_DIR}/GENOME-FILES"
RAW_DIR="${GENOME_FILES_DIR}/raw_genomes"
CLEAN_DIR="${GENOME_FILES_DIR}/clean_genomes"
QUALITY_DIR="${OUTPUT_DIR}/GENOME-QUALITY"
GENES_DIR="${OUTPUT_DIR}/GENOME-GENES"
TAXONOMY_DIR="${OUTPUT_DIR}/GENOME-TAXONOMY"
HIERARCHY_DIR="${OUTPUT_DIR}/GENOME-DIR-HIERARCHY"
DEREPLICATION_DIR="${OUTPUT_DIR}/GENOME-DEREPLICATION"
FINAL_DIR="${OUTPUT_DIR}/FINAL-RESULTS"
EXPORT_DIR="${OUTPUT_DIR}/GENOME-DATABASE"

mkdir -p "${PROKFINDER_DIR}"
# This run now owns the results folder (the marker is removed when it ends, also on errors and qdel)
pf_mark_results_dir_in_use "${PROKFINDER_DIR}" "${COMMAND_LINE}"
LOG_FILE="$(absolute_path "${PROKFINDER_DIR}")/prokfinder.log"
start_logging "${LOG_FILE}"
export PROKFINDER_LOG="${LOG_FILE}"

log "message" "================ Prokfinder ${PROKFINDER_VERSION} ================"
log "message" "Command: ${COMMAND_LINE}"
log "message" "Sub-commands: $(for S in setup search-genomes download-wf; do [[ -n "${RUN[${S}]:-}" ]] && printf '%s ' "${S}"; done)"
log "message" "Results folder: $(absolute_path "${PROKFINDER_DIR}") (log: ${LOG_FILE})"
mkdir -p "${REF_DIR}"
log "message" "Reference databases folder: $(absolute_path "${REF_DIR}")"
# Run on the cluster (run-on-cluster): the PBS job, the resources it asked for (written in the .pbs script) and the
# resources the programs use (only logged inside a job: on a personal computer they are just the computer's)
if [[ -n "${PBS_JOBID:-}" ]]; then
    log "message" "PBS job ${PBS_JOBID} on $(hostname): ${PROKFINDER_JOB_RESOURCES:-queue ${PBS_QUEUE:-?}, ${NCPUS:-?} CPUs}"
    log "message" "Resources used by the programs: ${THREADS} CPU(s), ${MEMORY_GB:-?} GB of RAM"
fi

############ CHECKING THE DEPENDENCIES ############

# Reference databases whose module must run (setup):
#   - not installed: from the Zenodo package, or from the sources with --from-source;
#   - full update (REFDB_FULL_UPDATE, confirmed): downloaded again from the sources;
#   - installed from Zenodo: replaced when the table format changed, or (only with --from-zenodo) when the registry
#     has a newer package; plain setup only warns about the newer package;
#   - built from the sources, of an older table format: rebuilt from the raw files already downloaded (not with
#     --from-zenodo, which only handles the Zenodo databases);
#   - --update-taxdump-file: no database is installed.

declare -A REFDB_NEEDED=()
# ... and, among them, those installed from a Zenodo package
declare -A REFDB_PACKAGE=()
# ... and those installed from Zenodo that have a newer package in the registry (only for the log)
declare -A REFDB_NEW_PACKAGE=()
# Databases installed from Zenodo that have a newer package in the registry, not installed (plain setup: warning)
declare -A REFDB_NEWER_AVAILABLE=()
refdb_needed() {
    local DB DB_DIR FORMAT_VAR
    REFDB_NEEDED=()
    REFDB_PACKAGE=()
    REFDB_NEW_PACKAGE=()
    REFDB_NEWER_AVAILABLE=()
    check_refdb_state
    [[ "${UPDATE_TAXDUMP}" -eq 0 ]] || return 0
    for DB in NCBI BACDIVE GTDB; do
        DB_DIR="$(refdb_dir_of "${DB}")"
        FORMAT_VAR="PF_REFDB_FORMAT_${DB}"
        if [[ -n "${REFDB_FULL_UPDATE[${DB}]:-}" ]]; then
            REFDB_NEEDED["${DB}"]=1
        elif [[ -n "${REFDB_MISSING[${DB}]:-}" ]]; then
            REFDB_NEEDED["${DB}"]=1
            [[ "${FROM_SOURCE}" -eq 1 ]] || REFDB_PACKAGE["${DB}"]=1
        elif [[ "${FROM_SOURCE}" -eq 1 ]]; then
            # (installed by another run while this one waited for it; not confirmed for a full update)
            continue
        elif pf_refdb_from_package "${DB_DIR}"; then
            if [[ -n "${REFDB_OUTDATED[${DB}]:-}" ]]; then
                REFDB_NEEDED["${DB}"]=1
                REFDB_PACKAGE["${DB}"]=1
            elif ! pf_refdb_package_current "${REFDB_REGISTRY}" "${DB}" "${!FORMAT_VAR}" "${DB_DIR}"; then
                if [[ "${FROM_ZENODO}" -eq 1 ]]; then
                    REFDB_NEEDED["${DB}"]=1
                    REFDB_PACKAGE["${DB}"]=1
                    REFDB_NEW_PACKAGE["${DB}"]=1
                else
                    REFDB_NEWER_AVAILABLE["${DB}"]=1
                fi
            fi
        elif [[ -n "${REFDB_OUTDATED[${DB}]:-}" && "${FROM_ZENODO}" -eq 0 ]]; then
            REFDB_NEEDED["${DB}"]=1
        fi
    done
}
# Whether setup downloads the taxdump and normalizes the NCBI TaxIDs: always with --update-taxdump-file; never with
# --from-source and --from-zenodo (they change the tables, so they remove the checkpoint of the normalization);
# plain setup when it installs a database, or the checkpoint or the taxdump is missing
NORMALIZE=0
# 0 if setup changes a table with NCBI TaxIDs (NCBI or BacDive); the GTDB tables do not have any
taxid_tables_change() { [[ -n "${REFDB_NEEDED[NCBI]:-}" || -n "${REFDB_NEEDED[BACDIVE]:-}" ]]; }
normalize_needed() {
    NORMALIZE=0
    [[ "${FROM_SOURCE}" -eq 0 && "${FROM_ZENODO}" -eq 0 ]] || return 0
    if [[ "${UPDATE_TAXDUMP}" -eq 1 ]] || taxid_tables_change || [[ "${TAXID_MISSING}" -eq 1 \
            || ! -s "$(pf_ncbi_taxdump_dir "${NCBI_DIR}")/names.dmp" ]]; then
        NORMALIZE=1
    fi
}
if [[ -n "${RUN[setup]:-}" ]]; then
    refdb_needed
    normalize_needed
fi

# Only the programs of the sub-commands given are required (the genome search does not need the programs of
# download-wf)
DEPENDENCY_ERRORS=0
check_program() {
    if ! command -v "$1" >/dev/null 2>&1; then
        log "error" "'$1' was not found in the PATH (install: $(install_hint "$1")${2:+; $2})."
        DEPENDENCY_ERRORS=$((DEPENDENCY_ERRORS + 1))
    fi
}

for TOOL in awk sort gzip curl; do
    check_program "${TOOL}"
done
if [[ "${#REFDB_PACKAGE[@]}" -gt 0 ]]; then
    for TOOL in tar md5sum; do
        check_program "${TOOL}"
    done
fi
if [[ -n "${REFDB_NEEDED[NCBI]:-}" && -z "${REFDB_PACKAGE[NCBI]:-}" ]]; then
    for TOOL in datasets dataformat unzip; do
        check_program "${TOOL}"
    done
fi
if [[ -n "${REFDB_NEEDED[BACDIVE]:-}" && -z "${REFDB_PACKAGE[BACDIVE]:-}" ]]; then
    for TOOL in jq gawk; do
        check_program "${TOOL}"
    done
fi
if [[ "${NORMALIZE}" -eq 1 ]]; then
    check_program tar
fi
if [[ -n "${REFDB_NEEDED[GTDB]:-}" && -z "${REFDB_PACKAGE[GTDB]:-}" ]]; then
    check_program md5sum
fi
if [[ -n "${RUN[download-wf]:-}" ]]; then
    for TOOL in datasets seqkit checkm2 "${DEREP_METHOD}"; do
        check_program "${TOOL}"
    done
    [[ "${RUN_BUSCO}" -eq 0 ]] || check_program busco "or run download-wf without --run-busco"
    if [[ -z "$(pf_python_with_pyrodigal)" ]]; then
        log "error" "No Python with the package pyrodigal was found (gene prediction; install: ${PYRODIGAL_HINT})."
        DEPENDENCY_ERRORS=$((DEPENDENCY_ERRORS + 1))
    fi
    PROBLEM="$(checkm2db_problem)"
    if [[ -n "${PROBLEM}" ]]; then
        log "error" "${PROBLEM}"
        DEPENDENCY_ERRORS=$((DEPENDENCY_ERRORS + 1))
    fi
    # GTDB-Tk: the ANI step is skipped (with a warning) when it is missing; the tree placement needs it
    if [[ "${USE_GTDBTK_TREE}" -eq 1 ]]; then
        check_program gtdbtk "needed by --use-gtdbtk-tree"
        PROBLEM="$(gtdbtk_data_problem)"
        if [[ -n "${PROBLEM}" ]]; then
            log "error" "${PROBLEM}"
            DEPENDENCY_ERRORS=$((DEPENDENCY_ERRORS + 1))
        fi
    elif ! command -v gtdbtk >/dev/null 2>&1 || [[ -n "$(gtdbtk_data_problem)" ]]; then
        log "warning" "GTDB-Tk or its reference package (GTDBTK_DATA_PATH) was not found: the genomes that are not in the GTDB tables will not be classified by ANI (install: $(install_hint gtdbtk))."
    fi
fi

if [[ "${DEPENDENCY_ERRORS}" -gt 0 ]]; then
    die "${DEPENDENCY_ERRORS} problem(s) found in the dependencies. Fix them and run Prokfinder again (${PROG} --check lists every dependency)."
fi

log "message" "Dependencies:"
DEPS_LOGGED=("${DEPS_SEARCH[@]}")
if [[ -n "${RUN[download-wf]:-}" ]]; then
    DEPS_LOGGED+=("${DEPS_DOWNLOAD[@]}" "${DEPS_OPTIONAL[@]}")
fi
for ENTRY in "${DEPS_LOGGED[@]}"; do
    TOOL="${ENTRY%%|*}"
    if command -v "${TOOL}" >/dev/null 2>&1; then
        log "message" "  ${TOOL}: $(tool_version "${TOOL}")"
    fi
done
if [[ -n "${NCBI_API_KEY:-}" ]]; then
    log "message" "  NCBI_API_KEY: set ('datasets' will use it: up to 10 requests per second)."
else
    log "message" "  NCBI_API_KEY: not set (optional; 'datasets' is limited to 5 requests per second)."
fi

# Runs a module; stops Prokfinder if it fails
run_module() {
    local NAME="$1"
    local RC=0
    shift
    log "message" "-------- ${NAME} --------"
    bash "${MODULES_DIR}/${NAME}" "$@" || RC=$?
    if [[ "${RC}" -ne 0 ]]; then
        die "Module ${NAME} failed (exit code ${RC}). Fix the problem shown above and run Prokfinder again: finished work is reused."
    fi
}

############ SETUP: REFERENCE DATABASES ############
#   The reference folder is shared by every run, so only one run installs it at a time: a run that finds another one
#   installing waits for it and then reuses what it installed.
#   A full update (setup --from-source over installed databases) and a Zenodo package install each database in a
#   temporary folder (<refdb>/.<DB>.new), which replaces the current one only when it is complete: a failed download
#   never leaves the folder without a database. The databases already replaced by a full update are listed in
#   <refdb>/.full-update.state, so the same command run again after a failure skips them and goes on from the
#   database that failed; the file is removed when the three are done.

FULL_UPDATE_STATE="${REF_DIR}/.full-update.state"

# Runs the module of one reference database (into its folder, or into the temporary folder in a full update)
# Usage: install_refdb <DB> <db_dir> <module> [module options]
# With a Zenodo package (REFDB_PACKAGE) the database is always installed through the temporary folder, and the
# package is downloaded to <refdb>/.zenodo-download (kept if the download is interrupted)
install_refdb() {
    local DB="$1" DB_DIR="$2" MODULE="$3"
    local NEW_DIR="${REF_DIR}/.${DB}.new" OLD_DIR="${REF_DIR}/.${DB}.old"
    local FORMAT_VAR="PF_REFDB_FORMAT_${DB}"
    shift 3
    if [[ -z "${REFDB_FULL_UPDATE[${DB}]:-}" && -z "${REFDB_PACKAGE[${DB}]:-}" ]]; then
        run_module "${MODULE}" -o "${DB_DIR}" "$@"
        return 0
    fi

    if [[ -n "${REFDB_FULL_UPDATE[${DB}]:-}" ]] && grep -qx "${DB}" "${FULL_UPDATE_STATE}" 2>/dev/null; then
        log "message" "${DB} was already updated by the interrupted full update (${FULL_UPDATE_STATE}); skipping it."
        return 0
    fi

    # (a temporary folder left by a Zenodo package is not resumed by a build from the sources)
    if [[ -d "${NEW_DIR}" && -z "${REFDB_PACKAGE[${DB}]:-}" ]] && pf_refdb_from_package "${NEW_DIR}"; then
        rm -rf "${NEW_DIR}"
    fi
    if [[ -d "${NEW_DIR}" && -z "${REFDB_PACKAGE[${DB}]:-}" ]]; then
        log "message" "Resuming the new ${DB} installation in ${NEW_DIR} (left by an interrupted full update)."
    else
        log "message" "Installing the new ${DB} database in the temporary folder ${NEW_DIR}; the current one is kept until it finishes."
    fi
    if [[ -n "${REFDB_PACKAGE[${DB}]:-}" ]]; then
        rm -rf "${NEW_DIR}"
        pf_install_refdb_package "${REFDB_REGISTRY}" "${DB}" "${!FORMAT_VAR}" "${NEW_DIR}" "${REF_DIR}/.zenodo-download"
    else
        mkdir -p "${NEW_DIR}"
        run_module "${MODULE}" -o "${NEW_DIR}" "$@"
    fi

    # The new database is complete: it replaces the current one
    rm -rf "${OLD_DIR}"
    if [[ -d "${DB_DIR}" ]]; then
        mv "${DB_DIR}" "${OLD_DIR}"
    fi
    mv "${NEW_DIR}" "${DB_DIR}"
    sed -i "s#${NEW_DIR}#${DB_DIR}#g" "$(pf_completed_marker "${DB_DIR}")"
    # The taxdump is not part of the packages nor of the sources: the one already downloaded is kept (the tables are
    # new, so the TaxIDs have to be normalized again)
    if [[ "${DB}" == "NCBI" && -d "${OLD_DIR}/TAXDUMP" && ! -e "${DB_DIR}/TAXDUMP" ]]; then
        mv "${OLD_DIR}/TAXDUMP" "${DB_DIR}/TAXDUMP"
    fi
    rm -rf "${OLD_DIR}"
    [[ -z "${REFDB_FULL_UPDATE[${DB}]:-}" ]] || echo "${DB}" >> "${FULL_UPDATE_STATE}"
    log "message" "New ${DB} reference database installed in ${DB_DIR} (the previous one was removed)."
}

if [[ -n "${RUN[setup]:-}" ]]; then
    log "message" "======== setup: reference databases ========"
    if [[ "${FROM_SOURCE}" -eq 1 ]]; then
        log "message" "Option --from-source: the databases are built from the NCBI, BacDive and GTDB sources."
    elif [[ "${UPDATE_TAXDUMP}" -eq 1 ]]; then
        log "message" "Option --update-taxdump-file: only the NCBI taxdump and the normalization of the NCBI TaxIDs are updated."
    elif [[ "${FROM_ZENODO}" -eq 1 ]]; then
        log "message" "Option --from-zenodo: the databases are installed or updated from Zenodo (registry ${REFDB_REGISTRY})."
    else
        log "message" "The databases are downloaded from Zenodo (registry ${REFDB_REGISTRY}); use --from-source to build them from the sources."
    fi
    if [[ "${#REFDB_FULL_UPDATE[@]}" -gt 0 ]]; then
        log "warning" "$(full_update_warning)"
        log "message" "The full update was confirmed."
    fi
    for DB in NCBI BACDIVE GTDB; do
        mkdir -p "${REF_DIR}/${DB}"
        if [[ "${FROM_SOURCE}" -eq 1 && -n "${REFDB_MISSING[${DB}]:-}" ]] && ! grep -qx "${DB}" "${SOURCE_INSTALL_STATE}" 2>/dev/null; then
            echo "${DB}" >> "${SOURCE_INSTALL_STATE}"
        fi
    done

    REFDB_LOCKED=0
    if [[ "${#REFDB_NEEDED[@]}" -gt 0 ]]; then
        if command -v flock >/dev/null 2>&1; then
            exec 9> "${REF_DIR}/.download.lock"
            if ! flock -n 9; then
                log "message" "Another Prokfinder run is installing the reference databases in ${REF_DIR}; waiting for it to finish..."
                flock 9
                refdb_needed
                normalize_needed
            fi
            REFDB_LOCKED=1
        else
            log "warning" "'flock' not found: two Prokfinder runs installing the reference databases at the same time could conflict."
        fi
    fi
    # The tables are going to change: their TaxIDs are not normalized any more (the checkpoint is written again by
    # the normalization, or by setup / setup --update-taxdump-file later)
    if taxid_tables_change; then
        rm -f "$(pf_taxid_marker "${NCBI_DIR}")"
    fi

    for DB in NCBI BACDIVE GTDB; do
        if [[ -n "${REFDB_NEWER_AVAILABLE[${DB}]:-}" ]]; then
            log "warning" "The registry ${REFDB_REGISTRY} has a newer Zenodo package of ${DB} than the one installed; setup does not replace it. To install it, run: ${PROG} setup --from-zenodo"
        fi
        if [[ -n "${REFDB_NEW_PACKAGE[${DB}]:-}" ]]; then
            log "message" "The registry ${REFDB_REGISTRY} has a newer Zenodo package of ${DB}: it replaces the installed one."
        elif [[ -z "${REFDB_FULL_UPDATE[${DB}]:-}" && -n "${REFDB_OUTDATED[${DB}]:-}" ]]; then
            if [[ -n "${REFDB_PACKAGE[${DB}]:-}" ]]; then
                log "message" "The ${DB} reference tables were installed by an older version of Prokfinder: the Zenodo package of the current format replaces them."
            else
                log "message" "The ${DB} reference tables were installed by an older version of Prokfinder: they are updated now from the files already downloaded (nothing is downloaded again)."
            fi
        fi
    done

    if [[ -n "${REFDB_NEEDED[NCBI]:-}" ]]; then
        install_refdb NCBI "${NCBI_DIR}" download-reference-db-ncbi.sh --assembly-source all
    else
        log "message" "NCBI reference data already installed ($(head -n 1 "$(pf_completed_marker "${NCBI_DIR}")"))."
    fi

    # Tables of an older Prokfinder are rebuilt from the strains already downloaded (no request to the BacDive API)
    if [[ -n "${REFDB_NEEDED[BACDIVE]:-}" ]]; then
        BACDIVE_ARGS=()
        [[ -n "${REFDB_FULL_UPDATE[BACDIVE]:-}" || -z "${REFDB_OUTDATED[BACDIVE]:-}" ]] || BACDIVE_ARGS+=(--skip-download)
        install_refdb BACDIVE "${BACDIVE_DIR}" download-reference-db-bacdive.sh ${BACDIVE_ARGS[@]+"${BACDIVE_ARGS[@]}"}
    else
        log "message" "BacDive reference data already installed ($(head -n 1 "$(pf_completed_marker "${BACDIVE_DIR}")"))."
    fi

    if [[ -n "${REFDB_NEEDED[GTDB]:-}" ]]; then
        install_refdb GTDB "${GTDB_DIR}" download-reference-db-gtdb.sh
    else
        log "message" "GTDB reference data already installed ($(head -n 1 "$(pf_completed_marker "${GTDB_DIR}")"))."
    fi
    # Every database is installed: the next full update starts from scratch
    rm -f "${FULL_UPDATE_STATE}" "${SOURCE_INSTALL_STATE}"
    rmdir "${REF_DIR}/.zenodo-download" 2>/dev/null || true

    # NCBI taxdump and normalization of the NCBI TaxIDs (a new taxdump is downloaded every time)
    if [[ "${NORMALIZE}" -eq 1 ]]; then
        run_module normalize-ncbi-taxids.sh -o "${REF_DIR}"
    elif [[ "${FROM_SOURCE}" -eq 1 ]] || { [[ "${FROM_ZENODO}" -eq 1 ]] && taxid_tables_change; }; then
        log "warning" "The NCBI TaxIDs of the new tables are not normalized yet: run '${PROG} setup' (or '${PROG} setup --update-taxdump-file') before search-genomes and download-wf."
    else
        check_refdb_state
        if [[ "${#REFDB_MISSING[@]}" -gt 0 || "${#REFDB_OUTDATED[@]}" -gt 0 ]]; then
            log "warning" "Some reference databases are still missing or installed by an older version of Prokfinder: run '${PROG} setup' (without options) to update them and normalize the NCBI TaxIDs."
        elif [[ "${TAXID_MISSING}" -eq 1 ]]; then
            log "warning" "The NCBI TaxIDs of the reference databases are not normalized: run '${PROG} setup' (or '${PROG} setup --update-taxdump-file')."
        else
            log "message" "The reference databases are ready: NCBI TaxIDs normalized on ${TAXID_DATE:-?} (taxdump of $(pf_taxid_marker_value "${NCBI_DIR}" taxdump_date)). To use the current NCBI taxonomy, run: ${PROG} setup --update-taxdump-file"
        fi
    fi

    if [[ "${REFDB_LOCKED}" -eq 1 ]]; then
        flock -u 9
        exec 9>&-
    fi
    log "message" "Reference databases installed in $(absolute_path "${REF_DIR}")."
fi

############ SEARCH-GENOMES ############
#   The selection is reused when the query and the reference databases are the same as in the last search of this
#   results folder (recorded in SEARCH-GENOMES-COMPLETED.txt); --force-selection searches again.

if [[ -n "${RUN[search-genomes]:-}" ]]; then
    log "message" "======== search-genomes: genome selection ========"
    mkdir -p "${METADATA_DIR}"
    FINGERPRINT="$(
        grep -v '^#' "${QUERY_TMP}"
        for DB_DIR in "${NCBI_DIR}" "${BACDIVE_DIR}" "${GTDB_DIR}"; do
            echo "${DB_DIR}: $(file_mtime "$(pf_completed_marker "${DB_DIR}")")"
        done
    )"
    FINGERPRINT="$(printf '%s\n' "${FINGERPRINT}" | md5sum | cut -d' ' -f1)"

    if [[ "${FORCE_SELECTION}" -eq 1 ]]; then
        log "message" "Option --force-selection: removing ${SEARCH_CHECKPOINT} and searching again."
        rm -f "${SEARCH_CHECKPOINT}"
    fi

    if [[ -s "${METADATA}" && -f "${SEARCH_CHECKPOINT}" ]] && grep -qx "fingerprint=${FINGERPRINT}" "${SEARCH_CHECKPOINT}"; then
        log "message" "The selection filters and reference databases did not change since the last search: reusing ${METADATA} (use --force-selection to search again)."
    else
        rm -f "${SEARCH_CHECKPOINT}"
        # One line per filter (long lists show only their first values)
        log "message" "Selection query:"
        while IFS= read -r LINE; do
            log "message" "    ${LINE}"
        done < <(awk -F'\t' '
            $1 == "FILTER_FLAG" { flag[$2] = $3; next }
            $1 == "FILTER" || $1 == "FILTER_ERROR" {
                if (!($2 in n)) { order[++k] = $2; key[$2] = $3; n[$2] = 0 }
                if ($1 == "FILTER_ERROR") { err[$2] = $4 ": " $5; next }
                if (++n[$2] <= 3) shown[$2] = shown[$2] (n[$2] > 1 ? ", " : "") $4
                next
            }
            !/^#/ && NF { gsub(/\t/, " "); other[++m] = $0 }
            END {
                for (i = 1; i <= k; i++) {
                    f = order[i]
                    if (f in err) { printf "%s %s (%s): %s\n", f, flag[f], key[f], err[f]; continue }
                    printf "%s %s (%s): %s%s\n", f, flag[f], key[f], shown[f], (n[f] > 3 ? ", ... (" n[f] " values)" : "")
                }
                for (i = 1; i <= m; i++) print other[i]
            }' "${QUERY_TMP}")

        NOT_SELECTED_FILE="${METADATA_DIR}/accessions-not-selected.tsv"
        run_module search-genomes-in-reference-db.sh -q "${QUERY_TMP}" -r "${REF_DIR}" -o "${METADATA}" \
            --errors-file "${SEARCH_ERRORS}" --not-selected-file "${NOT_SELECTED_FILE}"
        cp "${QUERY_TMP}" "${QUERY_FILE}"
        {
            echo "search-genomes completed on $(date +"%Y-%m-%d %H:%M:%S")"
            echo "command=${COMMAND_LINE}"
            echo "expression=${EXPR_TOKENS[*]}"
            echo "assembly_source=${ASSEMBLY_SOURCE}"
            echo "selected_genomes=$(count_records "${METADATA}")"
            if [[ -f "${NOT_SELECTED_FILE}" ]]; then
                echo "accessions_not_selected=$(count_records "${NOT_SELECTED_FILE}") (listed in ${NOT_SELECTED_FILE})"
            fi
            if [[ -f "${SEARCH_ERRORS}" ]]; then
                echo "ignored_errors=$(count_records "${SEARCH_ERRORS}") (--force-search; listed in ${SEARCH_ERRORS})"
            fi
            echo "metadata=${METADATA}"
            echo "fingerprint=${FINGERPRINT}"
        } > "${SEARCH_CHECKPOINT}"
    fi
    log "message" "Selected genome assemblies: $(count_records "${METADATA}") (metadata: ${METADATA})"
fi

if [[ -z "${RUN[download-wf]:-}" ]]; then
    log "message" "Prokfinder finished successfully."
    exit 0
fi

############ DOWNLOAD-WF ############

log "message" "======== download-wf: download, quality control, taxonomy and dereplication ========"
[[ -s "${METADATA}" ]] || die "The table of the selected genomes was not found: ${METADATA}. Run search-genomes again."
ASSEMBLY_SOURCE="$(sed -n 's/^assembly_source=//p' "${SEARCH_CHECKPOINT}" | head -n 1)"
ASSEMBLY_SOURCE="${ASSEMBLY_SOURCE:-genbank}"

SELECTED_LIST="${METADATA_DIR}/selected-accessions.txt"
tail -n +2 "${METADATA}" | cut -f1 > "${SELECTED_LIST}"
N_SELECTED="$(count_lines "${SELECTED_LIST}")"
log "message" "Genomes selected by search-genomes: ${N_SELECTED} ($(sed -n 's/^search-genomes //p' "${SEARCH_CHECKPOINT}" | head -n 1))"

if [[ "${N_SELECTED}" -eq 0 ]]; then
    log "message" "No genome assembly was selected by search-genomes, so there is nothing to download."
    exit 0
fi

if [[ "${FORCE_CURATION}" -eq 1 ]]; then
    log "message" "Option --force-curation: removing the clean genomes, the predicted genes and the quality, taxonomy, hierarchy and final results."
    rm -rf "${CLEAN_DIR}" "${GENES_DIR}" "${QUALITY_DIR}" "${TAXONOMY_DIR}" "${HIERARCHY_DIR}" "${DEREPLICATION_DIR}" "${FINAL_DIR}"
fi
mkdir -p "${RAW_DIR}" "${CLEAN_DIR}" "${GENES_DIR}" "${QUALITY_DIR}" "${TAXONOMY_DIR}" "${HIERARCHY_DIR}" "${DEREPLICATION_DIR}" \
    "${FINAL_DIR}/STATISTICS/TABLES" "${FINAL_DIR}/STATISTICS/GRAPHS"

GZIP_FLAG=()
if [[ "${DECOMPRESS}" -eq 0 ]]; then
    GZIP_FLAG=(-z)
fi

# Thresholds drawn as reference lines in the graphs (plot-statistics.R): the values of this run, never inherited
# from the environment
export QC_MIN_COMPLETENESS=75 QC_MAX_CONTAMINATION=5 QC_MIN_N50=5000 QC_MAX_CONTIGS=1000
for (( I = 0; I < ${#QC_ARGS[@]}; I += 2 )); do
    case "${QC_ARGS[$I]}" in
        --min-completeness)  QC_MIN_COMPLETENESS="${QC_ARGS[$((I + 1))]}" ;;
        --max-contamination) QC_MAX_CONTAMINATION="${QC_ARGS[$((I + 1))]}" ;;
        --min-n50)           QC_MIN_N50="${QC_ARGS[$((I + 1))]}" ;;
        --max-contigs)       QC_MAX_CONTIGS="${QC_ARGS[$((I + 1))]}" ;;
    esac
done
# (not drawn in the graphs, so not exported; the default is the one of evaluate-genome-structure-seqkit.sh)
QC_MAX_N_BASES=100000
for (( I = 0; I < ${#QC_ARGS[@]}; I += 2 )); do
    [[ "${QC_ARGS[$I]}" != "--max-n-bases" ]] || QC_MAX_N_BASES="${QC_ARGS[$((I + 1))]}"
done

# Writes FINAL-RESULTS/versions.tsv (programs and databases of this run, as installed now) and parameters.tsv (the
# options of this run, with their default values, and where the genome selection came from)
write_run_record() {
    local VERSIONS="${FINAL_DIR}/versions.tsv" PARAMETERS="${FINAL_DIR}/parameters.tsv"
    local PROGRAM PYTHON DB DB_DIR VALUE SOURCE LINEAGES LINE
    local -a PROGRAMS=(datasets seqkit checkm2)
    [[ "${RUN_BUSCO}" -eq 0 ]] || PROGRAMS+=(busco)
    PROGRAMS+=("${DEREP_METHOD}")
    if command -v gtdbtk >/dev/null 2>&1 && [[ -n "${GTDBTK_DATA_PATH:-}" && -d "${GTDBTK_DATA_PATH}" ]]; then
        PROGRAMS+=(gtdbtk)
    fi
    command -v Rscript >/dev/null 2>&1 && PROGRAMS+=(Rscript)

    {
        printf 'COMPONENT\tTYPE\tVERSION\tSOURCE\n'
        VALUE="${PROKFINDER_VERSION}"
        if git -C "${SCRIPT_DIR}" rev-parse --git-dir >/dev/null 2>&1; then
            VALUE="${VALUE} (git $(git -C "${SCRIPT_DIR}" describe --always --dirty 2>/dev/null || echo unknown))"
        fi
        printf 'prokfinder\tprogram\t%s\t%s\n' "${VALUE}" "${SCRIPT_DIR}/main-prokfinder.sh"
        for PROGRAM in "${PROGRAMS[@]}"; do
            printf '%s\tprogram\t%s\t%s\n' "${PROGRAM}" "$(tool_version "${PROGRAM}")" "$(command -v "${PROGRAM}")"
        done
        PYTHON="$(pf_python_with_pyrodigal)"
        if [[ -n "${PYTHON}" ]]; then
            printf 'pyrodigal\tprogram\t%s\t%s\n' "$("${PYTHON}" -c 'import pyrodigal; print(pyrodigal.__version__)' 2>/dev/null)" "${PYTHON}"
        fi
        for DB in NCBI BACDIVE GTDB; do
            DB_DIR="$(refdb_dir_of "${DB}")"
            VALUE="$(sed -n '1s/^.* downloaded on //p' "$(pf_completed_marker "${DB_DIR}")" 2>/dev/null)" || true
            if [[ "${DB}" == "GTDB" ]]; then
                VALUE="$(pf_marker_value "${DB_DIR}" release) ${VALUE}"
            fi
            VALUE="${VALUE} (format $(pf_marker_value "${DB_DIR}" format))"
            SOURCE="$(pf_marker_value "${DB_DIR}" package)"
            if [[ -n "${SOURCE}" ]]; then
                SOURCE="${SOURCE} (md5 $(pf_marker_value "${DB_DIR}" package_md5))"
            else
                SOURCE="setup --from-source"
            fi
            printf '%s\tdatabase\t%s\t%s\n' "${DB}" "${VALUE}" "${SOURCE}"
        done
        printf 'ncbi-taxdump\tdatabase\t%s (NCBI TaxIDs normalized on %s)\t%s\n' \
            "$(pf_taxid_marker_value "${NCBI_DIR}" taxdump_date)" "$(pf_taxid_marker_value "${NCBI_DIR}" date)" "$(pf_ncbi_taxdump_dir "${NCBI_DIR}")"
        printf 'checkm2-database\tdatabase\t%s\t%s\n' "$(basename "${CHECKM2DB:-}")" "${CHECKM2DB:-}"
        if [[ "${RUN_BUSCO}" -eq 1 ]]; then
            LINEAGES=""
            if [[ "$(get_column_index "${METADATA}" BUSCO_LINEAGE)" -gt 0 ]]; then
                LINEAGES="$(awk -F'\t' -v c="$(get_column_index "${METADATA}" BUSCO_LINEAGE)" \
                    'NR > 1 && $c != "NULL" && !($c in seen) { seen[$c] = 1; print $c }' "${METADATA}" | LC_ALL=C sort | paste -sd, -)"
            fi
            printf 'busco-lineages\tdatabase\t%s\t%s\n' "${LINEAGES}" "${REF_DIR}/BUSCO"
        fi
        if [[ -n "${GTDBTK_DATA_PATH:-}" && -d "${GTDBTK_DATA_PATH}" ]]; then
            VALUE="$(sed -n 's/^VERSION_DATA=//p' "${GTDBTK_DATA_PATH%/}/metadata/metadata.txt" 2>/dev/null | awk 'NR == 1')" || true
            printf 'gtdbtk-reference\tdatabase\t%s\t%s\n' "${VALUE:-$(basename "${GTDBTK_DATA_PATH%/}")}" "${GTDBTK_DATA_PATH}"
        fi
    } | while IFS= read -r LINE; do
        # last column: what to cite (CITATIONS.md has the full references)
        if [[ "${LINE}" == COMPONENT$'\t'* ]]; then
            printf '%s\tCITATION\n' "${LINE}"
        else
            printf '%s\t%s\n' "${LINE}" "$(pf_citation "${LINE%%$'\t'*}")"
        fi
    done | format_tsv 0 > "${VERSIONS}.tmp"
    mv "${VERSIONS}.tmp" "${VERSIONS}"

    {
        printf 'PARAMETER\tVALUE\n'
        printf 'run_date\t%s\n' "$(date +"%Y-%m-%d %H:%M:%S")"
        printf 'prokfinder_version\t%s\n' "${PROKFINDER_VERSION}"
        printf 'command\t%s\n' "${COMMAND_LINE}"
        printf 'search_command\t%s\n' "$(sed -n 's/^command=//p' "${SEARCH_CHECKPOINT}" 2>/dev/null | awk 'NR == 1')"
        printf 'search_expression\t%s\n' "$(sed -n 's/^expression=//p' "${SEARCH_CHECKPOINT}" 2>/dev/null | awk 'NR == 1')"
        printf 'assembly_source\t%s\n' "${ASSEMBLY_SOURCE}"
        printf 'selected_genomes\t%s\n' "${N_SELECTED}"
        printf 'results_dir\t%s\n' "$(absolute_path "${PROKFINDER_DIR}")"
        printf 'pbs_job\t%s\n' "${PBS_JOBID:-}"
        printf -- '--cpus\t%s\n' "${THREADS}"
        printf -- '--memory\t%sgb\n' "${MEMORY_GB}"
        printf -- '--refdb-dir\t%s\n' "$(absolute_path "${REF_DIR}")"
        printf -- '--download-threads\t%s\n' "${DOWNLOAD_THREADS}"
        printf -- '--decompress\t%s\n' "$([[ "${DECOMPRESS}" -eq 1 ]] && echo yes || echo no)"
        printf -- '--min-contig-length\t%s\n' "${MIN_CONTIG_LENGTH}"
        printf -- '--max-contigs\t%s\n' "${QC_MAX_CONTIGS}"
        printf -- '--min-n50\t%s\n' "${QC_MIN_N50}"
        printf -- '--max-n-bases\t%s\n' "${QC_MAX_N_BASES}"
        printf -- '--min-completeness\t%s\n' "${QC_MIN_COMPLETENESS}"
        printf -- '--max-contamination\t%s\n' "${QC_MAX_CONTAMINATION}"
        printf -- '--run-busco\t%s\n' "$([[ "${RUN_BUSCO}" -eq 1 ]] && echo yes || echo no)"
        # (always yes with --derep-method cidder, which reads the proteins of the complete genes)
        printf -- '--predict-complete-genes\t%s\n' "$([[ "${PREDICT_COMPLETE_GENES}" -eq 1 || "${DEREP_METHOD}" == "cidder" ]] && echo yes || echo no)"
        printf -- '--use-gtdbtk-tree\t%s\n' "$([[ "${USE_GTDBTK_TREE}" -eq 1 ]] && echo yes || echo no)"
        printf -- '--derep-method\t%s\n' "${DEREP_METHOD}"
        if [[ "${DEREP_METHOD}" == "skder" ]]; then
            printf -- '--derep-mode\t%s\n' "${DEREP_MODE}"
            printf -- '--derep-ani\t%s\n' "${DEREP_ANI}"
        fi
        printf -- '--filter-mge\t%s\n' "$([[ "${FILTER_MGE}" -eq 1 ]] && echo yes || echo no)"
        printf -- '--export-all-hq\t%s\n' "$([[ "${EXPORT_ALL_HQ}" -eq 1 ]] && echo yes || echo no)"
    } | format_tsv 0 > "${PARAMETERS}.tmp"
    mv "${PARAMETERS}.tmp" "${PARAMETERS}"
    log "message" "Versions and parameters of this run: ${VERSIONS} and ${PARAMETERS}"
}

# Writes the accessions of the metadata rows that satisfy an awk condition on the named columns.
# Usage: accessions_where <output_file> '<condition with $COL_NAME>' <COL_NAME> [COL_NAME ...]
#        e.g. accessions_where list.txt '$QC_STATUS == "PASSED"' QC_STATUS
accessions_where() {
    local OUT="$1"
    local CONDITION="$2"
    local NAME INDEX
    shift 2
    for NAME in "$@"; do
        INDEX="$(require_column "${METADATA}" "${NAME}")"
        CONDITION="${CONDITION//\$${NAME}/\$${INDEX}}"
    done
    awk -F'\t' "NR > 1 && (${CONDITION}) { print \$1 }" "${METADATA}" > "${OUT}"
}

# Runs the final summary and stops (used when a step leaves no genome for the next ones)
finish_early() {
    log "warning" "$1"
    write_run_record
    run_module summarize-final-results.sh -m "${METADATA}" -r "${NCBI_DIR}" -s "${ASSEMBLY_SOURCE}" -o "${FINAL_DIR}"
    exit 0
}

# Step 2: genome download
run_module download-selected-genomes-from-db.sh -l "${SELECTED_LIST}" -r "${NCBI_DIR}" -o "${RAW_DIR}" \
    -t "${GENOME_FILES_DIR}/genome-download-status.tsv" -d "${TAXONOMY_DIR}/genome-domain-ncbi.tsv" \
    -j "${DOWNLOAD_THREADS}" ${GZIP_FLAG[@]+"${GZIP_FLAG[@]}"}
add_metadata_columns "${METADATA}" "${GENOME_FILES_DIR}/genome-download-status.tsv"

DOWNLOADED_LIST="${WORK_DIR}/downloaded.txt"
accessions_where "${DOWNLOADED_LIST}" '$DOWNLOAD_STATUS == "DOWNLOADED"' DOWNLOAD_STATUS
if [[ ! -s "${DOWNLOADED_LIST}" ]]; then
    finish_early "No selected genome could be downloaded."
fi

# Step 3: contig filtering
run_module filter-low-quality-contigs-from-genomes.sh -l "${DOWNLOADED_LIST}" -i "${RAW_DIR}" -o "${CLEAN_DIR}" \
    -t "${QUALITY_DIR}/contig-filtering.tsv" -m "${MIN_CONTIG_LENGTH}" -p "${THREADS}" ${GZIP_FLAG[@]+"${GZIP_FLAG[@]}"}
add_metadata_columns "${METADATA}" "${QUALITY_DIR}/contig-filtering.tsv"

CLEAN_LIST="${WORK_DIR}/clean.txt"
accessions_where "${CLEAN_LIST}" '$CONTIG_FILTER_STATUS == "OK"' CONTIG_FILTER_STATUS
if [[ ! -s "${CLEAN_LIST}" ]]; then
    finish_early "No genome has contigs left after the contig filtering."
fi

# The quality thresholds go to the structural (seqkit) or to the biological (CheckM2) evaluation
STRUCTURE_ARGS=()
COMPLETENESS_ARGS=()
for (( I = 0; I < ${#QC_ARGS[@]}; I += 2 )); do
    case "${QC_ARGS[$I]}" in
        --max-contigs|--min-n50|--max-n-bases) STRUCTURE_ARGS+=("${QC_ARGS[$I]}" "${QC_ARGS[$((I + 1))]}") ;;
        *)                                     COMPLETENESS_ARGS+=("${QC_ARGS[$I]}" "${QC_ARGS[$((I + 1))]}") ;;
    esac
done

# Step 4: structural evaluation (seqkit)
run_module evaluate-genome-structure-seqkit.sh -l "${CLEAN_LIST}" -i "${CLEAN_DIR}" -o "${QUALITY_DIR}" -p "${THREADS}" \
    ${STRUCTURE_ARGS[@]+"${STRUCTURE_ARGS[@]}"}
add_metadata_columns "${METADATA}" "${QUALITY_DIR}/genome-structure.tsv"

STRUCTURE_LIST="${WORK_DIR}/structure_passed.txt"
accessions_where "${STRUCTURE_LIST}" '$STRUCTURE_STATUS == "PASSED"' STRUCTURE_STATUS

# Step 5: gene prediction (Pyrodigal), used by CheckM2, BUSCO, GTDB-Tk and CiDDER
GENES_LIST="${WORK_DIR}/genes_predicted.txt"
if [[ -s "${STRUCTURE_LIST}" ]]; then
    COMPLETE_GENES_FLAG=()
    [[ "${PREDICT_COMPLETE_GENES}" -eq 0 && "${DEREP_METHOD}" != "cidder" ]] || COMPLETE_GENES_FLAG=(--complete-genes)
    run_module predict-genes-pyrodigal.sh -l "${STRUCTURE_LIST}" -i "${CLEAN_DIR}" -o "${GENES_DIR}" \
        -t "${GENES_DIR}/gene-prediction.tsv" -p "${THREADS}" ${COMPLETE_GENES_FLAG[@]+"${COMPLETE_GENES_FLAG[@]}"}
    add_metadata_columns "${METADATA}" "${GENES_DIR}/gene-prediction.tsv"
    accessions_where "${GENES_LIST}" '$GENE_PREDICTION_STATUS == "PREDICTED"' GENE_PREDICTION_STATUS
else
    log "warning" "No genome passed the structural evaluation; no gene is predicted."
    : > "${GENES_LIST}"
fi

# RAM given to the modules that adapt to it (CheckM2, GTDB-Tk, skDER/CiDDER); unknown -> they use their defaults
MEMORY_ARGS=()
[[ -z "${MEMORY_GB}" ]] || MEMORY_ARGS=(--memory "${MEMORY_GB}")

# Step 6: biological evaluation (CheckM2 + BUSCO) on the predicted proteins; QC_STATUS of every genome
BUSCO_FLAG=()
[[ "${RUN_BUSCO}" -eq 1 ]] || BUSCO_FLAG=(--skip-busco)
run_module evaluate-genome-completeness.sh -l "${GENES_LIST}" -g "${GENES_DIR}" -s "${QUALITY_DIR}/genome-structure.tsv" \
    -d "${TAXONOMY_DIR}/genome-domain-ncbi.tsv" -o "${QUALITY_DIR}" -b "${REF_DIR}/BUSCO" -p "${THREADS}" \
    ${MEMORY_ARGS[@]+"${MEMORY_ARGS[@]}"} ${COMPLETENESS_ARGS[@]+"${COMPLETENESS_ARGS[@]}"} ${BUSCO_FLAG[@]+"${BUSCO_FLAG[@]}"}
add_metadata_columns "${METADATA}" "${QUALITY_DIR}/genome-quality.tsv"

HIGH_QUALITY_LIST="${WORK_DIR}/high_quality.txt"
accessions_where "${HIGH_QUALITY_LIST}" '$QC_STATUS == "PASSED"' QC_STATUS
if [[ ! -s "${HIGH_QUALITY_LIST}" ]]; then
    finish_early "No genome passed the quality filters."
fi

# Step 7: GTDB taxonomy (GTDB tables; then ANI to the GTDB representatives with GTDB-Tk; with --use-gtdbtk-tree,
# placement in the GTDB tree of the genomes left)
TREE_FLAG=()
if [[ "${USE_GTDBTK_TREE}" -eq 1 ]]; then
    TREE_FLAG=(--use-gtdbtk-tree)
fi
run_module assign-taxonomy-gtdb.sh -l "${HIGH_QUALITY_LIST}" -g "${GTDB_DIR}" -o "${TAXONOMY_DIR}" -m "${METADATA}" -i "${CLEAN_DIR}" \
    -a "${GENES_DIR}" -p "${THREADS}" ${MEMORY_ARGS[@]+"${MEMORY_ARGS[@]}"} ${TREE_FLAG[@]+"${TREE_FLAG[@]}"}
add_metadata_columns "${METADATA}" "${TAXONOMY_DIR}/genome-taxonomy.tsv"

CLASSIFIED_LIST="${WORK_DIR}/classified.txt"
accessions_where "${CLASSIFIED_LIST}" '$QC_STATUS == "PASSED" && $GTDB_CLASSIFICATION_METHOD != "NOT_CLASSIFIED"' \
    QC_STATUS GTDB_CLASSIFICATION_METHOD
if [[ ! -s "${CLASSIFIED_LIST}" ]]; then
    finish_early "No high-quality genome has a GTDB taxonomy."
fi

# Step 8: taxonomic directory hierarchy
run_module build-taxonomic-dir-hierarchy.sh -m "${METADATA}" -l "${CLASSIFIED_LIST}" -o "${HIERARCHY_DIR}"
add_metadata_columns "${METADATA}" "${HIERARCHY_DIR}/genome-dir-hierarchy.tsv"

# Step 9: dereplication inside each taxon (skDER or CiDDER)
MGE_FLAG=()
if [[ "${FILTER_MGE}" -eq 1 ]]; then
    MGE_FLAG=(--filter-mge)
fi
run_module dereplicate-genomes.sh -d "${HIERARCHY_DIR}" -o "${DEREPLICATION_DIR}" \
    -p "${THREADS}" --method "${DEREP_METHOD}" -a "${GENES_DIR}" --mode "${DEREP_MODE}" --ani "${DEREP_ANI}" \
    ${MEMORY_ARGS[@]+"${MEMORY_ARGS[@]}"} ${MGE_FLAG[@]+"${MGE_FLAG[@]}"}
add_metadata_columns "${METADATA}" "${DEREPLICATION_DIR}/genome-dereplication.tsv"

# Step 10: final results
write_run_record
run_module summarize-final-results.sh -m "${METADATA}" -r "${NCBI_DIR}" -s "${ASSEMBLY_SOURCE}" -o "${FINAL_DIR}"

# Step 11: self-contained genome database (the representatives, or every genome that passed the quality filters)
EXPORT_LIST="${WORK_DIR}/exported.txt"
if [[ "${EXPORT_ALL_HQ}" -eq 1 ]]; then
    EXPORT_CRITERION="every genome that passed the quality filters"
    accessions_where "${EXPORT_LIST}" '$QC_STATUS == "PASSED"' QC_STATUS
else
    EXPORT_CRITERION="the representative genomes left by the dereplication"
    accessions_where "${EXPORT_LIST}" '$QC_STATUS == "PASSED" && $REPRESENTATIVE_GENOME == "yes"' QC_STATUS REPRESENTATIVE_GENOME
fi
if [[ -s "${EXPORT_LIST}" ]]; then
    run_module export-genome-database.sh -m "${METADATA}" -l "${EXPORT_LIST}" -g "${GENES_DIR}" -f "${FINAL_DIR}" \
        -o "${EXPORT_DIR}" -c "${EXPORT_CRITERION}" -p "${THREADS}"
else
    log "warning" "No genome to export to ${EXPORT_DIR}."
fi

log "message" "Prokfinder finished successfully. Genome metadata (every step): ${METADATA}"
log "message" "High-quality representative genomes: ${FINAL_DIR}/high-quality-selected-genomes.txt"
log "message" "Self-contained genome database: ${EXPORT_DIR}"
log "message" "Please cite Prokfinder and the programs and databases of this run: DOIs in ${FINAL_DIR}/versions.tsv (CITATION column), full references in ${SCRIPT_DIR}/CITATIONS.md"
