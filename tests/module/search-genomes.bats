#!/usr/bin/env bats
#
# search-genomes on the reference database fixture (tests/data/refdb: every Thermus and Pyrococcus assembly, the
# archaeon GCA_964347835.1 of an unnamed GTDB species and the controls Deinococcus radiodurans R1 (mesophile),
# Thermotoga maritima MSB8 and Methanocaldococcus jannaschii DSM 2661 (thermophiles outside Thermus/Pyrococcus))

setup() {
    load ../helpers/common
    pf_test_setup
}

UNNAMED_ARCHAEON="GCA_964347835.1"
D_RADIODURANS="GCA_000008565.1"
T_MARITIMA="GCA_000008545.1"
M_JANNASCHII="GCA_000091665.1"

metadata() { echo "$1/OUTPUT/GENOME-METADATA/genome-metadata.tsv"; }

# Usage: assert_selected <results> <number of genomes>
assert_selected() {
    run selected_accessions "$1"
    local N
    N="$(printf '%s' "${output}" | awk 'END { print NR }')"
    if [[ "${N}" -ne "$2" ]]; then
        echo "expected $2 selected genomes in $1, found ${N}" >&2
        return 1
    fi
}

# Usage: assert_genome_selected <results> <accession> / refute_genome_selected <results> <accession>
assert_genome_selected() {
    selected_accessions "$1" | grep -qx "$2" || { echo "$2 should be selected in $1" >&2; return 1; }
}
refute_genome_selected() {
    ! selected_accessions "$1" | grep -qx "$2" || { echo "$2 should NOT be selected in $1" >&2; return 1; }
}

############ ONE FILTER ################

@test "--gtdb-taxon g__Thermus: every GenBank assembly of the genus (table compared with tests/expected)" {
    run search_fixture thermus --gtdb-taxon g__Thermus
    assert_success
    assert_output_contains "Selected by the expression: 166"
    assert_selected thermus 166
    run awk -F'\t' 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == "SELECTED_BY_GTDB_TAXON") c = i; next } $c != "TRUE"' "$(metadata thermus)"
    assert_output_equals ""
    run selected_accessions thermus
    refute_output_contains "GCF_"
    assert_expected_tsv search-genomes/gtdb-taxon-thermus.tsv "$(metadata thermus)"
    assert_file_exists thermus/SEARCH-GENOMES-COMPLETED.txt
    assert_file_exists thermus/OUTPUT/genome-selection-query.txt
}

@test "--gtdb-taxon: case-insensitive, and without the rank prefix any rank matches" {
    search_fixture with-prefix --gtdb-taxon g__Thermus
    run search_fixture lower-case --gtdb-taxon g__thermus
    assert_success
    run search_fixture no-prefix --gtdb-taxon Thermus
    assert_success
    assert_same_file <(selected_accessions with-prefix) <(selected_accessions lower-case)
    assert_same_file <(selected_accessions with-prefix) <(selected_accessions no-prefix)
}

@test "--gtdb-taxon of a species without a name (s__CAYFZR01 sp964347835): no BacDive data" {
    run search_fixture unnamed --gtdb-taxon "s__CAYFZR01 sp964347835"
    assert_success
    assert_selected unnamed 1
    assert_genome_selected unnamed "${UNNAMED_ARCHAEON}"
    run tsv_value "$(metadata unnamed)" "${UNNAMED_ARCHAEON}" BACDIVE_TAXID
    assert_output_equals "NULL"
    run tsv_value "$(metadata unnamed)" "${UNNAMED_ARCHAEON}" NCBI_SPECIES_IN_BACDIVE
    assert_output_equals "FALSE"
}

@test "-s refseq searches the RefSeq table (GCF_ accessions only)" {
    run search_fixture refseq -s refseq --gtdb-taxon g__Thermus
    assert_success
    assert_selected refseq 151
    run selected_accessions refseq
    refute_output_contains "GCA_"
}

