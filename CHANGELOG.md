# Changelog

All notable changes to Prokfinder. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and
the versions follow [Semantic Versioning](https://semver.org/). Changes waiting for a release are listed under
**Unreleased**; at a release, that section gets the version number and the date.

Versions 0.1 to 0.4 were not published as GitHub releases; they are reconstructed from the commit history.

## [Unreleased]

### Changed
- **The complete genes are written only when they are used.** Pyrodigal always predicts every gene, complete or fragmented
  (`GENOME-GENES/`); `download-wf --predict-complete-genes` (always on with `--derep-method cidder`, which reads them) also
  writes the complete genes (`partial=00`) to `GENOME-GENES/ONLY-COMPLETE-GENES/<ACCESSION>.faa/.ffn/.gff`. The folder is now a
  **filter of the prediction** (the same IDs, coordinates and sequences), not a second Pyrodigal run with closed ends (`-c`),
  so the extra cost is almost zero and it differs from the old folder by about one gene start site per genome. The 0.5.x/0.6.0
  folder `COMPLETE-GENES/` is no longer written nor read (it can be deleted); CiDDER runs again once on old results folders
  (its input changed). `PREDICTED_COMPLETE_GENES` is now always filled (it counts the `partial=00` genes of the prediction),
  `parameters.tsv` records `--predict-complete-genes`, and the "quality seal" of the 0.5.0 second prediction is no longer
  made by default. `predict-genes-pyrodigal.py --complete-only` was removed.

## [0.6.0] - 2026-12-08

### Added
- `cluster-profile.tsv` and `run-on-cluster --cluster-profile <file>`: the queues of the cluster and their limits (RAM, CPUs,
  walltime), the default CPUs/RAM/queue, the environment modules and the module of Singularity/Apptainer are no longer in
  `modules/submit-prokfinder-pbs.sh`. The file has the values of the UFV cluster; another cluster uses its own file. New
  functions `pf_profile_value`, `pf_profile_queue`, `pf_profile_queues` and `pf_profile_check` in `lib/common.sh`.
- The `prokfinder` command. `install.sh` links `<prefix>/bin/prokfinder` (default `~/.local/bin`) to `main-prokfinder.sh`
  (`--add-to-path` writes a block in `~/.bashrc` that does not repeat entries, `--uninstall` removes the link and the block,
  and a `prokfinder` that it did not create is never overwritten). `--container docker|singularity|apptainer [--image <image>]`
  installs a wrapper that runs the image instead. The repository has a link `bin/prokfinder`, a modulefile template
  (`modulefiles/prokfinder/0.6.0`) and `docker/prokfinder-singularity.sh` (Singularity/Apptainer with the same bindings as
  `prokfinder-docker.sh`, `unset SINGULARITY_HOME`, `module load` when the program is not in the PATH). The Docker image has
  `/usr/local/bin/prokfinder`.
- The job written by `run-on-cluster` puts `<repository>/bin` in the `PATH` (or loads the `prokfinder` module that was loaded at
  submission), stops with a clear message if `prokfinder` is not found, and runs `prokfinder <arguments>`.
- `docker/make-lockfiles.sh [<environment> ...]` and `docker/lock/*.lock`: the Docker image installs explicit lockfiles (exact package
  URLs and MD5), solved from `docker/env-*.yml`, so every build has the same packages. Static tests check that each
  `env-*.yml` pins its programs and that the lockfiles have them.
- The Docker image pins seqkit 2.14.0, skDER/CiDDER 1.3.9, Pyrodigal 3.7.1, NCBI Datasets 18.41.1, taxonkit 0.20.0,
  CheckM2 1.1.0 (with TensorFlow 2.17.0: 2.18.0 dies with "Illegal instruction" on the cluster nodes without AVX), BUSCO 6.1.0
  and GTDB-Tk 2.8.0 (it accepts only the GTDB r232 reference package). After updating the programs, run again with `--force-curation`: the per-genome caches do not
  record the version of the tool.
- `GENOME_ORIGIN` in the NCBI tables (`isolate`, `environmental`, `unclassified`) and the filter `--genome-origin` (several values
  separated by commas). `environmental` is a genome of an environmental sample, in general of an organism never cultivated, that was
  resolved as a mag or as a sag (the assembly notes say "derived from metagenome"); `unclassified` is a sag whose notes do not say
  whether it comes from a culture or from the environment; `isolate` has neither note (NCBI format 5 -> 6).
- `setup --from-zenodo` (only installs or updates the Zenodo databases) and `setup --update-taxdump-file` (only
  downloads the current NCBI taxdump and normalizes the NCBI TaxIDs again). The three options of `setup` are
  alternatives.
- Module `normalize-ncbi-taxids.sh`: downloads the NCBI taxdump into `<refdb>/NCBI/TAXDUMP` (replaced as a whole, under
  a lock) and checks the NCBI TaxIDs of the NCBI and BacDive tables against it. The result is written next to the
  tables (`<source>-taxid-status.tsv`, `bacdive-taxid-status.tsv`, with `TAXID_STATUS` CURRENT/MERGED/DELETED/INVALID,
  the current TaxID, `RANK`, `UPDATED_RANK` and `UPDATED_ORGANISM_NAME`); the species is the lowest level of the
  mapping: a TaxID below species (strain, subspecies, no rank) becomes the TaxID of its species (`TAXID` is always the
  original, `RANK` the original rank). A DELETED or INVALID TaxID is rescued by the organism name, or by the species name
  of BacDive (RESCUED/AMBIGUOUS/UNRESOLVED), and listed in `NCBI/taxid-unresolved.tsv`. The checkpoint
  `TAXID-NORMALIZATION-COMPLETED.txt` is written last. `search-genomes` holds a shared lock on
  `<refdb>/.taxdump.lock` while it reads the taxdump and the status tables, so it waits for a normalization in progress
  (and checks the checkpoint again after getting the lock).
- The NCBI tables have the paired assembly of the other database (`ASSEMBLY_PAIRED_ASSEMBLY_ACCESSION`,
  `ASSEMBLY_PAIRED_ASSEMBLY_REFSEQ_GENBANK_ARE_DIFFERENT`, and `NCBI_REFSEQ_ASSEMBLY_ACCESSION` in the GenBank table or
  `NCBI_GENBANK_ASSEMBLY_ACCESSION` in the RefSeq table; NULL when there is none or when NCBI says they are different).
- The NCBI tables have the BioProjects of the assembly (`ASSEMBLY_BIOPROJECT_LINEAGE_ACCESSION`) and of its BioSample
  (`ASSEMBLY_BIOSAMPLE_BIOPROJECT_ACCESSION`), several accessions joined with `;`; they reach `genome-metadata.tsv`
  and `GENOME-DATABASE/` (NCBI format 4 → 5).
- `search-genomes` writes `NCBI_TAXID_STATUS`, `NCBI_UPDATED_TAXID`, `NCBI_UPDATED_RANK` and
  `NCBI_UPDATED_ORGANISM_NAME` (the normalized NCBI TaxID) in the genome metadata, and `NCBI_SPECIES_IN_BACDIVE` (TRUE
  when the species of the genome has a row in BacDive; above species, when a species below its TaxID has one). The NCBI
  taxdump date is recorded in `versions.tsv` (`ncbi-taxdump`, with its citation).
- BacDive tables: `species` column (the species name; it also rescues the DELETED TaxIDs of BacDive); the traits divided
  in classes have one column per class, `<trait>_<class>` (46 columns, shares from 0 to 1); `*_range` is split in
  `*_range_min` and `*_range_max`; each record without `@ref` is a reference of its own (before, all of them were one
  reference); salinity in g/L and molar is converted to % (before, it was dropped); biosafety levels 1 to 4 only (BacDive
  format 4 → 5). The strains are merged by the current species by the normalization, which writes
  `BACDIVE_CONCATENATED_STRAINS_FOR_SPECIES.tsv` (before, the BacDive module wrote it by raw TaxID: merged TaxIDs
  overwrote one another).

### Changed
- **CPUs and RAM have one source of values.** The global CPU option is now `--cpus` (it was `-p/--threads`; `-p` was removed)
  and the options of `run-on-cluster` are `--job-queue`, `--job-memory`, `--job-cpus` and `--job-walltime` (they were
  `--queue`, `--mem`, `--cpus` and `--walltime`). With `run-on-cluster` the global `--cpus` and `--memory` are always
  ignored (with a warning) and the job runs `prokfinder --cpus <CPUs of the job> --memory <RAM of the job>`: before, a
  smaller value given by the user was used without a warning and a larger one stopped the submission. The old names
  are errors that say the new one; a `run-on-cluster --cpus 8` of an old command is not an error (`--cpus` is now global):
  it is ignored with the warning. The programs get the RAM in whole GB, rounded down. `parameters.tsv` records `--cpus`
  (it was `--threads`).
- **BUSCO is now optional and off by default**: `download-wf --run-busco` runs it (on the genomes approved by CheckM2, as
  before); without the flag its columns are `NULL`, `busco` is not required, its lineages are not downloaded and the
  `run-on-cluster` job does not load the (slow) `busco` module. `--skip-busco` was removed (it now gives an error that
  points to `--run-busco`); `parameters.tsv` records `--run-busco`. Runs that relied on the old default now have no BUSCO
  results: add `--run-busco`.
- `README.md` is now written in English (it was in Portuguese), with new installation sections (git clone, cluster, shared
  module, Docker, Singularity/Apptainer, uninstall and common problems). The examples and the messages that suggested a
  command (`Run: prokfinder setup`, `Use prokfinder run-on-cluster -h`) use `prokfinder`; `main-prokfinder.sh` still works.
- `main-prokfinder.sh` resolves its own folder with `readlink -f`, so it works when called through a link.
- The ready-made reference databases are published on zenodo.org (version 2026.11, record 24636571: NCBI format 6, BacDive format 5, GTDB format 5, release 232) and
  `refdb-zenodo.tsv` points to them, so `setup` works again without `--from-source`. The packages of format 3 are gone from the registry.
- The GTDB taxonomy from the tables is matched by the exact GenBank accession only: `assign-taxonomy-gtdb.sh` uses the GCA_ of the
  genome (its own, or the one its GCF_ is paired with: `NCBI_GENBANK_ASSEMBLY_ACCESSION` of `genome-metadata.tsv`, new option `-m`)
  against the new column `GTDB_NCBI_GENBANK_ASSEMBLY_ACCESSION` of the GTDB taxonomy tables (GTDB format 4 -> 5; `setup` formats the
  tables again from the files already downloaded). The `PAIRED_ACCESSION` and `OTHER_VERSION` matches are gone (`GTDB_TABLE_MATCH`
  is `EXACT`): GenBank and RefSeq are different genomes. A GTDB row `RS_` (a RefSeq genome) is used only when NCBI confirms the pair;
  when it says that the GenBank and the RefSeq assemblies are different, the match is ignored, with a warning, and the genome goes to
  GTDB-Tk (`ani_rep`).
- `search-genomes` maps an accession of the other database to its pair: with `-s genbank` a GCF_ becomes the GCA_ it is paired
  with, with `-s refseq` a GCA_ becomes its GCF_ (the exact accession of the reference tables, never by the number alone). The same
  genome asked by both accessions is one row. An accession without a pair (`NO_PAIR`), whose pair NCBI says is different
  (`PAIR_DIFFERENT`) or that is not in the table (`NOT_IN_TABLE`) is not selected, with a warning, and is listed in
  `GENOME-METADATA/accessions-not-selected.tsv`. The metadata table has `REQUESTED_ACCESSION` (the accession asked, when it was
  replaced) and, with `-s genbank`, `NCBI_GENBANK_ASSEMBLY_ACCESSION`.
- `GENOME_TYPE` has a third value, `sag` (single-cell genome, from "derived from single cell"), and the most specific origin wins
  (sag > mag > isolate_genome): the 12 bacterial genomes with both notes, which were `mag`, are now `sag`. `-g/--genome-type`
  accepts several values separated by commas and the value `sag`; `SELECTED_BY_GENOME_TYPE` is now one column with the values that
  matched (`GENOME_TYPE_MATCH`) instead of one column per value (NCBI format 5 -> 6: `setup` rebuilds the tables from the files
  already downloaded).
- `run-on-cluster` with `download-wf` needs at least 23 GB of RAM (`PF_GTDBTK_ANI_MIN_MEMORY_GB`): the GTDB-Tk ANI
  classification (`gtdbtk ani_rep`) used 22 GB (a job with 18 GB was killed by PBS) and has no low-memory mode. Without
  `--mem`, the job of a run with `download-wf` asks for 23gb (instead of 20gb); a smaller `--mem` is an error that says
  so, and `download-wf` stops before `ani_rep` when `--memory` is below 23 GB and a genome needs it. The queue
  `roteamento` accepts at most 24024 MB per job, so `23gb` fits and `24gb` does not.
- BacDive is linked to the genomes only by species (`NCBI_UPDATED_TAXID`); there is no link by strain TaxID and no
  `BACDIVE_LINK_LEVEL`; a genome above species rank is not linked. The BacDive columns of `search-genomes` are
  `BACDIVE_TAXID`, `BACDIVE_STRAINS` and the traits; the nominal traits are 20 class columns
  (`BACDIVE_OXYGEN_TOLERANCE_AEROBE`...) and `BACDIVE_TEMPERATURE_RANGE` is `..._MIN` and `..._MAX`. Class filters
  select the species whose column of the class is greater than 0.
- `search-genomes -t/-N` with a TaxID below species rank searches its species and warns.
- Reference table formats: NCBI 3 → 5 (no lineage columns `NCBI_<RANK>` and `NCBI_<RANK>_TAXID`; the paired assembly
  columns and the BioProjects above) and BacDive 3 → 5 (no `ncbi_tax_id_rank`: the rank is in
  `bacdive-taxid-status.tsv`; the columns above). Tables of the
  older format are rebuilt from the raw files already downloaded (`setup`), or replaced by new Zenodo packages (**the
  Zenodo packages of format 3 are obsolete**).
- `setup` without options does what is missing (installs the databases, downloads the taxdump and normalizes) and only
  warns when the registry has a newer Zenodo package (before, it replaced the package); `--from-zenodo` replaces it.
- `search-genomes` and `download-wf` stop when the NCBI TaxIDs were not normalized (run `setup` or `setup
  --update-taxdump-file`) and warn when the normalization is from a previous day.
- `search-genomes -t/-f/--ncbi-taxon/-N`: the TaxID filters match the current TaxID of the assembly or any ancestor of it
  in the NCBI taxonomy (`nodes.dmp`), at any rank (before, only the 8 ranks of the lineage columns), and never use the
  global `~/.taxonkit` taxdump. The BacDive link uses the current TaxIDs.
- `setup --from-source` does not use taxonkit and does not download the taxdump (it removes the checkpoint of the
  normalization; run `setup` afterwards). It cannot be given together with `search-genomes` or `download-wf` in the same
  command, as `--from-zenodo`.
- `download-wf --use-gtdbtk-tree`: pplacer (`gtdbtk classify`) runs with 1 CPU (before, half of `-p`), because its
  memory grows with the number of CPUs ([GTDB-Tk issue 124](https://github.com/Ecogenomics/GTDBTk/issues/124)).

### Removed
- Command-line options (each one is now an error that says what to use): `-p`/`--threads` (use `--cpus`), `download-wf
  --skip-busco` (BUSCO runs only with `--run-busco`), and `run-on-cluster --queue`, `--mem`, `--cpus`, `--walltime` (use
  `--job-queue`, `--job-memory`, `--job-cpus`, `--job-walltime`; `--cpus` is now the global option).
- `download-reference-db-ncbi.sh --taxdump-dir` and `download-reference-db-bacdive.sh --taxdump-dir`.

### Fixed
- The tests of GitHub Actions failed on `shellcheck` (SC2319, a newer version than the local one) in the check of the
  `ISOLATION_SOURCE` regular expression of `search-genomes`; the check is unchanged. The workflows use actions that run on
  Node.js 24 (checkout v6, setup-micromamba v3, docker login v4 and build-push v7).
- `setup` could not download the NCBI taxdump (nor the other files) in a PBS job of the UFV cluster: the modules put their own OpenSSL in
  `LD_LIBRARY_PATH` and the system `curl` failed with "undefined symbol: EVP_KDF_ctrl". The scripts now run `curl` without `LD_LIBRARY_PATH`.

## [0.5.0] - 2026-10-29

### Changed
- The help (`-h`) is written in boxes, one per group of options, as in `fastq-dl` and Bactopia; the descriptions of
  `setup`, `search-genomes` and `run-on-cluster` are one line.
- `-o, --results-dir` is now `-o, --output-dir`. Without `-o`, a new `search-genomes` in an existing
  `./prokfinder-results` asks for confirmation before running there (also with `run-on-cluster`, before the job).
- `download-wf` keeps the genomes compressed (`.fna.gz`) by default; `--decompress` replaces `-z, --gzip`.
- `download-wf --derep-ani` and `--derep-mode` are ignored with a warning when `--derep-method cidder` is used (the
  warning was printed twice).
- `--derep-method cidder` reads the proteins of the complete genes only (`GENOME-GENES/COMPLETE-GENES/`, Pyrodigal with
  closed ends, as CiDDER does when it predicts the genes itself); the dereplication of the lineages already run is
  redone once. These proteins are always predicted, with every method, so that the non-fragmented genes can also serve
  as a quality mark for later uses (e.g., functional annotation). The help and the README explain when to use skDER (genetic identity) and CiDDER (gene repertoire).
- `search-genomes -a/-A` (accessions) compares the whole accession with the searched table: `GCA_` only with the
  GenBank table (default) and `GCF_` only with `-s refseq` (before, `GCF_x.1` selected its GenBank pair `GCA_x.1`).
  Accessions not in the table are left out with a warning that lists them, so a genome never enters twice through
  its GCA/GCF pair.
- The log line "Resources used by the programs" is written only inside a PBS job; on a personal computer it showed
  only the computer's RAM.

### Fixed
- `download-wf --derep-method cidder` with CiDDER < 1.3.7 (genome files given with `--genomes`): CiDDER skips gzipped
  genomes, so they are decompressed into a temporary folder of the run first (the default is now `.fna.gz`).

### Removed
- `setup --yes` (the full update of `--from-source` is confirmed on the terminal; `run-on-cluster` asks before the
  job is submitted and the job does not ask again), `setup --ncbi-complete-metadata` and `setup --refdb-registry`.
- `search-genomes -c/--country` and `-C/--country-file`.

### Added
- `CITATIONS.md`: the references (with DOI) of the programs and databases Prokfinder uses and of its inspirations
  (BactoTraits, Bactopia); `CITATION.cff` lists the main ones in `references:`, and the README has a "Como citar"
  section.
- `versions.tsv` has a `CITATION` column (DOIs of each program and database); the end of `download-wf` and the
  `README.txt` of `GENOME-DATABASE` remind to cite them.
- `download-wf` runs skDER and CiDDER with `--determine-clusters` (the representatives do not change) and adds the
  columns `NEAREST_REPRESENTATIVE` and `NEAREST_REPRESENTATIVE_SIMILARITY` (skDER: ANI; CiDDER: % of shared protein
  clusters) to `genome-metadata.tsv`; the GTDB status of the genome stays in the taxonomy columns and does not change
  the choice of the representatives.
- A second Pyrodigal prediction with closed ends in `predict-genes-pyrodigal.sh` (always) and the column
  `PREDICTED_COMPLETE_GENES` (see above).
- `FINAL-RESULTS/genomes-left-out.tsv`: the genomes without GTDB taxonomy (`NOT_CLASSIFIED`) or whose taxon failed in
  the dereplication (`NOT_DEREPLICATED`), with what to do; the summary also warns about them.
- `search-genomes` filters `--genome-size <min:max>` (Mb), `--assembly-level` (contig, scaffold, chromosome,
  complete) and, by NCBI taxonomy, `-t/--taxid`, `-f/--taxid-file`, `--ncbi-taxon` and `-N/--ncbi-taxon-file` (names
  converted to TaxIDs with taxonkit; a name without TaxID is an invalid filter).
- `download-wf` writes `FINAL-RESULTS/versions.tsv` (programs, reference databases, CheckM2 database, BUSCO lineages
  and GTDB-Tk reference package used) and `FINAL-RESULTS/parameters.tsv` (command line, genome selection and the
  effective value of every option).
- `download-wf` step 11 (`modules/export-genome-database.sh`): `OUTPUT/GENOME-DATABASE/`, a self-contained genome
  database that can be moved and shared: `genomes/*.fna.gz`, `proteins/*.faa.gz`, `genes/*.gff.gz` (hard links when the
  file is already compressed, copies otherwise), `genome-database-metadata.tsv` (relative paths), `versions.tsv`,
  `parameters.tsv`, `README.txt` and `MD5SUMS.txt`. It has the representatives; `--export-all-hq` exports every genome
  that passed the quality filters.
- Gene prediction once per genome with Pyrodigal (translation table 11 or 4 chosen as GTDB-Tk does; meta mode only
  for genomes < 100 kbp); the proteins are used by CheckM2, BUSCO, GTDB-Tk and CiDDER.
- BUSCO (proteins mode, lineage chosen by the NCBI domain) on the genomes that pass CheckM2; reported, not filtered
  (`--skip-busco`).
- Dereplication with CiDDER (`--derep-method cidder`) besides skDER; all results in `OUTPUT/GENOME-DEREPLICATION`.
- GTDB taxonomy in three steps: GTDB tables, then GTDB-Tk `ani_rep` (by default, when GTDB-Tk is installed), then
  the GTDB tree with `--use-gtdbtk-tree`. `GENOME-TAXONOMY/taxonomy-classification.tsv` records the method, ANI,
  aligned fraction and thresholds of each genome; a new run with `--use-gtdbtk-tree` only places the genomes that
  are still unclassified.
- Status of each genome in GTDB in the metadata: `GTDB_SPECIES_REPRESENTATIVE`, `GTDB_REPRESENTATIVE_GENOME`,
  `GTDB_TYPE_MATERIAL`, `GTDB_TYPE_SPECIES_OF_GENUS`.
- `--gtdb-taxon-file`; a GTDB taxon name that is not in the GTDB tables is an invalid filter value.
- Global option `--memory`; `run-on-cluster` passes the CPUs and RAM of the job to the programs, refuses `-p` or
  `--memory` larger than the job and asks for at least 4 CPUs and 4 GB (8 GB with `download-wf`).
- PBS job, node, queue, CPUs, RAM and walltime written to `prokfinder.log`.
- `NULL-VALUES-<DB>.tsv` in each reference database: every empty or invalid value converted to NULL (source table,
  column, original value, rule, occurrences).
- Docker image with every program (`docker/`), published to Docker Hub by a GitHub Actions workflow.
- NCBI domain of each genome (`GENOME_DOMAIN_NCBI`).
- `setup` downloads the ready-made reference databases from Zenodo (one package per database, MD5 checked; registry in
  `refdb-zenodo.tsv`, another one with `--refdb-registry`). `setup --from-source` builds them from the NCBI, BacDive
  and GTDB sources, as `setup` did before. A database installed from a package whose format is out of date, or with
  a newer package in the registry, is replaced by the new package; an interrupted package download is resumed.
  `--ncbi-complete-metadata` needs `--from-source`.
- `setup --from-source` with the databases already installed is a full update (everything downloaded again from the
  sources, each database replaced only when its new copy is complete), after a warning and a `[y/N]` confirmation;
  `run-on-cluster` asks before submitting the job and passes `--yes` to it. Without a terminal, `--yes` is needed.
- Automated tests (`tests/run-tests.sh`, bats-core): shared functions, command line, genome search, the rebuild
  of the reference tables by `setup` and every `download-wf` step (with re-execution), on a small fixture of the
  reference databases and a few genomes (`tests/data`), with real seqkit and Pyrodigal and fake CheckM2, BUSCO,
  GTDB-Tk, skDER and CiDDER (`tests/bin`), without network; real runs only with `--level e2e`. GitHub Actions runs them on every push and pull request
  (`.github/workflows/tests.yml`).
- One run per results folder: active PBS jobs or processes are detected and can be cancelled.
- GPL-3.0 license, `CITATION.cff`, `CLAUDE.md`, `AGENTS.md`, `llms.txt` and the generated `catalog.json`.

### Changed
- `download-wf` order: download, contigs, structure (seqkit), genes, completeness (CheckM2 + BUSCO), taxonomy,
  hierarchy, dereplication, summary.
- The taxonomy used by Prokfinder is GTDB only.
- CiDDER reads the Pyrodigal proteins when it is 1.3.7 or newer; with an older one (the cluster module is 1.3.6) one
  warning is logged and CiDDER predicts the genes again from the genomes (`CIDDER_INPUT = genomes`); with 1.3.7 or
  newer a failure on the proteins is no longer hidden by that fallback.
- BUSCO, CheckM2 and GTDB-Tk run with their own conda environment first in the PATH.
- `run-on-cluster --test` has a walltime of 1 hour.
- CheckM2 runs with `--lowmem` (slower, with a warning) when `--memory` is below 18 GB; `run-on-cluster` with
  `download-wf` still needs at least 8 GB and warns between 8 and 18 GB.
- Reference table formats: NCBI 3, BacDive 3, GTDB 4 (`setup` rebuilds them from the files already downloaded).
- The hierarchy leaves no longer get their own metadata table; `REPRESENTATIVE_GENOME` is only in
  `genome-metadata.tsv`.

### Removed
- NCBI taxonomy filters `-t/--taxid`, `-f/--taxid-file`, `--ncbi-taxon`, `-N/--ncbi-taxon-file`.
- `--gtdbtk` (replaced by the default ANI step and `--use-gtdbtk-tree`).
- `--meta-for-mags` (MAGs are predicted in single mode).
- `setup --force-refdb`: `setup` replaces the Zenodo packages by the newer ones, and `setup --from-source` over
  installed databases is the full update.

### Fixed
- Genome download: the NCBI `fetch.txt` lines end with CRLF, so no genome was downloaded.
- BUSCO failed on the cluster with "No module named 'busco'" (python3 of another module first in the PATH).
- `GTDB_TYPE_MATERIAL` values such as "not used as type" are now NULL.
- `run-on-cluster --test` ignored `-o`: the test job is now written to `<results_dir>/PBS-JOBS`.
- BacDive tables written with jq >= 1.7 had numbers such as `67.0` where older jq writes `67`; every jq now writes
  the same tables.

## [0.4.0] - 2026-10-18

### Added
- `--check`: dependencies of the search and of the complete pipeline, and the state of the reference databases.
- One flag per BacDive trait (`-O`, `-M`, `--gram-stain`, `--motility`, `--spore-formation`, `--energy-source`,
  `--electron-donor`, `--carbon-source`).
- `SEARCH-GENOMES-ERRORS.tsv` with every invalid filter value, and `--force-search` to ignore them.
- List files read as TSV (first column; a header line is skipped); `-i/-I` accept regular expressions.

### Changed
- Shorter help, one per sub-command; the search no longer requires the programs of `download-wf`.

### Removed
- `-B/--bacdive-class`.

### Fixed
- Exit code 141 (SIGPIPE) with large list files.

## [0.3.1] - 2026-10-16

### Changed
- The complete NCBI metadata table is optional (`setup --ncbi-complete-metadata`).

## [0.3.0] - 2026-10-15

### Added
- Sub-commands `setup`, `search-genomes`, `download-wf` and `run-on-cluster`.
- Selection expression with AND/OR and parentheses; one `SELECTED_BY_*` column per filter.
- BacDive tables per strain and per NCBI TaxID (BactoTraits style).
- `setup --force-refdb` installs each database in a temporary folder.

### Changed
- Parameters given only by flags (no environment variables).
- Programs written in Go limited to the CPUs of the PBS job (GOMAXPROCS).

## [0.2.0] - 2026-10-14

### Added
- Shared reference databases folder (`~/prokfinder-refdb`), results folder `prokfinder-results` (`-o`).
- PBS execution options.

## [0.1.0] - 2026-10-13

### Added
- First modular version: reference databases (NCBI, BacDive, GTDB), genome selection, download, contig filtering,
  quality control (seqkit, CheckM2), GTDB taxonomy, taxonomic hierarchy, dereplication (skDER) and final summary.
