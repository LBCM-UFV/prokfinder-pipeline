# Prokfinder

> **Manuscript in preparation.** The paper describing Prokfinder is still being written. Until it is published, if
> you use Prokfinder in papers, dissertations, theses or presentations, cite the repository (the "Cite this
> repository" button of GitHub, from the file [`CITATION.cff`](CITATION.cff)) and also the tools and databases
> used (see [How to cite](#how-to-cite)).

Pipeline for **searching, downloading and curating prokaryote genomes** (Bacteria and Archaea) from NCBI, combining
the assembly metadata (NCBI), the phenotypic data of the strains (BacDive) and the phylogenomic taxonomy (GTDB).

License: [GNU GPL v3.0](LICENSE).

---

## Sub-commands

Prokfinder is organized in **sub-commands**. Each one has its own options and its own help (`<sub-command> -h`):

| Sub-command | What it does |
|---|---|
| `setup` | Installs the reference databases (NCBI, BacDive and GTDB). **Required before `search-genomes` and `download-wf`** (only once); it also updates databases installed by a previous version of Prokfinder |
| `search-genomes` | Selects the genomes with the filters (NCBI, BacDive and GTDB), combined with `AND`/`OR` |
| `download-wf` | Downloads the selected genomes, removes small contigs, filters by quality, assigns the GTDB taxonomy and dereplicates each taxon. Needs a finished `search-genomes` |
| `run-on-cluster` | Runs the other sub-commands as a *job* on a compute node of the cluster (PBS) |

Several sub-commands can be given together; they always run in the order `setup` → `search-genomes` → `download-wf`:

```bash
prokfinder setup
prokfinder search-genomes -T 45:80 AND -O rod,coccus
prokfinder download-wf --min-completeness 90

# Everything at once
prokfinder setup search-genomes -T 45:80 AND -O rod,coccus download-wf --min-completeness 90
```

(`prokfinder` is the command created by [`install.sh`](#installation); without it, use `./main-prokfinder.sh`.)

**Global options** (accepted anywhere, with any sub-command):

| Option | Default | Description |
|---|---|---|
| `-o, --output-dir <dir>` | `./prokfinder-results` | results folder of this run. Without `-o`, if `./prokfinder-results` already has the results of a previous run, `search-genomes` warns and asks `Run in the same output directory? [y/N]` before running (with `run-on-cluster`, the question comes before `qsub`) |
| `--refdb-dir <dir>` | `~/prokfinder-refdb` | folder of the reference databases, shared by all runs |
| `--cpus <n>` | 4 (ignored with `run-on-cluster`: use `--job-cpus`) | CPUs used by all programs (seqkit, CheckM2, GTDB-Tk, skDER) |
| `--memory <ram>` | RAM of the computer (ignored with `run-on-cluster`: use `--job-memory`) | RAM the programs may use (`16gb`, `16000mb` or just the number in GB). CheckM2 needs ~18 GB: with less, it runs with `--lowmem` (slower, with a warning). skDER/CiDDER receive the limit (`--max-memory`); with less than 200 GB the placement in the GTDB-Tk tree writes to disk (`--scratch_dir`) |
| `--check` | | shows which dependencies are installed and exits (see [Dependencies](#dependencies)) |
| `-h, --help` | | general help or, after a sub-command, the help of that sub-command |

---

## Installation

Prokfinder is a set of Bash scripts: clone the repository (nothing to compile) and run `install.sh`, which puts the
**`prokfinder`** command in your `PATH`. After that you type `prokfinder` from any folder, instead of
`path/to/main-prokfinder.sh`.

### With git clone (local machine)

```bash
git clone https://github.com/LBCM-UFV/prokfinder-pipeline.git
cd prokfinder-pipeline
bash install.sh                 # creates ~/.local/bin/prokfinder (a link to main-prokfinder.sh; no sudo)
bash install.sh --add-to-path   # only if ~/.local/bin is not in your PATH yet
prokfinder --check              # checks the dependencies
prokfinder -h
```

`prokfinder` is a symbolic link to `main-prokfinder.sh` of the clone, so `git pull` is enough to update the tool. For
all the users of the machine: `sudo bash install.sh --prefix /usr/local`. The reference databases stay outside the
repository (`~/prokfinder-refdb`, or `--refdb-dir`) and are installed afterwards with `prokfinder setup`.

| Option of `install.sh` | What it does |
|---|---|
| `-p, --prefix <dir>` | installation prefix; the command is `<dir>/bin/prokfinder` (default: `~/.local`) |
| `-a, --add-to-path` | if `<prefix>/bin` is not in the `PATH`, adds a block (between markers, without repeating entries) to `~/.bashrc` (`~/.zshrc` for zsh); running it twice does not repeat the block |
| `-r, --rc <file>` | shell configuration file to edit |
| `-c, --container <engine>` | installs a wrapper that runs Prokfinder from an image, with `docker`, `singularity` or `apptainer` (see below) |
| `-i, --image <image>` | image of the wrapper (a Docker image name, a `.sif` file or a `docker://` address) |
| `-u, --uninstall` | removes the link or wrapper and the block of the configuration file (backup: `~/.bashrc.bak-prokfinder`) |
| `-h, --help` | shows the help |

`install.sh` never overwrites or removes a `prokfinder` that it did not create.

### On a cluster or server (PBS)

Use the same `install.sh`, without sudo (`~/.local/bin`). A PBS job is not an interactive terminal and often does not
read `~/.bashrc`, so the `PATH` of your terminal may not exist inside it: the job written by `run-on-cluster`
(`<results>/PBS-JOBS/*.pbs`) sets it up by itself, after the `module load` lines:

- by default, `export PATH="<repository>/bin:$PATH"` (the folder `bin/` of the repository has the link `prokfinder`);
- if a `prokfinder` environment module is loaded when you run `run-on-cluster` (shared installation, below), the job
  runs `module load prokfinder/<version>` instead.

In both cases the job stops with a clear message if `prokfinder` is not found, and the command of the job is
`prokfinder <arguments>`. To use the `bin/` of a clone without `install.sh`: `export PATH="<repository>/bin:$PATH"`.

### Shared installation of the laboratory (module)

Clone the repository in a folder of the group and use the modulefile template
[`modulefiles/prokfinder/0.6.0`](modulefiles/prokfinder/0.6.0) (set `root` to the clone; it only prepends `<root>/bin`
to the `PATH`):

```bash
module use /path/to/modulefiles
module load prokfinder
prokfinder -h
```

With the module, Prokfinder can be run directly from inside a job (`qsub` or an interactive job), without
`run-on-cluster`; `run-on-cluster` also keeps working, and the job it writes loads the same module.

### Docker

The Docker image brings all the programs (NCBI Datasets, taxonkit, seqkit, Pyrodigal, CheckM2, BUSCO, skDER/CiDDER,
GTDB-Tk and R), without installing dependencies on the machine. The **databases** are not in the image: the ones of
Prokfinder (`~/prokfinder-refdb`), the one of CheckM2 (`CHECKM2DB`) and the GTDB-Tk reference package
(`GTDBTK_DATA_PATH`) stay on the machine and are mounted in the container. The command `prokfinder` exists inside the
image.

```bash
git clone https://github.com/LBCM-UFV/prokfinder-pipeline.git
cd prokfinder-pipeline
docker build -f docker/Dockerfile -t prokfinder .                       # full image (~10-15 min; ~11 GB on disk)
docker build -f docker/Dockerfile --build-arg WITH_GTDBTK=0 -t prokfinder .   # without GTDB-Tk (smaller)

# Use: the same command line of main-prokfinder.sh
docker/prokfinder-docker.sh --check
docker/prokfinder-docker.sh setup
export CHECKM2DB=/path/CheckM2_database/uniref100.KO.1.dmnd              # CheckM2 database (checkm2 database --download)
docker/prokfinder-docker.sh search-genomes -T 45:80 AND -O rod download-wf
```

`docker/prokfinder-docker.sh` runs the container with your user (the results belong to you) and mounts, at the same
paths: the current folder, the databases folder (`--refdb-dir` or `~/prokfinder-refdb`), the results folder (`-o`) and
the folders of `CHECKM2DB` and `GTDBTK_DATA_PATH` (it also passes `NCBI_API_KEY`). Inside the container, `CheckM2`,
`BUSCO` and `GTDB-Tk` are in separate conda environments (their dependencies are incompatible), called by small
*wrappers*. To type just `prokfinder`, install a wrapper that calls the script above with the image:

```bash
bash install.sh --container docker                         # image jprocha2005/prokfinder:latest
bash install.sh --container docker --image prokfinder      # the image you built
```

### Singularity / Apptainer (clusters without Docker)

The same image runs with Singularity or Apptainer:

```bash
singularity pull ~/containers/prokfinder.sif docker://jprocha2005/prokfinder:latest
bash install.sh --container singularity --image ~/containers/prokfinder.sif    # or --container apptainer
prokfinder setup
```

The wrapper calls [`docker/prokfinder-singularity.sh`](docker/prokfinder-singularity.sh), which binds the same folders
as the Docker script (current folder, `--refdb-dir` or `~/prokfinder-refdb`, `-o`, `CHECKM2DB`, `GTDBTK_DATA_PATH`),
unsets `SINGULARITY_HOME` (defined on the UFV cluster) and, when the program is not in the `PATH` (for example, in a
PBS job), tries `module load` (module name: the variable `PROKFINDER_ENGINE_MODULE`, default `singularity` or
`apptainer`). Without `install.sh`, call it directly:
`docker/prokfinder-singularity.sh --image ~/containers/prokfinder.sif <sub-command> ...`.

### Uninstall

```bash
bash install.sh --uninstall
```

### Common problems

- **`prokfinder: command not found`**: the folder is not in the `PATH`. Run `bash install.sh --add-to-path` and open a
  new terminal.
- **It runs something else, or fails with a strange path**: an alias or function with the same name has priority over
  the `PATH`. Diagnose with `type -a prokfinder`; remove it with `unalias prokfinder`, delete the line from
  `~/.bashrc` / `~/.bash_aliases` and run `hash -r`.
- **`type -a prokfinder` shows the same path several times**: the folder is repeated in the `PATH` (they are not
  several `prokfinder`). Use the block written by `install.sh --add-to-path` (it has a `case` that does not repeat
  entries) instead of a plain `export PATH=...`, and open a new terminal. To clean the current session:
  `PATH="$(echo "$PATH" | tr ':' '\n' | awk '!seen[$0]++' | paste -sd:)"`.
- **`source ~/.bashrc` or `exec bash -l` did not clean the `PATH`**: they only add entries, and the new shell inherits
  the exported variables. The terminals of VS Code inherit the environment of the VS Code server (WSL): for a clean
  environment, open an Ubuntu terminal outside VS Code (or close VS Code and run `wsl --shutdown` in PowerShell).
- **A PBS job does not find `prokfinder`**: look at the lines under `# The prokfinder command` in the `.pbs` written
  by `run-on-cluster` (in `<results>/PBS-JOBS/`); the job stops with `prokfinder was not found in the job` and shows
  its `PATH`.
- **The container does not see my files**: the script mounts the current folder, `--refdb-dir`, `-o`, `CHECKM2DB` and
  `GTDBTK_DATA_PATH`; any other folder used in a path of the command line must be inside one of them.

---

## Dependencies

You do not need to install everything: to **search genomes** (`setup` and `search-genomes`), NCBI Datasets and taxonkit
are enough (the default `setup` only downloads the Zenodo packages and the NCBI taxdump; NCBI Datasets is used by
`setup --from-source`, and taxonkit converts taxon names into TaxIDs in `search-genomes`). The genome analysis programs
are only needed by `download-wf`.

`prokfinder --check` shows what is installed (with the version), what is missing (with the installation command) and
the state of the reference databases, separating the dependencies of the search from those of the full pipeline.

**Genome search** (`setup` and `search-genomes`):

| Program | Installation (conda) |
|---|---|
| `datasets` and `dataformat` (NCBI Datasets) | `conda install -c conda-forge ncbi-datasets-cli` |
| `taxonkit` | `conda install -c bioconda taxonkit` |
| bash ≥ 4 and Unix tools: `awk`, `gawk`, `jq`, `curl`, `unzip`, `tar`, `gzip`, `md5sum` | system (`apt install ...`) or conda |

**Full pipeline** (`download-wf`), besides the previous ones:

| Program | Installation (conda) |
|---|---|
| `seqkit` | `conda install -c bioconda seqkit` |
| Python 3 + `pyrodigal` (gene prediction) | `pip install pyrodigal` or `conda install -c bioconda pyrodigal` (it comes with `skder`) |
| `checkm2` + database | `conda install -c bioconda checkm2` and `checkm2 database --download` |
| `busco` (only needed with `--run-busco`) | `conda install -c bioconda busco` |
| `skder` (includes `cidder`) | `conda install -c bioconda skder` |
| `gtdbtk` + reference package (recommended: ANI of the genomes that are not in the GTDB tables; required with `--use-gtdbtk-tree`) | `conda install -c bioconda gtdbtk` |
| `Rscript` (optional, base R only: final graphs) | `conda install -c conda-forge r-base` |

The parameters of Prokfinder are given **only by sub-commands and flags**. The only environment variables read are
the ones that configure the programs, which on the cluster the `module load` lines already define:

| Variable | When | Description |
|---|---|---|
| `CHECKM2DB` | `download-wf` | path of the **file** of the CheckM2 database (`uniref100.KO.1.dmnd`) |
| `GTDBTK_DATA_PATH` | `download-wf` | folder of the GTDB-Tk reference package |
| `NCBI_API_KEY` | optional | NCBI API key (raises the limit from 5 to 10 requests/s) |

Before each run, Prokfinder checks only the dependencies of the requested sub-commands and lists all the problems at
once. On the cluster, the `run-on-cluster` job loads only the modules `ncbi_datasets taxonkit` when there is no
`download-wf`.

---

## setup: reference databases

```bash
prokfinder setup                       # installs the Zenodo databases (if missing), downloads the taxdump and normalizes the TaxIDs
prokfinder setup --from-zenodo         # only installs/updates the Zenodo databases (latest package of the registry)
prokfinder setup --update-taxdump-file # only downloads today's taxdump and normalizes the TaxIDs again
prokfinder setup --from-source         # builds the databases from NCBI, BacDive and GTDB (hours)
```

The options are alternatives (only one at a time). Each one does a part:

| Command | What it does |
|---|---|
| `setup` | database missing: installs the Zenodo package. Then, if the taxdump or the normalization marker are missing (or a database was just installed), downloads the taxdump and normalizes the TaxIDs. With everything ready, it only informs. If the registry has a package newer than the installed one, it **only warns** (use `--from-zenodo`) |
| `setup --from-zenodo` | installs or updates only the Zenodo databases; the packages change the tables, so the normalization has to be made again (run `setup`) |
| `setup --update-taxdump-file` | only downloads the current taxdump and redoes the normalization of the NCBI and BacDive TaxIDs (needs the databases installed) |
| `setup --from-source` | **full update** (with databases installed): downloads everything again from the sources, after a warning and `Continue? [y/N]`. It does not download the taxdump or normalize (run `setup` afterwards) |

- By default `setup` downloads the three databases already formatted, published on **Zenodo** (one `.tar.gz` package
  per database, with the MD5 checked; an interrupted download is resumed). The registry used (server, record number
  and MD5 of each package) is in [`refdb-zenodo.tsv`](refdb-zenodo.tsv). Each package has the table format that the
  code reads (`format=` in `COMPLETED-DOWNLOAD.txt`): if the registry does not have the right format, `setup` asks for
  `--from-source`. The package does not carry the taxdump (which changes every day) nor the TaxID normalization: they
  are made by `setup` on your machine. `setup --from-zenodo` installs the newest packages of the registry (another
  record, file or MD5 than what is in `COMPLETED-DOWNLOAD.txt`, lines `package=` and `package_md5=`).
- **Normalization of the NCBI TaxIDs** (module `normalize-ncbi-taxids.sh`): the taxdump (NCBI taxonomy) is in
  `<refdb>/NCBI/TAXDUMP` and is replaced entirely at every download (`~/.taxonkit` is never used). Each TaxID of the
  NCBI tables (`ORGANISM_TAXONOMIC_ID`) and of BacDive (`ncbi_tax_id`) is checked against it, and the result goes to
  files next to the tables (the tables do not change): `<source>-taxid-status.tsv` (NCBI) and
  `bacdive-taxid-status.tsv`. `TAXID_STATUS` is `CURRENT`, `MERGED` (the TaxID was merged into another:
  `UPDATED_TAXID`), `DELETED` or `INVALID`; the last two (only in NCBI, which has the organism name) are rescued by the
  scientific name in `names.dmp`: one Bacteria/Archaea TaxID = `RESCUED`; several = `AMBIGUOUS` (uses the first); none =
  `UNRESOLVED` (the genome stays in the table, but no TaxID filter finds it). In BacDive the name used in the rescue is
  the one of the `species` column. The cases that are neither `CURRENT` nor `MERGED` go to
  `NCBI/taxid-unresolved.tsv`. The marker `NCBI/TAXID-NORMALIZATION-COMPLETED.txt` (with the taxdump date) is written
  last. **The species is the lowest level of the mapping** (NCBI stopped creating strain TaxIDs in 2014): a TaxID below
  species (strain, subspecies, `no rank`) becomes the TaxID of its species. Columns of the status files: `TAXID`
  (always the original), `RANK` (rank of the original TaxID; the one of the target when `MERGED`; `NULL` when the TaxID
  is no longer in `nodes.dmp`), `UPDATED_TAXID` (the current TaxID, the species for the ones below it),
  `UPDATED_RANK` and `UPDATED_ORGANISM_NAME` (scientific name of `UPDATED_TAXID`). `RANK` different from
  `UPDATED_RANK` marks the strains collapsed into the species; the log and the marker count how many, by rank.
- `search-genomes` and `download-wf` **require the normalization**: a database installed without the marker (or with
  an interrupted normalization) is an error that asks for `setup` or `setup --update-taxdump-file`; a marker from a
  previous day only gives a warning (the taxdump changes every day). The taxdump date goes to `versions.tsv`. A search
  in progress holds a shared lock in `<refdb>/.taxdump.lock`: the normalization waits for the searches to finish, and
  a search started during the normalization waits for it to end.
- The NCBI tables no longer have the lineage columns (`NCBI_<RANK>` and `NCBI_<RANK>_TAXID`); instead, they have the
  GenBank/RefSeq pair of the assembly: `ASSEMBLY_PAIRED_ASSEMBLY_ACCESSION`, the boolean
  `ASSEMBLY_PAIRED_ASSEMBLY_REFSEQ_GENBANK_ARE_DIFFERENT` (`true` = NCBI says the two assemblies are different, with no
  correspondence) and `NCBI_REFSEQ_ASSEMBLY_ACCESSION` (genbank table) or `NCBI_GENBANK_ASSEMBLY_ACCESSION` (refseq
  table), `NULL` when there is no pair.
- `--from-source` builds the databases as the previous versions did: NCBI Datasets, BacDive API and GTDB. It takes
  hours; on the cluster, use `run-on-cluster setup --from-source`.
- **Full update** (`setup --from-source` with the databases already installed, from the sources or from Zenodo):
  Prokfinder warns that it will take hours, that it needs the network all the time and space for a second copy of each
  database, and asks `Continue? [y/N]` (any other answer exits without changing anything). With `run-on-cluster`, the
  question is asked in your terminal before `qsub`; the job, which has no terminal, does not ask again. Without a
  terminal and outside a job, the full update does not run.
- The databases are installed **only once** and shared by all the runs and results folders.
- `search-genomes` and `download-wf` **do not run without `setup`**: if the databases are not found, Prokfinder stops
  with the error `Reference databases not found in ~/prokfinder-refdb` and asks for `setup` (which can come in the same
  command: `setup search-genomes ...`).
- In the full update and in the change of a Zenodo package, each database is installed in a **temporary folder**
  (`~/prokfinder-refdb/.NCBI.new`, `.BACDIVE.new`, `.GTDB.new`) and only replaces the current database when it ends
  without error. If the download fails, the current database is still there and working; the same command resumes the
  installation from where it stopped, without downloading again the databases that were already replaced (noted in
  `~/prokfinder-refdb/.full-update.state`, deleted at the end).
- Databases installed by a **previous** version of Prokfinder, whose tables had another format, also need `setup`: the
  Zenodo ones are replaced by the new package; the ones built from the sources have the tables **rebuilt from the
  files already downloaded, without downloading anything again** (the format version is in `COMPLETED-DOWNLOAD.txt`,
  line `format=`).
- If two runs need to install the databases at the same time, the second waits for the first to finish.

**BacDive tables (BactoTraits style).** A strain can have several values for the same trait, from different references
(in `BACDIVE_DATA_FORMATTED.tsv`, `;` separates references and `:` separates values of the same reference). Each
reference and then each strain has the same weight; a record without `@ref` counts as its own reference. All the tables
have the column `species` (species name in BacDive). A cell holds a single number: each `*_range` becomes `*_range_min`
and `*_range_max`, and each nominal trait becomes one column per class, `<trait>_<class>` (46 columns, e.g.,
`gram_stain_negative`, `cell_shape_rod`), with values from 0 to 1 that add up to 1 per trait (`NULL` in all the classes
when there is no data). Salinity in g/L and in molar is converted to % (NaCl: 1 M = 5.844 %).

| Table | One row per | Numbers | `*_range_min` / `*_range_max` | Classes |
|---|---|---|---|---|
| `BACDIVE_CONCATENATED_REFERENCES_FOR_STRAIN.tsv` | strain (`bacdive_id`) | mean of the references | lowest and highest value | fraction of the references that recorded the class |
| `BACDIVE_CONCATENATED_STRAINS_FOR_SPECIES.tsv` | **current species** (`ncbi_tax_id`, `species`, `bacdive_strains`) | mean of the strains | lowest of the minimums and highest of the maximums | mean of the fractions of the strains that have data |

The table per species is written by the normalization (`setup`), not by the BacDive module: the species of a strain
depends on the current TaxID (`bacdive-taxid-status.tsv`). A strain counts once per species, even if two of its TaxIDs
become the same species; strains linked above species are left out.

---

## search-genomes: genome selection

```bash
prokfinder search-genomes -T 45:80 AND -O rod,coccus AND --genome-size 1:4
prokfinder search-genomes --gtdb-taxon-file taxa.txt OR "(" --temp-growth 70: AND -i "hot spring","hydrothermal vent" ")"
prokfinder -o thermophiles search-genomes --gtdb-taxon g__Thermus AND --assembly-level complete,chromosome
prokfinder search-genomes --ncbi-taxon Thermus AND --genome-size 2:3.5
```

### How to write the filters

1. Each selection flag is **one filter**; at least one is required.
2. Several values of the **same flag** are separated by a **comma, without spaces**, and combined with **OR** (the
   filter passes if any of the values matches): `--assembly-level complete,chromosome`. Each value with a space goes
   between its own double quotes: `-i "hot spring","hydrothermal vent",geyser`.
3. **Between two filters you must write `AND` or `OR`**; without it Prokfinder gives an error:

   ```bash
   -i "hot spring",geyser AND --genome-size 1:4    # hot spring or geyser, AND genome of 1 to 4 Mb
   -i "hot spring",geyser OR --genome-size 1:4     # hot spring or geyser, OR genome of 1 to 4 Mb
   ```

4. `AND` is evaluated before `OR` (`A AND B OR C` = `(A AND B) OR C`). **Parentheses** group filters; in the terminal
   they must be quoted or escaped with `\`: `-T 45:80 AND "(" -O rod OR -M anaerobe ")"`.
5. List files (`--gtdb-taxon-file`, `-A`, `-f`, `-N`, `-I`): one value per line. The `\r` (Windows line ending) and the
   spaces at the beginning/end of the lines are removed, and empty lines are ignored. In a **table (TSV)** only the
   **first column** is read. The first line is treated as a **header** and ignored (with a warning) when it is not a
   valid value: a name that is not in the GTDB taxonomy (`--gtdb-taxon-file`), an invalid accession (`-A`), a TaxID
   that is not a number (`-f`) or a name without a Bacteria/Archaea TaxID (`-N`). `-I` cannot have a header.

The **taxonomy used by Prokfinder is the GTDB one** in the classification of the genomes (`download-wf`) and in the
`--gtdb-taxon` filter. Since the search reads the NCBI tables, it also accepts the **NCBI** taxonomy, only to select
(`-t`/`-f` by TaxID; `--ncbi-taxon`/`-N` by name, converted into a TaxID with taxonkit): a name without a Bacteria or
Archaea TaxID is an invalid filter.

### Filters

| Option | Database | Description |
|---|---|---|
| `--gtdb-taxon` / `--gtdb-taxon-file` | GTDB | name of a taxon of the GTDB lineage (case-insensitive). With the rank prefix (`g__Thermus`, `s__Thermus aquaticus`), only that rank; without a prefix (`Thermus`), any rank. A name that is not in the GTDB tables (e.g., `g_Thermus`, with a single `_`) is an invalid value |
| `-a, --accession` / `-A, --accession-file` | NCBI | accession **with version** (`GCA_000005845.2`). GenBank (`GCA_`) and RefSeq (`GCF_`) are different genomes (the FASTA can differ): an accession of the other database is replaced by the accession it is **paired** with in the reference tables (with `-s genbank`, the default, a `GCF_` becomes its `GCA_`; with `-s refseq`, a `GCA_` becomes its `GCF_`), always by the exact version. The same genome requested by both accessions enters only once. Left out, with a warning and a row in `GENOME-METADATA/accessions-not-selected.tsv` (`REQUESTED_ACCESSION`, `ASSEMBLY_SOURCE`, `REASON`), is the accession **without a pair** (`NO_PAIR`), with a pair that NCBI says is **different** (`PAIR_DIFFERENT`) or that **is not in the table** (`NOT_IN_TABLE`). The metadata table gains `REQUESTED_ACCESSION` (the requested accession, when it was replaced) and, with `-s genbank`, `NCBI_GENBANK_ASSEMBLY_ACCESSION`. All the invalid rows are listed in the error |
| `-i` / `-I` | NCBI | text **or regular expression** (POSIX ERE, case-insensitive) searched in the isolation source (e.g., `"hot spring","hydrothermal vent"`, `"hot ?springs?"`, `"^soil$"`). Plain text also works; to search literally for `( ) [ ] . * + ? \| ^ $`, put `\` before (e.g., `"soil \(forest\)"`). An invalid expression gives an error before the search |
| `-t, --taxid` / `-f, --taxid-file` | NCBI | NCBI TaxID of any rank: selects the genomes whose current TaxID (normalized, see `setup`) is that TaxID or a descendant of it (e.g., `1239` selects all the genomes of Bacillota) |
| `--ncbi-taxon` / `-N, --ncbi-taxon-file` | NCBI | name of an NCBI taxon of any rank (e.g., `Thermus`, `Thermus aquaticus`), converted into a TaxID with `taxonkit name2taxid` (only Bacteria and Archaea; homonyms keep all the TaxIDs). A name without a TaxID is an invalid value |
| `-g, --genome-type` | NCBI | `isolate_genome`, `mag` or `sag` (single-cell genome; a genome with both the MAG and SAG notes is `sag`). Several values separated by commas |
| `--genome-origin` | NCBI | `isolate`, `environmental` or `unclassified`. `environmental`: genome from an environmental sample (usually of a never-cultured organism), resolved as `mag` or as `sag`; `unclassified`: `sag` that can come from culture or from the environment (the NCBI notes do not say); `isolate`: genome of an isolate. Several values separated by commas |
| `-G` | NCBI | GC range (%) of the assembly (`min:max`) |
| `--genome-size` | NCBI | genome size in Mb (`min:max`, one side may be empty; e.g., `1:4`) |
| `--assembly-level` | NCBI | state of the assembly: `contig`, `scaffold`, `chromosome` or `complete` (Complete Genome); several values separated by commas |
| `-T` / `-P` / `-S` | BacDive | **optimum** temperature, pH and NaCl (`min:max`, one side may be empty) |
| `--temp-growth` / `--ph-growth` / `--salt-growth` | BacDive | values at which there was growth |
| `-O, --cell-shape` | BacDive | cell shape: `rod`, `coccus`, `ovoid`, `curved`, `spiral`, `filament`, `pleomorphic`, `other` |
| `-M, --oxygen` | BacDive | O₂ tolerance: `aerobe`, `anaerobe`, `facultative`, `microaerophile` |
| `--gram-stain` | BacDive | `positive` or `negative` |
| `--motility` | BacDive | motile cells: `yes` or `no` |
| `--spore-formation` | BacDive | forms spores: `yes` or `no` |
| `--energy-source` | BacDive | `chemotroph` or `phototroph` |
| `--electron-donor` | BacDive | `lithotroph` or `organotroph` |
| `--carbon-source` | BacDive | `autotroph` or `heterotroph` |

Other options: `-s genbank|refseq` (NCBI table searched; default `genbank`), `--force-selection` and
`--force-search` (below).

### Invalid filters and `--force-search`

Every invalid value or filter is listed in **`SEARCH-GENOMES-ERRORS.tsv`**, in the results folder (columns `FILTER`,
`OPTION`, `VALUE`, `ERROR`). Examples: a taxon name that is not in the GTDB taxonomy (`--gtdb-taxon`), an invalid
accession, an invalid regular expression (`-i`/`-I`), an invalid range, a nonexistent BacDive class, a list file that
does not exist or is empty. The file is deleted when the search has no errors.

- **Without `--force-search`** (default): the search stops and shows the first errors.
- **With `--force-search`**: the invalid values are ignored (with a warning) and the search continues with the valid
  ones. A filter left without any valid value is **removed**, also from the expression: it leaves together with the
  nearest `AND` (or, if there is none, the nearest `OR`). E.g.: `F1 AND F2 OR F3` without `F2` becomes `F1 OR F3`;
  `F1 AND ( F2 OR F3 )` without `F2` and `F3` becomes `F1`. The log shows the final expression.

```bash
prokfinder search-genomes --gtdb-taxon-file cultivation.tsv OR --gtdb-taxon-file literature.tsv OR -I sources.txt --force-search
```

Syntax errors in the command line (missing `AND`/`OR`, parentheses, unknown option) always stop Prokfinder.

**BacDive filters:** the search uses the table per **species**. A numeric filter passes when the **mean** is inside the
range; a class filter, when the class column is greater than 0. The link to the genomes is always by species: the
`NCBI_UPDATED_TAXID` of the genome (a strain TaxID has already been collapsed into the species) is the BacDive row; a
genome whose `NCBI_UPDATED_RANK` is **above species** (genus...) is not linked. A `-t`/`-N` below species is replaced
by the species, with a warning. The log shows, per filter, how many species passed (e.g., `BacDive temperature_opt 45:80
-> 231 species match`). Note: in BacDive most strains record only **cultivation** temperatures; few record the
**optimum** temperature, so `-T` finds far fewer species than `--temp-growth`.

### Result

`OUTPUT/GENOME-METADATA/genome-metadata.tsv` has one row per selected genome and, for each filter, a `TRUE`/`FALSE`
column (with `OR`, a selected genome can have `FALSE` in some filter):

| Type of flag | Column | Example |
|---|---|---|
| single option | `SELECTED_BY_<FLAG>-<OPTION>` | `SELECTED_BY_GC-40:65` |
| numeric | `SELECTED_BY_<FLAG>-<RANGE>` | `SELECTED_BY_OPT_TEMP-45:80`, `SELECTED_BY_GC-40:65` |
| several values | `SELECTED_BY_<FLAG>` + a column with the values that matched (separated by `;`) | `SELECTED_BY_ISOLATION_SOURCE` + `ISOLATION_SOURCE_KEYWORD_MATCH` |

If the same flag appears twice, the second column gets `_2`. From the NCBI TaxID come `NCBI_TAXID_STATUS`,
`NCBI_UPDATED_TAXID`, `NCBI_UPDATED_RANK`, `NCBI_UPDATED_ORGANISM_NAME` and `NCBI_SPECIES_IN_BACDIVE` (`TRUE` if the
species of the genome has a row in BacDive; above species, `TRUE` if any species below it has; never `NULL`). The
BacDive columns are `BACDIVE_TAXID`, `BACDIVE_STRAINS` and the traits (`BACDIVE_TEMPERATURE_OPT`,
`BACDIVE_TEMPERATURE_RANGE_MIN`/`_MAX`...; the nominal ones, one column per class, e.g.,
`BACDIVE_OXYGEN_TOLERANCE_AEROBE`). `ASSEMBLY_BIOPROJECT_LINEAGE_ACCESSION` and
`ASSEMBLY_BIOSAMPLE_BIOPROJECT_ACCESSION` identify the project of the strain.

When it ends, the search writes the checkpoint **`SEARCH-GENOMES-COMPLETED.txt`** in the results folder (date,
expression, NCBI table used and number of genomes). `download-wf` only runs if this file exists. The search is reused
when the filters and the databases did not change; `--force-selection` removes the checkpoint and searches again.

The query is saved in `OUTPUT/genome-selection-query.txt` (one filter per line and the expression), which is the input
of the search module:

```
FILTER	F1	BACDIVE_RANGE	temperature_opt=45:80
FILTER	F2	BACDIVE_CLASS	cell_shape=rod,coccus
FILTER	F3	ISOLATION_SOURCE	hot spring
FILTER	F3	ISOLATION_SOURCE	geyser
EXPRESSION	F1 AND ( F2 OR F3 )
```

---

## download-wf: download, quality, taxonomy and dereplication

```bash
prokfinder download-wf
prokfinder download-wf --min-completeness 90 --max-contamination 2 --derep-mode dynamic --filter-mge
```

It uses the genomes of the last `search-genomes` of the same results folder (`-o`). Steps:

1. **Download** of the genomes (`datasets rehydrate`, from the `fetch.txt` of Bacteria and Archaea). The domain of each
   genome according to NCBI (the `fetch.txt` that contains it) goes to `GENOME-TAXONOMY/genome-domain-ncbi.tsv` and to
   the column `GENOME_DOMAIN_NCBI`; it chooses the BUSCO lineage (and, in the future, the annotation tools).
2. **Filter of small contigs** (seqkit).
3. **Structural evaluation** (seqkit): number of contigs, N50 and N bases.
4. **Gene prediction** (Pyrodigal), **only once per genome**; the proteins (`GENOME-GENES/<ACCESSION>.faa`) are used by
   CheckM2, BUSCO, GTDB-Tk and CiDDER. *Single* mode with the translation table chosen as in GTDB-Tk: table 4 when the
   coding density with it is more than 5 points higher than with table 11 and above 70 % (e.g., *Mycoplasma*);
   otherwise, table 11. Only genomes with less than 100 kbp (too short to train Prodigal) use the *meta* mode; MAGs use
   the *single* mode, like isolates (see below). The prediction has **every gene, complete or fragmented**: Pyrodigal marks
   each one with `partial=XY` in the header of the `.faa`/`.ffn` and in the `.gff` (`00` complete; `10` runs off the left
   edge of its contig; `01` off the right edge; `11` both). `PREDICTED_COMPLETE_GENES` counts the complete ones, and with
   `--predict-complete-genes` they are also written to `GENOME-GENES/ONLY-COMPLETE-GENES/` (see below).
5. **Biological evaluation** on the proteins: CheckM2 (`predict --genes`: completeness and contamination, which
   filter) and, **only with `--run-busco`**, BUSCO (`--mode proteins`, only on the genomes approved by CheckM2:
   complete, single-copy, duplicated, fragmented and missing orthologs; recorded, does not filter; without the flag
   its columns are `NULL`). BUSCO lineage by the NCBI domain: `bacteria_odb12` or
   `archaea_odb12` (`odb10` with BUSCO < 6), downloaded once to `<refdb>/BUSCO`.
6. **GTDB taxonomy**, in up to three steps (see [Taxonomic classification](#taxonomic-classification)): GTDB tables →
   ANI against the GTDB representatives (`gtdbtk ani_rep`, low RAM) → GTDB-Tk tree (only with `--use-gtdbtk-tree`).
7. **Hierarchy** of directories Domain/.../Species.
8. **Dereplication** inside each taxon: skDER (ANI, default) or CiDDER (clustering of the predicted proteins).
9. Final tables and graphs.
10. Self-contained **genome database** in `OUTPUT/GENOME-DATABASE/` (see [Output structure](#output-structure)):
    genomes, proteins and genes of the representatives, compressed, with metadata, versions, parameters and MD5.

| Step | Option | Default | Description |
|---|---|---|---|
| Download | `-j, --download-threads <n>` | 10 | simultaneous downloads (1-30) |
| | `--decompress` | | decompresses the genomes (`.fna`); by default they stay compressed (`.fna.gz`) |
| Contigs | `--min-contig-length <bp>` | 1000 | smaller contigs are removed |
| Structure | `--max-contigs <n>` | 1000 | the genome must have fewer contigs than this |
| | `--max-n-bases <n>` | 100000 | the genome must have fewer ambiguous bases (N) than this |
| | `--min-n50 <bp>` | 5000 | minimum N50 |
| Quality | `--min-completeness <%>` | 75 | minimum completeness (CheckM2) |
| | `--max-contamination <%>` | 5 | maximum contamination (CheckM2) |
| Genes | `--predict-complete-genes` | off | Pyrodigal always predicts every gene, complete or fragmented (`GENOME-GENES/`). This also writes the complete genes (both ends inside their contig, `partial=00`), **filtered from that prediction** (Pyrodigal does not run again), to `GENOME-GENES/ONLY-COMPLETE-GENES/<ACCESSION>.faa/.ffn/.gff`. Always done with `--derep-method cidder`, which reads them |
| | `--run-busco` | off | also runs BUSCO (it takes a long time and does not filter): needs `busco` and downloads the lineage to `<refdb>/BUSCO` |
| Taxonomy | `--use-gtdbtk-tree` | off | places in the GTDB tree the genomes that are not in the tables nor were classified by ANI (**needs > 200 GB of RAM**: queue `high_mem`) |
| Dereplication | `--derep-method <m>` | `skder` | `skder` (by genetic identity, ANI) or `cidder` (by gene repertoire: clustering of the proteins with CD-HIT, default CiDDER parameters); see [skDER or CiDDER?](#skder-or-cidder) |
| | `--derep-ani <%>` | 99.5 | skDER only (ignored, with a warning, with `--derep-method cidder`): identity (ANI) above which two genomes of the same taxon are redundant |
| | `--derep-mode <mode>` | `greedy` | skDER only (ignored, with a warning, with `cidder`): `greedy` or `dynamic` (aligned fraction fixed at 90 %); `dynamic` leaves **fewer** representatives (it approaches one representative per group of similar genomes), but takes longer |
| | `--filter-mge` | off | masks the mobile genetic elements (prophages and plasmids, predicted with PhiSpy) before comparing the genomes |
| Export | `--export-all-hq` | off | exports to `GENOME-DATABASE` all the genomes approved in quality, not only the representatives |
| Re-execution | `--force-curation` | | discards the clean genomes, the predicted genes and all the quality, taxonomy and dereplication results (the downloaded genomes are kept) |

The quality limits are reapplied at every run over the results already stored: changing them does not make CheckM2 run
again.

**Why MAGs use the *single* mode:** a MAG is the genome of a single organism, and the *single* mode trains Prodigal on
it (it predicts genes better than the generic models of the *meta* mode, made for sequences too short to train or for
mixtures of organisms, such as metagenome contigs not separated into bins). It is also what GTDB-Tk does. Only genomes
with less than 100 kbp go to the *meta* mode.

### Taxonomic classification

Each high-quality genome receives the GTDB taxonomy from the first of these methods that classifies it (column
`GTDB_CLASSIFICATION_METHOD`):

| Method | How |
|---|---|
| `GTDB_TABLE` | the genome is in the GTDB tables of the reference database, by the **exact GenBank accession** (the `GCA_` itself, or the `GCA_` the `GCF_` is paired with): another version or only the accession number do not match. A GTDB `RS_` row is only valid if NCBI confirms that the GenBank and RefSeq assemblies are the same; if it says they are different, the match is ignored, with a warning, and the genome goes on to GTDB-Tk |
| `GTDBTK_ANI` | `gtdbtk ani_rep` (skani, on the genome): the closest GTDB representative meets the GTDB species criterion (ANI ≥ the ANI radius of the species, usually 95 %, and aligned fraction ≥ 0.5). Uses little RAM; runs whenever GTDB-Tk and `GTDBTK_DATA_PATH` exist (otherwise, a warning and the step is skipped) |
| `GTDBTK_TREE` | only with `--use-gtdbtk-tree`: `identify --genes` → `align` → `classify --genes` (placement in the tree, from the Pyrodigal proteins). Needs a lot of RAM |
| `NOT_CLASSIFIED` | none of the previous: goes to `NON-CLASSIFIED-GENOMES-BY-GTDB.txt` and stays out of the hierarchy and of the dereplication |

The metadata table also receives the **situation of the genome in GTDB**, read from the GTDB table of the reference
database:

| Column | Content |
|---|---|
| `GTDB_SPECIES_REPRESENTATIVE` | `yes` if the genome is the representative of its species in GTDB |
| `GTDB_REPRESENTATIVE_GENOME` | accession of the representative of the species (by ANI: the closest representative) |
| `GTDB_TYPE_MATERIAL` | type material (e.g., `type strain of species`); `NULL` when it is not |
| `GTDB_TYPE_SPECIES_OF_GENUS` | `yes` if it is the type species of the genus |

A genome classified by ANI is not a representative (`no`); by the tree or not classified, the four are `NULL`.

`GENOME-TAXONOMY/taxonomy-classification.tsv` shows, for each genome, the method, the source (GTDB version, or GTDB-Tk
version and reference package), the accession found in the GTDB table, the closest representative, the ANI, the aligned
fraction, **the limits used** (`ANI_THRESHOLD`, `AF_THRESHOLD`), the tree method and a note explaining why a genome was
not classified.

The ANI and tree results are cached (`GENOME-TAXONOMY/GTDBTK-RESULTS/`). So, after a run without the tree, **the same
command with `--use-gtdbtk-tree` and the same folder (`-o`)** only places the genomes that are still in
`NON-CLASSIFIED-GENOMES-BY-GTDB.txt` (the rest is reused), updates the tables and the list, and goes on with the
hierarchy and the dereplication:

```bash
prokfinder run-on-cluster -o thermophiles search-genomes --gtdb-taxon g__Thermus download-wf
prokfinder run-on-cluster --job-queue high_mem --job-memory 256gb --job-cpus 32 -o thermophiles \
    search-genomes --gtdb-taxon g__Thermus download-wf --use-gtdbtk-tree
```

### skDER or CiDDER?

skDER is better when the question involves properties of the genome as a whole or the relationship between lineages
(size, GC, phylogeny, core genome, population structure), because it selects representatives based on sequence
identity, without favoring genomes for their gene content. CiDDER is better when the goal is to sample the breadth of
the gene repertoire of a taxon (accessory genes, gene families associated with lineages or habitats) with the fewest
genomes, but not to estimate gene frequencies or the structure of the pangenome, since its selection favors genomes
with rare genes.

The default cutoff of skDER (99.5 % ANI, with 90 % aligned fraction) only considers **nearly identical** genomes
redundant: on purpose, several genomes of the same species may stay, which preserves the diversity between lineages. To
have fewer representatives, use `--derep-mode dynamic` (slower) or lower `--derep-ani` (for example, 95 is the usual
species limit).

**Closest representative.** Both programs run with `--determine-clusters`, which does not change which genomes are
representative, but tells, for each genome, which representative is the closest. The columns
`NEAREST_REPRESENTATIVE` (the accession; the genome itself if it is representative or the only one of the leaf;
several separated by `;` in case of a tie) and `NEAREST_REPRESENTATIVE_SIMILARITY` (skDER: ANI in %; CiDDER: % of the
protein groups of the genome that exist in the representative; 100 for the representatives) go to
`genome-metadata.tsv`. The GTDB status of the genome (`GTDB_SPECIES_REPRESENTATIVE`, `GTDB_TYPE_MATERIAL`) is in the
taxonomy columns and does **not** change the choice of the representatives.

**CiDDER and the proteomes.** With `--derep-method cidder`, CiDDER reads the proteins that Pyrodigal already predicted
(genes are predicted only once), but only those of the **complete genes**: CiDDER, when it predicts by itself, uses
Pyrodigal with `-c` (no partial genes at the contig edges), so Prokfinder gives it the proteins of the genes with
`partial=00`, filtered from the prediction and written to `GENOME-GENES/ONLY-COMPLETE-GENES/<ACCESSION>.faa` (the same
genes, IDs and coordinates as in `GENOME-GENES/`; it differs from a new Pyrodigal run with `-c` by about one start site per
genome). The `.faa` files with complete and partial genes, used by CheckM2, BUSCO and GTDB-Tk, do not change. This folder
is written with `--derep-method cidder`, or with any method when `--predict-complete-genes` is given (non-fragmented genes
also serve as a quality seal of the genome in later uses, such as functional annotation). This requires **CiDDER 1.3.7 or newer**: 1.3.6 (the version of the
`skder` module of the cluster) fails when it receives only proteomes. With an older CiDDER, Prokfinder logs **a
warning** and hands the genomes to CiDDER, which then **predicts the genes again** (translation table 11, not the
Pyrodigal genes); the dereplication summary shows `CIDDER_INPUT = genomes`. With 1.3.7 or newer, a CiDDER failure on
the proteins is **not** worked around: the lineage stays `NOT_DEREPLICATED` and the reason is in its
`cidder-console.log`.

---

## run-on-cluster: running on the cluster (PBS)

On a cluster with the **PBS** queue manager (like `cluster.dti.ufv.br` of UFV), Prokfinder should not run on the login
node: on the UFV cluster, any command that exceeds **10 minutes** on the login node is interrupted. So, on the cluster,
put `run-on-cluster` before the other sub-commands:

```bash
cd ~/prokfinder-scripts                    # the job runs in the folder it was submitted from
prokfinder run-on-cluster setup            # results in ./prokfinder-results (outside git: .gitignore)
prokfinder run-on-cluster --job-queue qtime --job-walltime 24:00:00 search-genomes -T 45:80 AND -O rod
prokfinder run-on-cluster --job-queue high_mem --job-memory 256gb --job-cpus 32 download-wf --use-gtdbtk-tree
```

What happens:

1. The command line is checked right away (an invalid filter gives an error before going to the queue).
2. The module [`modules/submit-prokfinder-pbs.sh`](modules/submit-prokfinder-pbs.sh) writes
   `<results>/PBS-JOBS/prokfinder_<date>_<time>.pbs`, which loads the cluster modules
   (`module load seqkit checkm2 busco ncbi_datasets gtdbtk taxonkit skder`, plus `r` for the graphs; `busco` only with `download-wf --run-busco`; the Python of
   `skder` has `pyrodigal`; without `download-wf`, only `module load ncbi_datasets taxonkit`), makes the `prokfinder`
   command available (the `bin/` of the installation in the `PATH`, or the `prokfinder` module when it was loaded at
   submission; see [Installation](#on-a-cluster-or-server-pbs)) and runs `prokfinder` with the same command line,
   without `run-on-cluster`, with `--cpus` and `--memory` equal to the CPUs and RAM of the job. `prokfinder.log` records
   the job, the node, the queue, the CPUs, the RAM and the walltime.
3. The script is sent to the queue with `qsub` (if `qsub` does not exist, Prokfinder exits with an error).
4. The progress of the run is written **while the job runs** in `<results>/prokfinder.log` (follow it with
   `tail -f <results>/prokfinder.log` and `qstat -u $USER`). The output of the job itself,
   `<results>/PBS-JOBS/prokfinder_<date>_<time>.log`, only appears **when the job ends** (also on error).
5. The job ID is recorded in `<results>/PBS-JOBS/submitted-jobs.tsv`.

**One run per results folder.** Two processes writing to the same folder would corrupt the results. Before submitting
or running, Prokfinder looks in the folder (`-o`) for:

- jobs recorded in `PBS-JOBS/submitted-jobs.tsv` that are still queued or running (`qstat`);
- a run outside PBS (for example, on the login node), marked in `<results>/.prokfinder-running` (deleted when the run
  ends, also with an error or `qdel`).

If it finds one, it shows which one and asks whether to cancel it (`qdel <job>`, or `kill <PID>` for a process of the
same machine) and go on with the new run. Without confirmation (or outside a terminal, as inside a job), Prokfinder
stops and suggests canceling the other run or using another results folder (`-o <dir>`). A run on another machine
without PBS cannot be checked: if it is no longer running, delete `.prokfinder-running`. `run-on-cluster --dry-run` and
`--test` are not checked (they only write the `.pbs`).

| Option | Default | Description |
|---|---|---|
| `--job-queue <queue>` | `roteamento` | submission queue (see below) |
| `--job-memory <ram>` | `20gb` | RAM (`20gb`, `24000mb` or just the number in GB); **minimum 4 GB, and 23 GB with `download-wf`** (default 23 GB with `download-wf`): the GTDB-Tk ANI classification used 22 GB and has no low-memory mode. CheckM2 used 17.3 GB with 166 genomes and, with less than 18 GB, runs with `--lowmem` (slower, with a warning). In the `roteamento` queue, the limit is 24024 MB per job (the nodes have 23.5 GiB; `hinfo` shows 22.95 because it reads `kb` as 1000 bytes): `23gb` fits, `24gb` does not |
| `--job-cpus <n>` | 20 | CPUs of the job (**minimum 4**) |

PBS kills a job that uses more CPUs or RAM than it asked for. So there is a single source of values: with
`run-on-cluster` the programs use exactly the CPUs and the RAM of the job (the job runs `prokfinder ... --cpus <job CPUs>
--memory <job RAM>`), and the global `--cpus` and `--memory` are always **ignored**, with a warning. The programs get the
RAM in whole GB, rounded down (`--job-memory 20000mb` gives them 19 GB). The old names `-p`/`--threads` (now `--cpus`) and
`--queue`, `--mem`, `--walltime` (now `--job-queue`, `--job-memory`, `--job-walltime`) are errors that say the new name.

| Option | Default | Description |
|---|---|---|
| `--job-walltime <HH:MM:SS>` | `2160:00:00` (`72:00:00` in `qtime`) | maximum run time of the job |
| `--cluster-profile <file>` | `cluster-profile.tsv` | queues, limits, defaults and modules of the cluster (see below) |
| `--test` | | sends only a short job (queue `qtime`, 1 h: loading the modules, above all `busco`, takes more than 15 min) that loads the modules and shows the version of each program |
| `--dry-run` | | only writes the `.pbs`, without submitting |

| Queue | Use | Limits |
|---|---|---|
| `qtime` | tests and short runs | walltime required, at most 72:00:00; up to 24024 MB per job |
| `roteamento` | usual runs (default) | up to 24024 MB per job; walltime up to 2160:00:00 |
| `high_mem` | runs with a lot of memory (e.g., `--use-gtdbtk-tree`) | at least 25 GB; up to 512 GB and 64 CPUs per user; 2 running jobs |

The limits of each queue are checked before the submission. `NCBI_API_KEY` is passed by `qsub` and is never written to
the `.pbs` file.

**Cluster profile.** The queues and their limits (RAM, CPUs, walltime), the default CPUs/RAM/queue, the environment
modules and the module of Singularity/Apptainer are not in the code: they are in [`cluster-profile.tsv`](cluster-profile.tsv)
(values of the UFV cluster; the format is in its header). To use another cluster, copy the file, change the values and give
it with `prokfinder run-on-cluster --cluster-profile my-cluster.tsv ...` (`-h` shows the queues of the profile). The minimum
resources that the programs need (4 CPUs, 4 GB, 8 GB for `download-wf`, 23 GB for the GTDB-Tk ANI) stay in the code.

---

## Output structure

Reference databases (shared, `--refdb-dir`):

```
~/prokfinder-refdb/
├── NCBI/
│   ├── BACTERIA-NCBI-GENOMES/fetch.txt                # only the manifest, not the FASTA
│   ├── BACTERIA-NCBI-METADATA/{genbank,refseq}-metadata.tsv   # tables used in the search (selected fields)
│   ├── ARCHAEA-NCBI-GENOMES/  ARCHAEA-NCBI-METADATA/
│   └── TAXDUMP/                                       # NCBI taxonomy (setup; used to normalize the TaxIDs and in the TaxID search)
├── BACDIVE/
│   ├── BACDIVE-DOWNLOAD-BRUTE/                        # JSON of the API (batch_*.jsonl) and list of IDs
│   └── BACDIVE-FORMATTED-TSV/
│       ├── BACDIVE_DATA_FORMATTED.tsv                 # one row per strain, all the references
│       ├── BACDIVE_CONCATENATED_REFERENCES_FOR_STRAIN.tsv   # references of each strain joined
│       └── BACDIVE_CONCATENATED_STRAINS_FOR_SPECIES.tsv     # strains of each species joined (made in the normalization; used in the search)
└── GTDB/
    ├── {ARCHAEA,BACTERIA}-GTDB-TAXONOMY/              # ar53/bac120_taxonomy (raw + formatted)
    └── {ARCHAEA,BACTERIA}-GTDB-METADATA/              # ar53/bac120_metadata (raw + formatted)
```

Results of a run (`-o`/`--output-dir`):

```
prokfinder-results/
├── prokfinder.log
├── SEARCH-GENOMES-COMPLETED.txt                       # checkpoint of the search (required by download-wf)
├── SEARCH-GENOMES-ERRORS.tsv                          # invalid values and filters of the search (only when there are any)
├── .prokfinder-running                                # run in progress (host, PID, job); deleted at the end
├── PBS-JOBS/                                          # .pbs scripts, logs and submitted-jobs.tsv (only with run-on-cluster)
└── OUTPUT/
    ├── genome-selection-query.txt
    ├── GENOME-METADATA/genome-metadata.tsv            # single table, with the columns of all the steps
    ├── GENOME-FILES/
    │   ├── raw_genomes/<ACCESSION>.fna                # complete FASTA
    │   └── clean_genomes/<ACCESSION>.fna              # without small contigs, sorted and renamed
    ├── GENOME-GENES/                                  # <ACCESSION>.faa/.ffn/.gff (Pyrodigal, every gene) and gene-prediction.tsv
    │   └── ONLY-COMPLETE-GENES/                       # only the complete genes, same files (--predict-complete-genes or cidder)
    ├── GENOME-QUALITY/                                # genome-structure.tsv (seqkit), genome-quality.tsv (CheckM2, BUSCO)
    ├── GENOME-TAXONOMY/                               # genome-taxonomy.tsv, taxonomy-classification.tsv (method of
    │                                                  # each genome), NON-CLASSIFIED-GENOMES-BY-GTDB.txt, GTDBTK-RESULTS/
    │                                                  # and genome-domain-ncbi.tsv (domain of each genome by NCBI)
    ├── GENOME-DIR-HIERARCHY/
    │   └── Domain/Phylum/Class/Order/Family/Genus/Species/
    │       └── genomes-files-symlink.txt              # accessions and paths of the genomes of the taxon
    ├── GENOME-DEREPLICATION/                          # all the dereplication results, in one place
    │   ├── dereplication-summary.tsv                  # one row per lineage (see below)
    │   ├── representative-genomes.tsv                 # accession and lineage of each representative genome
    │   ├── genome-dereplication.tsv                   # one row per genome (representative: yes/no)
    │   └── RUNS/Domain/.../Species/                   # raw output of skDER/CiDDER of each lineage (cache)
    ├── GENOME-DATABASE/                               # final self-contained database (can be moved and shared)
    │   ├── genomes/<ACCESSION>.fna.gz                 # hard link of the clean genome (copy if not possible)
    │   ├── proteins/<ACCESSION>.faa.gz                # Pyrodigal proteins
    │   ├── genes/<ACCESSION>.gff.gz                   # Pyrodigal genes
    │   ├── genome-database-metadata.tsv               # only the exported genomes, with relative paths
    │   ├── versions.tsv, parameters.tsv               # copies of the ones in FINAL-RESULTS
    │   ├── README.txt                                 # what each file is and how to cite
    │   └── MD5SUMS.txt                                # check with: md5sum -c MD5SUMS.txt
    └── FINAL-RESULTS/
        ├── high-quality-selected-genomes.txt          # accessions + FASTA path of the final genomes
        ├── high-quality-selected-genomes-metadata.txt
        ├── versions.tsv                               # programs and databases of this run (COMPONENT, TYPE, VERSION, SOURCE, CITATION)
        ├── parameters.tsv                             # command line, query and effective value of each option (PARAMETER, VALUE)
        ├── genomes-left-out.tsv                       # genomes left out of the final list by failure (NOT_CLASSIFIED, NOT_DEREPLICATED) and what to do
        └── STATISTICS/
            ├── TABLES/   # selection funnel, QC, genomes per taxon, table of all the prokaryotes
            └── GRAPHS/   # graphs (R)
```

`FINAL-RESULTS/versions.tsv` and `parameters.tsv` record what produced the result (versions installed at the time of
the run, reference databases with the origin of the package, BUSCO lineages and effective values of the options,
including the defaults); cite them in the methods of your work.

`GENOME-DATABASE/` is the product of `download-wf`: it only has files (no symbolic links to the run), so the whole
folder can be copied or moved and checked with `md5sum -c MD5SUMS.txt`. By default it holds the representatives of the
dereplication; with `--export-all-hq`, all the genomes approved in quality (the column `REPRESENTATIVE_GENOME` of
`genome-database-metadata.tsv` tells which are the representatives). Genomes that are already compressed enter by
*hard link* (almost no extra space, when source and destination are in the same file system); with `--decompress` the
file is compressed again. In a new run only the new or changed genomes enter, and the ones that left the list are
removed.

`GENOME-DEREPLICATION/dereplication-summary.tsv` summarizes the dereplication, one row per lineage (the leaf directory
of the hierarchy):

| Column | Content |
|---|---|
| `TAXONOMIC_LINEAGE` / `TAXONOMIC_LEAF_RANK` | GTDB lineage (`Bacteria;Pseudomonadota;...;Escherichia_coli`) and the rank of the leaf |
| `GENOMES_BEFORE_DEREPLICATION` / `GENOMES_AFTER_DEREPLICATION` | number of genomes before and after (representatives) |
| `REPRESENTATIVE_GENOMES` | accessions of the representatives, separated by `;` |
| `DEREPLICATION_SOFTWARE` | `skder`, `cidder` or `NONE` (lineage with a single genome) |
| `SKDER_MODE` / `SKDER_ANI_CUTOFF` | mode (`greedy`/`dynamic`) and ANI cutoff of skDER |
| `CIDDER_INPUT` | `proteomes` (Pyrodigal proteins) or `genomes` (CiDDER < 1.3.7, which does not read proteomes and predicts the genes again) |
| `MGE_FILTERED` / `MGE_SOFTWARE` | whether the mobile genetic elements were masked (`--filter-mge`) and with which program (PhiSpy) |
| `DEREPLICATION_STATUS` | `DEREPLICATED`, `SINGLE_GENOME` or `FAILED` |

Clean genomes never leave `clean_genomes/`: the taxonomic hierarchy and the final lists keep the paths. The leaf
directory of a genome is the lowest known rank (species or, if it is not known, genus, family...). Genomes without GTDB
taxonomy do not enter the hierarchy.

---

## Re-execution

Prokfinder can be run again without redoing what was already finished:

| Step | What is reused | To force |
|---|---|---|
| `setup` | databases downloaded only once (checkpoint `COMPLETED-DOWNLOAD.txt`); interrupted downloads are resumed | `setup --from-source` (full update) |
| `search-genomes` | search reused when the filters and the databases did not change (checkpoint `SEARCH-GENOMES-COMPLETED.txt`) | `search-genomes --force-selection` |
| `download-wf` | genomes already downloaded; contigs, seqkit, genes, CheckM2, BUSCO and GTDB-Tk (ANI and tree) per genome; skDER/CiDDER per taxon (when the list of genomes and the parameters did not change) | `download-wf --force-curation` |

---

## Running a module on its own

Each module is independent and shows its usage with `-h`. Example: redo only the BacDive formatting from the JSON
already downloaded.

```bash
modules/download-reference-db-bacdive.sh -o ~/prokfinder-refdb/BACDIVE --skip-download
```

Without `main-prokfinder.sh`, each module writes its own `.log` file in the output folder.

---

## Known limitations

- The placement in the GTDB-Tk tree needs a lot of RAM (> 200 GB with the full package), so it only runs with
  `--use-gtdbtk-tree`; the ANI classification (`ani_rep`) uses little RAM and runs by default.
- Not every GTDB taxon has a correspondence with NCBI. The `--gtdb-taxon` filter searches by name and the link between
  the two databases is made by the accession.
- The BacDive extraction was rewritten in Bash from script #1 of BactoTraits (originally in R); an interval like
  "5-30 °C" is stored only by its extremes (5:30).

## How to cite

Cite Prokfinder ([`CITATION.cff`](CITATION.cff)) **and also the tools and databases it used**: NCBI Datasets, BacDive,
GTDB (CC BY-SA 4.0 data, attribution is mandatory), SeqKit, Pyrodigal/Prodigal, CheckM2, BUSCO, GTDB-Tk, skani, skDER
or CiDDER. The complete references are in [`CITATIONS.md`](CITATIONS.md), together with the inspirations of Prokfinder
(BactoTraits and Bactopia). The components of each run, with version and DOI (column `CITATION`), are in
`FINAL-RESULTS/versions.tsv` and in `GENOME-DATABASE/versions.tsv`.

## Next steps

- Construction of a k-mer database of the final genomes (e.g., `kounta`).
- Analyses of the database in R.