@test "-a and -A select the same genomes; the header of the list file is skipped" {
    printf 'accession\nGCA_000008565.1\nGCA_000008545.1\r\n\n' > list.txt
    run search_fixture by-file -A list.txt
    assert_success
    assert_output_contains "First line of 'list.txt' ('accession') taken as a header and skipped."
    search_fixture by-option -a GCA_000008565.1,GCA_000008545.1
    assert_selected by-file 2
    assert_same_file <(selected_accessions by-option) <(selected_accessions by-file)
}

@test "BacDive optimum temperature (-T 45:80): mesophile control left out" {
    run search_fixture thermophiles -T 45:80
    assert_success
    refute_genome_selected thermophiles "${D_RADIODURANS}"
    assert_expected_tsv search-genomes/temp-opt-45-80.tsv "$(metadata thermophiles)"
}

@test "BacDive growth temperature (--temp-growth 45:): thermophiles outside Thermus and Pyrococcus are kept" {
    run search_fixture growth --temp-growth 45:
    assert_success
    refute_genome_selected growth "${D_RADIODURANS}"
    assert_genome_selected growth "${T_MARITIMA}"
    assert_genome_selected growth "${M_JANNASCHII}"
}

@test "BacDive is linked by species: NCBI_UPDATED_RANK, name and NCBI_SPECIES_IN_BACDIVE of a strain assembly" {
    search_fixture species -a "${D_RADIODURANS},${UNNAMED_ARCHAEON}"
    run tsv_value "$(metadata species)" "${D_RADIODURANS}" NCBI_UPDATED_RANK
    assert_output_equals "species"
    run tsv_value "$(metadata species)" "${D_RADIODURANS}" NCBI_UPDATED_ORGANISM_NAME
    assert_output_equals "Deinococcus radiodurans"
    run tsv_value "$(metadata species)" "${D_RADIODURANS}" NCBI_SPECIES_IN_BACDIVE
    assert_output_equals "TRUE"
    run tsv_value "$(metadata species)" "${D_RADIODURANS}" BACDIVE_TAXID
    assert_output_equals "1299"
    run tsv_value "$(metadata species)" "${UNNAMED_ARCHAEON}" NCBI_SPECIES_IN_BACDIVE
    assert_output_equals "FALSE"
}

@test "a TaxID asked below the species rank (-t of a strain) is replaced by its species, with a warning" {
    run search_fixture strain -t 243230
    assert_success
    assert_output_contains "NCBI TaxID 243230 is below the species rank: the search uses its species, TaxID 1299."
    assert_genome_selected strain "${D_RADIODURANS}"
}

@test "an assembly above the species rank has no BacDive row; NCBI_SPECIES_IN_BACDIVE is TRUE if a species below it has one" {
    cp -r "${PF_FIXTURE_REFDB}" refdb-genus
    # D. radiodurans R1 and T. maritima become assemblies of their genus (1298 and 2335); the archaeon of an unnamed species
    # stays at species rank
    awk -F'\t' -v OFS='\t' '
        $1 == "GCA_000008565.1" { $4 = 1298; $6 = "genus"; $7 = "Deinococcus" }
        $1 == "GCA_000008545.1" { $4 = 2335; $6 = "genus"; $7 = "Thermotoga" }
        1' refdb-genus/NCBI/BACTERIA-NCBI-METADATA/genbank-taxid-status.tsv > status.tmp
    mv status.tmp refdb-genus/NCBI/BACTERIA-NCBI-METADATA/genbank-taxid-status.tsv
    run bash "${PF_MAIN}" --refdb-dir refdb-genus -o above search-genomes -a "${D_RADIODURANS},${T_MARITIMA},${UNNAMED_ARCHAEON}"
    assert_success
    run tsv_value "$(metadata above)" "${D_RADIODURANS}" NCBI_UPDATED_RANK
    assert_output_equals "genus"
    run tsv_value "$(metadata above)" "${D_RADIODURANS}" BACDIVE_TAXID
    assert_output_equals "NULL"
    run tsv_value "$(metadata above)" "${D_RADIODURANS}" BACDIVE_TEMPERATURE_OPT
    assert_output_equals "NULL"
    run tsv_value "$(metadata above)" "${D_RADIODURANS}" NCBI_SPECIES_IN_BACDIVE
    assert_output_equals "TRUE"
    run tsv_value "$(metadata above)" "${T_MARITIMA}" NCBI_SPECIES_IN_BACDIVE
    assert_output_equals "TRUE"
    run tsv_value "$(metadata above)" "${UNNAMED_ARCHAEON}" NCBI_SPECIES_IN_BACDIVE
    assert_output_equals "FALSE"
    # a BacDive filter does not select an assembly above species
    run bash "${PF_MAIN}" --refdb-dir refdb-genus -o above-filter search-genomes -a "${D_RADIODURANS},${T_MARITIMA}" AND --temp-growth 45:
    assert_success
    refute_genome_selected above-filter "${T_MARITIMA}"
    refute_genome_selected above-filter "${D_RADIODURANS}"
}

