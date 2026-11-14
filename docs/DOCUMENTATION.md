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
- **GenBank (GCA_) e RefSeq (GCF_) nunca se misturam:** são tratados como genomas diferentes.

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
| `datasets`, `dataformat` | setup --from-source, download-wf | ncbi-datasets-cli (CI: 18) | Download desidratado e reidratação dos genomas |
| `taxonkit` | search-genomes | 0.20 | Só converte nomes de táxon em TaxID (`--ncbi-taxon`, `-N`) |
| `seqkit` | download-wf | 2 (CI: 2.12) | Filtro de contigs e estatísticas |
| Python 3 + `pyrodigal` | download-wf | python 3.12, pyrodigal 3 (CI: 3.7.1) | Predição de genes; o pyrodigal vem com o skder |
| `checkm2` + banco | download-wf | 1.1 | Ambiente próprio; banco em `CHECKM2DB` |
| `busco` | download-wf | 6 | Ambiente próprio; dispensável com `--skip-busco` |
| `skder` / `cidder` | download-wf | ≥ 1.3.7 | CiDDER só lê proteomas a partir de 1.3.7 *(fonte: `lib/common.sh` · `PF_CIDDER_MIN_PROTEOME_VERSION`)* |
| `gtdbtk` + pacote | download-wf (opcional) | 2.7 | ANI dos genomas fora das tabelas do GTDB; árvore com `--use-gtdbtk-tree`; pacote em `GTDBTK_DATA_PATH` |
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
- Os bancos não ficam na imagem. O wrapper monta, nos mesmos caminhos, a pasta atual, a pasta dos bancos
  (`--refdb-dir` ou `~/prokfinder-refdb`), a pasta de `-o` e as pastas de `CHECKM2DB` e `GTDBTK_DATA_PATH`, e roda o
  contêiner com o usuário de quem chamou. *(fonte: `docker/prokfinder-docker.sh:3-17`)*
- A imagem usada é `prokfinder` (local); outra se escolhe com `--image <nome>` como primeiro argumento. A imagem
  publicada é `jprocha2005/prokfinder`, construída por `.github/workflows/docker-publish.yml` em push para `docker`
  ou `main` e em releases. *(fonte: `docker/prokfinder-docker.sh:21-25` · `CLAUDE.md` · Git)*

### 2.5 Bancos de referência

Ficam em `~/prokfinder-refdb` (ou `--refdb-dir`), são instalados uma vez e compartilhados por todas as execuções.
`search-genomes` e `download-wf` não rodam sem eles. *(fonte: `README.md` · setup)*

```bash
./main-prokfinder.sh setup                                # pacotes do Zenodo + taxdump + normalização dos TaxIDs
./main-prokfinder.sh setup --update-taxdump-file          # só refaz taxdump e normalização
./main-prokfinder.sh run-on-cluster setup --from-source   # monta das fontes (horas), no cluster
```

