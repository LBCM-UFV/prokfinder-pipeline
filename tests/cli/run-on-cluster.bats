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
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --cpus 4 --mem 8gb \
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
    # The job runs the same command line without run-on-cluster and its options, with -p and --memory equal to
    # the resources of the job
    run awk '/^prokfinder /' "${PBS}"
    assert_output_equals "prokfinder --refdb-dir refdb -o results search-genomes --gtdb-taxon g__Thermus AND -i hot\\ spring -p 4 --memory 8gb"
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
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --cpus 8 --mem 23gb \
        search-genomes --gtdb-taxon g__Thermus download-wf --run-busco
    assert_success
    run cat "$(pbs_file results)"
    assert_output_contains "module load seqkit checkm2 busco ncbi_datasets gtdbtk taxonkit skder"
    assert_output_contains "download-wf --run-busco"
}

@test "--dry-run of download-wf without --run-busco does not load the busco module" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --cpus 8 --mem 23gb \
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

@test "download-wf without --mem: the job asks for the minimum of the GTDB-Tk ANI (23gb), the search keeps 20gb" {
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
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --cpus 2 search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "--cpus must be at least 4"
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --mem 4gb search-genomes --gtdb-taxon g__Thermus download-wf
    assert_failure 1
    assert_output_contains "--mem must be at least 8gb for download-wf"
    # download-wf needs 23 GB for the GTDB-Tk ANI (no low-memory mode): an error below it, with the way out
    run bash "${PF_MAIN}" --refdb-dir refdb -o lowmem run-on-cluster --dry-run --mem 12gb search-genomes --gtdb-taxon g__Thermus download-wf
    assert_failure 1
    assert_output_contains "--mem must be at least 23gb for download-wf"
    assert_output_contains "run-on-cluster --mem 23gb"
    run bash "${PF_MAIN}" --refdb-dir refdb -o normal run-on-cluster --dry-run --mem 23gb search-genomes --gtdb-taxon g__Thermus download-wf
    assert_success
    refute_output_contains "--lowmem"
    run bash "${PF_MAIN}" --refdb-dir refdb -o search run-on-cluster --dry-run --mem 8gb search-genomes --gtdb-taxon g__Thermus
    assert_success
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --mem 30gb search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Queue roteamento accepts at most 24024 MB of RAM per job"
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster --dry-run --queue fast search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "Unknown queue 'fast'."
}

@test "-p and --memory cannot be larger than the job" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results -p 16 run-on-cluster --dry-run --cpus 8 search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "-p 16 is larger than the CPUs of the job (--cpus 8)"
    run bash "${PF_MAIN}" --refdb-dir refdb -o results --memory 20gb run-on-cluster --dry-run --mem 10gb search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "--memory 20gb is larger than the RAM of the job (--mem 10gb)"
}

@test "without --dry-run, qsub is required" {
    run bash "${PF_MAIN}" --refdb-dir refdb -o results run-on-cluster search-genomes --gtdb-taxon g__Thermus
    assert_failure 1
    assert_output_contains "the PBS command 'qsub' was not found"
}