@test "BacDive class filter reads the columns of the classes: -O rod finds the species with rod > 0" {
    run search_fixture rod -O rod
    assert_success
    assert_genome_selected rod "GCA_000008125.1"
    refute_genome_selected rod "${D_RADIODURANS}"
    run tsv_value "$(metadata rod)" "GCA_000008125.1" BACDIVE_CELL_SHAPE_ROD
    assert_output_equals "1"
    run tsv_value "$(metadata rod)" "GCA_000008125.1" BACDIVE_CELL_SHAPE_COCCUS
    assert_output_equals "0"
}

# Sets the pair of <accession> in an NCBI table of a copy of the fixture: its NCBI_<GENBANK|REFSEQ>_ASSEMBLY_ACCESSION and
# the boolean "NCBI says the two are different"
# Usage: set_pair <table> <accession> <pair or NULL> <different (true) or NULL>
set_pair() {
    awk -F'\t' -v OFS='\t' -v a="$2" -v p="$3" -v d="$4" '
        NR == 1 { for (i = 1; i <= NF; i++) {
                      if ($i == "NCBI_REFSEQ_ASSEMBLY_ACCESSION" || $i == "NCBI_GENBANK_ASSEMBLY_ACCESSION") cp = i
                      if ($i == "ASSEMBLY_PAIRED_ASSEMBLY_REFSEQ_GENBANK_ARE_DIFFERENT") cd = i }
                  print; next }
        $1 == a { $cp = p; $cd = d }
        { print }' "$1" > "$1.new"
    mv "$1.new" "$1"
}

D_RADIODURANS_GCF="GCF_000008565.1"

@test "accessions: a GCF_ with -s genbank (a GCA_ with -s refseq) is replaced by the genome it is paired with; the same genome asked twice is one row" {
    # GCF_000008565.1 is the RefSeq pair of GCA_000008565.1
    run search_fixture genbank -a GCA_000008565.1,GCF_000008565.1,GCA_000008545.1
    assert_success
    refute_output_contains "not selected"
    assert_selected genbank 2
    assert_genome_selected genbank "${D_RADIODURANS}"
    assert_genome_selected genbank "${T_MARITIMA}"
    refute_genome_selected genbank "${D_RADIODURANS_GCF}"
    run tsv_value "$(metadata genbank)" "${D_RADIODURANS}" REQUESTED_ACCESSION
    assert_output_equals "${D_RADIODURANS_GCF}"
    run tsv_value "$(metadata genbank)" "${T_MARITIMA}" REQUESTED_ACCESSION
    assert_output_equals "NULL"
    run tsv_value "$(metadata genbank)" "${D_RADIODURANS}" NCBI_GENBANK_ASSEMBLY_ACCESSION
    assert_output_equals "${D_RADIODURANS}"
    run search_fixture refseq -s refseq -a GCA_000008565.1,GCF_000008565.1
    assert_success
    refute_output_contains "not selected"
    assert_selected refseq 1
    assert_genome_selected refseq "${D_RADIODURANS_GCF}"
    run tsv_value "$(metadata refseq)" "${D_RADIODURANS_GCF}" REQUESTED_ACCESSION
    assert_output_equals "${D_RADIODURANS}"
    run tsv_value "$(metadata refseq)" "${D_RADIODURANS_GCF}" NCBI_GENBANK_ASSEMBLY_ACCESSION
    assert_output_equals "${D_RADIODURANS}"
    run search_fixture all-found -a GCA_000008565.1
    refute_output_contains "not selected"
    # (a search without accession filters has no REQUESTED_ACCESSION column)
    search_fixture no-accession --gtdb-taxon g__Pyrococcus
    run awk -F'\t' 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == "REQUESTED_ACCESSION") print "found" }' "$(metadata no-accession)"
    assert_output_equals ""
}

