# Prokfinder: documentação técnica

Pipeline em Bash que seleciona, baixa e faz a curadoria de genomas de procariotos (Bacteria e Archaea) do NCBI,
combinando os metadados das montagens do NCBI, os fenótipos do BacDive e a taxonomia do GTDB.

Versão 0.5.0 + Unreleased · branch `restructure-pipeline` @ `46331ba` · GPL-3.0-or-later · documentado em 14/11/2026

> Cada informação técnica traz a fonte no código, no formato *(fonte: arquivo · função)*. O que o código não deixa
> claro está marcado como **[a confirmar]**. Os números de linha valem para o commit `46331ba`.

## Índice

1. [Visão geral](#1-visão-geral)
2. [Requisitos e instalação](#2-requisitos-e-instalação)
   - [2.1 Ambiente](#21-ambiente)
   - [2.2 Dependências e versões](#22-dependências-e-versões)
   - [2.3 Instalação local](#23-instalação-local)
   - [2.4 Instalação via Docker](#24-instalação-via-docker)
   - [2.5 Bancos de referência](#25-bancos-de-referência)
   - [2.6 Conferir a instalação](#26-conferir-a-instalação)
3. [Uso](#3-uso)
   - [3.1 Sintaxe e opções globais](#31-sintaxe-e-opções-globais)
   - [3.2 setup](#32-setup)
   - [3.3 search-genomes](#33-search-genomes)
   - [3.4 download-wf](#34-download-wf)
   - [3.5 run-on-cluster](#35-run-on-cluster)
   - [3.6 Executar um módulo isoladamente](#36-executar-um-módulo-isoladamente)
   - [3.7 Re-execução e caches](#37-re-execução-e-caches)
   - [3.8 Exemplos completos](#38-exemplos-completos)
4. [Entradas e saídas](#4-entradas-e-saídas)
   - [4.1 Entradas](#41-entradas)
   - [4.2 Bancos de referência](#42-bancos-de-referência)
   - [4.3 Pasta de resultados](#43-pasta-de-resultados)
   - [4.4 genome-metadata.tsv](#44-genome-metadatatsv)
   - [4.5 Tabelas de cada etapa](#45-tabelas-de-cada-etapa)
   - [4.6 GENOME-DATABASE](#46-genome-database)
5. [Arquitetura](#5-arquitetura)
   - [5.1 Controlador: main-prokfinder.sh](#51-controlador-main-prokfindersh)
   - [5.2 Funções compartilhadas: lib/common.sh](#52-funções-compartilhadas-libcommonsh)
   - [5.3 O pipeline etapa por etapa](#53-o-pipeline-etapa-por-etapa)
   - [5.4 Scripts auxiliares em Python e R](#54-scripts-auxiliares-em-python-e-r)
   - [5.5 Fluxo de dados e checkpoints](#55-fluxo-de-dados-e-checkpoints)
   - [5.6 Docker, CI e ferramentas](#56-docker-ci-e-ferramentas)
   - [5.7 Testes](#57-testes)
6. [Tratamento de erros e limitações conhecidas](#6-tratamento-de-erros-e-limitações-conhecidas)
7. [Pendências e plano de melhorias](#7-pendências-e-plano-de-melhorias)

---

## 1. Visão geral

O Prokfinder monta bancos não redundantes de genomas de procariotos de alta qualidade, a partir de critérios do
usuário. Foi desenvolvido no LBCM-UFV (Universidade Federal de Viçosa) para construir um banco de genomas de
termófilos, mas os filtros servem para qualquer grupo. *(fonte: `README.md` · `CLAUDE.md`)*

**Para quem:** pesquisadores de genômica microbiana que precisam de um conjunto curado de genomas (por fenótipo,
ambiente de isolamento, táxon ou qualidade) para estudos comparativos, anotação funcional, bancos de k-mers ou
filogenia. Roda num computador pessoal, em Docker ou como job PBS no cluster da UFV.
*(fonte: `main-prokfinder.sh` · `help_main`)*

O programa tem um único ponto de entrada, `main-prokfinder.sh`, com quatro sub-comandos que, quando dados juntos,
rodam nesta ordem: *(fonte: `main-prokfinder.sh:6-19`)*

| Sub-comando | O que faz |
|---|---|
| `setup` | Instala os bancos de referência (NCBI, BacDive, GTDB), baixa a taxonomia do NCBI (taxdump) e normaliza os TaxIDs. Roda uma vez, antes dos outros. |
| `search-genomes` | Seleciona nas tabelas do NCBI os genomas que atendem aos filtros, unidos por AND/OR e parênteses. |
| `download-wf` | Baixa os genomas selecionados, remove contigs pequenos, avalia estrutura e completude, prediz genes, atribui a taxonomia GTDB, remove redundantes dentro de cada táxon e exporta o banco final. |
| `run-on-cluster` | Escreve e submete um job PBS que roda os outros sub-comandos num nó do cluster. |

Princípios de projeto que aparecem em todo o código: *(fonte: `CLAUDE.md` · Conventions)*

- **A taxonomia dos resultados é só a do GTDB.** Os TaxIDs do NCBI servem para filtrar a busca e ligar o BacDive,
  sempre normalizados antes.
- **Uma tabela única por execução** (`genome-metadata.tsv`), com uma linha por genoma. Cada etapa acrescenta suas
  colunas.
- **Re-execução sem refazer trabalho:** resultados por genoma ficam em caches indexados por acesso e data de
  modificação do arquivo.
- **GenBank (GCA_) e RefSeq (GCF_) nunca se misturam:** são tratados como genomas diferentes. Um acesso pedido do outro banco é trocado pelo seu par exato nas tabelas de referência (ou fica de fora, com aviso).

---

## 2. Requisitos e instalação

### 2.1 Ambiente

- Linux ou WSL, com `bash` ≥ 4.4 (a versão do cluster da UFV). *(fonte: `CLAUDE.md` · Conventions)*
- Não há compilação: o programa é um conjunto de scripts Bash, um script Python e um script R.
  *(fonte: `README.md` · Instalação)*
- Cluster: gerenciador de filas PBS (`qsub`, diretiva `#PBS -l nodes=1:ppn=…`) e *environment modules*
  (`module load`). *(fonte: `modules/submit-prokfinder-pbs.sh:250, 270`)*
- RAM: o `download-wf` exige pelo menos 8 GB num job; o CheckM2 roda no modo normal a partir de cerca de 18 GB; o
  posicionamento na árvore do GTDB-Tk precisa de mais de 200 GB. *(fonte: `modules/submit-prokfinder-pbs.sh:35-40, 228`)*

### 2.2 Dependências e versões

Só as dependências dos sub-comandos pedidos são conferidas, e todos os problemas são listados de uma vez.
*(fonte: `main-prokfinder.sh` · `check_program`, `show_dependencies`)* As versões abaixo são as fixadas na imagem
Docker e no CI; o código não impõe versões mínimas, exceto onde indicado.
*(fonte: `docker/env-*.yml` · `.github/workflows/tests.yml`)*

| Programa | Usado em | Versão (Docker / CI) | Observação |
|---|---|---|---|
| `datasets`, `dataformat` | setup --from-source, download-wf | 18.41.1 (CI: 18) | Download desidratado e reidratação dos genomas |
| `taxonkit` | search-genomes | 0.20.0 | Só converte nomes de táxon em TaxID (`--ncbi-taxon`, `-N`) |
| `seqkit` | download-wf | 2.14.0 (CI: 2.14.0) | Filtro de contigs e estatísticas |
| Python 3 + `pyrodigal` | download-wf | python 3.12, pyrodigal 3.7.1 (CI: 3.7.1) | Predição de genes; o pyrodigal vem com o skder |
| `checkm2` + banco | download-wf | 1.1.0 (TensorFlow 2.17.0, fixo: a 2.18.0 dá "Illegal instruction" em CPU sem AVX, como o c12) | Ambiente próprio; banco em `CHECKM2DB` |
| `busco` | download-wf | 6.1.0 | Ambiente próprio; só é exigido com `--run-busco` |
| `skder` / `cidder` | download-wf | 1.3.9 | CiDDER só lê proteomas a partir de 1.3.7 *(fonte: `lib/common.sh` · `PF_CIDDER_MIN_PROTEOME_VERSION`)* |
| `gtdbtk` + pacote | download-wf (opcional) | 2.8.0 | ANI dos genomas fora das tabelas do GTDB; árvore com `--use-gtdbtk-tree`; pacote em `GTDBTK_DATA_PATH`; a 2.8.0 só aceita o pacote **r232** (`COMPATIBLE_REF_DATA_VERSIONS` do GTDB-Tk) |
| `Rscript` | download-wf (opcional) | r-base | Só gráficos finais (R base) |
| Ferramentas Unix | todos | sistema | `awk`, `gawk`, `sort`, `gzip`, `tar`, `curl`, `unzip`, `md5sum`, `jq`; `flock` nas travas dos bancos |

Variáveis de ambiente: são as únicas lidas, e configuram os programas, não o Prokfinder.
*(fonte: `catalog.json` · `dependencies.environment_variables`)*

| Variável | Quando | Conteúdo |
|---|---|---|
| `CHECKM2DB` | download-wf | Caminho do *arquivo* do banco do CheckM2 (`uniref100.KO.1.dmnd`) |
| `GTDBTK_DATA_PATH` | download-wf | Pasta do pacote de referência do GTDB-Tk |
| `NCBI_API_KEY` | opcional | Chave da API do NCBI (de 5 para 10 requisições/s) |

### 2.3 Instalação local

```bash
git clone https://github.com/LBCM-UFV/prokfinder-pipeline.git
cd prokfinder-pipeline
chmod +x main-prokfinder.sh modules/*.sh modules/plot-statistics.R   # se o bit de execução se perdeu
./main-prokfinder.sh --check                                         # confere as dependências

# dependências com conda (canais conda-forge e bioconda)
conda install -c conda-forge -c bioconda ncbi-datasets-cli taxonkit seqkit pyrodigal skder checkm2 busco gtdbtk r-base
checkm2 database --download
```

Para buscar genomas (`setup` e `search-genomes`) bastam o NCBI Datasets, o taxonkit e as ferramentas Unix; os demais
programas só são exigidos pelo `download-wf`. *(fonte: `README.md` · Dependências)* A imagem Docker separa CheckM2,
BUSCO e GTDB-Tk em ambientes próprios porque suas dependências conflitam; numa instalação local com conda, o mesmo
cuidado é recomendado **[a confirmar]**. O Prokfinder chama esses programas por `run_in_own_env`, que evita usar o
`python3` de outro ambiente. *(fonte: `lib/common.sh` · `run_in_own_env`)*

### 2.4 Instalação via Docker

```bash
docker build -f docker/Dockerfile -t prokfinder .                            # imagem completa
docker build -f docker/Dockerfile --build-arg WITH_GTDBTK=0 -t prokfinder .  # sem GTDB-Tk (menor)

docker/prokfinder-docker.sh --check
docker/prokfinder-docker.sh setup
export CHECKM2DB=/caminho/CheckM2_database/uniref100.KO.1.dmnd
docker/prokfinder-docker.sh search-genomes -T 45:80 AND -O rod download-wf
```

- Base `mambaorg/micromamba:1.5.10`; ambiente principal em `base` e ambientes `checkm2`, `busco` e `gtdbtk`, cada um
  chamado por um *wrapper* em `/usr/local/bin`. *(fonte: `docker/Dockerfile`)*
- As versões são fixas: `docker/env-*.yml` têm as versões exatas e `docker/make-lockfiles.sh` as resolve em
  `docker/lock/<ambiente>.linux-64.lock` (URLs exatas e MD5), que o Dockerfile instala. Para atualizar um programa,
  mude o `env-*.yml`, rode `docker/make-lockfiles.sh` e comite os lockfiles. Depois de trocar a versão de uma ferramenta,
  rode com `--force-curation`: os caches por genoma não registram a versão (ver B5).
- Tags em `jprocha2005/prokfinder`: todo push em `main`/`docker` publica `sha-<commit>` e o nome da branch; só uma
  release publica a tag da versão e `latest`. O digest aparece no resumo da execução do workflow e deve ser anotado no
  CHANGELOG da release. *(fonte: `.github/workflows/docker-publish.yml`)*
- Os bancos não ficam na imagem. O wrapper monta, nos mesmos caminhos, a pasta atual, a pasta dos bancos
  (`--refdb-dir` ou `~/prokfinder-refdb`), a pasta de `-o` e as pastas de `CHECKM2DB` e `GTDBTK_DATA_PATH`, e roda o
  contêiner com o usuário de quem chamou. *(fonte: `docker/prokfinder-docker.sh:3-17`)*
- A imagem usada é `prokfinder` (local); outra se escolhe com `--image <nome>` como primeiro argumento. A imagem
  publicada é `jprocha2005/prokfinder`, construída por `.github/workflows/docker-publish.yml` em push para `docker`
  ou `main` e em releases (ver as tags acima). *(fonte: `docker/prokfinder-docker.sh:21-25` · `CLAUDE.md` · Git)*

### 2.5 Bancos de referência

Ficam em `~/prokfinder-refdb` (ou `--refdb-dir`), são instalados uma vez e compartilhados por todas as execuções.
`search-genomes` e `download-wf` não rodam sem eles. *(fonte: `README.md` · setup)*

```bash
./main-prokfinder.sh setup                                # pacotes do Zenodo + taxdump + normalização dos TaxIDs
./main-prokfinder.sh setup --update-taxdump-file          # só refaz taxdump e normalização
./main-prokfinder.sh run-on-cluster setup --from-source   # monta das fontes (horas), no cluster
```

> **Banco de referência no Zenodo:** o registro `refdb-zenodo.tsv` aponta para a versão 2026.11 (registro 24636571 no zenodo.org: NCBI formato 6,
> BacDive formato 5 e GTDB formato 5, release 232), os formatos que este código lê. Quando um formato muda, é preciso publicar uma versão nova e trocar
> `HOST`, `RECORD` e as linhas `PACKAGE`; o teste de `tests/cli/static.bats` falha enquanto algum `PF_REFDB_FORMAT_<DB>` não tiver pacote.
> *(fonte: `refdb-zenodo.tsv` · `lib/common.sh` · `pf_install_refdb_package`)*

### 2.6 Conferir a instalação

`./main-prokfinder.sh --check` mostra o que está instalado (com a versão), o que falta (com o comando de instalação) e
o estado dos bancos de referência. *(fonte: `main-prokfinder.sh` · `show_dependencies`, `install_hint`,
`tool_version`)* No cluster, `run-on-cluster --test` submete um job curto que mostra a versão de cada programa.
*(fonte: `modules/submit-prokfinder-pbs.sh:296`)*

---

## 3. Uso

### 3.1 Sintaxe e opções globais

```text
main-prokfinder.sh <sub-comando> [opções] [<sub-comando> [opções] ...]
main-prokfinder.sh --check
main-prokfinder.sh <sub-comando> -h
```

As opções globais podem aparecer em qualquer lugar da linha de comando.
*(fonte: `main-prokfinder.sh` · `help_global_options`)*

| Opção | Padrão | Descrição |
|---|---|---|
| `-o, --output-dir <dir>` | `./prokfinder-results` | Pasta de resultados. Sem `-o`, uma nova busca numa pasta existente pede confirmação. |
| `--refdb-dir <dir>` | `$HOME/prokfinder-refdb` | Pasta dos bancos de referência |
| `--cpus <n>` | 4 (ignorada com `run-on-cluster`: use `--job-cpus`) | CPUs usadas pelos programas |
| `--memory <ram>` | RAM do computador (no cluster: RAM do job) | RAM que os programas podem usar: `16gb`, `16000mb` ou número em GB |
| `--check` | - | Mostra as dependências e sai |
| `-h, --help` | - | Ajuda geral, ou do sub-comando quando vem depois dele |

Um erro de linha de comando mostra só a mensagem e qual `-h` ler, e sai com código 1.
*(fonte: `main-prokfinder.sh` · `cli_error`)*

### 3.2 setup

Sem opções, faz o que falta: instala os bancos ausentes, baixa o taxdump e normaliza os TaxIDs quando isso ainda não
foi feito; com tudo pronto, só informa. Se o registro tiver um pacote mais novo que o instalado, só avisa. As opções
são alternativas (no máximo uma). *(fonte: `main-prokfinder.sh` · `help_setup`, `install_refdb`)*

| Opção | O que faz |
|---|---|
| `--from-zenodo` | Só instala ou atualiza os bancos com os pacotes mais novos do registro. A normalização precisa ser refeita depois (`setup`). |
| `--update-taxdump-file` | Só baixa o taxdump atual e normaliza de novo os TaxIDs do NCBI e do BacDive. |
| `--from-source` | Monta NCBI, BacDive e GTDB pelas APIs, nas versões mais recentes. Leva horas; com bancos instalados pede `Continue? [y/N]`. Não baixa o taxdump: rode `setup` depois. Não pode vir junto de `search-genomes` ou `download-wf`. |

Na atualização completa, cada banco é montado numa pasta temporária (`.NCBI.new`, `.BACDIVE.new`, `.GTDB.new`) e só
substitui o atual quando termina sem erro; o progresso fica em `.full-update.state`. *(fonte: `README.md` · setup)*

### 3.3 search-genomes

```text
main-prokfinder.sh search-genomes <filtro> [AND|OR <filtro> ...] [opções]
```

#### Como escrever os filtros

- Cada flag é um filtro; filtros são unidos com `AND` ou `OR`. AND é avaliado antes de OR.
  *(fonte: `modules/search-genomes-in-reference-db.sh:7`)*
- Vários valores de uma flag, separados por vírgula, aceitam *qualquer* deles: `--assembly-level complete,chromosome`.
- Valores com espaço vão entre aspas: `-i "hot spring","hydrothermal vent"`.
- Parênteses entre aspas agrupam: `-T 45:80 AND "(" -O rod OR -M anaerobe ")"`.
- Intervalos são `<min>:<max>`, com um lado opcional: `-T 70:`.
- Arquivos de lista têm um valor por linha; numa TSV só a primeira coluna é lida e o cabeçalho é ignorado (exceto
  `-I`, que não pode ter cabeçalho). *(fonte: `main-prokfinder.sh` · `help_search`)*

#### Filtros do NCBI

| Flag | Valor | Descrição |
|---|---|---|
| `-a, --accession` | acesso com versão | Um acesso do outro banco é trocado pelo seu par (GCF_ → GCA_ com `-s genbank`; GCA_ → GCF_ com `-s refseq`), pela versão exata; sem par, com par diferente ou fora da tabela, o acesso fica de fora, com aviso e uma linha em `accessions-not-selected.tsv` (`NO_PAIR`, `PAIR_DIFFERENT`, `NOT_IN_TABLE`) |
| `-A, --accession-file` | arquivo | Lista de acessos |
| `-t, --taxid` | TaxID | Qualquer rank; casa o TaxID atual da montagem ou qualquer ancestral (`nodes.dmp`). Abaixo de espécie é trocado pela espécie, com aviso |
| `-f, --taxid-file` | arquivo | Lista de TaxIDs |
| `--ncbi-taxon` | nome | Convertido em TaxID com `taxonkit name2taxid` (Bacteria e Archaea) |
| `-N, --ncbi-taxon-file` | arquivo | Lista de nomes de táxons |
| `-i, --isolation-source` | texto ou regex | Regex estendida POSIX, sem diferenciar maiúsculas, na fonte de isolamento |
| `-I, --isolation-source-file` | arquivo | Lista de fontes de isolamento (sem cabeçalho) |
| `-g, --genome-type` | `isolate_genome` \| `mag` \| `sag` (lista por vírgula) | Derivado das notas da montagem: "derived from single cell" → `sag`; senão "derived from metagenome" → `mag`; senão `isolate_genome` (a origem mais específica vence) *(fonte: `modules/download-reference-db-ncbi.sh`, derivação de `GENOME_TYPE`)* |
| `--genome-origin` | `isolate` \| `environmental` \| `unclassified` (lista por vírgula) | `environmental`: nota "derived from metagenome" (um `mag`, ou um `sag` de amostra ambiental); `unclassified`: `sag` sem essa nota; `isolate`: sem nenhuma das duas |
| `-G, --gc` | min:max | GC em % |
| `--genome-size` | min:max | Tamanho em Mb |
| `--assembly-level` | contig, scaffold, chromosome, complete | Nível da montagem no NCBI |

#### Filtros do BacDive

Fenótipo da **espécie**, que é a média das suas cepas. Um genoma com rank acima de espécie não é ligado ao BacDive.
*(fonte: `modules/search-genomes-in-reference-db.sh:13-20`)*

| Flag | Valor | Descrição |
|---|---|---|
| `-T, --temp-opt` | min:max | Temperatura ótima de crescimento (°C) |
| `--temp-growth` | min:max | Temperatura de crescimento (conhecida para muito mais espécies que `-T`) |
| `-P, --ph-opt` / `--ph-growth` | min:max | pH ótimo / de crescimento |
| `-S, --salt-opt` / `--salt-growth` | min:max | NaCl em %, ótimo / de crescimento |
| `-O, --cell-shape` | rod, coccus, ovoid, curved, spiral, filament, pleomorphic, other | Forma celular |
| `-M, --oxygen` | aerobe, anaerobe, facultative, microaerophile | Tolerância a oxigênio |
| `--gram-stain` | positive \| negative | Gram |
| `--motility`, `--spore-formation` | yes \| no | Motilidade, esporulação |
| `--energy-source` | chemotroph \| phototroph | Fonte de energia |
| `--electron-donor` | lithotroph \| organotroph | Doador de elétrons |
| `--carbon-source` | autotroph \| heterotroph | Fonte de carbono |

Filtros de classe selecionam as espécies cuja coluna `<traço>_<classe>` é maior que 0 (a classe foi registrada para a
espécie). *(fonte: `modules/search-genomes-in-reference-db.sh:48`)*

#### Filtros do GTDB e opções

| Flag | Descrição |
|---|---|
| `--gtdb-taxon <nome>` | Com prefixo de rank (`g__Thermus`, `s__Thermus aquaticus`) só nesse rank; sem prefixo (`Thermus`), em qualquer rank. Um nome fora das tabelas do GTDB é valor inválido |
| `--gtdb-taxon-file <arquivo>` | Lista de táxons do GTDB |
| `-s, --assembly-source` | Tabela do NCBI pesquisada: `genbank` (padrão) ou `refseq` |
| `--force-selection` | Busca de novo mesmo sem mudança nos filtros |
| `--force-search` | Ignora valores e filtros inválidos (com aviso) e busca com os válidos; um filtro sem valor válido é removido |

Os valores inválidos (e os filtros que não puderam ser lidos) ficam em `SEARCH-GENOMES-ERRORS.tsv`. Sem
`--force-search`, eles param a busca. *(fonte: `main-prokfinder.sh:1511` · `modules/search-genomes-in-reference-db.sh:27-30`)*

### 3.4 download-wf

Lê a seleção da mesma pasta `-o` usada pelo `search-genomes` e precisa do checkpoint `SEARCH-GENOMES-COMPLETED.txt`.
*(fonte: `main-prokfinder.sh:1538-1540`)*

| Grupo | Opção | Padrão | Descrição |
|---|---|---|---|
| Download | `-j, --download-threads <n>` | 10 | Downloads simultâneos, de 1 a 30 |
| | `--decompress` | não | Guarda os genomas como `.fna` (por padrão, `.fna.gz`) |
| Contigs | `--min-contig-length <bp>` | 1000 | Remove contigs menores |
| Estrutura (seqkit) | `--max-contigs <n>` | 1000 | Número máximo de contigs (passa com <) |
| | `--max-n-bases <n>` | 100000 | Máximo de bases ambíguas N (passa com <) |
| | `--min-n50 <bp>` | 5000 | N50 mínimo (passa com ≥) |
| Completude | `--min-completeness <%>` | 75 | Completude mínima do CheckM2 |
| | `--max-contamination <%>` | 5 | Contaminação máxima do CheckM2 |
| | `--run-busco` | não | Roda também o BUSCO (só é relatado, não filtra); sem a flag, as colunas dele ficam `NULL` |
| Taxonomia | `--use-gtdbtk-tree` | não | Põe na árvore do GTDB os genomas que o ANI não classificou (muita RAM; fila `high_mem`) |
| Desreplicação | `--derep-method` | skder | `skder` (identidade genética, ANI) ou `cidder` (repertório de genes) |
| | `--derep-ani <%>` | 99.5 | Só skDER: ANI acima do qual dois genomas são redundantes |
| | `--derep-mode` | greedy | Só skDER: `greedy` ou `dynamic` |
| | `--filter-mge` | não | Mascara elementos genéticos móveis (PhiSpy) antes de comparar |
| Exportação | `--export-all-hq` | não | Exporta todos os genomas aprovados na qualidade, não só os representantes |
| Re-execução | `--force-curation` | não | Refaz a curadoria a partir dos genomas já baixados |

*(fonte: `main-prokfinder.sh` · `help_download`; `modules/evaluate-genome-structure-seqkit.sh:5-6`)* Com
`--derep-method cidder`, `--derep-ani` e `--derep-mode` são ignorados com aviso. *(fonte: `CHANGELOG.md` · 0.5.0)*

### 3.5 run-on-cluster

```text
main-prokfinder.sh run-on-cluster [opções] <sub-comandos>
```

| Opção | Padrão | Descrição |
|---|---|---|
| `--job-queue <fila>` | `roteamento` | `qtime`: testes, até 72:00:00; `roteamento`: até 24024 MB por job; `high_mem`: de 25 GB a 512 GB (valores do perfil da UFV) |
| `--job-memory <ram>` | 20gb | RAM do job (mínimo 4gb; 23gb com download-wf) |
| `--job-cpus <n>` | 20 | CPUs do job (mínimo 4) |
| `--job-walltime <HH:MM:SS>` | 2160:00:00 (72:00:00 com qtime) | Tempo máximo do job |
| `--cluster-profile <arquivo>` | `cluster-profile.tsv` | Filas, limites, padrões e módulos do cluster |
| `--test` | - | Job curto que mostra a versão de cada programa |
| `--dry-run` | - | Só escreve o script `.pbs`, sem submeter |

*(fonte: `main-prokfinder.sh` · `help_cluster`; `modules/submit-prokfinder-pbs.sh:145-162, 196-205`)* O script `.pbs`
e o log do job vão para `<-o>/PBS-JOBS/`. O job carrega os módulos `seqkit checkm2 busco (só com --run-busco) ncbi_datasets gtdbtk
taxonkit skder` (e `r`, se houver), ou só `ncbi_datasets taxonkit` sem `download-wf`, e limita `GOMAXPROCS` às CPUs
do job. *(fonte: `modules/submit-prokfinder-pbs.sh:31-33, 207-211, 259`)*

**CPUs e RAM no cluster (A2, feita em 05/12/2026):** com `run-on-cluster` valem só as opções do job (`--job-cpus`,
`--job-memory`, `--job-queue`, `--job-walltime`). O módulo de submissão remove `--cpus`/`--memory` globais dos argumentos
(com um aviso) e roda `prokfinder ... --cpus <CPUs do job> --memory <RAM do job em GB, arredondada para baixo>`. Os nomes
`-p/--threads`, `--queue`, `--mem` e `--walltime` dão erro que indica o nome novo. As filas, limites, padrões e módulos
estão em `cluster-profile.tsv` (M3), lido por `pf_profile_*` em `lib/common.sh`; `--cluster-profile` escolhe outro arquivo.

### 3.6 Executar um módulo isoladamente

Cada módulo roda sozinho e mostra o uso com `-h`. Fora do `main-prokfinder.sh`, cada módulo grava seu próprio `.log`
na pasta de saída. *(fonte: `lib/common.sh` · `setup_module_log`)*

```bash
modules/download-reference-db-bacdive.sh -o ~/prokfinder-refdb/BACDIVE --skip-download   # refaz a formatação do BacDive
modules/normalize-ncbi-taxids.sh -o ~/prokfinder-refdb --skip-download                    # refaz a normalização
```

### 3.7 Re-execução e caches

| Etapa | O que é reaproveitado | Para forçar |
|---|---|---|
| setup | Bancos baixados uma vez (`COMPLETED-DOWNLOAD.txt`); downloads interrompidos são retomados | `setup --from-source` |
| search-genomes | A seleção, quando a consulta e as datas dos checkpoints dos três bancos não mudaram (impressão digital MD5 em `SEARCH-GENOMES-COMPLETED.txt`) *(fonte: `main-prokfinder.sh:1472-1486`)* | `--force-selection` |
| download-wf | Genomas baixados; contigs, seqkit, genes, CheckM2, BUSCO e GTDB-Tk por genoma (cache por acesso e data do arquivo); skDER/CiDDER por linhagem, quando a lista e os parâmetros não mudaram | `--force-curation` (apaga genomas limpos, genes, qualidade, taxonomia, hierarquia, desreplicação e resultados finais) *(fonte: `main-prokfinder.sh:1552-1555`)* |

Os limiares de qualidade são aplicados a cada execução, então mudá-los não roda o seqkit nem o CheckM2 de novo.
*(fonte: `lib/common.sh` · `pending_for_cache`, `update_cache`; `modules/evaluate-genome-structure-seqkit.sh:11-12`)*

### 3.8 Exemplos completos

Comandos tirados da ajuda do programa. *(fonte: `main-prokfinder.sh` · `help_main`, `help_search`, `help_download`,
`help_cluster`)*

```bash
# 1. Instalar os bancos (uma vez)
main-prokfinder.sh setup

# 2. Termófilos em forma de bastonete ou coco, com 1 a 4 Mb
main-prokfinder.sh search-genomes -T 45:80 AND -O rod,coccus AND --genome-size 1:4

# 3. Táxons de uma lista OU (crescimento a 70 °C ou mais E isolados de fontes termais)
main-prokfinder.sh search-genomes --gtdb-taxon-file taxa.txt OR "(" --temp-growth 70: AND -i "hot spring","hydrothermal vent" ")"

# 4. Gênero Thermus no GTDB, montagens completas ou de cromossomo, na tabela RefSeq
main-prokfinder.sh search-genomes --gtdb-taxon g__Thermus AND --assembly-level complete,chromosome -s refseq

# 5. Busca e pipeline completo, com filtros mais rígidos, numa pasta própria
main-prokfinder.sh -o thermophiles search-genomes -T 45:80 AND -O rod,coccus download-wf --min-completeness 90

# 6. Desreplicação a 99% de ANI, mascarando elementos móveis
main-prokfinder.sh search-genomes -T 45:80 AND -O rod download-wf --derep-ani 99 --filter-mge

# 7. No cluster: busca curta na fila qtime; árvore do GTDB-Tk na fila high_mem
prokfinder run-on-cluster --job-queue qtime --job-walltime 24:00:00 search-genomes -T 45:80 AND -O rod
prokfinder run-on-cluster --job-queue high_mem --job-memory 256gb --job-cpus 32 download-wf --use-gtdbtk-tree
main-prokfinder.sh run-on-cluster --test
```

---

## 4. Entradas e saídas

Todas as tabelas são separadas por TAB, com cabeçalho em MAIÚSCULAS nas colunas do Prokfinder. Valores vazios ou
inválidos ("missing", "not …", NA, N/A, ND, NaN) viram `NULL` por uma regra única, e cada valor convertido é listado
em `NULL-VALUES-<DB>.tsv`. *(fonte: `lib/common.sh` · `PF_AWK_NULL`, `format_tsv`, `pf_write_null_mapping`)*

### 4.1 Entradas

- **Linha de comando:** filtros e opções (seção 3). Não há arquivo de configuração.
- **Arquivos de lista** dos filtros (`-A`, `-f`, `-N`, `-I`, `--gtdb-taxon-file`): um valor por linha ou TSV com o
  valor na primeira coluna.
- **Consulta** `OUTPUT/genome-selection-query.txt`, escrita pelo controlador a partir da linha de comando e lida pelo
  módulo de busca. Linhas TAB: `ASSEMBLY_SOURCE`, `FILTER <id> <KEY> <valor>`, `EXPRESSION`, `FILTER_FLAG`,
  `FILTER_ERROR`, `FORCE_SEARCH`. As chaves são `ACCESSION`, `ISOLATION_SOURCE`, `TAXID`, `TAXON_NAME(_LIST)`,
  `ASSEMBLY_LEVEL`, `GTDB_TAXON(_LIST)`, `BACDIVE_CLASS`, `GENOME_TYPE`, `GC`, `GENOME_SIZE` e `BACDIVE_RANGE`.
  *(fonte: `modules/search-genomes-in-reference-db.sh:20-53`; `main-prokfinder.sh` · `start_filter`, `expression_token`)*
- **Bancos de referência** (4.2) e bancos dos programas (`CHECKM2DB`, `GTDBTK_DATA_PATH`, linhagens do BUSCO em
  `<refdb>/BUSCO`).

### 4.2 Bancos de referência

```text
~/prokfinder-refdb/
├── NCBI/
│   ├── {BACTERIA,ARCHAEA}-NCBI-GENOMES/fetch.txt             # manifesto (sem os FASTA)
│   ├── {BACTERIA,ARCHAEA}-NCBI-METADATA/
│   │   ├── assembly_data_report.jsonl                        # relatórios brutos
│   │   ├── genbank-metadata.tsv  refseq-metadata.tsv         # tabelas da busca
│   │   └── genbank-taxid-status.tsv  refseq-taxid-status.tsv # normalização
│   ├── TAXDUMP/  taxid-unresolved.tsv  TAXID-NORMALIZATION-COMPLETED.txt
│   └── COMPLETED-DOWNLOAD.txt  NULL-VALUES-NCBI.tsv
├── BACDIVE/
│   ├── BACDIVE-DOWNLOAD-BRUTE/  (advsearch_bacdive.tsv, batch_*.jsonl, list_download_errors.tsv)
│   └── BACDIVE-FORMATTED-TSV/
│       ├── BACDIVE_DATA_FORMATTED.tsv                        # uma linha por cepa, todas as referências
│       ├── BACDIVE_CONCATENATED_REFERENCES_FOR_STRAIN.tsv    # referências unidas por cepa
│       ├── BACDIVE_CONCATENATED_STRAINS_FOR_SPECIES.tsv      # cepas unidas por espécie (tabela da busca)
│       └── bacdive-taxid-status.tsv
├── GTDB/
│   ├── {ARCHAEA,BACTERIA}-GTDB-TAXONOMY/  {ar53,bac120}_taxonomy.tsv.gz + _formatted.tsv
│   ├── {ARCHAEA,BACTERIA}-GTDB-METADATA/  {ar53,bac120}_metadata.tsv.gz + _formatted.tsv
│   └── VERSION.txt  COMPLETED-DOWNLOAD.txt
└── BUSCO/                                                   # linhagens, baixadas no primeiro uso
```

*(fonte: `lib/common.sh` · `pf_ncbi_*`, `pf_bacdive_*`, `pf_gtdb_*`; cabeçalhos dos módulos 0.1-0.4)*

#### Formatos das tabelas

Cada pasta de banco grava `format=<n>` em `COMPLETED-DOWNLOAD.txt`. Quando o formato gravado difere do que o código
espera, `search-genomes` e `download-wf` param, e `setup` refaz as tabelas a partir dos arquivos brutos já baixados
(bancos das fontes) ou troca o pacote (bancos do Zenodo). *(fonte: `lib/common.sh` · `pf_refdb_format_ok`;
`main-prokfinder.sh` · `check_refdb_state`)*

| Banco | Formato atual | Última mudança |
|---|---|---|
| NCBI | `PF_REFDB_FORMAT_NCBI=6` | 5: BioProjects da montagem e da BioSample; 6: `GENOME_TYPE` com `sag` e a coluna `GENOME_ORIGIN` |
| BacDive | `PF_REFDB_FORMAT_BACDIVE=5` | Coluna `species`, classes em colunas, `*_range_min/max`, salinidade convertida |
| GTDB | `PF_REFDB_FORMAT_GTDB=5` | 3: status do genoma no GTDB (representante, material tipo); 4: mesma regra de NULL; 5: coluna `GTDB_NCBI_GENBANK_ASSEMBLY_ACCESSION` (a chave da taxonomia por tabela) |

#### Tabela do NCBI (`<fonte>-metadata.tsv`)

Campos pedidos ao `dataformat` e renomeados em MAIÚSCULAS com "_".
*(fonte: `modules/download-reference-db-ncbi.sh:99`; `tests/expected/search-genomes/*.tsv`)*

`ASSEMBLY_ACCESSION`, `ORGANISM_NAME`, `ORGANISM_TAXONOMIC_ID`, `ORGANISM_INFRASPECIFIC_NAMES_STRAIN`,
`ASSEMBLY_LEVEL`, `ASSEMBLY_RELEASE_DATE`, `ASSEMBLY_BIOSAMPLE_ACCESSION`, `ASSEMBLY_BIOSAMPLE_ISOLATION_SOURCE`,
`ASSEMBLY_BIOSAMPLE_GEOGRAPHIC_LOCATION`, `ASSEMBLY_BIOSAMPLE_LATITUDE_AND_LONGITUDE`, `ASSEMBLY_BIOSAMPLE_HOST`,
`ASSEMBLY_BIOSAMPLE_COLLECTION_DATE`, `ASSEMBLY_STATS_TOTAL_SEQUENCE_LENGTH`, `ASSEMBLY_STATS_GC_PERCENT`,
`ASSEMBLY_STATS_NUMBER_OF_CONTIGS`, `ASSEMBLY_STATS_CONTIG_N50`, `CHECKM_COMPLETENESS`, `CHECKM_CONTAMINATION`,
`ASSEMBLY_NOTES`, `ASSEMBLY_PAIRED_ASSEMBLY_ACCESSION`, `ASSEMBLY_PAIRED_ASSEMBLY_REFSEQ_GENBANK_ARE_DIFFERENT`,
`ASSEMBLY_BIOPROJECT_LINEAGE_ACCESSION`, `ASSEMBLY_BIOSAMPLE_BIOPROJECT_ACCESSION`, `GENOME_TYPE`, `GENOME_ORIGIN` e
`NCBI_REFSEQ_ASSEMBLY_ACCESSION` (tabela genbank) ou `NCBI_GENBANK_ASSEMBLY_ACCESSION` (tabela refseq).

#### Tabelas de status dos TaxIDs

| Coluna | Conteúdo |
|---|---|
| `TAXID` | TaxID original da tabela |
| `TAXID_STATUS` | `CURRENT`, `MERGED`, `DELETED`, `INVALID`; os dois últimos resgatados pelo nome viram `RESCUED`, `AMBIGUOUS` (usa o primeiro) ou `UNRESOLVED` (`UPDATED_TAXID` = NULL) |
| `UPDATED_TAXID` / `UPDATED_RANK` | TaxID atual (a espécie, para TaxIDs abaixo de espécie) e seu rank |
| `RANK` | Rank do TaxID original (o do destino quando MERGED; NULL fora do `nodes.dmp`) |
| `UPDATED_ORGANISM_NAME`, `TAXDUMP_DATE` | Nome científico do TaxID atual; data do taxdump |

*(fonte: `modules/normalize-ncbi-taxids.sh:6-20, 27-35`)*

#### Tabelas do BacDive

Numa célula de `BACDIVE_DATA_FORMATTED.tsv`, `;` separa referências e `:` separa valores da mesma referência (ex.:
`temperature_preference = "20:35:40;37"`). Nas tabelas agregadas, os traços numéricos são médias (das referências,
depois das cepas), cada `*_range` vira `*_range_min` e `*_range_max`, e cada traço nominal vira uma coluna por classe
com a fração de 0 a 1 das referências que a registraram.
*(fonte: `modules/download-reference-db-bacdive.sh:10-48`; `lib/common.sh` · `pf_bacdive_aggregate_species`)*

### 4.3 Pasta de resultados

```text
prokfinder-results/
├── prokfinder.log
├── SEARCH-GENOMES-COMPLETED.txt          # checkpoint da busca (comando, expressão, fonte, impressão digital)
├── SEARCH-GENOMES-ERRORS.tsv             # valores e filtros inválidos (só quando houver)
├── .prokfinder-running                   # execução em andamento (host, PID, job); apagado no fim
├── PBS-JOBS/                             # .pbs, logs e submitted-jobs.tsv (run-on-cluster)
└── OUTPUT/
    ├── genome-selection-query.txt
    ├── GENOME-METADATA/genome-metadata.tsv
    ├── GENOME-FILES/{raw_genomes,clean_genomes}/<ACESSO>.fna.gz  genome-download-status.tsv
    ├── GENOME-GENES/  <ACESSO>.faa/.ffn/.gff  ONLY-COMPLETE-GENES/<ACESSO>.faa/.ffn/.gff (só com --predict-complete-genes ou cidder)  gene-prediction.tsv
    ├── GENOME-QUALITY/  contig-filtering.tsv  genome-structure.tsv  genome-quality.tsv  caches
    ├── GENOME-TAXONOMY/  genome-taxonomy.tsv  taxonomy-classification.tsv  genome-domain-ncbi.tsv
    │                     NON-CLASSIFIED-GENOMES-BY-GTDB.txt  GTDBTK-RESULTS/
    ├── GENOME-DIR-HIERARCHY/<Domínio>/.../<Espécie>/genomes-files-symlink.txt
    ├── GENOME-DEREPLICATION/  dereplication-summary.tsv  representative-genomes.tsv
    │                          genome-dereplication.tsv  RUNS/
    ├── GENOME-DATABASE/                  # banco final autocontido (4.6)
    └── FINAL-RESULTS/
        ├── high-quality-selected-genomes.txt  high-quality-selected-genomes-metadata.txt
        ├── versions.tsv  parameters.tsv  genomes-left-out.tsv
        └── STATISTICS/{TABLES,GRAPHS}/
```

*(fonte: `README.md` · Estrutura de saída; `main-prokfinder.sh:1708-1827`)*

### 4.4 genome-metadata.tsv

Uma linha por genoma selecionado, com a primeira coluna `ASSEMBLY_ACCESSION`. Cada etapa junta suas colunas com
`add_metadata_columns`. A ordem abaixo é a da tabela esperada pelos testes.
*(fonte: `lib/common.sh` · `add_metadata_columns`; `tests/expected/download-wf/genome-metadata.tsv`)*

| Etapa | Colunas acrescentadas |
|---|---|
| 1 busca | Colunas do NCBI (4.2), `NCBI_TAXID_STATUS`, `NCBI_UPDATED_TAXID`, `NCBI_UPDATED_RANK`, `NCBI_UPDATED_ORGANISM_NAME`, `NCBI_SPECIES_IN_BACDIVE`, uma `SELECTED_BY_<FILTRO>` (TRUE/FALSE) por filtro, `<FILTRO>_MATCH` para filtros de vários valores, `BACDIVE_TAXID`, `BACDIVE_STRAINS` e os traços `BACDIVE_TEMPERATURE_OPT`, `_RANGE_MIN`, `_RANGE_MAX`, `BACDIVE_PH_OPT`, `BACDIVE_HALOPHILY_OPT` e as classes de oxygen_tolerance, cell_shape, gram_stain, spore_formation, energy_source e carbon_source *(fonte: `modules/search-genomes-in-reference-db.sh:164-171`)* |
| 2 download | `RAW_GENOME_FILE`, `DOWNLOAD_STATUS` (DOWNLOADED \| NOT_IN_FETCH \| DOWNLOAD_FAILED), `GENOME_DOMAIN_NCBI` |
| 3 contigs | `CONTIGS_RAW`, `CONTIGS_CLEAN`, `MIN_CONTIG_LENGTH`, `CLEAN_GENOME_FILE`, `CONTIG_FILTER_STATUS` (OK \| NO_CONTIGS_LEFT \| FAILED_SEQKIT \| NO_RAW_GENOME) |
| 4 estrutura | `CLEAN_NUM_CONTIGS`, `CLEAN_GENOME_SIZE_BP`, `CLEAN_N50`, `CLEAN_NUM_N_BASES`, `CLEAN_GC_PERCENT`, `STRUCTURE_STATUS`, `STRUCTURE_FAILED_CRITERIA` |
| 5 genes | `GENE_CALLING_MODE`, `TRANSLATION_TABLE`, `CODING_DENSITY_TABLE11`, `CODING_DENSITY_TABLE4`, `PREDICTED_GENES`, `PROTEIN_FILE`, `GENE_PREDICTION_STATUS` (PREDICTED \| FAILED), `PREDICTED_COMPLETE_GENES` |
| 6 completude | `CHECKM2_COMPLETENESS`, `CHECKM2_CONTAMINATION`, `CHECKM2_MODEL`, `BUSCO_LINEAGE`, `BUSCO_COMPLETENESS`, `BUSCO_COMPLETE`, `BUSCO_SINGLE`, `BUSCO_DUPLICATED`, `BUSCO_FRAGMENTED`, `BUSCO_MISSING`, `BUSCO_TOTAL`, `QC_STATUS` (PASSED \| FAILED), `QC_FAILED_CRITERIA` |
| 7 taxonomia | `GTDB_DOMAIN` … `GTDB_SPECIES`, `GTDB_CLASSIFICATION_METHOD` (GTDB_TABLE \| GTDBTK_ANI \| GTDBTK_TREE \| NOT_CLASSIFIED), `GTDB_TAXONOMY_SOURCE`, `GTDB_SPECIES_REPRESENTATIVE`, `GTDB_REPRESENTATIVE_GENOME`, `GTDB_TYPE_MATERIAL`, `GTDB_TYPE_SPECIES_OF_GENUS` |
| 8 hierarquia | `TAXONOMIC_LEAF_RANK`, `TAXONOMIC_LEAF_DIR` |
| 9 desreplicação | `REPRESENTATIVE_GENOME` (yes \| no \| NOT_DEREPLICATED), `LEAF_GENOME_COUNT`, `LEAF_REPRESENTATIVE_COUNT`, `NEAREST_REPRESENTATIVE`, `NEAREST_REPRESENTATIVE_SIMILARITY` (skDER: ANI %; CiDDER: % de clusters de proteínas) |

### 4.5 Tabelas de cada etapa

| Arquivo | Colunas / conteúdo |
|---|---|
| `GENOME-TAXONOMY/taxonomy-classification.tsv` | `ASSEMBLY_ACCESSION`, `CLASSIFICATION_METHOD`, `SOURCE`, `GTDB_TABLE_ACCESSION`, `GTDB_TABLE_MATCH`, `ANI_REFERENCE_GENOME`, `ANI`, `ALIGNED_FRACTION`, `ANI_THRESHOLD`, `AF_THRESHOLD`, `TREE_CLASSIFICATION_METHOD`, `NOTE` |
| `GENOME-DIR-HIERARCHY/leaf-directories.tsv` | `TAXONOMIC_LEAF_DIR`, `TAXONOMIC_LEAF_RANK`, `NUMBER_OF_GENOMES` |
| `GENOME-DEREPLICATION/dereplication-summary.tsv` | Uma linha por linhagem: `TAXONOMIC_LINEAGE`, `TAXONOMIC_LEAF_RANK`, `GENOMES_BEFORE_DEREPLICATION`, `GENOMES_AFTER_DEREPLICATION`, `REPRESENTATIVE_GENOMES`, `DEREPLICATION_SOFTWARE` (skder \| cidder \| NONE), `SKDER_MODE`, `SKDER_ANI_CUTOFF`, `CIDDER_INPUT` (proteomes \| genomes), `MGE_FILTERED`, `MGE_SOFTWARE`, `DEREPLICATION_STATUS` (DEREPLICATED \| SINGLE_GENOME \| FAILED) |
| `FINAL-RESULTS/high-quality-selected-genomes.txt` | Acesso e caminho do genoma limpo dos genomas aprovados e representantes do seu táxon |
| `FINAL-RESULTS/genomes-left-out.tsv` | Genomas que ficaram fora por falha (NOT_CLASSIFIED, NOT_DEREPLICATED), com o que fazer |
| `FINAL-RESULTS/versions.tsv` | `COMPONENT`, `TYPE` (program \| database), `VERSION`, `SOURCE`, `CITATION`: Prokfinder (com o `git describe`), programas, bancos, taxdump, banco do CheckM2, linhagens do BUSCO, pacote do GTDB-Tk *(fonte: `main-prokfinder.sh` · `write_run_record`)* |
| `FINAL-RESULTS/parameters.tsv` | `PARAMETER`, `VALUE`: data, versão, comando, comando e expressão da busca, fonte, número de selecionados, job PBS e o valor efetivo de cada opção, inclusive os padrões |
| `STATISTICS/TABLES/` | `selection-funnel.tsv` (`STEP`, `GENOMES`: 1_selected_in_reference_db … 6_representative_after_dereplication), `qc-status.tsv`, `genomes-per-gtdb-<rank>.tsv`, `all-prokaryote-genomes-status.tsv.gz` *(fonte: `modules/summarize-final-results.sh:9-17`)* |
| `STATISTICS/GRAPHS/` | Gráficos do `plot-statistics.R`, só se houver `Rscript` |

### 4.6 GENOME-DATABASE

Produto final do `download-wf`: uma pasta autocontida que pode ser movida ou compartilhada. Por padrão leva os
representantes da desreplicação; com `--export-all-hq`, todos os aprovados na qualidade.
*(fonte: `modules/export-genome-database.sh:3-24`; `main-prokfinder.sh:1813-1827`)*

- `genomes/<ACESSO>.fna.gz`, `proteins/<ACESSO>.faa.gz`, `genes/<ACESSO>.gff.gz`, sempre comprimidos. Um genoma já
  comprimido entra por *hard link* (cópia, se não for possível), nunca por link simbólico.
- `genome-database-metadata.tsv`: as colunas de `genome-metadata.tsv` sem os caminhos absolutos, com `GENOME_FILE`,
  `PROTEIN_FILE` e `GENE_FILE` relativos à pasta.
- `versions.tsv`, `parameters.tsv`, `README.txt` e `MD5SUMS.txt` (conferir com `md5sum -c MD5SUMS.txt`).

---

## 5. Arquitetura

```text
main-prokfinder.sh        controlador: linha de comando, dependências, bancos, ordem dos módulos
lib/common.sh             funções compartilhadas (sourced por todos os scripts)
modules/                  um script por etapa; cada um roda sozinho (-h)
docker/                   Dockerfile, ambientes conda, wrapper prokfinder-docker.sh
refdb-zenodo.tsv          registro dos pacotes do Zenodo (HOST, RECORD, PACKAGE db/formato/arquivo/MD5)
tools/build-catalog.py    gera catalog.json a partir das caixas de ajuda e dos cabeçalhos dos módulos
tests/                    testes bats-core (unit, cli, module; e2e previsto)
```

### 5.1 Controlador: main-prokfinder.sh

Só controla a execução: lê a linha de comando, confere programas e bancos, cria as pastas e chama os módulos.
*(fonte: `main-prokfinder.sh:21-24`)* Está organizado em blocos:

| Bloco (linha) | Papel | Funções principais |
|---|---|---|
| HELP (37) | Ajudas em caixas | `help_main`, `help_setup`, `help_search`, `help_download`, `help_cluster`, `show_help` |
| READING THE COMMAND LINE (280) | Classifica cada opção por seção, monta os filtros e a expressão AND/OR, separa os argumentos do PBS | `cli_error`, `option_section`, `add_value`, `add_values_csv`, `add_values_file`, `start_filter`, `expression_token` |
| OTHER RUNS (591) | Detecta outra execução ativa na mesma pasta de resultados (marcador e estado do job PBS) | `find_active_runs`, `resolve_active_runs` |
| DEPENDENCIES (732) | Estado dos bancos e `--check` | `check_refdb_state`, `install_hint`, `tool_version`, `show_dependencies` |
| CHECKING THE COMMAND LINE (904) | Valida números, RAM, combinações proibidas; limita `-p` às CPUs do job | `full_update_warning` |
| CLUSTER (1076) | Repassa tudo ao módulo de submissão e sai | - |
| DIRECTORY STRUCTURE / CHECKING DEPENDENCIES (1091, 1128) | Pastas, log, bancos necessários, normalização | `refdb_needed`, `normalize_needed`, `check_program`, `run_module` |
| SETUP (1296) | Instala, atualiza ou refaz os bancos | `install_refdb` |
| SEARCH-GENOMES (1465) | Impressão digital da consulta, chamada do módulo 1, checkpoint | - |
| DOWNLOAD-WF (1535) | Etapas 2 a 11 em sequência | `write_run_record`, `accessions_where`, `finish_early` |

### 5.2 Funções compartilhadas: lib/common.sh

| Tema | Funções e constantes |
|---|---|
| Log e execução | `log`, `die`, `make_temp_dir` (removida na saída por `_pf_on_exit`), `start_logging`, `setup_module_log`, `pf_mark_results_dir_in_use`, `pf_run_file`, `pf_job_state` |
| Tabelas TSV | `PF_AWK_NULL`, `format_tsv`, `pf_write_null_mapping`, `add_metadata_columns`, `select_accessions`, `get_column_index`, `require_column`, `count_records`, `count_lines` |
| Arquivos e caches | `pending_for_cache`, `update_cache`, `file_mtime`, `genome_file_of`, `absolute_path` |
| Programas e recursos | `run_in_own_env`, `pf_python_with_pyrodigal`, `pf_version_ge`, `pf_citation`, `require_programs`, `pf_memory_gb`, `pf_system_memory_gb` (lê `/proc/meminfo`) |
| Caminhos dos bancos | `pf_ncbi_*`, `pf_bacdive_*`, `pf_gtdb_*`, `pf_completed_marker`, `pf_taxid_marker`, `pf_taxid_marker_value`, `PF_DOMAINS` |
| BacDive | `PF_BACDIVE_CLASS_TRAITS`, `pf_bacdive_classes`, `pf_bacdive_class_spec`, `pf_bacdive_aggregate_species`, `PF_AWK_BACDIVE_LIB` |
| Formatos e Zenodo | `PF_REFDB_FORMAT_{NCBI,BACDIVE,GTDB}`, `pf_refdb_format_ok`, `pf_registry_value`, `pf_registry_package`, `pf_refdb_from_package`, `pf_marker_value`, `pf_refdb_package_current`, `pf_install_refdb_package` |
| Ajuda | `pf_help_width`, `pf_help_box` (linhas `  <opção>  <descrição>`, lidas por `tools/build-catalog.py`) |

### 5.3 O pipeline etapa por etapa

*(fonte: cabeçalhos dos módulos, linha 3 em diante; `main-prokfinder.sh:1707-1827`; `CHANGELOG.md` · Unreleased)*

#### setup

| Etapa | Módulo | O que faz | Saída |
|---|---|---|---|
| 0.1 | `download-reference-db-ncbi.sh` | `datasets download` desidratado de Bacteria (TaxID 2) e Archaea (2157), em blocos por ano de lançamento (até 2017 num bloco, depois um por ano; 5 tentativas por bloco). `dataformat` extrai os campos, linhas do mesmo acesso são unidas com `;`, a tabela é dividida em GenBank e RefSeq, cada uma com o par da outra. | fetch.txt, assembly_data_report.jsonl, genbank/refseq-metadata.tsv |
| 0.2 | `download-reference-db-bacdive.sh` | Reescrita em Bash do script 1 do BactoTraits. Baixa a lista de IDs (busca avançada em CSV), os registros JSON pela API v2 em lotes, extrai TaxIDs, espécie e 29 traços por cepa e une as referências de cada cepa. | BACDIVE_DATA_FORMATTED.tsv, BACDIVE_CONCATENATED_REFERENCES_FOR_STRAIN.tsv |
| 0.3 | `download-reference-db-gtdb.sh` | Baixa taxonomia e metadados de ar53 e bac120 (release mais recente), divide a linhagem em uma coluna por rank e acrescenta o status do genoma no GTDB (representante da espécie, material-tipo). | *_taxonomy_formatted.tsv, *_metadata_formatted.tsv, VERSION.txt |
| 0.4 | `normalize-ncbi-taxids.sh` | Baixa o taxdump, classifica cada TaxID (CURRENT, MERGED, DELETED, INVALID), resgata os inválidos pelo nome, recolhe TaxIDs abaixo de espécie para a espécie e agrega as cepas do BacDive por espécie atual. Tudo sob `flock` exclusivo em `<refdb>/.taxdump.lock`; o checkpoint é escrito por último. | *-taxid-status.tsv, BACDIVE_CONCATENATED_STRAINS_FOR_SPECIES.tsv, taxid-unresolved.tsv |

#### search-genomes

| Etapa | Módulo | O que faz | Saída |
|---|---|---|---|
| 1 | `search-genomes-in-reference-db.sh` | Lê a consulta, avalia cada filtro sobre todas as montagens da tabela escolhida e combina os resultados pela expressão. Liga BacDive por espécie (`NCBI_UPDATED_TAXID`) e GTDB pelo número do acesso sem prefixo. Lê o taxdump sob `flock` compartilhado. | genome-metadata.tsv (primeira versão), SEARCH-GENOMES-ERRORS.tsv |

#### download-wf

| Etapa | Módulo | O que faz | Status |
|---|---|---|---|
| 2 | `download-selected-genomes-from-db.sh` | Monta um `fetch.txt` só com os selecionados e roda `datasets rehydrate`; mantém só `*_genomic.fna`. Genomas já baixados não são baixados de novo. | `DOWNLOAD_STATUS` |
| 3 | `filter-low-quality-contigs-from-genomes.sh` | seqkit remove contigs < `--min-contig-length`, ordena do maior para o menor e renomeia `Contig_1`, `Contig_2`… O genoma bruto não muda. | `CONTIG_FILTER_STATUS` |
| 4 | `evaluate-genome-structure-seqkit.sh` | `seqkit stats`: tamanho, contigs, N50, bases N, GC. Passa com contigs < máx., N50 ≥ mín. e N < máx. | `STRUCTURE_STATUS` |
| 5 | `predict-genes-pyrodigal.sh` + `.py` | Modo single, com tabela 4 quando a densidade codificante é mais de 5 pontos maior que com a 11 e acima de 70%; modo meta só para genomas < 100 kbp. Uma segunda predição com pontas fechadas (`-c`) grava `COMPLETE-GENES/`, sempre, qualquer que seja o desreplicador (ver [A3](#a3-predição-dos-genes-completos-só-quando-for-usada)). | `GENE_PREDICTION_STATUS` |
| 6 | `evaluate-genome-completeness.sh` | CheckM2 `predict --genes` sobre as proteínas (com `--lowmem` abaixo de 18 GB) decide `QC_STATUS`. BUSCO em modo proteínas, só para os aprovados, com linhagem pelo domínio NCBI (odb12 com BUSCO ≥ 6), é só relatado. | `QC_STATUS` |
| 7 | `assign-taxonomy-gtdb.sh` | Primeiro método que classifica: tabela do GTDB (pelo acesso GenBank exato; linha `RS_` só com o par confirmado pelo NCBI), depois `gtdbtk ani_rep` (skani; ANI ≥ raio da espécie e AF ≥ 0,5), depois, com `--use-gtdbtk-tree`, `identify --genes → align → classify --genes` (pplacer com 1 CPU). | `GTDB_CLASSIFICATION_METHOD` |
| 8 | `build-taxonomic-dir-hierarchy.sh` | Pastas Domínio/…/Espécie; a folha é o menor rank conhecido. Cada folha tem uma lista de caminhos, sem cópia dos genomas. Refeita a cada execução. | genome-dir-hierarchy.tsv, leaf-directories.tsv |
| 9 | `dereplicate-genomes.sh` | Dentro de cada folha. skDER: ANI (padrão 99,5%) com fração alinhada de 90%. CiDDER: clusters de proteínas (CD-HIT) dos genes completos até amostrar o pangenoma; com CiDDER < 1.3.7 recebe os genomas. Ambos com `--determine-clusters`. | `REPRESENTATIVE_GENOME` |
| 10 | `summarize-final-results.sh` + `plot-statistics.R` | Listas finais, genomas deixados de fora, funil de seleção, tabelas por táxon e gráficos. `versions.tsv` e `parameters.tsv` são escritos antes pelo controlador. | FINAL-RESULTS/ |
| 11 | `export-genome-database.sh` | Monta `GENOME-DATABASE/` com hard links, metadados com caminhos relativos e MD5. Arquivos de acessos que saíram da lista são removidos. | GENOME-DATABASE/ |

### 5.4 Scripts auxiliares em Python e R

- `modules/predict-genes-pyrodigal.py`: faz a predição em paralelo (`--threads`); com `--complete-only` faz a segunda
  passada com pontas fechadas e grava só as proteínas. Os arquivos só aparecem quando completos, então uma execução
  interrompida não deixa `.faa` truncado. *(fonte: `modules/predict-genes-pyrodigal.py` · `predict_complete_genome`,
  `run_complete_only`)*
- `modules/plot-statistics.R`: gráficos com R base; as linhas de referência usam os limiares exportados pelo
  controlador (`QC_MIN_COMPLETENESS`, `QC_MAX_CONTAMINATION`, `QC_MIN_N50`, `QC_MAX_CONTIGS`).
  *(fonte: `main-prokfinder.sh:1564-1574`)*

### 5.5 Fluxo de dados e checkpoints

- Cada etapa recebe a lista de acessos aprovados na anterior, filtrada em `genome-metadata.tsv` por
  `accessions_where` (ex.: `$QC_STATUS == "PASSED"`). Quando uma etapa não deixa nenhum genoma, `finish_early`
  escreve o resumo e sai com sucesso. *(fonte: `main-prokfinder.sh` · `accessions_where`, `finish_early`)*
- Checkpoints: `COMPLETED-DOWNLOAD.txt` (cada banco, com `format=`, `package=`, `package_md5=`),
  `TAXID-NORMALIZATION-COMPLETED.txt` e `SEARCH-GENOMES-COMPLETED.txt`. Tabelas mudadas pelo `setup` invalidam a
  normalização: o checkpoint dela é removido e busca e download param até um novo `setup`; um checkpoint de um dia
  anterior só gera aviso. *(fonte: `CLAUDE.md` · Architecture)*
- Concorrência: `.prokfinder-running` marca a pasta de resultados em uso; `<refdb>/.taxdump.lock` é exclusivo na
  normalização e compartilhado na busca. *(fonte: `lib/common.sh` · `pf_mark_results_dir_in_use`; `CHANGELOG.md` ·
  Unreleased)*

### 5.6 Docker, CI e ferramentas

- `.github/workflows/tests.yml`: roda `tests/run-tests.sh` (unit, cli, module) em push para `main` e em pull
  requests, com micromamba e bats-core 1.11.1.
- `.github/workflows/docker-publish.yml`: constrói e publica `jprocha2005/prokfinder`.
- `tools/build-catalog.py`: gera `catalog.json` (sub-comandos, opções, módulos, funções, dependências, formatos) a
  partir das caixas de ajuda e dos cabeçalhos; `--check` é usado pelos testes.

### 5.7 Testes

| Nível | Arquivos | Testes | O que cobre |
|---|---|---|---|
| unit | `tests/unit/common.bats` | 32 | Funções de `lib/common.sh` |
| cli | `main.bats`, `run-on-cluster.bats`, `static.bats` | 43 + 10 + 5 | Ajuda, erros, AND/OR, recursos, `--dry-run`, `bash -n`, shellcheck, cabeçalhos, catálogo |
| module | `search-genomes`, `download-wf`, `setup-rebuild`, `setup-zenodo`, `normalize-taxids`, `bacdive-parse` | 32 + 36 + 9 + 19 + 17 + 8 | Módulos sobre um *fixture* (Thermus, Pyrococcus e controles), com seqkit e Pyrodigal reais e programas falsos em `tests/bin/` |
| e2e | `tests/e2e/` | 0 | Previsto (`--level e2e`), mas a pasta não existe |

*(fonte: `tests/run-tests.sh`; contagem de `@test` em `tests/*/*.bats`)*

---

## 6. Tratamento de erros e limitações conhecidas

### 6.1 Como os erros são tratados

- **Modo estrito:** todo script usa `set -euo pipefail`. `log "message|warning|error"` escreve no terminal e no log
  (sem as cores); `die` registra o erro e para. Pastas temporárias são removidas na saída por um único *trap*.
  *(fonte: `lib/common.sh` · `log`, `die`, `_pf_on_exit`)*
- **Linha de comando:** todos os erros são mostrados com o `-h` a ler, e o programa sai com código 1 antes de
  qualquer trabalho. *(fonte: `main-prokfinder.sh` · `cli_error`)*
- **Falhas por genoma não param o pipeline:** viram um status (`DOWNLOAD_FAILED`, `FAILED_SEQKIT`, `FAILED`,
  `NOT_CLASSIFIED`…) e o genoma sai das etapas seguintes. Os que ficaram fora por falha são listados em
  `genomes-left-out.tsv` com o que fazer. *(fonte: `modules/summarize-final-results.sh:7-9`)*
- **Etapa sem genomas:** `finish_early` registra um aviso, escreve o resumo e termina com sucesso.
  *(fonte: `main-prokfinder.sh:1700`)*
- **Downloads:** NCBI com 5 tentativas por bloco e 10 s entre elas e verificação do ZIP; BacDive com novas tentativas
  e falhas em `list_download_errors.tsv`; pacotes do Zenodo com MD5 conferido e retomada do download parcial.
  *(fonte: `modules/download-reference-db-ncbi.sh:106-117`; `modules/download-reference-db-bacdive.sh:28`;
  `lib/common.sh` · `pf_install_refdb_package`)*
- **Bancos incompatíveis:** formato diferente do esperado, falta de normalização ou normalização interrompida param
  busca e download com a instrução de rodar `setup`.
- **Cluster:** a submissão para se `qsub` não existir, se a RAM pedida violar os limites da fila, se CPUs ou RAM forem
  menores que o mínimo. Avisa quando `--cpus`/`--memory` globais são ignorados, quando o CheckM2 vai rodar em `--lowmem`
  e quando `--use-gtdbtk-tree` pede menos de 200 GB.
  *(fonte: `modules/submit-prokfinder-pbs.sh:145-229`)*
- **Outras execuções:** o marcador `.prokfinder-running` e o estado do job PBS indicam se a pasta de resultados está
  em uso. *(fonte: `main-prokfinder.sh` · `find_active_runs`, `resolve_active_runs`)*

### 6.2 Limitações conhecidas

- O posicionamento na árvore do GTDB-Tk precisa de mais de 200 GB de RAM e por isso só roda com `--use-gtdbtk-tree`;
  o pplacer roda com 1 CPU (a memória cresce com as CPUs), o que deixa essa etapa lenta.
  *(fonte: `README.md` · Limitações; `CHANGELOG.md` · Unreleased)*
- Nem todo táxon do GTDB tem correspondência no NCBI; o vínculo entre os dois é feito pelo acesso.
  *(fonte: `README.md` · Limitações)*
- No BacDive, um intervalo como "5-30 °C" é guardado só pelos extremos (5:30).
  *(fonte: `modules/download-reference-db-bacdive.sh:42`)*
- O BacDive só é ligado por espécie: genomas com rank acima de espécie não recebem fenótipo.
  *(fonte: `modules/search-genomes-in-reference-db.sh:13-18`)*
- O taxdump muda todo dia; uma normalização de um dia anterior só gera aviso.
- O `run-on-cluster` é específico do cluster da UFV: nomes de filas, limites de RAM e nomes de módulos estão fixos no
  código. *(fonte: `modules/submit-prokfinder-pbs.sh:24-40, 145-162`)*
- Modo meta do Prodigal só para genomas abaixo de 100 kbp; MAGs são preditos em modo single, como faz o GTDB-Tk.
  *(fonte: `modules/predict-genes-pyrodigal.sh:8-11`)*

---

## 7. Pendências e plano de melhorias

Atualizado em 24/11/2026. O código não tem TODOs, FIXMEs nem testes marcados com `skip "known bug"`. As pendências
abaixo vêm da análise do código, dos documentos do repositório e de pedidos do mantenedor (marcados como "pedido").
Os passos de implementação são uma proposta; **nada abaixo foi implementado**.

Convenções de todos os itens: tabelas novas em **TSV**; toda mudança de interface entra em `CHANGELOG.md`, README,
caixa de ajuda e `catalog.json` (`tools/build-catalog.py --check` deve passar); cada mudança ganha testes bats no
nível adequado (`CLAUDE.md` · Testing).

**Como ler os códigos.** Os códigos antigos foram mantidos (A1, A2, A3, M1–M4, B1–B4). A letra não é mais a faixa:
A1 passou para **crítica**. Os itens novos são A0, A4, A5, M5–M10, B5 e B6/B7. O pedido A6 virou **B6**, reduzido,
porque o modo meta do Pyrodigal já existe (ver B6). Cada item abaixo diz se a prioridade foi mantida.

| ID | Prioridade | Pendência | Tipo | Depende de |
|---|---|---|---|---|
| [A1](#a1-publicar-pacotes-do-zenodo-nos-formatos-que-o-código-lê) | crítica | Publicar pacotes do Zenodo nos formatos que o código lê | bug | |
| [A0](#a0-memória-mínima-da-classificação-gtdb-tk-por-ani-sem-árvore) | crítica | Memória mínima da classificação GTDB-Tk por ANI (sem árvore) | bug | |
| [A4](#a4-atualizar-a-imagem-do-docker-hub-com-as-versões-novas) | alta | Atualizar a imagem do Docker Hub com as versões novas | manutenção | |
| [A2](#a2-cpus-e-ram-no-cluster-uma-só-fonte-de-verdade) | alta | CPUs e RAM no cluster: uma só fonte de verdade | pedido, usabilidade | A0 (memória), M3 |
| [A5](#a5-busco-opcional-desligado-por-padrão) | alta | BUSCO opcional (desligado por padrão) | pedido, desempenho | |
| [A3](#a3-predição-dos-genes-completos-só-quando-for-usada) | alta | Predição dos genes completos só quando for usada | pedido, desempenho | A5 (mesmo estilo de flag) |
| [M3](#m3-tirar-o-perfil-do-cluster-de-dentro-do-código) | média | Tirar o perfil do cluster de dentro do código | portabilidade | A2, A0 |
| [M9](#m9-separar-os-genomas-por-origem-isolados-mags-e-sags) | média | Separar os genomas por origem: isolados, MAGs e SAGs | pedido, evolução | A1 / B4 (formato) |
| [M5](#m5-segunda-tabela-de-metadados-só-com-os-genomas-finais) | média | Segunda tabela de metadados, só com os genomas finais | pedido, evolução | |
| [M6](#m6-tabela-do-busco-por-genoma-e-por-ortólogo) | média | Tabela do BUSCO por genoma e por ortólogo | pedido, evolução | A5 |
| [M7](#m7-reagrupar-os-filtros-do-search-genomes-filtro-por-biosample) | média | Reagrupar os filtros do `search-genomes` + filtro por BioSample | pedido, usabilidade | M9 |
| [M2](#m2-testar-os-gráficos-em-r-no-ci) | média | Testar os gráficos em R no CI | testes | |
| [M10](#m10-gráficos-e-tabelas-de-cada-etapa-de-curadoria) | média | Gráficos e tabelas de cada etapa de curadoria | pedido, evolução | M2, M9 |
| [M8](#m8-execução-no-cluster-via-imagem-singularity-como-opção-do-run-on-cluster) | média | Execução no cluster via imagem (Singularity) | pedido, portabilidade | A2, M3, A4 |
| [M4](#m4-imagem-do-docker-hub-como-padrão-do-wrapper-e-seção-dockersingularity-no-readme) | média | Imagem do Docker Hub como padrão do wrapper + seção Docker/Singularity | usabilidade | A4, M8 |
| [M1](#m1-criar-os-testes-e2e) | média | Criar os testes e2e | testes | M8 (variante contêiner) |
| [B1](#b1-pipes-para-head-contra-a-convenção-do-projeto) | baixa | Pipes para `head` contra a convenção do projeto | trecho frágil | |
| [B2](#b2-mostrar-na-tabela-o-valor-do-bacdive-usado-em-cada-filtro) | baixa | Mostrar na tabela o valor do BacDive usado em cada filtro | usabilidade | M7 |
| [B6](#b6-pyrodigal-limiar-do-modo-meta-configurável-e-teste-de-genoma-curto) | baixa | Pyrodigal: limiar do modo meta configurável e teste de genoma curto | testes | A3 |
| [B7](#b7-imagem-com-ambiente-único-e-build-mais-leve) | baixa | Imagem com ambiente único e build mais leve | desempenho do build | A4 |
| [B4](#b4-tabela-de-metadados-adicionais-do-biosample) | baixa | Tabela de metadados adicionais do BioSample | pedido, evolução | A1, M9 (formato) |
| [B5](#b5-prokfinder-como-plataforma-de-versionamento-de-bancos-de-genomas) | baixa | Prokfinder como plataforma de versionamento de bancos de genomas | pedido, mudança grande | A1, M5 |
| [B3](#b3-próximos-passos-já-previstos-no-readme) | baixa | Próximos passos já previstos no README | evolução | |

### Ordem sugerida de execução

1. **A1** (destrava o `setup`) e **A0** (jobs sendo mortos): independentes e pequenas.
2. **A4**: imagem atualizada; base de M4, M8 e B7.
3. **A2 + M3**: mesmo trecho de `submit-prokfinder-pbs.sh`. A A0 entra no perfil da M3.
4. **A5**, depois **A3**: mesma flag opcional, módulos vizinhos; **B6** vai junto com a A3 se houver tempo.
5. **M9**, depois **M5**, **M6** (depois da A5) e **M7 + B2**.
6. **M2**, depois **M10**.
7. **M8**, depois de A2, M3 e A4; **M4**; **M1**.
8. **B1**, **B7**, **B4** (coordenando o formato com A1 e M9), **B5**, **B3**.

Pontos que mudam a ordem do arquivo de pendências:

- **Formato da tabela do NCBI (A1, M9, B4).** Hoje `PF_REFDB_FORMAT_NCBI=5`. A M9 (valores novos em `GENOME_TYPE`) e a B4
  (campos novos) precisam subir o formato. Três publicações no Zenodo seriam desperdício. **Decidido (24/11/2026):** fazer a
  M9 junto com a etapa do mapeamento GCA↔GCF e do GTDB formato 5 e publicar **uma vez só** (NCBI formato 6, BacDive 5, GTDB 5);
  a B4 fica para depois, com uma publicação própria.
- **A0 antes da A2.** A A0 precisa de um valor padrão de memória do job maior que o atual (20 gb; ver A0), então ela
  mexe no mesmo trecho da A2. Fazer a A0 com os nomes atuais e deixar a A2 renomear.
- **A6 saiu da fila**: já está implementada (B6).

### Prioridade crítica: impedem a execução hoje

#### A1. Publicar pacotes do Zenodo nos formatos que o código lê

*Tipo: bug.* **Feita em 28/11/2026.** O registro só tinha pacotes NCBI e BacDive no formato 3 (e o GTDB no 4, no `sandbox.zenodo.org`), enquanto o código
lia o NCBI 5, BacDive 5 e GTDB 4, então a instalação padrão (`setup`) de um usuário novo não funcionava; só `--from-source`, que leva horas.

O que foi feito:

1. A mensagem de erro de `pf_install_refdb_package` lista os formatos que o registro oferece (`pf_registry_formats`).
2. Um teste em `tests/cli/static.bats` falha quando o registro não tem um pacote para cada `PF_REFDB_FORMAT_<DB>`.
3. Os pacotes foram gerados no cluster com os formatos novos (NCBI 6 com a M9, BacDive 5, GTDB 5 com a etapa de mapeamento GCA↔GCF), publicados no
   **zenodo.org** (versão 2026.11, registro 24636571) e o `refdb-zenodo.tsv` aponta para eles (HOST, RECORD, arquivos e MD5).
4. Conferido com um `setup` real num refdb vazio, que baixou os três pacotes, instalou e normalizou os TaxIDs, e uma busca (`--gtdb-taxon g__Thermus AND --temp-growth 45:`
   deu 142 genomas).

#### A0. Memória mínima da classificação GTDB-Tk por ANI (sem árvore)

*Tipo: bug.* **Concordo com a prioridade crítica.** O job foi morto na classificação por ANI:
`PBS: job killed: mem 22984912kb exceeded limit 18874368kb`. O limite era de 18 GB e o job usava pelo menos
**21,9 GiB** (22 984 912 kB) quando o PBS o matou, então o pico real pode ser maior.

**O que o código faz hoje (conferido):**

- Há um mínimo para o CheckM2, `PF_CHECKM2_MIN_MEMORY_GB=18`, mas ele **não é um erro**: abaixo dele o CheckM2 roda com
  `--lowmem`. Na submissão, só há um aviso. *(fonte: `lib/common.sh:468-470`; `modules/submit-prokfinder-pbs.sh:203-204`)*
- Para a árvore do GTDB-Tk, o `run-on-cluster` só **avisa** quando a fila não é `high_mem` ou a RAM é menor que
  200 GB; não é um mínimo imposto. *(fonte: `modules/submit-prokfinder-pbs.sh:228`)* Dentro do módulo, abaixo de 200 GB
  o pplacer usa disco (`--scratch_dir`). *(fonte: `modules/assign-taxonomy-gtdb.sh:72, 316-319`)*
- Para o `gtdbtk ani_rep` não existe mínimo nem alternativa de baixa memória. *(fonte: `modules/assign-taxonomy-gtdb.sh:218-238`)*
- Os mínimos do job são 4 GB (busca) e 8 GB (`download-wf`), e o **padrão do job é `20gb`**.
  *(fonte: `modules/submit-prokfinder-pbs.sh:24-40`)*

**Decidido (24/11/2026): mínimo de 23 GB.** O pedido era 24 GB, mas a fila `roteamento` aceita no máximo 24024 MB
(23,46 GiB), e 24 gb (24576 MB) obrigaria a usar `high_mem`. Com **23 gb (23552 MB)** o job continua na `roteamento`.
Conferido no cluster (24/11/2026): os nós comuns têm 24644480 kb (23,5 GiB) e o limite das filas é 24024 MB, então `23gb`
(24117248 kb) cabe. A margem sobre os 21,9 GiB medidos é pequena (cerca de 1,1 GiB, 5%); ver o último ponto abaixo. A exigência vale com ou sem
`--use-gtdbtk-tree`, porque o `ani_rep` roda antes da árvore. Ela é um erro na submissão (antes do `qsub`) e na execução
local (com base em `--memory`).

Pontos que o arquivo de pendências não trazia:

- **O padrão do job (20 gb) fica abaixo do mínimo novo.** Com um erro de submissão, `run-on-cluster ... download-wf` sem
  `--mem` deixaria de funcionar. O padrão de memória do job para `download-wf` precisa subir para pelo menos 23 gb
  (e o perfil da M3 deve guardar os dois valores). Hoje o erro apenas diz para usar `--mem 23gb`.
- **Erro ou aviso?** Sem alternativa de baixa memória (ao contrário do CheckM2), um aviso só adia a morte do job.
  Proposta: erro na submissão e, na execução local, erro **só quando o `ani_rep` for realmente rodar** (o módulo sabe
  quantos genomas precisam dele, `N_ANI_RUN`; se todos os genomas estão nas tabelas do GTDB, o ANI não roda e a
  exigência não se aplica). A submissão não sabe disso e deve ser conservadora.
- **O número vem de uma única medida**, de um job morto (o pico real é maior que 21,9 GiB). Medir o pico com `qstat -f` (`resources_used.mem`) num job
  com margem antes de fixar o número; se o pico passar de 23 GB, o mínimo sobe e deixa de caber na `roteamento`. A memória do `ani_rep` pode crescer com as CPUs e com o número de genomas.

Próximos passos: constante ao lado de `PF_CHECKM2_MIN_MEMORY_GB` (em `lib/common.sh`), verificação em
`submit-prokfinder-pbs.sh` (mesmo lugar das existentes) e em `assign-taxonomy-gtdb.sh` (antes do `ani_rep`), padrão do
job elevado, e testes `--dry-run` (job com 20 gb e `download-wf` → erro; com 23 gb → passa; `search-genomes` não é afetado).
Fazer junto com a A2 e a M3 se elas vierem antes.

### Prioridade alta: corrigir antes do próximo uso real

#### A4. Atualizar a imagem do Docker Hub com as versões novas

**Feita em 29/11/2026.** Versões fixas em `docker/env-*.yml`, lockfiles em `docker/lock/` (`docker/make-lockfiles.sh`),
tags `sha-<commit>` em todo push e `latest` só em release. Imagem: 11,2 GB. **CheckM2 real conferido no cluster:** com o
TensorFlow que o solver escolheu (2.18.0) a imagem dá `Illegal instruction` no c12 (sem AVX); com `tensorflow=2.17.0`, o
mesmo do módulo do cluster, roda e dá os mesmos valores do módulo nos 6 genomas de teste (imagem `sha-6730b3d`, `.sif` de
2,4 GB em `~/dados/singularity-images/`). Dentro do contêiner o `CHECKM2DB` precisa do bind da pasta do banco
(`-B /data/db`; só `-B /storage1` não basta). O texto a seguir é a análise original.

*Tipo: manutenção.* **Concordo com "alta"**: não bloqueia ninguém hoje, mas é a base de M4, M8 e B7.
As versões foram atualizadas no computador pessoal e instaladas no cluster, mas a imagem e os `docker/env-*.yml`
continuam com as antigas.

**O que o código fixa hoje (conferido):**

| Programa | `docker/env-*.yml` | CI (`tests.yml`) | Instalado no computador do mantenedor (24/11/2026) |
|---|---|---|---|
| seqkit | `seqkit=2` (sem fixar a menor) | 2.12 | 2.14.0 |
| skDER / CiDDER | `skder>=1.3.7` | não instala (programa de mentira) | 1.3.9 |
| CheckM2 | `checkm2=1.1` | não instala | 1.1.0 (**igual**) |
| GTDB-Tk | `gtdbtk=2.7` | não instala | 2.8.0 |
| BUSCO | `busco=6` | não instala | 6.1.0 |
| Pyrodigal | `pyrodigal=3` | 3.7.1 | 3.7.1 |
| `datasets` | `ncbi-datasets-cli` (livre) | `=18` | 18.41.1 |

Próximos passos:

1. Fixar versões completas nos `docker/env-*.yml` (hoje `seqkit=2` e `ncbi-datasets-cli` flutuam, então a imagem muda
   a cada build). O CI só fixa seqkit e Pyrodigal, porque as tabelas esperadas dependem deles; **o CI não usa CheckM2,
   GTDB-Tk nem skDER reais**, então não precisa mudar além do seqkit, se for desejado.
2. Atualizar a tabela de versões da seção 2.2 desta documentação e o `catalog.json` se ele listar versões.
3. **Tag de versão fixa:** o workflow só publica `latest` em todo push (`main`, `master`, `docker`) e a tag da versão
   **apenas em release publicada** (`docker-publish.yml`). Para publicar uma tag fixa sem criar release, é preciso uma
   entrada manual no `workflow_dispatch` ou uma tag derivada do commit/versão.
4. **GTDB-Tk e o banco:** registrar na documentação qual release do GTDB a versão 2.8.0 aceita. Não consegui confirmar
   isso só pelo código **[a confirmar no pacote de referência do cluster]**.
5. **Atenção, caches.** Os caches do CheckM2 e do GTDB-Tk são por acesso e data do arquivo, **sem a versão da ferramenta
   nem do banco** (só o cache dos genes registra parâmetros, `PARAMS`). Depois de trocar a versão, uma nova execução
   reaproveita resultados da versão antiga sem aviso. Ver B5 (reaproveitamento seguro); até lá, o usuário precisa saber
   disso (`--force-curation`) ao atualizar as ferramentas.

#### A2. CPUs e RAM no cluster: uma só fonte de verdade

**Feita em 05/12/2026** (junto da M3). Decisões do mantenedor: nomes antigos viram erro que indica o novo, sem apelidos e sem `-p`; `--cluster-profile` escolhe o perfil; os mínimos de RAM dos programas ficam no código; dentro do job só se repassam valores exatos (RAM em GB inteiros, arredondada para baixo). O texto abaixo é o plano original.

*Tipo: pedido, usabilidade.* **Prioridade mantida (alta).**

**Problema relatado:** o número de CPUs e de RAM informado no comando difere do que o job usa quando a execução é no
cluster.

**O que o código faz hoje (todas as linhas conferidas em 24/11/2026):**

- Fora do cluster valem `-p/--threads` (padrão 4) e `--memory` (padrão: RAM total do computador, lida de
  `/proc/meminfo`). *(fonte: `main-prokfinder.sh:320-321, 932-939`; `lib/common.sh` · `pf_system_memory_gb`)*
- No cluster, o job reserva `--cpus` (20) e `--mem` (20gb). Só quando `-p` e `--memory` não são dados o módulo de
  submissão os preenche com os valores do job. Se o usuário der valores menores, os programas usam menos do que o job
  reservou, sem aviso; se der maiores, a submissão para. *(fonte: `modules/submit-prokfinder-pbs.sh:214-227`)*
- A RAM repassada é `MEM_MB / 1024`, arredondada para baixo: `--mem 20000mb` vira `--memory 19gb`.
  *(fonte: `modules/submit-prokfinder-pbs.sh:224`)*
- Dentro do job, o controlador limita `-p` pela variável `NCPUS`; não há limite equivalente para a RAM. O script usa
  a sintaxe Torque (`#PBS -l nodes=1:ppn=…`, linha 250), e não está claro se o Torque do cluster define `NCPUS`; se
  não definir, essa verificação nunca roda e o log mostra "? CPUs" **[a confirmar no cluster: `env | grep -i -E 'NCPUS|PBS_'`
  dentro de um job]**. *(fonte: `main-prokfinder.sh:941-944, 1124`)*
- Os nomes confundem: `--memory` (global) e `--mem` (job); `-p/--threads` (global) e `--cpus` (job).

**Comportamento desejado:**

- **Sem `run-on-cluster`:** valem as opções globais, renomeadas para `--cpus` e `--memory`.
- **Com `run-on-cluster`:** valem só as opções do job, renomeadas para `--job-cpus`, `--job-memory`, `--job-queue` e
  `--job-walltime`. As globais `--cpus` e `--memory` são sempre ignoradas, mesmo que nenhuma `--job-*` seja dada:
  nesse caso valem os padrões do cluster (CPUs, RAM, fila), que sobrescrevem as globais.

**Risco que o arquivo de pendências não apontava:** `--cpus` hoje é uma opção **do job**, e passaria a ser a opção
**global**, com outro sentido. Um comando antigo `run-on-cluster --cpus 8 …` seria aceito e o `8` ignorado, sem erro.
Por isso os nomes antigos precisam de erro com a indicação do nome novo, pelo menos por uma versão (o que contraria a
ideia de não manter apelidos só para o `--cpus`; a decisão do mantenedor deve cobrir este caso).

Próximos passos:

1. Renomear em `main-prokfinder.sh`: `GLOBAL_VALUES` (linha 286) e `CLUSTER_VALUES` (linha 301), o `case` das linhas
   527-528 e as caixas de `help_global_options` e `help_cluster`.
2. Em `modules/submit-prokfinder-pbs.sh`, ler `--job-*` (linhas 85-110) e, em vez do bloco das linhas 214-227, sempre
   remover `--cpus`/`--memory` dos argumentos do job e acrescentar os valores do job. Um aviso deve dizer que os
   valores globais dados foram ignorados e quais valores valem.
3. Repassar a RAM sem perda (em MB, ou arredondando só ao converter) e verificar dentro do job também a RAM. Para as
   CPUs, ler `PBS_NUM_PPN`/`PBS_NP` além de `NCPUS` depois de confirmar qual variável o cluster define.
4. Decidir o destino de `-p` (hoje `-p/--threads`) e se os nomes antigos param com uma mensagem que indica o nome
   novo. A convenção "uma flag = um critério" sugere não manter apelidos **[decisão do mantenedor]**, com a exceção
   do risco acima.
5. Testes em `tests/cli/run-on-cluster.bats` com `--dry-run`: o `.pbs` e a linha de comando do job devem ter os
   valores do job com e sem `--job-*`, e com `--cpus`/`--memory` globais dados (que devem ser ignorados). Atualizar
   `tests/cli/main.bats` para os nomes novos.
6. Como muda a interface, registrar em `CHANGELOG.md` (Changed), atualizar README e `catalog.json`
   (`tools/build-catalog.py`).

#### A5. BUSCO opcional (desligado por padrão)

**Feita em 05/12/2026:** a flag é `--run-busco` (nome mais simples que o `--include-busco` previsto); `--skip-busco` foi removida e dá erro que aponta a flag nova; o módulo `evaluate-genome-completeness.sh` mantém o `--skip-busco` interno; sem a flag o `run-on-cluster` também não carrega o módulo `busco`. O texto abaixo é o plano original.

*Tipo: pedido, desempenho.* **Concordo com "alta"**: é uma mudança pequena e a que mais reduz o tempo do `download-wf`.
O BUSCO demora muito e seus resultados não são essenciais; ele já **não é um filtro** (`QC_STATUS` usa só o CheckM2).

**Hoje (conferido):** o BUSCO roda por padrão e é desligado com `--skip-busco`
(`main-prokfinder.sh:201, 296, 336, 573, 1766`). A opção também entra na verificação de dependências
(`main-prokfinder.sh:746, 1240, 1587`), no passo que decide se as linhagens do BUSCO são baixadas (`:1626`) e no
registro dos parâmetros (`parameters.tsv`, `:1670`). O módulo já aceita pular o BUSCO e a tabela final recebe
`skip_busco` (`modules/evaluate-genome-completeness.sh:91, 268`).

**Desejado:** inverter o padrão: o BUSCO só roda com uma flag do `download-wf`, por exemplo `--include-busco`, no mesmo
estilo de `--include-complete-gene-prediction` (A3).

Próximos passos:

1. Criar a flag e decidir o destino de `--skip-busco`: erro com mensagem que indica a flag nova (mesma decisão de
   apelidos da A2). Manter `SKIP_BUSCO` como variável interna evita mexer no módulo.
2. Sem BUSCO, as colunas dele ficam `NULL`, sem mudar o formato das tabelas **[conferir que o awk final grava `NULL` e
   não vazio quando `skip_busco=1`]**.
3. Dependências: `busco` e as linhagens em `<refdb>/BUSCO` só são exigidos com a flag (já é assim com `--skip-busco`).
4. O `parameters.tsv` passa a registrar `--include-busco`. Os testes de re-execução, que contam as chamadas do `busco`
   de mentira em `$PF_FAKE_LOG`, e `tests/expected/` mudam; refazer com `--update-expected`.
5. CHANGELOG (**Changed**, porque muda o padrão e o resultado de quem não passa flag), README e catálogo.

Observação: com o padrão invertido, a M6 (tabela por ortólogo) só existe com a flag.

#### A3. Predição dos genes completos só quando for usada

**Feita em 09/12/2026**, com duas decisões do mantenedor: a flag é `--predict-complete-genes` e a pasta é `GENOME-GENES/ONLY-COMPLETE-GENES/`, escrita por **filtragem** dos genes `partial=00` da predição normal (sem segunda execução do Pyrodigal; na comparação em 3 genomas de *Thermus* o conjunto foi igual ao do `-c` em 2 deles e diferiu num início de gene no terceiro). `PREDICTED_COMPLETE_GENES` passa a ser sempre preenchida. O texto abaixo é o plano original.

*Tipo: pedido, desempenho.* **Prioridade mantida (alta).**

**Hoje:** a etapa 5 sempre faz uma segunda predição com pontas fechadas (`-c`) e grava
`GENOME-GENES/COMPLETE-GENES/<ACESSO>.faa`, com qualquer desreplicador. Isso dobra o tempo de predição mesmo com
skDER, que não usa esses arquivos. Foi uma escolha da versão 0.5.0, para servir também de marca de qualidade.
Conferi que **só o CiDDER lê** `COMPLETE-GENES/` (`dereplicate-genomes.sh:140-152`); nenhum outro módulo, nem a
exportação, depende dele.
*(fonte: `modules/predict-genes-pyrodigal.sh:143-172`; `CHANGELOG.md` · 0.5.0)*

**Desejado:** fazer a segunda predição só em dois casos: quando o usuário der `--include-complete-gene-prediction`,
ou quando `--derep-method cidder`.

Próximos passos:

1. Criar a opção `--include-complete-gene-prediction` em `download-wf`, numa nova caixa "Gene prediction (Pyrodigal)"
   de `help_download`.
2. Em `main-prokfinder.sh:1751`, passar ao módulo uma flag nova (ex.: `--complete-genes`) quando a opção for dada ou
   quando `DEREP_METHOD == cidder`.
3. Em `predict-genes-pyrodigal.sh`, rodar o bloco 4 só com essa flag. Sem ela, a coluna `PREDICTED_COMPLETE_GENES`
   fica `NULL`, para que o formato de `gene-prediction.tsv` não mude.
4. Conferir a troca de método numa re-execução: o bloco atual já prediz os genomas sem
   `COMPLETE-GENES/<ACESSO>.faa` (linha 149), então trocar `skder` por `cidder` numa nova execução deve gerar os
   arquivos que faltam. O CiDDER cai para "all-genes" quando falta algum arquivo.
   *(fonte: `modules/dereplicate-genomes.sh:138-155`)*
5. Testes em `tests/module/download-wf.bats`: sem a opção e com skDER, `COMPLETE-GENES/` vazio; com cidder ou com a
   opção, preenchido. Atualizar `tests/expected/` com `--update-expected`. Atualizar CHANGELOG, README e catálogo.
6. Registrar no CHANGELOG que a "marca de qualidade" da 0.5.0 deixa de existir por padrão.

O arquivo de pendências pedia fazer junto com a A6; como a A6 já existe (B6), o que sobra para fazer junto é só o
teste com genoma curto, que também passa pelo bloco 4.

### Prioridade média: novos recursos, robustez e testes

#### M3. Tirar o perfil do cluster de dentro do código

**Feita em 05/12/2026** (junto da A2): `cluster-profile.tsv` (filas, limites, padrões, módulos, módulo do Singularity para a M8) e a opção `run-on-cluster --cluster-profile`. Os mínimos de memória por etapa **ficaram em `lib/common.sh`** (são dos programas, valem fora do cluster). O texto abaixo é o plano original.

*Tipo: portabilidade.* **Prioridade mantida (média).** Filas (`roteamento`, `qtime`, `high_mem`), limites (24024 MB,
25 GB, 512 GB, 72 h), padrões de CPU e RAM e nomes dos módulos de ambiente estão fixos em `submit-prokfinder-pbs.sh`.
Outro laboratório ou uma mudança no cluster da UFV exige editar o código.
*(fonte: `modules/submit-prokfinder-pbs.sh:24-40, 145-162`)*

Próximo passo: mover esses valores para um arquivo versionado (ex.: `cluster-profile.tsv`, no mesmo estilo de
`refdb-zenodo.tsv`) lido pelo módulo. Fazer junto com a [A2](#a2-cpus-e-ram-no-cluster-uma-só-fonte-de-verdade), que
mexe no mesmo trecho. O perfil deve incluir:

- os mínimos de memória por etapa (CheckM2, ANI da [A0](#a0-memória-mínima-da-classificação-gtdb-tk-por-ani-sem-árvore),
  árvore do GTDB-Tk) e o padrão de memória do `download-wf`;
- o módulo do Singularity e o nome do programa (`singularity` ou `apptainer`), para a M8.

#### M9. Separar os genomas por origem: isolados, MAGs e SAGs

*Tipo: pedido, evolução.* **Feita em 24/11/2026 (código e testes; a publicação do pacote do NCBI formato 6 está pendente, ver A1).**
Muda valores da tabela de referência e acrescenta uma coluna, então subiu `PF_REFDB_FORMAT_NCBI` para 6, na mesma mudança de
formato do GTDB formato 5.

**Dois eixos, derivados da coluna `ASSEMBLY_NOTES` (`assminfo-notes`) em `modules/download-reference-db-ncbi.sh`:**

| Coluna | Valores | Regra |
|---|---|---|
| `GENOME_TYPE` | `sag`, `mag`, `isolate_genome` | como o genoma foi obtido; **a origem mais específica vence**: "derived from single cell" → `sag`; senão "derived from metagenome" → `mag`; senão `isolate_genome` |
| `GENOME_ORIGIN` | `environmental`, `unclassified`, `isolate` | de onde vem o organismo: "derived from metagenome" → `environmental` (um `mag`, ou um `sag` de amostra ambiental); "derived from single cell" sem a nota de metagenoma → `unclassified`; nenhuma das duas → `isolate` |

Os filtros `-g/--genome-type` e `--genome-origin` aceitam vários valores separados por vírgula (`SELECTED_BY_<FLAG>` e a coluna
`<FLAG>_MATCH`, como em `--assembly-level`).

**Por que `sag` vence `mag`.** No banco local (GenBank, 24/11/2026), 12 genomas de Bacteria têm as duas notas e são SAGs de
verdade: 10 *Prochlorococcus* do Pacífico, um TM7 isolado em chip microfluídico, um simbionte de protista de cupim e
*Ca.* Thiomargarita nelsonii. O NCBI marca "derived from metagenome" porque a amostra é ambiental, e "derived from single
cell" porque o genoma é de uma célula. A origem de um SAG é uma célula, o que liga o genoma a um indivíduo (um MAG pode misturar
subpopulações; Kashtan et al. 2014); a qualidade (contaminação e quimeras de MDA) continua sendo medida pelo CheckM2.

Contagens no banco local (GenBank), pelo mesmo critério de texto do código:

| Domínio | `isolate` | `environmental` (MAG + 12 SAGs com as duas notas) | `unclassified` (SAG sem a nota de metagenoma) |
|---|---|---|---|
| Bacteria | 2 537 550 | 773 735 | 15 693 |
| Archaea | 2 911 | 42 288 | 2 685 |

**Limites.** As notas do NCBI não distinguem um SAG de um isolado em cultura de um SAG de amostra ambiental sem a nota de
metagenoma: esses ficam `unclassified` até a B4 trazer os atributos da BioSample (`sample_type`, `culture_collection`).
Também não distinguem um SAG puro de um híbrido SAG + metagenoma (ambos são `sag`). `isolate` inclui genomas ambientais cujas
notas não têm nenhuma das duas marcas.

**Consequências:** os valores de `GENOME_TYPE` de cerca de 18 mil genomas mudam (15 705 passam a `sag`, 12 deles vindos de
`mag`) e `GENOME_ORIGIN` é uma coluna nova (na posição seguinte a `GENOME_TYPE`; as colunas do par GCA/GCF vêm depois). Quem tem o
banco no formato 5 reconstrói as tabelas dos relatórios já baixados com `setup` (nada é baixado de novo).

#### M5. Segunda tabela de metadados, só com os genomas finais

*Tipo: pedido, evolução.* **Prioridade mantida (média).** Hoje `GENOME-METADATA/genome-metadata.tsv` acumula todos os
genomas desde a seleção (`main-prokfinder.sh:1095-1096`).

**Já existe algo parecido:** a exportação (etapa 11) escreve `GENOME-DATABASE/genome-database-metadata.tsv` com as
colunas da tabela completa, sem os caminhos absolutos, só para os genomas exportados.
*(fonte: `modules/export-genome-database.sh:21, 202-205`)* Antes de criar um arquivo novo, decidir se a M5 é essa mesma
tabela escrita também em `GENOME-METADATA/` (e a partir de quando), ou se ela cobre o caso em que a exportação não rodou.

**Desejado:** um TSV só com os genomas que passaram pela **última etapa de curadoria realizada**, com as mesmas colunas.

Próximos passos:

1. Definir "última etapa realizada". Os conjuntos já são calculados por `accessions_where` em `main-prokfinder.sh`
   (`QC_STATUS == PASSED`, classificados no GTDB, `REPRESENTATIVE_GENOME == yes` depois da desreplicação;
   linhas 1773, 1789, 1817-1820). O `selection-funnel.tsv` é escrito pelo resumo (`summarize-final-results.sh:115`) a partir
   da própria tabela de metadados, e não é um *checkpoint*; usar a mesma condição do funil, para que a lista e o funil
   nunca divirjam, inclusive quando o usuário para no meio ou pula etapas.
2. Nome sugerido: `GENOME-METADATA/final-genomes-metadata.tsv`. Reescrever a cada re-execução.
3. Testes no *fixture* (com e sem desreplicação, com etapa pulada).

#### M6. Tabela do BUSCO por genoma e por ortólogo

*Tipo: pedido, evolução.* **Concordo com "média"**; depende da A5 (só gerar com a flag do BUSCO).

**O que o BUSCO fornece e o que o código lê hoje:**

- O `full_table.tsv` de cada genoma traz uma linha por ortólogo, com `Status` (`Complete`, `Duplicated`, `Fragmented`,
  `Missing`). Um ortólogo `Duplicated` aparece em várias linhas, uma por cópia **[a confirmar na versão fixada,
  BUSCO 6.1.0: colunas e como o modo de proteínas grava coordenadas]**. Por genoma, cada ortólogo tem **um único
  status**; a contagem que faz sentido é o número de cópias. Isso confirma a estrutura sugerida.
- **O módulo hoje só lê os `short_summary.specific.*.txt`** (contagens C, S, D, F, M por genoma), e guarda só essas
  contagens em `busco-cache.tsv`. A pasta de trabalho do BUSCO é temporária. *(fonte:
  `modules/evaluate-genome-completeness.sh:123, 241-260`)* Os resultados já em cache **não têm** o `full_table.tsv`:
  a tabela por ortólogo só existe para genomas rodados depois da mudança, ou exige rodar o BUSCO de novo para os que
  já estão no cache.

**Estrutura (TSV):**

- Tabela longa `ACCESSION  BUSCO_LINEAGE  BUSCO_ID  STATUS  N_COPIES  GENE_IDS`. Fica uma linha por genoma × ortólogo,
  com status e cópias no lugar de quatro colunas de contagem quase sempre zeradas (`Fragmented` e `Missing` têm
  `N_COPIES` 0 ou 1 conforme o BUSCO; `Missing` tem `GENE_IDS = NULL`).
- **Matriz larga de presença** (não opcional, é a base dos *heatmaps*): uma linha por genoma, uma coluna por `BUSCO_ID`
  da linhagem, em ordem fixa (a do arquivo da linhagem), células `C`, `D`, `F`, `M`; todas as colunas presentes mesmo
  que o ortólogo seja `M` em todos os genomas. Gerada **a partir da tabela longa**, para as duas nunca divergirem.
  Uma matriz por linhagem. Avaliar uma segunda matriz com o número de cópias **[decisão do mantenedor]**.
- O resumo por genoma (C, S, D, F, M) **já está nos metadados** (`BUSCO_COMPLETE`, `_SINGLE`, `_DUPLICATED`,
  `_FRAGMENTED`, `_MISSING`); nada a acrescentar.

**Atenção ao tamanho:** a tabela longa tem genomas × ortólogos linhas (dezenas de milhões para 10⁵ genomas).
Considerar gravá-la comprimida (`.tsv.gz`), mantendo a matriz como saída principal, e guardar o resultado por genoma
num cache próprio (um arquivo por genoma, pela regra de re-execução do projeto).

Próximos passos: ler `full_table.tsv` no mesmo `find` que hoje lê o `short_summary`; cache por genoma; escrever as
tabelas em `GENOME-METADATA/` ou `STATISTICS/TABLES/`; teste no *fixture* com o `busco` de mentira (que precisa gravar
um `full_table.tsv`, no formato real).

#### M7. Reagrupar os filtros do `search-genomes` + filtro por BioSample

*Tipo: pedido, usabilidade.* **Concordo com "média".** Depende da M9 só para o valor `sag` do filtro de tipo de genoma.

**Hoje (conferido em `help_search`):** a ajuda tem quatro caixas: "NCBI filters", "BacDive filters", "GTDB filters" e
"Options". As caixas atuais não coincidem com os quatro grupos pedidos.

| Grupo pedido | Filtros de hoje que entram |
|---|---|
| Taxonômico | `--gtdb-taxon`, `--gtdb-taxon-file`, `-t`, `-f`, `--ncbi-taxon`, `-N` |
| Genoma | `-g/--genome-type`, `-G/--gc`, `--genome-size`, `--assembly-level` |
| Amostra | `-i/--isolation-source`, `-I`; **novo:** BioSample |
| Fenótipo | `-T`, `--temp-growth`, `-P`, `--ph-growth`, `-S`, `--salt-growth`, `-O`, `-M`, `--gram-stain`, `--motility`, `--spore-formation`, `--energy-source`, `--electron-donor`, `--carbon-source` |
| **Não se encaixam** | `-a/--accession`, `-A/--accession-file` (selecionam genomas pelo identificador). Opções: `-s`, `--force-*` |

Proposta: uma quinta caixa curta "Genome identifiers" para `-a` e `-A`, ou incluí-los em "Genoma". O grupo "Fenótipo"
vem todo do BacDive, então a caixa pode manter a nota "(phenotype of the species: the mean of its strains)".

O filtro de BioSample usa `ASSEMBLY_BIOSAMPLE_ACCESSION`, que **já existe** na tabela da busca (conferi o cabeçalho
real e `download-reference-db-ncbi.sh:99`, campo `assminfo-biosample-accession`), então **não muda o formato da
tabela**. Ele deve aceitar lista de códigos na linha de comando (separados por vírgula, como os outros) e arquivo
(`--biosample-file`, um código por linha, como `-A`). Nomes sugeridos: `--biosample` e `--biosample-file`; conferir que não
conflitam com as opções curtas existentes.

Próximos passos: (1) reagrupar só a ajuda, o README e o catálogo (o *parser* não depende das caixas;
`tools/build-catalog.py` lê as linhas de cada caixa, então conferir que ele aceita nomes de caixa novos); (2) acrescentar
o filtro de BioSample e seus testes (`tests/cli` e `tests/module/search-genomes.bats`, com AND/OR); (3) CHANGELOG, README
e catálogo. Fazer junto com a [B2](#b2-mostrar-na-tabela-o-valor-do-bacdive-usado-em-cada-filtro) (grupo Fenótipo).

#### M2. Testar os gráficos em R no CI

*Tipo: testes.* **Prioridade mantida (média)**; pré-requisito da M10. O CI não instala R, então `plot-statistics.R`
nunca roda nos testes e um erro nele só aparece numa execução real. A conferência confirma: o ambiente do CI
(`tests.yml:30`) não tem `r-base`, que só está em `docker/env-prokfinder.yml`.
*(fonte: `.github/workflows/tests.yml`, comentário "without R, no graph is drawn")*

Próximo passo: acrescentar `r-base` ao ambiente do CI e um teste que confira que `STATISTICS/GRAPHS/` não fica vazio
no *fixture* de `download-wf`. O script hoje desenha três arquivos (`selection-funnel`, `quality-metrics` e
`genomes-per-gtdb-<rank>`, `plot-statistics.R:20-76`), usando só R base.

#### M10. Gráficos e tabelas de cada etapa de curadoria

*Tipo: pedido, evolução.* **Concordo com "média"**, mas é o maior item novo e convém entregá-lo em três partes.
Depende da M2 (R no CI) e da M9 (itens 1 e 2).

**Objetivo:** mostrar o efeito de cada etapa do `download-wf` sobre os genomas, com tabelas TSV e gráficos em R, junto
com o `plot-statistics.R`. Toda tabela que alimenta um gráfico também é gravada em TSV, e as linhas de filtro usam os
valores realmente passados na execução.

**Conferências que mudam o escopo:**

- **O histograma de variação "que já existe" não está no código atual.** O `plot-statistics.R` só faz os três gráficos
  da M2. O módulo de contigs grava o número de contigs antes e depois por genoma (`filter-low-quality-contigs-from-genomes.sh:110-132`),
  mas não há gráfico de variação de tamanho, GC, contigs e N50; o item 1 é novo, não uma divisão do existente.
- **Pastas.** Hoje as tabelas ficam em `STATISTICS/TABLES/` e os gráficos em `STATISTICS/GRAPHS/`
  (`summarize-final-results.sh:63-64`), sem pasta por etapa. A sugestão `STATISTICS/<etapa>/` muda caminhos que a
  documentação e os testes já usam. Proposta: manter `TABLES/` e `GRAPHS/` e criar subpastas por etapa dentro delas.
- **Taxonomia NCBI × GTDB (item 6).** Os resultados do Prokfinder usam **só a taxonomia do GTDB**; do NCBI o código
  guarda o TaxID normalizado (só até a espécie) e o nome do organismo, **não a linhagem por nível**. Comparar nível a nível
  exige ler a linhagem do NCBI do taxdump (`<refdb>/NCBI/TAXDUMP`, que o `setup` já baixa). Isso estende a regra do
  `CLAUDE.md` ("NCBI só filtra e liga o BacDive") e precisa de decisão do mantenedor. Também falta definir se
  `Bacillus_A` (GTDB) × `Bacillus` (NCBI) conta como mudança **[decisão do mantenedor]**.
- **CheckM2 na tabela de variação (item 2).** O CheckM2 roda depois da remoção de contigs; a tabela completa só existe
  ao fim da etapa 6, como o arquivo de pendências já previa.
- O CheckM v1 do NCBI (item 5) já está na tabela de referência (`CHECKM_COMPLETENESS`, `CHECKM_CONTAMINATION`).

**Entrega sugerida:** (a) as **tabelas** TSV de todas as etapas, sem R, testáveis no CI desde já; (b) os **gráficos** de
contigs, estrutura, CheckM2, CheckM2 − CheckM v1 e desreplicação (depois da M2 e da M9); (c) a **comparação
taxonômica** (item 6), depois da decisão acima. Cada gráfico só é gerado se a etapa correspondente rodou (por exemplo,
nada de CheckM2 com a etapa pulada). Testes que confiram as tabelas no *fixture* (formato e contagens) e, com R no CI,
que os gráficos são criados.

Os itens do pedido original (mantidos):

- **Remoção de contigs curtos:** (1) variação de tamanho, GC, contigs e N50 antes × depois, separada por tipo de
  genoma (M9); (2) tabela de variação com genoma, espécie, tipo e a variação nos quatro parâmetros, mais completude e
  contaminação do CheckM2.
- **Qualidade estrutural:** (3) histogramas de contigs, bases N e N50 recalculados, com a linha de `--max-contigs`,
  `--max-n-bases` e `--min-n50`.
- **Qualidade biológica:** (4) histogramas de completude e contaminação do CheckM2, com a linha de `--min-completeness` e
  `--max-contamination`; (5) histograma da diferença CheckM2 − CheckM v1, informando quantos genomas não tinham CheckM
  no NCBI.
- **Taxonomia:** (6) por nível (domínio a espécie), número de genomas cuja classificação mudou entre NCBI e GTDB e número de
  genomas sem classificação no NCBI naquele nível e classificados pelo GTDB.
- **Desreplicação:** (7) número de espécies por faixa de genomas por espécie (1, 2–10, 11–100, > 100), antes e depois,
  com a tabela.

#### M8. Execução no cluster via imagem (Singularity), como opção do `run-on-cluster`

*Tipo: pedido, portabilidade.* **Concordo com "média".** O cluster não permite Docker (exige root), mas tem
`singularity/3.8.7` via `module load`, que roda a imagem do Docker Hub convertida para `.sif`
(`singularity pull prokfinder.sif docker://jprocha2005/prokfinder:<tag>`, já testado manualmente). O padrão continua
sendo `module load`. O contêiner serve para quando faltarem módulos ou versões, para outros usuários ou clusters e
para reprodutibilidade.

**Conferido no código:**

- `main-prokfinder.sh` **está no `PATH` da imagem** (`ENV PATH=/opt/prokfinder:/opt/conda/bin:…`, `docker/Dockerfile:52`).
  Mas o `ENTRYPOINT` (`:55`) não vale com `singularity exec`; o comando precisa chamar `main-prokfinder.sh` explicitamente,
  como o desenho já prevê. Conferir no teste que o `PATH` da imagem sobrevive ao `--cleanenv`.
- `run_in_own_env` (`lib/common.sh:426-430`) usa o diretório de `command -v <programa>`. Dentro da imagem, `checkm2`,
  `busco` e `gtdbtk` são *wrappers* em `/usr/local/bin` que já colocam o ambiente certo no `PATH`; funciona sem mudar.
- A lista de montagens (*binds*) está no wrapper `docker/prokfinder-docker.sh` (pasta atual, `--refdb-dir` ou
  `~/prokfinder-refdb`, `-o`, pastas de `CHECKM2DB` e `GTDBTK_DATA_PATH`), não em `lib/common.sh`; extraí-la para uma função
  compartilhada é trabalho novo.
- Nem `singularity` nem `apptainer` existem no computador do mantenedor: os testes têm de mockar `module`, `singularity` e
  `qsub`.

**Desejado:**

- Opção do `run-on-cluster`, por exemplo `--container [<arquivo.sif>]`. Se o `.sif` não existir, fazer o `singularity pull`
  **na submissão** (nó de login, com internet), com tag fixa e com `SINGULARITY_CACHEDIR`/`SINGULARITY_TMPDIR` numa pasta
  configurável, fora de `$HOME` e `/tmp`. O módulo do Singularity deve ser configurável (padrão `singularity/3.8.7`), com
  detecção de `apptainer` ou `singularity`.
- No job: carregar os módulos das ferramentas **só para capturar** `CHECKM2DB` e `GTDBTK_DATA_PATH` (valores exportados
  ou passados por opção têm prioridade), rodar `module purge`, carregar o Singularity e executar
  `singularity exec --cleanenv --env CHECKM2DB=…,GTDBTK_DATA_PATH=… --bind <…> <sif> main-prokfinder.sh …`. Os binds são os
  mesmos do wrapper Docker, nos mesmos caminhos.
- No modo contêiner, o `check_program` exige no host só o Singularity e o `.sif`; a conferência das ferramentas roda
  dentro da imagem.
- Comparar a versão do `gtdbtk` **da imagem** com a release do banco do cluster (`$GTDBTK_DATA_PATH/metadata/metadata.txt`,
  quando existir **[a confirmar no pacote do cluster]**) e parar ou avisar se não baterem. Se a imagem não tiver GTDB-Tk
  (`WITH_GTDBTK=0`) e a etapa for pedida, dar erro claro.
- Testes bats do job gerado (com `--cleanenv`, `--bind`, `--env` e `module purge` antes do `exec`; o modo padrão
  inalterado).

#### M4. Imagem do Docker Hub como padrão do wrapper + seção Docker/Singularity no README

*Tipo: usabilidade.* **Prioridade mantida (média).** `docker/prokfinder-docker.sh` usa a imagem local `prokfinder` e para
se ela não existir, embora a imagem seja publicada como `jprocha2005/prokfinder`. Quem não construiu a imagem precisa
saber de `--image`. *(fonte: `docker/prokfinder-docker.sh:21-30`)*

**O README hoje** (`README.md:65-90`, seção "Instalação via Docker"): apresenta o `docker build` como único caminho, diz
que o Docker é uma forma de rodar sem instalar dependências na máquina, e afirma que `CheckM2`, `BUSCO` e `GTDB-Tk` ficam em
ambientes separados porque "as dependências deles são incompatíveis" (ver B7: o solver aceita um único ambiente hoje).
Sobre o cluster, diz só que a imagem roda com o Singularity "depois de publicada num registro", embora ela já esteja
publicada.

**Desejado:**

- O wrapper usa a imagem publicada quando a local não existir, ou como padrão.
- O README apresenta como **primeira opção** `docker pull jprocha2005/prokfinder:<tag>` e, como segunda, o `docker build`
  (para quem precisa de uma versão mais nova que a publicada ou quer mudar o ambiente).
- Uma seção "Docker / Singularity" que explique que a imagem é um ambiente com as dependências fixadas, e não um lugar de
  execução. Corrigir frases que tratam "Docker" como alternativa ao computador pessoal ou ao cluster. Incluir o uso no
  computador pessoal (wrapper, bancos fora da imagem e montados, `CHECKM2DB`/`GTDBTK_DATA_PATH`) e no cluster via
  Singularity (M8).

**Atenção:** a imagem contém **o próprio código** do Prokfinder (`COPY . /opt/prokfinder`), então a versão do README que
o usuário lê e a da imagem baixada podem divergir. O padrão do wrapper deve ser uma **tag fixa da mesma versão** do
repositório clonado, não `latest`. Isso exige a tag fixa da A4.

#### M1. Criar os testes e2e

*Tipo: testes.* **Prioridade mantida (média).** `tests/run-tests.sh` aceita `--level e2e` e `tests/README.md` e
`CLAUDE.md` descrevem esse nível, mas a pasta `tests/e2e/` não existe (conferido). Hoje nenhuma execução real (CheckM2,
BUSCO e GTDB-Tk reais, bancos reais) é automatizada; o "teste real no cluster" antes de cada merge é manual.
*(fonte: `tests/run-tests.sh:14, 47-59`)*

Próximo passo: um teste e2e mínimo que submete `run-on-cluster --queue qtime` com uma busca pequena (ex.:
`--gtdb-taxon g__Thermus AND --assembly-level complete`) e confere `selection-funnel.tsv` e
`GENOME-DATABASE/MD5SUMS.txt`, respeitando o limite de 10 min do nó de login (submeter e consultar depois). Uma
variante no modo contêiner, depois da M8. Os nomes das opções de job mudam na A2: escrever o teste já com os nomes
novos, ou depois dela.

### Prioridade baixa: limpeza e evolução

#### B1. Pipes para head contra a convenção do projeto

*Tipo: trecho frágil.* **Prioridade mantida (baixa).** A convenção proíbe `| head` sob `pipefail` (SIGPIPE, saída 141).
A contagem atual é de **17** ocorrências (o documento dizia 16), como `main-prokfinder.sh:1539, 1545` (leitura do
checkpoint), `main-prokfinder.sh:773-774` (versões) e `find … | head -n 1` em `assign-taxonomy-gtdb.sh:237` e
`dereplicate-genomes.sh:258`. A maioria é `--version | head -n 1` (saída minúscula). A exceção é
`modules/submit-prokfinder-pbs.sh:307` (`"$@" 2>&1 | head -n 60`), que corta uma saída de tamanho não controlado.
*(fonte: `CLAUDE.md` · Conventions; `grep -rn '| head'`)*

Próximo passo: trocar por `awk 'NR == 1'` (como em `pf_marker_value`; `awk 'NR <= 60'` no caso do job) e acrescentar ao
`static.bats` uma verificação que proíba `| head` nos scripts.

#### B2. Mostrar na tabela o valor do BacDive usado em cada filtro

*Tipo: usabilidade.* **Prioridade mantida (baixa)**; fazer junto com a M7 (grupo Fenótipo). A busca copia para os
genomas só alguns traços do BacDive: temperatura ótima e mínima/máxima, pH ótimo, salinidade ótima e as classes de seis
traços (`oxygen_tolerance`, `cell_shape`, `gram_stain`, `spore_formation`, `energy_source`, `carbon_source`).
*(fonte: `modules/search-genomes-in-reference-db.sh:164-171`)*

**Conferido:** quem filtra por `--ph-growth`, `--salt-growth`, `--motility` ou `--electron-donor` vê só `SELECTED_BY_*`,
sem o valor que fez o genoma passar. `--motility` e `--electron-donor` **não estão** na lista de traços copiados, e
`--ph-growth` e `--salt-growth` usam intervalos de crescimento, enquanto só o pH e a salinidade **ótimos** são
copiados. `--temp-growth` aparece pelas colunas de mínimo e máximo. Pela lista, parece omissão e não escolha
**[a confirmar com o mantenedor]**.

Próximo passo: acrescentar as colunas dos traços usados nos filtros da consulta, ou todos os traços.

#### B6. Pyrodigal: limiar do modo meta configurável e teste de genoma curto

*Tipo: testes.* O pedido era "usar o modo meta para genomas muito curtos (< 100 kb), como faz o CheckM2" (era o item A6).
**Discordo de manter como item de implementação: já está implementado**, e **reduzi para baixa**.

**O que o código faz hoje (conferido):**

- Genomas com menos de 100 000 bp (soma de todos os contigs) são preditos em **modo meta**; os demais em modo single,
  com a tabela 11 ou 4. *(fonte: `modules/predict-genes-pyrodigal.py:44, 130-139`; `predict-genes-pyrodigal.sh:8-11, 114`)*
- **O mesmo critério do CheckM2:** `if totalBases < 100000: procedureStr = 'meta'`, com um recuo para meta quando o modo
  single falha. *(fonte: `checkm2/prodigal.py:95-96, 117-118`, na versão 1.1.0 instalada)*
- O Pyrodigal exige pelo menos **20 000 bp** para treinar (`_MIN_SINGLE_GENOME = 20000`, `pyrodigal/lib.pyx:170`). Como
  todo genoma abaixo de 100 kb vai para o modo meta, nenhum chega ao treino com menos de 20 kb; **nenhum genoma é
  descartado ou dá erro por ser curto**.
- A segunda predição, com pontas fechadas (bloco 4, A3), **reaproveita o modo da primeira**
  (`predict-genes-pyrodigal.py:104-107`).
- O modo usado **já é gravado** na coluna `GENE_CALLING_MODE` de `gene-prediction.tsv` (`single` ou `meta`); a coluna
  `PREDICTION_MODE` sugerida seria redundante.
- A seção 6.2 desta documentação já descreve a regra.
- O menor genoma bacteriano conhecido tem mais de 100 kb, e um genoma abaixo disso precisaria passar pelos filtros de
  completude do CheckM2 (≥ 75%); portanto o caso é raro, mas possível (montagens fragmentadas, simbiontes).

**O que sobra:**

1. **Teste:** os genomas do *fixture* (`tests/data/genomes`) têm todos 296 901 a 300 000 bp, então **o ramo meta não é
   testado** nos testes de módulo. Acrescentar um genoma curto (< 100 kb, por exemplo um recorte de um dos atuais) e conferir
   `GENE_CALLING_MODE = meta`, com os genes completos (A3).
2. **Limiar configurável (opcional):** `MIN_TRAINING_LENGTH = 100000` é uma constante do `.py`. Se virar opção, o valor
   precisa entrar nos `PARAMS` do cache (`predict-genes-pyrodigal.sh:86-88`), para que mudá-lo gere nova predição. Como o
   CheckM2 usa o mesmo número fixo, a recomendação é **não** abrir a opção sem uma razão concreta.
3. **Recuo para meta** quando o modo single falha em genomas ≥ 100 kb (o CheckM2 faz): hoje o genoma fica `FAILED`.
   Avaliar se vale a pena.

#### B7. Imagem com ambiente único e build mais leve

*Tipo: desempenho do build.* Vem da dúvida 1 do arquivo de pendências. **Baixa**, depois da A4.

**Resposta à dúvida 1 (conflitos entre CheckM2, BUSCO e GTDB-Tk):**

- **O motivo não está registrado.** O `Dockerfile` diz só que as três ferramentas "têm dependências que conflitam entre si"
  (`docker/Dockerfile:8-10`), e a mensagem do commit `0fdf149` (20/10/2026) repete a divisão sem citar um conflito. O commit
  `a767ace` registra um problema **diferente**: o BUSCO falhava com o `python3` do módulo `skder`
  ("No module named 'busco'"), um problema de `PATH` que `run_in_own_env` resolveu. Nenhum dos dois mostra a saída de um solver.
- **Teste feito em 24/11/2026:** `conda create --dry-run` (conda 26.7.1, canais conda-forge e bioconda) com
  `checkm2=1.1.0 busco=6.1.0 gtdbtk=2.8.0 seqkit=2.14 skder=1.3.9 pyrodigal=3.7.1` **resolveu sem conflito**, com 329 pacotes.
  O solver escolheu `python 3.12.15`, `numpy 2.3.5`, `tensorflow 2.18.0`, `scikit-learn 1.9.1`, `lightgbm 4.4.0`,
  `pandas 3.1.1`, `diamond 2.2.8`, `hmmer 3.4`, `pplacer 1.1.alpha19`, `prodigal 2.6.3`, `skani 0.4.0`, `fasttree 2.2.0`,
  `metaeuk`, `augustus 3.5.0` e `sepp 4.5.5`.
- **Limites do teste:** foi só uma simulação, sem instalar nem rodar. Os ambientes separados que o mantenedor usa hoje
  têm versões **diferentes**: o do CheckM2 tem Python 3.12, TensorFlow 2.19.1, numpy 2.5.4 e LightGBM 4.7.0, e os do
  GTDB-Tk, BUSCO e skDER têm Python 3.13. No ambiente único, o CheckM2 ficaria com TensorFlow 2.18 e LightGBM 4.4.
  Antes de adotar, é preciso **instalar de verdade e comparar os resultados do CheckM2** nos genomas do *fixture* (ou
  nos de `test-tiny-genomes`) com os do ambiente atual. O conflito pode também aparecer só com as versões fixadas no
  Docker depois da A4, ou com `r-base`, `bats-core` e `ncbi-datasets-cli` do `env-prokfinder.yml`, que o teste não incluiu.
  **TensorFlow:** o nó c16 do cluster não tem AVX, e versões novas do TensorFlow podem dar "Illegal instruction" lá. Decisão do
  mantenedor (24/11/2026): testar o CheckM2 real num nó do cluster (incluindo o c16); **se funcionar, não há razão para fixar
  `tensorflow=2.17`**.
- **Tirar o conda da imagem não compensa:** as três ferramentas vêm do bioconda e dependem de binários compilados (diamond,
  hmmer, prodigal, pplacer…); trocar por pip + binários custa mais manutenção do que ganha.

Próximos passos (depois da A4), em ordem:

1. Tentar o ambiente único no `micromamba` real, com as versões fixadas, e comparar os resultados do CheckM2.
2. Se funcionar: apagar os três ambientes e os *wrappers*; `run_in_own_env` continua valendo no cluster (módulos separados).
   Corrigir a frase do README ("dependências incompatíveis").
3. Se não funcionar, aliviar o build sem mudar a estrutura: `micromamba clean --all` já é feito; avaliar cache de camadas
   no CI (`docker/build-push-action` com `cache-from`/`cache-to`) e a variante sem GTDB-Tk como imagem leve publicada
   (`WITH_GTDBTK=0`). O multi-stage traz pouco, porque os ambientes são criados dentro da mesma camada do `micromamba`.

Medir o tempo e o tamanho da imagem antes e depois (hoje: ~14 GB em disco; ~15–20 min, `README.md:75` e comentário do workflow).

#### B4. Tabela de metadados adicionais do BioSample

*Tipo: pedido, evolução.* **Prioridade mantida (baixa).** A ideia é recuperar informações dos genomas que não estão nas
colunas usuais do NCBI, como temperatura de crescimento, tipo de amostra e condições de cultivo. Essas informações estão
nos atributos livres da BioSample.

**Ligação com a M9 (`GENOME_ORIGIN`).** Os atributos `sample_type`, `culture_collection` e a fonte de isolamento da BioSample servirão para
separar o SAG de uma cultura do SAG de uma amostra ambiental, isto é, para resolver os genomas com `GENOME_ORIGIN = unclassified` (SAGs sem a
nota de metagenoma, hoje 18 378 no banco). Até lá, as notas do NCBI não distinguem os dois casos.

**O que o código faz hoje:**

- Os atributos da BioSample (`Assembly BioSample Attribute Name` e `Assembly BioSample Attribute Value`) só existem
  em `complete-metadata.tsv`.
  - Essa tabela só é escrita com `--complete-table`, que é lento (horas para Bacteria), e a busca não a usa.
  - Segundo o mantenedor, os atributos ficam nas colunas 51 e 52. **O código não depende da posição:** o módulo acha as
    colunas pelo nome, então a posição pode mudar com a versão do `dataformat`. Não pude conferir os números 51 e 52 porque
    o banco local não tem o `complete-metadata.tsv`; o dado não é necessário para o plano.
  - *(fonte: `modules/download-reference-db-ncbi.sh:16-19, 39, 56, 453-454`)*
- Nomes e valores ficam alinhados: o n-ésimo nome corresponde ao n-ésimo valor, separados por `;`.
  - Um valor vazio vira `NULL`, e um `;` dentro de um valor vira `,`.
  - *(fonte: `modules/download-reference-db-ncbi.sh` · `PAIRED_FIELD_GROUPS`, `merge_rows_by_accession_paired`)*
- Os identificadores da BioSample (`assminfo-biosample-ids-db`, `-label` e `-value`, que o `dataformat` escreve como
  `Assembly BioSample Sample Identifiers ...`) também só estão em `complete-metadata.tsv`. Eles ficam alinhados entre
  si, como os atributos.
  - Esses campos trazem o vínculo com o **SRA**, isto é, com as leituras brutas usadas na montagem.
  - *(fonte: `modules/download-reference-db-ncbi.sh` · `PAIRED_FIELD_GROUPS`; `dataformat tsv genome --help`)*
- As tabelas da busca já têm `ASSEMBLY_BIOSAMPLE_ACCESSION`, `ASSEMBLY_BIOPROJECT_LINEAGE_ACCESSION` (da montagem) e
  `ASSEMBLY_BIOSAMPLE_BIOPROJECT_ACCESSION` (da amostra). *(fonte: `modules/download-reference-db-ncbi.sh:99`)*
- **A BioSample não traz o PMID** do artigo de onde vieram as informações de cultivo. O PMID fica no BioProject, e o
  código ainda não consulta o BioProject.
  - Também falta definir de onde ler a publicação do BioProject: E-utilities, `esummary`/`efetch` com
    `db=bioproject` **[a confirmar]**.

**Próximos passos:**

1. Levar os campos de atributos, de identificadores e do pacote para a tabela da busca (`FIELDS` de `download-reference-db-ncbi.sh`), sem
   depender de `--complete-table`.
   - Isso muda a tabela de referência, então é preciso subir `PF_REFDB_FORMAT_NCBI`, refazer o *fixture* e
     publicar um pacote novo no Zenodo. **Fazer na mesma mudança de formato da M9 e coordenar com a A1** (ver "Ordem
     sugerida de execução").
2. Escrever `GENOME-METADATA/biosample-metadata.tsv`, com **uma linha por genoma**. Cada acesso aparece uma vez só.
   - Na extração, o `dataformat` cria uma linha para cada atributo de um genoma, e o mesmo `GCA_`/`GCF_` se repete
     em várias linhas. *(fonte: `modules/download-reference-db-ncbi.sh` · comentário de
     `merge_rows_by_accession_paired`)*
   - Por isso, a tabela é montada em duas passagens:
     1. Juntar os nomes de todos os atributos dos genomas, em MAIÚSCULAS e com espaço trocado por `_`, para que
        variantes do mesmo nome caiam na mesma coluna. Exemplo: `Growth Temperature` e `growth temperature` viram
        `GROWTH_TEMPERATURE`.
     2. Para cada acesso, escrever o valor de cada atributo na coluna dele. Um atributo que o genoma não tem fica
        `NULL`, pela regra única de `format_tsv`.
   - Colunas fixas, antes dos atributos:
     - o acesso do genoma (`GCA_` ou `GCF_`, conforme `-s/--assembly-source`; nunca os dois misturados);
     - `ASSEMBLY_BIOSAMPLE_ACCESSION` e as duas BioProjects;
     - o pacote da BioSample (`assminfo-biosample-package`, que existe no `dataformat`; por exemplo `Microbe.1.0`,
       `Pathogen.env.1.0` e `MIGS.ba.6.0`);
     - uma coluna só para o acesso do SRA, por exemplo `BIOSAMPLE_SRA_ACCESSION` **[nome a confirmar]**. Ela vem do
       identificador da BioSample com `db` = `SRA` (`assminfo-biosample-ids-*`) e serve apenas para identificar a
       origem do genoma. Os outros identificadores (nome da amostra, centros de sequenciamento) não entram;
     - e, depois, o PMID do BioProject.
   - Para que servem os identificadores: com as leituras brutas, o usuário pode remontar os genomas de forma
     padronizada e personalizada, sem os vieses das montagens depositadas.
   - Um mesmo genoma pode ter o mesmo atributo duas vezes com valores diferentes. É raro, mas acontece, e a
     repetição já vem do próprio registro da BioSample, não da normalização.
     - Regra: descartar os valores `NULL` e os repetidos. Os valores que sobrarem **não são juntados numa célula**
       (nada de `;`): cada um vai para uma coluna própria.
       - O primeiro valor fica na coluna sem número (`SAMPLE_TYPE`), que é a padrão. O segundo vai para
         `SAMPLE_TYPE_2`, e assim por diante, até o maior número de valores visto entre os genomas da tabela.
       - Em todo genoma que não tem valor repetido, as colunas numeradas ficam `NULL`.
       - **A estrutura da tabela não é fixa:** ela é calculada a cada execução, sobre os genomas do conjunto do
         usuário.
         - A primeira passagem conta, para cada atributo, o maior número de valores num mesmo genoma do conjunto,
           e só então define as colunas.
         - Um atributo ganha colunas numeradas só se repetir em algum genoma desse conjunto. Num conjunto pequeno,
           talvez nenhuma coluna numerada seja criada.
         - O máximo de 2 valores visto em *Bacillus* (por exemplo, `SAMPLE_TYPE` e `SAMPLE_TYPE_2`) é só um exemplo,
           não um limite do código.
       - A ordem dos valores segue a do registro da BioSample **[a confirmar]**.
     - Os números estão em "Verificação nos metadados de *Bacillus*", abaixo.
   - *(fonte: `main-prokfinder.sh:1095` · `METADATA_DIR`; `dataformat tsv genome --help`)*
3. A BioSample traz só o acesso da **amostra** do SRA (`SRS`, `ERS` ou `DRS`), nunca o das corridas
   (`SRR`/`ERR`/`DRR`).
   - Para baixar as leituras (por exemplo, com `fastq-dl`), é preciso consultar o SRA (E-utilities, `db=sra`) para
     achar as corridas de cada amostra. Isso pode ser um passo opcional, com cache.
4. Acrescentar uma coluna com o PMID (ou os PMIDs) do BioProject, com cache por BioProject para não repetir as
   consultas na re-execução.
5. Testar com o *fixture* (`tests/module`) e um BioSample de exemplo em `tests/expected/`.

**Verificação nos metadados de *Bacillus*.** Feita em 14/11/2026 com
`datasets summary genome taxon 1386 --assembly-source genbank --as-json-lines`, `datasets` 18.35.0, sobre 19 842
montagens.

| O que foi verificado | Resultado |
|---|---|
| Montagens com atributos da BioSample | 19 842 (todas) |
| Nomes de atributos distintos | 609 originais, 587 depois da normalização (MAIÚSCULAS, espaço → `_`) |
| Mesmo atributo com valores diferentes no mesmo genoma | 70 genomas (0,35%); 67 depois de descartar os valores `NULL` de `PF_AWK_NULL`; no máximo 2 valores por atributo (9 atributos) |
| Desses, causados pela normalização dos nomes | 0: a repetição já existe no registro da BioSample |
| Atributos mais afetados | `sample_type` (58 genomas; por exemplo `GCA_057640475.1`: "tissue sample" e "metagenomic assembly"), `culture_collection` (`GCA_006094335.1`: "ATCC:14580" e "DSM:13"), `env_medium`, `env_local_scale`, `strain`, `isolation_source` |
| Mesmo atributo repetido com o mesmo valor | `source_type` (32 genomas), `scientific_name`, `sample_type`, `Tax ID`, `sample_name` |
| Montagens com acesso do SRA | 9 628 (48,5%), no máximo um por montagem: `SRS` 8 607, `ERS` 802, `DRS` 219 |
| Outros identificadores da BioSample | nome da amostra (18 287) e de centros (CFSAN, DOE JGI, …) |
| Pacotes mais comuns | `Microbe.1.0` (12 330), `Pathogen.env.1.0` (2 243), `MIGS.ba.6.0` (1 457), `Generic.1.0` (1 310), `Pathogen.cl.1.0` (852) |

#### B5. Prokfinder como plataforma de versionamento de bancos de genomas

*Tipo: pedido, mudança grande.* **Concordo com "baixa"** (e com não implementar ainda). Um banco de genomas não é
estático: novos genomas são depositados, há reclassificações taxonômicas e as ferramentas e bancos da curadoria são
atualizados (CheckM2 e UniRef100, GTDB-Tk e as releases do GTDB). O usuário deve poder criar um banco inicial e gerar
versões novas a partir dele.

**Desejado:** com um banco inicial existente, novos sub-comandos geram uma nova versão a partir de novos filtros:

- `add-genomes`: genomas selecionados que **já estão** na versão anterior são **neutros** (a análise é reaproveitada); os
  que **não estão** são **adicionados** e analisados.
- `remove-genomes`: genomas selecionados que **não estavam** na versão anterior são **neutros**; os que **estavam** são
  **removidos** na nova versão.

**Pontos a projetar (avaliar e propor, sem implementar):**

- **Mecanismo de versão:** git (com o banco ou só o manifesto?), manifesto próprio (lista de acessos, MD5, versões das
  ferramentas e dos bancos de referência por versão) e publicação de versões no Zenodo (DOI por versão). **Já existem
  bases:** `versions.tsv` e `parameters.tsv` (etapa 1) e o `MD5SUMS.txt` da exportação.
- **Reaproveitamento seguro:** um resultado só é reaproveitado se a versão da ferramenta e do banco usados for a mesma;
  senão, a análise é refeita. **Hoje isso não é verdade:** os caches do CheckM2, do BUSCO, do GTDB-Tk e do seqkit são
  por acesso e data do arquivo; só o cache dos genes registra parâmetros (`PARAMS`). Este é o **pré-requisito mais
  concreto** da B5 e já afeta a A4 (nova versão do GTDB-Tk). Definir também como tratar atualizações de ferramentas ou
  de bancos sem mudança de filtros (nova versão "de reprocessamento").
- **Desreplicação:** adicionar genomas pode mudar quem é o representante de cada grupo. Definir se a desreplicação é refeita
  sobre o conjunto inteiro a cada versão (o skDER e o CiDDER dependem do conjunto).
- **Registro das diferenças** entre versões (genomas adicionados, removidos e reclassificados) num TSV de changelog do banco.

Dependências: A1 (bancos versionados no Zenodo) e M5 (tabela dos genomas finais, base do manifesto). Com o pré-requisito
acima, fica como fase 0 da B5: **cache com a versão da ferramenta e do banco**.

#### B3. Próximos passos já previstos no README

*Tipo: evolução.* **Prioridade mantida (baixa).** *(fonte: `README.md` · Próximos passos)*

- Banco de k-mers dos genomas finais (ex.: `kounta`).
- Análises do banco em R.

### Respostas às dúvidas do arquivo de pendências

1. **Conflitos de dependência que levaram a separar CheckM2, BUSCO e GTDB-Tk:** o motivo registrado é só uma frase genérica
   no `Dockerfile` e no commit `0fdf149`; o solver, hoje, aceita um único ambiente. Detalhes e plano em [B7](#b7-imagem-com-ambiente-único-e-build-mais-leve).
2. **Usar a imagem do Docker Hub para executar no cluster:** viável e útil como opção, com `module load` como padrão;
   virou a [M8](#m8-execução-no-cluster-via-imagem-singularity-como-opção-do-run-on-cluster).
3. **Como o README descreve a instalação via Docker:** ele só mostra o `docker build`, trata a imagem como uma forma de rodar sem
   instalar, e diz que as dependências das ferramentas são "incompatíveis". A ordem desejada está na
   [M4](#m4-imagem-do-docker-hub-como-padrão-do-wrapper-e-seção-dockersingularity-no-readme).

---

Documentação gerada a partir do código do branch `restructure-pipeline` (commit `46331ba`). Para a referência gerada
de todas as opções, veja `catalog.json`; para o guia do usuário, `README.md`.