> **Atenção:** o registro `refdb-zenodo.tsv` só tem pacotes NCBI e BacDive no formato 3, e o código lê o formato 5.
> Com esse registro, `setup` sem opções deve parar com "No Zenodo package with the NCBI table format 5" e pedir
> `--from-source`. Ver a pendência [A1](#a1-publicar-pacotes-do-zenodo-nos-formatos-que-o-código-lê).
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
| `-p, --threads <n>` | 4 (no cluster: CPUs do job) | CPUs usadas pelos programas |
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
| `-a, --accession` | acesso com versão | Comparado inteiro: GCA_ só na tabela genbank, GCF_ só com `-s refseq`; os outros ficam de fora com aviso |
| `-A, --accession-file` | arquivo | Lista de acessos |
| `-t, --taxid` | TaxID | Qualquer rank; casa o TaxID atual da montagem ou qualquer ancestral (`nodes.dmp`). Abaixo de espécie é trocado pela espécie, com aviso |
| `-f, --taxid-file` | arquivo | Lista de TaxIDs |
| `--ncbi-taxon` | nome | Convertido em TaxID com `taxonkit name2taxid` (Bacteria e Archaea) |
| `-N, --ncbi-taxon-file` | arquivo | Lista de nomes de táxons |
| `-i, --isolation-source` | texto ou regex | Regex estendida POSIX, sem diferenciar maiúsculas, na fonte de isolamento |
| `-I, --isolation-source-file` | arquivo | Lista de fontes de isolamento (sem cabeçalho) |
| `-g, --genome-type` | `isolate_genome` \| `mag` | Derivado das notas da montagem ("derived from metagenome") *(fonte: `modules/download-reference-db-ncbi.sh:400`)* |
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
| | `--skip-busco` | não | Não roda o BUSCO (que só é relatado, não filtra) |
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
| `--queue <fila>` | `roteamento` | `qtime`: testes, até 72:00:00; `roteamento`: até 24024 MB por job; `high_mem`: de 25 GB a 512 GB |
| `--mem <ram>` | 20gb | RAM do job (mínimo 4gb; 8gb com download-wf) |
| `--cpus <n>` | 20 | CPUs do job (mínimo 4) |
| `--walltime <HH:MM:SS>` | 2160:00:00 (72:00:00 com qtime) | Tempo máximo do job |
| `--test` | - | Job curto que mostra a versão de cada programa |
| `--dry-run` | - | Só escreve o script `.pbs`, sem submeter |

*(fonte: `main-prokfinder.sh` · `help_cluster`; `modules/submit-prokfinder-pbs.sh:145-162, 196-205`)* O script `.pbs`
e o log do job vão para `<-o>/PBS-JOBS/`. O job carrega os módulos `seqkit checkm2 busco ncbi_datasets gtdbtk
taxonkit skder` (e `r`, se houver), ou só `ncbi_datasets taxonkit` sem `download-wf`, e limita `GOMAXPROCS` às CPUs
do job. *(fonte: `modules/submit-prokfinder-pbs.sh:31-33, 207-211, 259`)*

**CPUs e RAM no cluster, como o código faz hoje:** se `-p` ou `--memory` não forem dados, o módulo de submissão
acrescenta `-p <--cpus>` e `--memory <--mem em GB, arredondado para baixo>`. Se forem dados e forem maiores que o
job, a submissão para com erro. Se forem menores, os programas usam menos do que o job reservou.
*(fonte: `modules/submit-prokfinder-pbs.sh:214-227`)* A mudança desse comportamento está na pendência
[A2](#a2-cpus-e-ram-no-cluster-uma-só-fonte-de-verdade).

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
main-prokfinder.sh run-on-cluster --queue qtime --walltime 24:00:00 search-genomes -T 45:80 AND -O rod
main-prokfinder.sh run-on-cluster --queue high_mem --mem 256gb --cpus 32 download-wf --use-gtdbtk-tree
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
| NCBI | `PF_REFDB_FORMAT_NCBI=5` | BioProjects da montagem e da BioSample |
| BacDive | `PF_REFDB_FORMAT_BACDIVE=5` | Coluna `species`, classes em colunas, `*_range_min/max`, salinidade convertida |
| GTDB | `PF_REFDB_FORMAT_GTDB=4` | **[a confirmar]** (o comentário de `lib/common.sh:737` cita o formato 3: status do genoma no GTDB) |

#### Tabela do NCBI (`<fonte>-metadata.tsv`)

Campos pedidos ao `dataformat` e renomeados em MAIÚSCULAS com "_".
*(fonte: `modules/download-reference-db-ncbi.sh:99`; `tests/expected/search-genomes/*.tsv`)*

`ASSEMBLY_ACCESSION`, `ORGANISM_NAME`, `ORGANISM_TAXONOMIC_ID`, `ORGANISM_INFRASPECIFIC_NAMES_STRAIN`,
`ASSEMBLY_LEVEL`, `ASSEMBLY_RELEASE_DATE`, `ASSEMBLY_BIOSAMPLE_ACCESSION`, `ASSEMBLY_BIOSAMPLE_ISOLATION_SOURCE`,
`ASSEMBLY_BIOSAMPLE_GEOGRAPHIC_LOCATION`, `ASSEMBLY_BIOSAMPLE_LATITUDE_AND_LONGITUDE`, `ASSEMBLY_BIOSAMPLE_HOST`,
`ASSEMBLY_BIOSAMPLE_COLLECTION_DATE`, `ASSEMBLY_STATS_TOTAL_SEQUENCE_LENGTH`, `ASSEMBLY_STATS_GC_PERCENT`,
`ASSEMBLY_STATS_NUMBER_OF_CONTIGS`, `ASSEMBLY_STATS_CONTIG_N50`, `CHECKM_COMPLETENESS`, `CHECKM_CONTAMINATION`,
`ASSEMBLY_NOTES`, `ASSEMBLY_PAIRED_ASSEMBLY_ACCESSION`, `ASSEMBLY_PAIRED_ASSEMBLY_REFSEQ_GENBANK_ARE_DIFFERENT`,
`ASSEMBLY_BIOPROJECT_LINEAGE_ACCESSION`, `ASSEMBLY_BIOSAMPLE_BIOPROJECT_ACCESSION`, `GENOME_TYPE` e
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
    ├── GENOME-GENES/  <ACESSO>.faa/.ffn/.gff  COMPLETE-GENES/<ACESSO>.faa  gene-prediction.tsv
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
| 7 | `assign-taxonomy-gtdb.sh` | Primeiro método que classifica: tabela do GTDB (mesmo acesso, par GCA/GCF, outra versão), depois `gtdbtk ani_rep` (skani; ANI ≥ raio da espécie e AF ≥ 0,5), depois, com `--use-gtdbtk-tree`, `identify --genes → align → classify --genes` (pplacer com 1 CPU). | `GTDB_CLASSIFICATION_METHOD` |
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

- `.github/workflows/tests.yml`: roda `tests/run-tests.sh` (unit, cli, module) em push para `main`,
  `restructure-pipeline`, `docker` e em pull requests, com micromamba e bats-core 1.11.1.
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
  menores que o mínimo, ou se `-p`/`--memory` forem maiores que o job. Avisa quando o CheckM2 vai rodar em `--lowmem`
  e quando `--use-gtdbtk-tree` não está na fila `high_mem` com 200 GB.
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

O código não tem TODOs, FIXMEs nem testes marcados com `skip "known bug"`. As pendências abaixo vêm da análise do
código, dos documentos do repositório e de três pedidos do mantenedor (marcados como "pedido"). Os passos de
implementação são uma proposta.

| ID | Prioridade | Pendência | Tipo |
|---|---|---|---|
| [A1](#a1-publicar-pacotes-do-zenodo-nos-formatos-que-o-código-lê) | alta | Publicar pacotes do Zenodo nos formatos que o código lê | bug |
| [A2](#a2-cpus-e-ram-no-cluster-uma-só-fonte-de-verdade) | alta | CPUs e RAM no cluster: uma só fonte de verdade | pedido, usabilidade |
| [A3](#a3-predição-dos-genes-completos-só-quando-for-usada) | alta | Predição dos genes completos só quando for usada | pedido, desempenho |
| [M1](#m1-criar-os-testes-e2e) | média | Criar os testes e2e | testes |
| [M2](#m2-testar-os-gráficos-em-r-no-ci) | média | Testar os gráficos em R no CI | testes |
| [M3](#m3-tirar-o-perfil-do-cluster-de-dentro-do-código) | média | Tirar o perfil do cluster de dentro do código | portabilidade |
| [M4](#m4-imagem-docker-publicada-como-padrão-do-wrapper) | média | Imagem Docker publicada como padrão do wrapper | usabilidade |
| [B1](#b1-pipes-para-head-contra-a-convenção-do-projeto) | baixa | Pipes para `head` contra a convenção do projeto | trecho frágil |
| [B2](#b2-mostrar-na-tabela-o-valor-do-bacdive-usado-em-cada-filtro) | baixa | Mostrar na tabela o valor do BacDive usado em cada filtro | usabilidade |
| [B3](#b3-próximos-passos-já-previstos-no-readme) | baixa | Próximos passos já previstos no README | evolução |
| [B4](#b4-tabela-de-metadados-adicionais-do-biosample) | baixa | Tabela de metadados adicionais do BioSample | pedido, evolução |

### Prioridade alta: corrigir antes do próximo uso real

#### A1. Publicar pacotes do Zenodo nos formatos que o código lê

*Tipo: bug.* `refdb-zenodo.tsv` só tem pacotes NCBI e BacDive no formato 3, e o código espera o formato 5
(`PF_REFDB_FORMAT_NCBI=5`, `PF_REFDB_FORMAT_BACDIVE=5`). `pf_registry_package` procura um pacote do formato exato e não
acha, e `pf_install_refdb_package` para com erro. Com isso, a instalação padrão (`setup`) de um usuário novo não
funciona; só `--from-source`, que leva horas. O registro também aponta para o `sandbox.zenodo.org`, que não dá DOI
definitivo e pode ser apagado. *(fonte: `refdb-zenodo.tsv`; `lib/common.sh:725-797`)*

Próximos passos:

1. Gerar pacotes NCBI e BacDive no formato 5 a partir de um `setup --from-source` no cluster.
2. Publicá-los no zenodo.org (DOI definitivo) e trocar `HOST`, `RECORD` e os MD5.
3. Acrescentar um teste em `tests/cli/static.bats` que falhe quando o registro não tiver um pacote para cada
   `PF_REFDB_FORMAT_<DB>`. Assim, uma mudança de formato sem pacote novo aparece no CI.

#### A2. CPUs e RAM no cluster: uma só fonte de verdade

*Tipo: pedido, usabilidade.*

**Problema relatado:** o número de CPUs e de RAM informado no comando difere do que o job usa quando a execução é no
cluster.

**O que o código faz hoje:**

- Fora do cluster valem `-p/--threads` (padrão 4) e `--memory` (padrão: RAM total do computador, lida de
  `/proc/meminfo`). *(fonte: `main-prokfinder.sh:320-321, 932-939`; `lib/common.sh` · `pf_system_memory_gb`)*
- No cluster, o job reserva `--cpus` (20) e `--mem` (20gb). Só quando `-p` e `--memory` não são dados o módulo de
  submissão os preenche com os valores do job. Se o usuário der valores menores, os programas usam menos do que o job
  reservou, sem aviso; se der maiores, a submissão para. *(fonte: `modules/submit-prokfinder-pbs.sh:214-227`)*
- A RAM repassada é `MEM_MB / 1024`, arredondada para baixo: `--mem 20000mb` vira `--memory 19gb`.
  *(fonte: `modules/submit-prokfinder-pbs.sh:224`)*
- Dentro do job, o controlador limita `-p` pela variável `NCPUS`; não há limite equivalente para a RAM. O script usa
  a sintaxe Torque (`nodes=1:ppn=`), e não está claro se o Torque do cluster define `NCPUS`; se não definir, essa
  verificação nunca roda e o log mostra "? CPUs" **[a confirmar no cluster]**.
  *(fonte: `main-prokfinder.sh:941-944, 1124`)*
- Os nomes confundem: `--memory` (global) e `--mem` (job); `-p/--threads` (global) e `--cpus` (job).

**Comportamento desejado:**

- **Sem `run-on-cluster`:** valem as opções globais, renomeadas para `--cpus` e `--memory`.
- **Com `run-on-cluster`:** valem só as opções do job, renomeadas para `--job-cpus`, `--job-memory`, `--job-queue` e
  `--job-walltime`. As globais `--cpus` e `--memory` são sempre ignoradas, mesmo que nenhuma `--job-*` seja dada:
  nesse caso valem os padrões do cluster (CPUs, RAM, fila), que sobrescrevem as globais.

Próximos passos:

1. Renomear em `main-prokfinder.sh`: `GLOBAL_VALUES` (linha 286) e `CLUSTER_VALUES` (linha 301), o `case` das linhas
   527-528 e as caixas de `help_global_options` e `help_cluster`.
2. Em `modules/submit-prokfinder-pbs.sh`, ler `--job-*` (linhas 85-110) e, em vez do bloco das linhas 214-227, sempre
   remover `--cpus`/`--memory` dos argumentos do job e acrescentar os valores do job. Um aviso deve dizer que os
   valores globais dados foram ignorados e quais valores valem.
3. Repassar a RAM sem perda (em MB, ou arredondando só ao converter) e verificar dentro do job também a RAM. Para as
   CPUs, ler `PBS_NUM_PPN`/`PBS_NP` além de `NCPUS` depois de confirmar qual variável o cluster define.
4. Decidir o destino de `-p` (hoje `-p/--threads`) e se os nomes antigos param com uma mensagem que indica o nome
   novo. A convenção "uma flag = um critério" sugere não manter apelidos **[decisão do mantenedor]**.
5. Testes em `tests/cli/run-on-cluster.bats` com `--dry-run`: o `.pbs` e a linha de comando do job devem ter os
   valores do job com e sem `--job-*`, e com `--cpus`/`--memory` globais dados (que devem ser ignorados). Atualizar
   `tests/cli/main.bats` para os nomes novos.
6. Como muda a interface, registrar em `CHANGELOG.md` (Changed), atualizar README e `catalog.json`
   (`tools/build-catalog.py`).

#### A3. Predição dos genes completos só quando for usada

*Tipo: pedido, desempenho.*

**Hoje:** a etapa 5 sempre faz uma segunda predição com pontas fechadas (`-c`) e grava
`GENOME-GENES/COMPLETE-GENES/<ACESSO>.faa`, com qualquer desreplicador. Isso dobra o tempo de predição mesmo com
skDER, que não usa esses arquivos. Foi uma escolha da versão 0.5.0, para servir também de marca de qualidade.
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

### Prioridade média: robustez e testes

#### M1. Criar os testes e2e

*Tipo: testes.* `tests/run-tests.sh` aceita `--level e2e` e `tests/README.md` e `CLAUDE.md` descrevem esse nível, mas
a pasta `tests/e2e/` não existe. Hoje nenhuma execução real (CheckM2, BUSCO e GTDB-Tk reais, bancos reais) é
automatizada; o "teste real no cluster" antes de cada merge é manual. *(fonte: `tests/run-tests.sh:14, 47-59`)*

Próximo passo: um teste e2e mínimo que submete `run-on-cluster --queue qtime` com uma busca pequena (ex.:
`--gtdb-taxon g__Thermus AND --assembly-level complete`) e confere `selection-funnel.tsv` e
`GENOME-DATABASE/MD5SUMS.txt`, respeitando o limite de 10 min do nó de login (submeter e consultar depois).

#### M2. Testar os gráficos em R no CI

*Tipo: testes.* O CI não instala R, então `plot-statistics.R` nunca roda nos testes e um erro nele só aparece numa
execução real. *(fonte: `.github/workflows/tests.yml`, comentário "without R, no graph is drawn")*

Próximo passo: acrescentar `r-base` ao ambiente do CI e um teste que confira que `STATISTICS/GRAPHS/` não fica vazio
no *fixture* de `download-wf`.

#### M3. Tirar o perfil do cluster de dentro do código

*Tipo: portabilidade.* Filas (`roteamento`, `qtime`, `high_mem`), limites (24024 MB, 25 GB, 512 GB, 72 h), padrões
de CPU e RAM e nomes dos módulos de ambiente estão fixos em `submit-prokfinder-pbs.sh`. Outro laboratório ou uma
mudança no cluster da UFV exige editar o código. *(fonte: `modules/submit-prokfinder-pbs.sh:24-40, 145-162`)*

Próximo passo: mover esses valores para um arquivo versionado (ex.: `cluster-profile.tsv`, no mesmo estilo de
`refdb-zenodo.tsv`) lido pelo módulo. Fazer junto com [A2](#a2-cpus-e-ram-no-cluster-uma-só-fonte-de-verdade), que
mexe no mesmo trecho.

#### M4. Imagem Docker publicada como padrão do wrapper

*Tipo: usabilidade.* `docker/prokfinder-docker.sh` usa a imagem local `prokfinder` e para se ela não existir, embora a
imagem seja publicada como `jprocha2005/prokfinder`. Quem não construiu a imagem precisa saber de `--image`.
*(fonte: `docker/prokfinder-docker.sh:21-30`)*

Próximo passo: usar a imagem publicada quando a local não existir (ou como padrão), e documentar
`docker pull jprocha2005/prokfinder` no README.

### Prioridade baixa: limpeza e evolução

#### B1. Pipes para head contra a convenção do projeto

*Tipo: trecho frágil.* A convenção proíbe `| head` sob `pipefail` (SIGPIPE, saída 141), mas há 16 ocorrências, como
`main-prokfinder.sh:1539, 1545` (leitura do checkpoint), `main-prokfinder.sh:773-774` (versões) e
`find … | head -n 1` em `assign-taxonomy-gtdb.sh:237` e `dereplicate-genomes.sh:258`. As saídas são pequenas, então o
risco é baixo. *(fonte: `CLAUDE.md` · Conventions; `grep '| head'`)*

Próximo passo: trocar por `awk 'NR == 1'` (como em `pf_marker_value`) e acrescentar ao `static.bats` uma verificação
que proíba `| head` nos scripts.

#### B2. Mostrar na tabela o valor do BacDive usado em cada filtro

*Tipo: usabilidade.* A busca copia para os genomas só alguns traços do BacDive (temperatura ótima e intervalo, pH
ótimo, salinidade ótima e as classes de seis traços). Quem filtra por `--temp-growth`, `--ph-growth`,
`--salt-growth`, `--motility` ou `--electron-donor` vê só `SELECTED_BY_*`, sem o valor que fez o genoma passar
**[a confirmar se é intencional]**. *(fonte: `modules/search-genomes-in-reference-db.sh:164-171`)*

Próximo passo: acrescentar as colunas dos traços usados nos filtros da consulta, ou todos os traços.

#### B3. Próximos passos já previstos no README

*Tipo: evolução.* *(fonte: `README.md` · Próximos passos)*

- Banco de k-mers dos genomas finais (ex.: `kounta`).
- Análises do banco em R.

#### B4. Tabela de metadados adicionais do BioSample

*Tipo: pedido, evolução.* A ideia é recuperar informações dos genomas que não estão nas colunas usuais do NCBI, como
temperatura de crescimento, tipo de amostra e condições de cultivo. Essas informações estão nos atributos livres da
BioSample.

**O que o código faz hoje:**

- Os atributos da BioSample (`Assembly BioSample Attribute Name` e `Assembly BioSample Attribute Value`) só existem
  em `complete-metadata.tsv`.
  - Essa tabela só é escrita com `--complete-table`, que é lento (horas para Bacteria), e a busca não a usa.
  - Segundo o mantenedor, os atributos ficam nas colunas 51 e 52 **[a confirmar]**. O módulo acha as colunas pelo
    nome, então a posição pode mudar com a versão do `dataformat`.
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
     publicar um pacote novo no Zenodo (ver A1).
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

---

Documentação gerada a partir do código do branch `restructure-pipeline` (commit `46331ba`). Para a referência gerada
de todas as opções, veja `catalog.json`; para o guia do usuário, `README.md`.