@test "accessions: one without a pair in the other database is not selected, with a warning and a line in accessions-not-selected.tsv" {
    # the archaeon has no RefSeq pair: with -s refseq it is left out
    run search_fixture no-pair -s refseq -a "${UNNAMED_ARCHAEON},${D_RADIODURANS_GCF}"
    assert_success
    assert_output_contains "[WARNING] 1 accession(s) not selected from the NCBI refseq table: ${UNNAMED_ARCHAEON} (NO_PAIR)"
    assert_selected no-pair 1
    run cat no-pair/OUTPUT/GENOME-METADATA/accessions-not-selected.tsv
    assert_output_equals $'REQUESTED_ACCESSION\tASSEMBLY_SOURCE\tREASON\n'"${UNNAMED_ARCHAEON}"$'\trefseq\tNO_PAIR'
    run cat no-pair/SEARCH-GENOMES-COMPLETED.txt
    assert_output_contains "accessions_not_selected=1"
    # nothing left out: the file is not written
    run search_fixture all-selected -a GCA_000008565.1
    assert_file_not_exists all-selected/OUTPUT/GENOME-METADATA/accessions-not-selected.tsv
}

@test "accessions: the pair of Chlamydia pneumoniae AR39 is different for NCBI (a real case of the fixture): the GCF_ is not mapped to the GCA_" {
    run search_fixture different -a GCA_000091085.2,GCF_000091085.2
    assert_success
    assert_selected different 1
    assert_genome_selected different GCA_000091085.2
    run cat different/OUTPUT/GENOME-METADATA/accessions-not-selected.tsv
    assert_output_equals $'REQUESTED_ACCESSION\tASSEMBLY_SOURCE\tREASON\nGCF_000091085.2\tgenbank\tPAIR_DIFFERENT'
    run search_fixture different-refseq -s refseq -a GCA_000091085.2,GCF_000091085.2
    assert_success
    assert_selected different-refseq 1
    assert_genome_selected different-refseq GCF_000091085.2
    run cat different-refseq/OUTPUT/GENOME-METADATA/accessions-not-selected.tsv
    assert_output_contains $'GCA_000091085.2\trefseq\tPAIR_DIFFERENT'
}

