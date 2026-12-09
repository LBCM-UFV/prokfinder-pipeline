#!/usr/bin/env bats
#
# run-on-cluster: the PBS script written with --dry-run (qsub is not needed) and the checks of the job resources

setup() {
    load ../helpers/common
    pf_test_setup
    make_refdb_markers refdb
}

# Prints the path of the only .pbs script written in <results>/PBS-JOBS
pbs_file() {
    local FILES=("$1"/PBS-JOBS/*.pbs)
    [[ "${#FILES[@]}" -eq 1 && -f "${FILES[0]}" ]] || { echo "expected one .pbs script, found: ${FILES[*]}" >&2; return 1; }
    echo "${FILES[0]}"
}

@test "run-on-cluster alone needs another sub-command or --test" {
    run bash "${PF_MAIN}" run-on-cluster
    assert_failure 1
    assert_output_contains "run-on-cluster needs another sub-command to run on the cluster"
}

@test "--dry-run of search-genomes: resources, modules of the search and the command line of the job" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-cpus 4 --job-memory 8gb \
        search-genomes --gtdb-taxon g__Thermus AND -i "hot spring"
    assert_success
    assert_output_contains "Option --dry-run: the job was not submitted."
    local PBS
    PBS="$(pbs_file results)"
    run cat "${PBS}"
    assert_output_contains "#PBS -l nodes=1:ppn=4,mem=8gb"
    assert_output_contains "#PBS -q roteamento"
    assert_output_contains "module load ncbi_datasets taxonkit"
    refute_output_contains "checkm2"
    # The job runs the same command line without run-on-cluster and its options, with --cpus and --memory equal to
    # the resources of the job
    run awk '/^prokfinder /' "${PBS}"
    assert_output_equals "prokfinder --refdb-dir refdb -o results search-genomes --gtdb-taxon g__Thermus AND -i hot\\ spring --cpus 4 --memory 8gb"
}


@test "--dry-run: the job puts the bin/ folder of the installation in the PATH and checks the prokfinder command" {
    run env -u LOADEDMODULES bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run \
        search-genomes --gtdb-taxon g__Thermus
    assert_success
    run cat "$(pbs_file results)"
    assert_output_contains "export PATH=${PF_ROOT}/bin:\"\${PATH}\""
    assert_output_contains "command -v prokfinder"
    refute_output_contains "module load prokfinder"
}

@test "--dry-run: a prokfinder module loaded at submission is loaded by the job instead of the PATH" {
    run env LOADEDMODULES="seqkit/2.14.0:prokfinder/0.5.0" bash "${PF_MAIN}" --refdb-dir refdb -o results \
        run-on-cluster --dry-run search-genomes --gtdb-taxon g__Thermus
    assert_success
    run cat "$(pbs_file results)"
    assert_output_contains "module load prokfinder/0.5.0"
    refute_output_contains "export PATH="
}

@test "--dry-run of download-wf loads the modules of the analysis programs" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-cpus 8 --job-memory 23gb \
        search-genomes --gtdb-taxon g__Thermus download-wf --run-busco
    assert_success
    run cat "$(pbs_file results)"
    assert_output_contains "module load seqkit checkm2 busco ncbi_datasets gtdbtk taxonkit skder"
    assert_output_contains "download-wf --run-busco"
}

@test "--dry-run of download-wf without --run-busco does not load the busco module" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-cpus 8 --job-memory 23gb \
        search-genomes --gtdb-taxon g__Thermus download-wf
    assert_success
    run cat "$(pbs_file results)"
    assert_output_contains "module load seqkit checkm2 ncbi_datasets gtdbtk taxonkit skder"
    refute_output_contains " busco "
}

@test "setup --from-source over installed databases is confirmed before the job is written" {
    run_on_terminal y --refdb-dir refdb -o results run-on-cluster --dry-run setup --from-source
    assert_success
    assert_output_contains "Continue? [y/N]"
    run awk '/^prokfinder /' "$(pbs_file results)"
    assert_output_contains "setup --from-source"
}

@test "setup --from-source over installed databases: no job is written when the answer is not y" {
    run_on_terminal "" --refdb-dir refdb -o results run-on-cluster --dry-run setup --from-source
    assert_failure 1
    assert_output_contains "Full update cancelled"
    assert_file_not_exists results/PBS-JOBS
}

@test "--test --dry-run writes the short test job" {
    run bash "${PF_MAIN}" run-on-cluster --test --dry-run
    assert_success
    run cat "$(pbs_file prokfinder-results)"
    assert_output_contains "#PBS -q qtime"
    assert_output_contains "#PBS -l nodes=1:ppn=1,mem=2gb,walltime=01:00:00"
}

@test "--test --dry-run writes the job in the folder of -o" {
    run bash "${PF_MAIN}" -o results run-on-cluster --test --dry-run
    assert_success
    pbs_file results
}

@test "download-wf without --job-memory: the job asks for the minimum of the GTDB-Tk ANI (23gb), the search keeps 20gb" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o wf run-on-cluster --dry-run search-genomes --gtdb-taxon g__Thermus download-wf
    assert_success
    run cat "$(pbs_file wf)"
    assert_output_contains "mem=23gb"
    run awk '/^prokfinder /' "$(pbs_file wf)"
    assert_output_contains "--memory 23gb"
    run bash "${PF_MAIN}" --refdb-dir refdb -o search run-on-cluster --dry-run search-genomes --gtdb-taxon g__Thermus
    assert_success
    run cat "$(pbs_file search)"
    assert_output_contains "mem=20gb"
}

@test "resources of the job: minimums and limits of the queues" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-cpus 2 search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "--job-cpus must be at least 4"
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-memory 4gb search-genomes --gtdb-taxon g__Thermus download-wf
    assert_failure 1
    assert_output_contains "--job-memory must be at least 8gb for download-wf"
    # download-wf needs 23 GB for the GTDB-Tk ANI (no low-memory mode): an error below it, with the way out
    run bash "${PF_MAIN}" --refdb-dir refdb -o lowmem run-on-cluster --dry-run --job-memory 12gb search-genomes --gtdb-taxon g__Thermus download-wf
    assert_failure 1
    assert_output_contains "--job-memory must be at least 23gb for download-wf"
    assert_output_contains "run-on-cluster --job-memory 23gb"
    run bash "${PF_MAIN}" --refdb-dir refdb -o normal run-on-cluster --dry-run --job-memory 23gb search-genomes --gtdb-taxon g__Thermus download-wf
    assert_success
    refute_output_contains "--lowmem"
    run bash "${PF_MAIN}" --refdb-dir refdb -o search run-on-cluster --dry-run --job-memory 8gb search-genomes --gtdb-taxon g__Thermus
    assert_success
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-memory 30gb search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Queue roteamento accepts at most 24024 MB of RAM per job"
    assert_output_contains "Queues that accept it: high_mem (--job-queue)."
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-queue high_mem --job-memory 12gb search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Queue high_mem is for jobs with at least 25600 MB of RAM"
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-queue qtime --job-walltime 100:00:00 search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Queue qtime accepts a walltime of at most 72:00:00"
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-queue fast search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Unknown queue 'fast' in the cluster profile UFV. It must be one of: roteamento,qtime,high_mem."
}

@test "the global --cpus and --memory are ignored with run-on-cluster: the job has the values of the job (with a warning)" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results --cpus 99 --memory 99gb run-on-cluster --dry-run \
        --job-cpus 6 --job-memory 10gb search-genomes --gtdb-taxon g__Thermus
    assert_success
    assert_output_contains "--cpus 99 and --memory 99gb ignored with run-on-cluster: the job has 6 CPUs and 10gb of RAM"
    run cat "$(pbs_file results)"
    assert_output_contains "#PBS -l nodes=1:ppn=6,mem=10gb"
    run awk '/^prokfinder /' "$(pbs_file results)"
    assert_output_contains "--cpus 6 --memory 10gb"
    refute_output_contains "99"
    # without --job-*, the defaults of the cluster profile are used, also when the global ones are given
    run bash "${PF_MAIN}" --refdb-dir refdb -o defaults --cpus 8 run-on-cluster --dry-run search-genomes --gtdb-taxon g__Thermus
    assert_success
    run cat "$(pbs_file defaults)"
    assert_output_contains "#PBS -l nodes=1:ppn=20,mem=20gb"
}

@test "--job-memory in MB: the programs get the whole GB below it" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --job-memory 20000mb search-genomes --gtdb-taxon g__Thermus
    assert_success
    assert_output_contains "The programs get 19 GB of the 20000mb of the job"
    run cat "$(pbs_file results)"
    assert_output_contains "mem=20000mb"
    run awk '/^prokfinder /' "$(pbs_file results)"
    assert_output_contains "--memory 19gb"
}

@test "the old names of the options of the job and of the CPUs are errors that say the new name" {
    local OPTION NEW
    for OPTION in "--queue q:--job-queue" "--mem 8gb:--job-memory" "--walltime 1:00:00:--job-walltime" "-p 4:--cpus" "--threads 4:--cpus"; do
        NEW="${OPTION##*:}"
        run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run ${OPTION%:*} search-genomes --gtdb-taxon g__Thermus
        assert_failure 1
        assert_output_contains "does not exist anymore: "
        assert_output_contains "${NEW}"
    done
}

@test "--cluster-profile: queues, limits, defaults and modules come from the profile, not from the code" {
    local PROFILE="${PF_TESTS}/data/cluster-profile-test.tsv"
    run bash "${PF_MAIN}" --refdb-dir refdb -o search run-on-cluster --dry-run --cluster-profile "${PROFILE}" \
        search-genomes --gtdb-taxon g__Thermus
    assert_success
    run cat "$(pbs_file search)"
    assert_output_contains "#PBS -N pfjob"
    assert_output_contains "#PBS -q small"
    assert_output_contains "#PBS -l nodes=1:ppn=6,mem=5gb,walltime=12:00:00"
    assert_output_contains "module load modSearch"
    assert_output_contains "source /dev/null"
    refute_output_contains "ncbi_datasets"
    run bash "${PF_MAIN}" --refdb-dir refdb -o wf run-on-cluster --dry-run --cluster-profile "${PROFILE}" \
        --job-queue big --job-memory 40gb --job-cpus 8 search-genomes --gtdb-taxon g__Thermus download-wf
    assert_success
    run cat "$(pbs_file wf)"
    assert_output_contains "#PBS -q big"
    assert_output_contains "walltime=100:00:00"
    assert_output_contains "module load modA modB"
    assert_output_contains "modOpt"
    run bash "${PF_MAIN}" --refdb-dir refdb -o lim run-on-cluster --dry-run --cluster-profile "${PROFILE}" \
        --job-memory 35gb search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Queue small accepts at most 30000 MB of RAM per job"
    assert_output_contains "Queues that accept it: big (--job-queue)."
    run bash "${PF_MAIN}" --refdb-dir refdb -o lim run-on-cluster --dry-run --cluster-profile "${PROFILE}" \
        --job-queue high_mem search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Unknown queue 'high_mem' in the cluster profile TESTCLUSTER. It must be one of: small,big."
}

@test "--cluster-profile: a profile that is missing or incomplete stops the submission" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --cluster-profile "${BATS_TEST_TMPDIR}/nothing.tsv" \
        search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "cluster profile not found"
    grep -v '^MODULES' "${PF_TESTS}/data/cluster-profile-test.tsv" > "${BATS_TEST_TMPDIR}/p.tsv"
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --cluster-profile "${BATS_TEST_TMPDIR}/p.tsv" \
        search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "the line MODULES is missing"
    assert_output_contains "is not valid"
}

@test "--test with a cluster profile uses its TEST values" {
    run bash "${PF_MAIN}" -o results run-on-cluster --test --dry-run --cluster-profile "${PF_TESTS}/data/cluster-profile-test.tsv"
    assert_success
    run cat "$(pbs_file results)"
    assert_output_contains "#PBS -N pfjob_test"
    assert_output_contains "#PBS -l nodes=1:ppn=1,mem=1gb,walltime=00:30:00"
}

@test "-h of run-on-cluster: the options of the job and the queues of the cluster profile" {
    run bash "${PF_MAIN}" run-on-cluster -h
    assert_success
    assert_output_contains "--job-queue"
    assert_output_contains "--job-memory"
    assert_output_contains "--job-cpus"
    assert_output_contains "--job-walltime"
    assert_output_contains "--cluster-profile"
    run bash "${PF_ROOT}/modules/submit-prokfinder-pbs.sh" --cluster-profile "${PF_TESTS}/data/cluster-profile-test.tsv" -h
    assert_success
    assert_output_contains "Queues of the cluster profile"
    assert_output_contains "TESTCLUSTER"
    assert_output_contains "big         RAM 30001-200000 MB, up to 48 CPUs, walltime up to 100:00:00 (default 100:00:00)"
}

@test "without --dry-run, qsub is required" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "the PBS command 'qsub' was not found"
}