@test "accessions: a pair that NCBI says is different (PAIR_DIFFERENT), a GCF_ without GCA_ (NO_PAIR) and a pair that is not in the table (NOT_IN_TABLE)" {
    cp -r "${PF_FIXTURE_REFDB}" pair-refdb
    local NCBI="pair-refdb/NCBI/BACTERIA-NCBI-METADATA"
    # Deinococcus: NCBI says the GenBank and the RefSeq assemblies are different (the pair is NULL in both tables)
    set_pair "${NCBI}/genbank-metadata.tsv" "${D_RADIODURANS}" NULL true
    set_pair "${NCBI}/refseq-metadata.tsv" "${D_RADIODURANS_GCF}" NULL true
    # Thermotoga: the RefSeq assembly has no GenBank pair
    set_pair "${NCBI}/refseq-metadata.tsv" GCF_000008545.1 NULL NULL
    # a RefSeq genome whose GenBank pair is not a row of the GenBank table
    local GONE
    GONE="$(awk -F'\t' 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == "NCBI_GENBANK_ASSEMBLY_ACCESSION") c = i; next } $1 ~ /^GCF_/ && $c ~ /^GCA_/ && $1 != "GCF_000008565.1" && $1 != "GCF_000008545.1" { print $1 "\t" $c; exit }' "${NCBI}/refseq-metadata.tsv")"
    local GONE_GCF="${GONE%%$'\t'*}" GONE_GCA="${GONE#*$'\t'}"
    grep -v "^${GONE_GCA}"$'\t' "${NCBI}/genbank-metadata.tsv" > "${NCBI}/genbank-metadata.tsv.new"
    mv "${NCBI}/genbank-metadata.tsv.new" "${NCBI}/genbank-metadata.tsv"
    run bash "${PF_MAIN}" --refdb-dir pair-refdb -o genbank search-genomes -a "${D_RADIODURANS_GCF},GCF_000008545.1,${GONE_GCF},GCA_000091545.1"
    assert_success
    assert_output_contains "3 accession(s) not selected from the NCBI genbank table"
    assert_selected genbank 1
    assert_genome_selected genbank GCA_000091545.1
    run cat genbank/OUTPUT/GENOME-METADATA/accessions-not-selected.tsv
    assert_output_contains $'GCF_000008545.1\tgenbank\tNO_PAIR'
    assert_output_contains "${D_RADIODURANS_GCF}"$'\tgenbank\tPAIR_DIFFERENT'
    assert_output_contains "${GONE_GCF}"$'\tgenbank\tNOT_IN_TABLE'
}

@test "-A: a list of accessions of both databases is mapped as the same accessions of -a" {
    printf 'GCA_000008565.1\nGCF_000008565.1\nGCA_000008545.1\n' > accessions.txt
    search_fixture list -A accessions.txt
    search_fixture direct -a GCA_000008565.1,GCF_000008565.1,GCA_000008545.1
    assert_same_file <(selected_accessions list) <(selected_accessions direct)
    assert_selected list 2
}

############ AND, OR AND PARENTHESES ################

@test "A AND B is the intersection of A and B" {
    search_fixture a --gtdb-taxon g__Thermus
    search_fixture b --temp-growth 45:
    run search_fixture a-and-b --gtdb-taxon g__Thermus AND --temp-growth 45:
    assert_success
    assert_selected a-and-b 142
    assert_same_file <(comm -12 <(selected_accessions a) <(selected_accessions b)) <(selected_accessions a-and-b)
}

@test "A OR B is the union of A and B" {
    search_fixture a --gtdb-taxon g__Pyrococcus
    search_fixture b -a "${UNNAMED_ARCHAEON}"
    run search_fixture a-or-b --gtdb-taxon g__Pyrococcus OR -a "${UNNAMED_ARCHAEON}"
    assert_success
    assert_selected a-or-b 28
    assert_same_file <(LC_ALL=C sort -u <(selected_accessions a) <(selected_accessions b)) <(selected_accessions a-or-b)
}

@test "parentheses: A AND ( B OR C ) = (A AND B) OR (A AND C); AND is evaluated before OR" {
    run search_fixture grouped --gtdb-taxon g__Thermus AND "(" -O rod OR -M anaerobe ")"
    assert_success
    search_fixture ab --gtdb-taxon g__Thermus AND -O rod
    search_fixture ac --gtdb-taxon g__Thermus AND -M anaerobe
    assert_same_file <(LC_ALL=C sort -u <(selected_accessions ab) <(selected_accessions ac)) <(selected_accessions grouped)
    # Without parentheses: (A AND B) OR C
    search_fixture c -M anaerobe
    search_fixture ungrouped --gtdb-taxon g__Thermus AND -O rod OR -M anaerobe
    assert_same_file <(LC_ALL=C sort -u <(selected_accessions ab) <(selected_accessions c)) <(selected_accessions ungrouped)
    assert_expected_tsv search-genomes/thermus-and-rod-or-anaerobe.tsv "$(metadata grouped)"
}

############ INVALID VALUES ################

@test "a GTDB taxon that is not in the GTDB tables stops the search (listed in SEARCH-GENOMES-ERRORS.tsv)" {
    run search_fixture invalid --gtdb-taxon g__Notagenus
    assert_failure 1
    assert_output_contains "taxon not found in the GTDB taxonomy"
    run cat invalid/SEARCH-GENOMES-ERRORS.tsv
    assert_output_contains "$(printf 'F1\t--gtdb-taxon\tg__Notagenus\t')"
    assert_file_not_exists invalid/SEARCH-GENOMES-COMPLETED.txt
}

@test "--force-search ignores the invalid values and searches with the valid ones" {
    run search_fixture forced --force-search --gtdb-taxon g__Notagenus,g__Pyrococcus
    assert_success
    assert_selected forced 27
    run cat forced/SEARCH-GENOMES-COMPLETED.txt
    assert_output_contains "ignored_errors="
}

############ RE-EXECUTION ################

@test "the same search in the same results folder is reused; --force-selection searches again" {
    search_fixture results --gtdb-taxon g__Pyrococcus
    run search_fixture results --gtdb-taxon g__Pyrococcus
    assert_success
    assert_output_contains "did not change since the last search: reusing"
    run search_fixture results --gtdb-taxon g__Pyrococcus --force-selection
    assert_success
    refute_output_contains "reusing"
    assert_output_contains "Selected by the expression: 27"
}

@test "another query in the same results folder searches again" {
    search_fixture results --gtdb-taxon g__Pyrococcus
    run search_fixture results --gtdb-taxon g__Thermus
    assert_success
    refute_output_contains "reusing"
    assert_selected results 166
}

@test "the fixture is not changed by the searches" {
    fixture_state() { (cd "${PF_FIXTURE_REFDB}" && find . -type f -exec md5sum {} + | LC_ALL=C sort); }
    fixture_state > before.txt
    search_fixture results --gtdb-taxon g__Thermus AND --temp-growth 45:
    fixture_state > after.txt
    assert_same_file before.txt after.txt
}

############ GENOME SIZE, ASSEMBLY LEVEL, TAXID AND TAXON NAME ################

# Prints the rows of the selected genomes of <results> where the awk condition on a column fails
# Usage: rows_violating <results> <column> '<awk condition on $c that must hold>'
rows_violating() {
    awk -F'\t' -v name="$2" 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == name) c = i; next } !('"$3"')' "$(metadata "$1")"
}

@test "--genome-size <min:max> (Mb): only the genomes with that total length" {
    run search_fixture size --gtdb-taxon g__Thermus AND --genome-size 2:2.2
    assert_success
    [[ "$(selected_accessions size | wc -l)" -gt 0 ]]
    run rows_violating size ASSEMBLY_STATS_TOTAL_SEQUENCE_LENGTH '$c >= 2000000 && $c <= 2200000'
    assert_output_equals ""
    run search_fixture size-open --genome-size 3:
    assert_success
    assert_genome_selected size-open "${D_RADIODURANS}"
    run rows_violating size-open ASSEMBLY_STATS_TOTAL_SEQUENCE_LENGTH '$c >= 3000000'
    assert_output_equals ""
}

@test "--genome-size: an invalid range is listed and stops the search" {
    run search_fixture bad-size --genome-size 4
    assert_failure
    assert_output_contains "invalid range"
}

@test "--assembly-level: complete, chromosome, scaffold and contig (several values = OR)" {
    run search_fixture complete --assembly-level complete
    assert_success
    [[ "$(selected_accessions complete | wc -l)" -gt 0 ]]
    run rows_violating complete ASSEMBLY_LEVEL '$c == "Complete Genome"'
    assert_output_equals ""
    run search_fixture two --assembly-level contig,scaffold
    assert_success
    run rows_violating two ASSEMBLY_LEVEL '$c == "Contig" || $c == "Scaffold"'
    assert_output_equals ""
    [[ "$(selected_accessions two | wc -l)" -gt "$(selected_accessions complete | wc -l)" ]]
}

@test "--assembly-level: an unknown level is listed and stops the search" {
    run search_fixture bad-level --assembly-level draft
    assert_failure
    assert_output_contains "invalid assembly level"
}

# Single-cell genomes of the fixture: Prochlorococcus sp. W4 (derived from single cell and from metagenome: a sag of an
# environmental sample) and the actinobacterium SCGC AAA023-J06 (derived from single cell only)
SAG_ENVIRONMENTAL="GCA_000291785.1"
SAG_UNCLASSIFIED="GCA_000372265.1"

@test "-g/--genome-type: isolate_genome, mag and sag (several values = OR); an unknown type is listed and stops the search" {
    run search_fixture mag -g mag
    assert_success
    [[ "$(selected_accessions mag | wc -l)" -gt 0 ]]
    run rows_violating mag GENOME_TYPE '$c == "mag"'
    assert_output_equals ""
    run search_fixture isolate -g isolate_genome
    assert_success
    run rows_violating isolate GENOME_TYPE '$c == "isolate_genome"'
    assert_output_equals ""
    # a genome derived from a single cell is a sag, also when its notes say that it is derived from a metagenome
    run search_fixture sag -g sag
    assert_success
    assert_selected sag 2
    assert_genome_selected sag "${SAG_ENVIRONMENTAL}"
    assert_genome_selected sag "${SAG_UNCLASSIFIED}"
    refute_genome_selected mag "${SAG_ENVIRONMENTAL}"
    run search_fixture all --genome-type isolate_genome,mag,sag
    assert_success
    [[ "$(selected_accessions all | wc -l)" -eq $(( $(selected_accessions mag | wc -l) + $(selected_accessions isolate | wc -l) + 2 )) ]]
    run tsv_value "$(metadata all)" "${SAG_UNCLASSIFIED}" GENOME_TYPE_MATCH
    assert_output_equals "sag"
    run search_fixture bad-type -g cell
    assert_failure
    assert_output_contains "invalid genome type (isolate_genome, mag or sag)"
}

@test "--genome-origin: isolate, environmental and unclassified (several values = OR); an unknown origin stops the search" {
    # environmental: the mags and the sag with the metagenome note; unclassified: the sag without it; isolate: the isolates
    run search_fixture environmental --genome-origin environmental
    assert_success
    run rows_violating environmental GENOME_ORIGIN '$c == "environmental"'
    assert_output_equals ""
    search_fixture mag -g mag
    assert_same_file <(LC_ALL=C sort -u <(selected_accessions mag) <(echo "${SAG_ENVIRONMENTAL}")) <(selected_accessions environmental)
    run search_fixture unclassified --genome-origin unclassified
    assert_success
    assert_selected unclassified 1
    assert_genome_selected unclassified "${SAG_UNCLASSIFIED}"
    run search_fixture isolate --genome-origin isolate
    assert_success
    run rows_violating isolate GENOME_TYPE '$c == "isolate_genome"'
    assert_output_equals ""
    run search_fixture two --genome-origin isolate,environmental
    assert_success
    [[ "$(selected_accessions two | wc -l)" -eq $(( $(selected_accessions environmental | wc -l) + $(selected_accessions isolate | wc -l) )) ]]
    # both filters: a sag whose origin is environmental
    run search_fixture sag-environmental -g sag AND --genome-origin environmental
    assert_success
    assert_selected sag-environmental 1
    assert_genome_selected sag-environmental "${SAG_ENVIRONMENTAL}"
    run search_fixture bad-origin --genome-origin cultured
    assert_failure
    assert_output_contains "invalid genome origin (isolate, environmental or unclassified)"
}

@test "-t/--taxid: the TaxID of the organism or of any rank of its lineage" {
    run search_fixture strain -t 262724
    assert_success
    assert_genome_selected strain GCA_000008125.1
    refute_genome_selected strain "${D_RADIODURANS}"
    run search_fixture genus --taxid 270
    assert_success
    assert_genome_selected genus GCA_000008125.1
    assert_genome_selected genus GCA_000091545.1
    refute_genome_selected genus "${D_RADIODURANS}"
}

@test "-f/--taxid-file: a list of TaxIDs; the header is skipped" {
    printf 'taxid\n262724\n300852\n' > taxids.txt
    run search_fixture list -f taxids.txt
    assert_success
    assert_genome_selected list GCA_000008125.1
    assert_genome_selected list GCA_000091545.1
    refute_genome_selected list "${D_RADIODURANS}"
}

@test "-t: a value that is not a number is an invalid filter" {
    run search_fixture bad-taxid -t abc
    assert_failure
    assert_output_contains "invalid NCBI TaxID"
    assert_file_exists bad-taxid/SEARCH-GENOMES-ERRORS.tsv
}

@test "--ncbi-taxon and -N: the names are converted to TaxIDs with taxonkit; a name without TaxID is an invalid filter" {
    command -v taxonkit >/dev/null 2>&1 || skip "taxonkit not installed"
    # (the fixture has its own mini taxdump, NCBI/TAXDUMP)
    local REFDB_WITH_TAXDUMP="${PF_FIXTURE_REFDB}"
    run bash "${PF_MAIN}" --refdb-dir "${REFDB_WITH_TAXDUMP}" -o taxon search-genomes --ncbi-taxon "Thermus thermophilus"
    assert_success
    assert_genome_selected taxon GCA_000008125.1
    assert_genome_selected taxon GCA_000091545.1
    refute_genome_selected taxon "${D_RADIODURANS}"
    printf 'Species Name\nPyrococcus horikoshii\n' > names.txt
    run bash "${PF_MAIN}" --refdb-dir "${REFDB_WITH_TAXDUMP}" -o names search-genomes -N names.txt
    assert_success
    assert_genome_selected names GCA_000011105.1
    run bash "${PF_MAIN}" --refdb-dir "${REFDB_WITH_TAXDUMP}" -o missing search-genomes --ncbi-taxon "Thermus nonexistentus"
    assert_failure
    assert_output_contains "taxon name not found in the NCBI taxonomy"
    assert_file_exists missing/SEARCH-GENOMES-ERRORS.tsv
}

############ TAXDUMP LOCK ################
#   normalize-ncbi-taxids.sh replaces the taxdump and the status tables under an exclusive flock on
#   <refdb>/.taxdump.lock; the search reads them under the shared lock

# Writes a query file (TAXID 2336, Thermotoga maritima) and a copy of the fixture reference databases
lock_setup() {
    command -v flock > /dev/null 2>&1 || skip "flock not installed"
    cp -r "${PF_FIXTURE_REFDB}" lock-refdb
    printf 'ASSEMBLY_SOURCE\tgenbank\nFILTER\tf1\tTAXID\t2336\n' > lock-query.txt
}

lock_search() {
    run bash "${PF_ROOT}/modules/search-genomes-in-reference-db.sh" -q lock-query.txt -r lock-refdb -o lock-out/selected.tsv
}

@test "the search waits for a normalization that holds the lock, and goes on when it ends" {
    lock_setup
    ( flock -x lock-refdb/.taxdump.lock -c 'sleep 3' ) &
    sleep 1
    lock_search
    wait
    assert_success
    assert_output_contains "being normalized by another process; waiting for it"
    assert_output_contains "saved to: lock-out/selected.tsv"
}

@test "the search ends with an error that asks for setup when the normalization removed the checkpoint" {
    lock_setup
    ( flock -x lock-refdb/.taxdump.lock -c 'rm lock-refdb/NCBI/TAXID-NORMALIZATION-COMPLETED.txt; sleep 3' ) &
    sleep 1
    lock_search
    wait
    assert_failure
    assert_output_contains "are not normalized. Run: main-prokfinder.sh setup"
}

@test "the search without the checkpoint of the normalization is an error (module run alone)" {
    lock_setup
    rm lock-refdb/NCBI/TAXID-NORMALIZATION-COMPLETED.txt
    lock_search
    assert_failure
    assert_output_contains "are not normalized"
}

@test "a lock file that cannot be written does not stop the search" {
    lock_setup
    : > lock-refdb/.taxdump.lock
    chmod a-w lock-refdb/.taxdump.lock
    lock_search
    assert_success
    refute_output_contains "Could not open"
}
