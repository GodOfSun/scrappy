# Evidência — add-async-publication-and-isolated-workspaces

Contexto: `tests/simplify_checkpoint_trace.md` mediu, no A2600 real (602 entradas, offline, 236 ROMs com cache),
`max_gap` 9.698 ms, 119 intervalos acima de 100 ms, `maint_flush_idle_platforms` 7.182 ms e
`maint_flush_consolidation` 4.136 ms. A causa é a publicação síncrona (cópia + verificação de ~25 ROMs) no `update`.

## O que mudou

### Publicação assíncrona (grupo 1)

| Peça | Arquivo | Papel |
|---|---|---|
| Descritor | `lib/publication_job.lua` | Só dados simples: identidade `run/task/attempt`, ROM de origem, raiz do catálogo, pastas, saídas (origem, destino exato, bytes opcionais). Recusa destino fora da raiz. `execute` usa `catalogue_publish.publish_rom` (mesma verificação, mesma política obrigatória/opcional). |
| Resolução | `helpers/artwork.lua` `publication_spec` | Parte de `copy_to_catalogue` que só lê (caminhos, template, metadados da ROM). `copy_to_catalogue` (síncrono) continua existindo e usa o mesmo `execute`. |
| Worker | `lib/publication_worker.lua`, `lib/backend/publication_backend.lua` | Um publicador, FIFO. Valida o pedido, emite `begin`/resultado correlacionado, recusa pedido malformado, não inicia item de run abortado (`skipped`), remove só diretório de trabalho próprio (`cleanup`). Não conhece UI, ledger, checkpoint nem configuração (teste confere o código-fonte). |
| Lote limitado | `lib/consolidation_batch.lua` | Modo assíncrono (`submit`). Limite = 2 lotes (`2 × pipelineBatchTarget`, padrão 25 ⇒ 50 itens): reservado + pendente + bloqueado + enfileirado/ativo. `reserve`/`admit` bloqueados descarregam os lotes parciais (pressão). Dono do destino em voo bloqueia outra ROM de mesmo título até resolver. `settle` só aceita resultado do run atual, da tentativa atual, de item em voo. |
| Controle | `lib/publication_control.lua` | `pump` (resultados + vida do worker), `finish` (envia o resto e espera), `halt` (para a admissão, cópia ativa termina, o que não começou fica elegível). Tudo sem bloquear o `update`. |
| Integração | `scenes/main.lua` | Admissão do Consumer limitada pelo lote; checkpoint só grava `consolidated` depois do resultado verificado e correlacionado; resumo/fecho do checkpoint esperam a drenagem; B durante a cópia espera o item ativo; queda do worker para a execução sem falsa conclusão; limpeza dos diretórios de trabalho via worker. |
| UI | `lib/scrape_progress.lua`, `lib/dashboard_state.lua`, `scripts/scrape_dashboard.py` | `Generated: N \| Consolidated: M \| Publishing: K`; `counts.publishing` no dashboard (aditivo). |
| Métricas | `lib/ui_metrics.lua` | Novas: `mean_gap` e `p95_gap` (limite do balde de um histograma de intervalos entre updates), além de `max_gap`/`gaps_over_100ms`. Rótulos `maint_publication_pump` e `maint_settle_publication`. |

Configurações: **inalteradas**. Lote padrão 25, `pipelineOverlap=0`, modo padrão Classic; o limite de 2 lotes é interno.
Sem dependências novas, sem mudança de formato do checkpoint nem dos caches.

### Workspaces isolados do motor (grupo 2)

| Peça | Arquivo | Papel |
|---|---|---|
| Workspace | `lib/engine_workspace.lua` | HOME/XDG privados por slot. `setup` (no mesmo shell do filho) copia `peas.json`, `platforms_idmap.csv`, `tgdb_*.json` e liga `resources`/`import` do HOME estático real; nunca cache, ROMs, catálogo nem `config.ini`. Falha de montagem ⇒ o motor não roda (`__SCRAPPY_WORKSPACE_FAILED__`, status 97) e a tarefa falha como infraestrutura (parada segura). A remoção é a última etapa do mesmo shell, depois do término do filho. |
| Comando | `lib/scrape_outcome.lua` | `nice -n 19 env HOME=<ws> XDG_DATA_HOME=<ws> <comando>`; sem workspace o comando é byte a byte o de antes. |
| Slots | `lib/skyscraper.lua`, `lib/backend/skyscraper*_backend.lua` | Cada geração de threads (época) ganha slots novos (`e<época>-fetch`, `e<época>-gen<i>`): um slot não é reutilizado enquanto o processo anterior puder estar ativo. Workspaces só saem após reinício com término confirmado (e na inicialização, antes de qualquer filho). |
| Política | `engineWorkspaces` (opcional, `[main]`) | `auto` (padrão): isola só quando processos podem se sobrepor (Consumer com `pipelineOverlap=1`; Classic com mais de um worker de geração). `1` sempre; `0` nunca. Consumer serial (padrão) mantém o HOME estático. Cache não explícito (chave global) não isola (já é serializado). |
| Guarda | `lib/skyscraper.lua` `begin_bulk`/`end_bulk` | Durante a execução em lote, requisições sem `run_id` (ferramentas, prévia) são recusadas; a guarda só cai com a execução encerrada e nenhum cache suspenso. |

## Verificação local (20/12/2026)

- Lua (LuaJIT/lupa): 21 suítes passam (19 anteriores + `test_async_publication`, `test_engine_workspace`), 0 falhas.
  Antes da change: 19 suítes + dashboard (8 testes).
- Sintaxe (`syntax:`) de `scenes/main.lua`, `lib/skyscraper.lua`, `helpers/artwork.lua`, `lib/publication_*.lua`,
  `lib/consolidation_batch.lua`, `lib/engine_workspace.lua`, `lib/scrape_outcome.lua`, os backends e `scripts/workspace_command.lua`: OK.
- Python: `tests/test_scrape_dashboard.py` 8 testes OK (agora conferindo `counts.publishing`); `scripts/workspace_probe.py` compila.
- Shell real (Git Bash, motor falso): o comando com workspace roda com HOME/XDG privados em caminho com espaço e apóstrofo,
  semeia os arquivos esperados, grava o `artwork.xml` mutado só no workspace (o real fica intacto), remove o workspace depois
  do filho e falha fechado (status 97, marca de falha) quando a montagem não é possível.

Cobertura (resumo): descritor/validação e destino fora da raiz; bytes idênticos síncrono × worker (mídia opcional, caminho aninhado,
sem sobrescrever arte alheia, origem preservada); falha de gravação/disco cheio/troca interrompida preservam a arte anterior e não
deixam temporário; resultado lento/duplicado/atrasado/de outra execução/malformado; fila cheia, lotes parciais de várias plataformas,
capacidade mínima, pressão sem impasse, resto final; B durante a cópia (a ativa conclui, as não iniciadas ficam elegíveis, nada vira falha);
queda do worker; fim normal espera o último ack; encerramento do app no meio da troca e nova tentativa; UI não bloqueia com cópia lenta;
slots distintos por época/papel, ownership, política, comando privado, falha fechada, guarda de execuções avulsas.

## Limitações conhecidas (registradas, sem perseguir)

- **Classic:** o escalonamento não muda, então o trabalho pendente de publicação não é limitado (a geração do Classic não passa pela
  admissão) e o travamento conhecido do arquivo de inclusão no início continua. O publicador só tira a cópia do `update`.
- Ainda na thread da UI, por usarem `love.graphics`/o cache: os bytes do **grid** (`build_grid_bytes`), a leitura da descrição
  (`metadata.pegasus.txt` da tarefa) e a busca de **vídeo/manual** no cache (quando habilitados). São pequenos por ROM;
  vídeo/manual leem o `quickid.xml` inteiro e podem aparecer como espaços residuais nas medições.
- `checkpoint_flush`, `stat` do `Job:consolidated` e o SD continuam na UI: se sobrar lacuna, atribuir a eles (não à publicação).
- Um temporário `*.scrappy-tmp-*` pode sobrar se o processo for morto no meio de uma troca (a arte anterior permanece válida).
- Encerrar o app não espera o publicador: a troca é por temporário + `rename`, e o que não foi confirmado continua elegível.
- **Fetch por ROM (anterior a esta mudança, observado no baseline 1.1 com MDCD/segacd, 22 ROMs):** o Consumer lança um Skyscraper
  por ROM (`pump_pipeline` cria um include de 1 nome e `Pipeline.running.fetch` é singleton). Cada lançamento repete
  "Starting platform → Fetching limits → 1 download → fim"; no log o intervalo entre o comando e `Fetching limits` foi de ~2 s
  e subiu para 7–9 s ao longo da execução. Fetch em lote (K ROMs por lançamento) é mudança de arquitetura à parte, fora de escopo
  aqui (invalidaria a comparação 1.1 × 3.2); ver `add-parallel-scrape-producers`, que já mexe no fetch.

## Verificação no RG35XX — PENDENTE (execução do usuário)

Nada abaixo foi executado ainda; as tarefas 1.1, 2.3, 3.2 e 3.3 ficam abertas no OpenSpec até chegarem as saídas.
O aparelho não tem o build novo: o instalado é o anterior (sem `lib/publication_*`). Em 20/12/2026 foram copiados para
`/tmp` do aparelho `responsiveness_bench.sh` e `ui_bench.sh` (ver `tests/MUOS_TEMP_INVENTORY.md`).

### 1.1 — Baseline do build anterior (A2600 real, Consumer, offline, catálogo isolado)

Só a instrumentação nova de intervalos (`mean_gap`/`p95_gap`) é copiada antes, para o baseline sair comparável; ela não muda comportamento.

Windows PowerShell (pasta `scrappy`):

```powershell
scp lib/ui_metrics.lua root@192.168.100.19:/tmp/ui_metrics.lua
```

muOS SSH (`ssh root@192.168.100.19`), Scrappy fechado:

```sh
A=/run/muos/storage/application/Scrappy/.scrappy
mkdir -p /mnt/sdcard/scrappy-resp-bench/prev-build && cp -a $A/lib $A/helpers $A/scenes /mnt/sdcard/scrappy-resp-bench/prev-build/
cp /tmp/ui_metrics.lua $A/lib/ui_metrics.lua
sh /tmp/responsiveness_bench.sh prep async-base-a2600 consumer real A2600
```

Segundo SSH, antes do Start (Ctrl+C depois do resumo):

```sh
OUT=/mnt/sdcard/scrappy-resp-bench sh /tmp/ui_bench.sh mon async-base-a2600
```

No aparelho: abrir o Scrappy, escolher o template e **Start**; deixar terminar (resumo na tela). Depois, no primeiro SSH:

```sh
sh /tmp/responsiveness_bench.sh collect async-base-a2600
sh /tmp/responsiveness_bench.sh report async-base-a2600
du -sh /mnt/sdcard/scrappy-resp-bench/async-base-a2600/catalogue
ls /mnt/sdcard/scrappy-resp-bench/async-base-a2600/catalogue/*/box | wc -l
```

### Instalação do build novo (depois do baseline)

Windows PowerShell (pasta `scrappy`):

```powershell
tar -cf "$env:TEMP\scrappy-async.tar" lib helpers scenes scripts tests
scp "$env:TEMP\scrappy-async.tar" root@192.168.100.19:/tmp/scrappy-async.tar
```

muOS SSH, Scrappy fechado (o backup do build anterior já está em `prev-build`; reversão: copiar `prev-build/*` de volta):

```sh
A=/run/muos/storage/application/Scrappy/.scrappy
cd $A && tar -xf /tmp/scrappy-async.tar lib helpers scenes scripts tests
LIB=$A/bin/libs.aarch64/libluajit-5.1.so.2
python3 scripts/run_lua_tests.py --lua-lib $LIB syntax:scenes/main.lua syntax:lib/skyscraper.lua syntax:helpers/artwork.lua tests/test_async_publication.lua tests/test_engine_workspace.lua tests/test_consolidation_batch.lua tests/test_scrape_progress.lua tests/test_ui_metrics.lua
```

### 3.2 — Build novo, mesma pasta/perfil

```sh
sh /tmp/responsiveness_bench.sh prep async-new-a2600 consumer real A2600
```

Segundo SSH: `OUT=/mnt/sdcard/scrappy-resp-bench sh /tmp/ui_bench.sh mon async-new-a2600`. No aparelho: **Start** e deixar terminar
(observar se a tela continua respondendo e se aparece `Publishing: N`). Depois:

```sh
sh /tmp/responsiveness_bench.sh collect async-new-a2600
sh /tmp/responsiveness_bench.sh report async-base-a2600 async-new-a2600
du -sh /mnt/sdcard/scrappy-resp-bench/async-new-a2600/catalogue
ls /mnt/sdcard/scrappy-resp-bench/async-new-a2600/catalogue/*/box | wc -l
```

Cancelamento/retomada e resto final (mesma pasta, catálogo novo `async-new-a2600-cancel`):

```sh
sh /tmp/responsiveness_bench.sh prep async-new-a2600-cancel consumer real A2600
```

**Start**; com `Publishing` > 0 na tela, **B** (parada segura); **Resume** até o fim. Depois `collect`/`report` do mesmo nome.
Esperado: B responde sem congelar, o resumo só aparece depois do último resultado, o resto parcial final é publicado,
`sources_unchanged=yes` e o número de caixas igual ao do baseline.

Comparar (baseline × novo): `start_to_first_render`, `run_max_gap`, `run_mean_gap`, `run_p95_gap`, `run_gaps_over_100ms`,
`run_maint_flush_idle_platforms`/`run_maint_flush_consolidation` (só no baseline), `run_maint_publication_pump`,
`run_maint_settle_publication`, `start_to_end_ms`, `love_rss_peak_mb`, tamanho do catálogo e contagem de caixas.

### 2.3 — Sonda isolada do motor (baseline × workspace privado)

Compara a mesma geração com o HOME estático e com o workspace privado, usando cópias privadas de dois caches distintos
(`NEOGEO` e `PSP` por padrão; ajuste `--platform-*`/`--rom-dir-*` para plataformas pequenas com cache), HOME privado e saídas
privadas. Verifica paridade de PNG (sha256), validade e hash do XML dos caches, hash das ROMs, arquivos mutáveis criados no HOME e
no CWD, remoção do workspace, dois caches distintos em sobreposição e recusa do mesmo cache. Não usa rede nem toca ROMs/caches reais.

muOS SSH, Scrappy fechado (depois da instalação do build novo):

```sh
cd /run/muos/storage/application/Scrappy/.scrappy/scripts && python3 workspace_probe.py --games 2
```

Enviar de volta: a saída completa (JSON com `checks`, `passed`, `baseline_home_changed`, `baseline_cwd_changed`,
`isolated_home_changed`, `isolated_cwd_changed`, `locks`) e a linha `Probe output:`. O `report.json` completo fica nessa pasta.

### 3.3 — Smoke Classic e Consumer serial/sobreposição

Pastas pequenas com cache, catálogo isolado, uma execução por linha (**Start** no aparelho; `collect` ao final):

```sh
sh /tmp/ui_bench.sh prep async-smoke-classic classic
sh /tmp/ui_bench.sh prep async-smoke-serial consumer 0
sh /tmp/ui_bench.sh prep async-smoke-overlap consumer 1
```

Para cada uma: `sh /tmp/ui_bench.sh collect <nome>` e `sh /tmp/ui_bench.sh report <nome>`. Esperado: mesmas saídas entre
serial e sobreposição, nenhum `Engine workspace isolation unavailable` no log, `Engine bulk run: workspace isolation on` só na
sobreposição (e no Classic com mais de um worker), e nada sobrando em `<app>/data/engine-workspaces` ao final.

Ao terminar: `sh /tmp/responsiveness_bench.sh restore` (e o equivalente de `ui_bench.sh`) devolve o `config.ini` original.

## Resultados no aparelho

| Item | Situação |
|---|---|
| 1.1 baseline | FEITO (20/12/2026) — ver abaixo |
| 2.3 sonda | FEITO (20/12/2026) — ver abaixo |
| 3.2 build novo × baseline | FEITO (20/12/2026) — ver abaixo |
| 3.3 smoke | FEITO (20/12/2026) — ver abaixo |

### 1.1 Baseline (build anterior + só `lib/ui_metrics.lua` novo) — 20/12/2026

Plataforma real **MDCD / segacd, 22 ROMs** (não A2600, que levaria dezenas de horas), Consumer serial, lote 25, online
(ScreenScraper; desvio do "offline" da tarefa, a rede só afeta o tempo total, não as lacunas de UI), catálogo isolado em `/mnt/sdcard/scrappy-resp-bench/async-base-a2600` (`run.log`, `res.csv`, `catalogue`).
Backup do build anterior: `/mnt/sdcard/scrappy-resp-bench/prev-build`.

| Métrica | Valor |
|---|---|
| Resultado | Completed, 22/22 baixadas, geradas e consolidadas; failed/skipped/cancelled/pending 0 |
| Destinos | 66/66 (`dest_ok`) |
| Duração | 1095 s (~50 s/ROM, dominado por rede e um Skyscraper por ROM) |
| `max_gap` | **1142 ms** |
| `gaps_over_100ms` | 4 |
| `mean_gap` / `p95_gap` | 16,0 ms / 33 ms |
| `maint_flush_idle_platforms` | 1063 ms (≈ o `max_gap`) |
| `maint_flush_consolidation` | 117 ms |
| Disco (catálogo) | 9856 KB em 66 arquivos |
| CPU média / pico | 48 % / 81 % |
| RSS love / Skyscraper (pico) | 127 MB / 133 MB; memória usada de pico 226 MB |

Leitura inicial (CORRIGIDA em 3.2, ver abaixo): com 22 ROMs e lote 25, as 22 cópias ocorrem numa rajada só no fim (`flush_idle_platforms` 1063 ms ≈ `max_gap` 1142 ms). Supus que a lacuna fosse a cópia; a medição do build novo mostrou que não.
Linhas "error/fail" do log são texto de descrições de jogos, não falhas. Para a 3.2, repetir **a mesma plataforma (MDCD)**.

### 3.2 Build novo × baseline — 20/12/2026

Mesma plataforma (MDCD/segacd, 22 ROMs), Consumer serial, online, catálogos isolados. O baseline baixou as 22 ROMs (1095 s);
as execuções novas usaram o **cache quente** (0 downloads), então a duração/vazão total **não é comparável**; só as lacunas de UI e
a saída o são. Pastas: `async-new-mdcd` (lote 25) e `async-new-mdcd-b5` (lote 5, com B e retomada), em `/mnt/sdcard/scrappy-resp-bench`.

| Métrica | Baseline (lote 25) | Novo, lote 25 | Novo, lote 5 (B + retomada) |
|---|---|---|---|
| Saída | 66/66, 9856 KB | 66/66, `diff_vs_base` 0 | 66/66, `diff_vs_base` 0 |
| `sources_unchanged` | – | yes | yes |
| `max_gap` | 1142 ms | 1058 ms | 302 ms (cancelada) / 249 ms (retomada) |
| `gaps_over_100ms` | 4 | 1 | 4 / 2 |
| `mean_gap` / `p95_gap` | 16,0 / 33 ms | 9,2 / 16 ms | 9,2 / 16 ms |
| `flush_idle_platforms` | 1063 ms | 990 ms | 0 / 56 ms |
| `publication_pump` / `settle` | – | 4 ms / 0 ms | 2 ms / – |
| `publication_spec` (pior chamada) | – | – | 62 / 59 ms |
| `publication_send` (pior chamada) | – | – | 1 / 0 ms |
| CPU média / pico | 48 / 81 % | 30 / 55 % | 20 / 50 % |
| RSS love (pico) | 127 MB | 158 MB | 106 MB |
| Falhas | 0 | 0 | 0 |

Causa restante medida: a cópia saiu da UI (`pump` 2–4 ms, `send` ≤ 1 ms, `settle` 0 ms), mas a montagem do pedido
(`artwork.publication_spec`, que inclui o grid com `love.graphics`) continua na thread da UI: ~45–60 ms por ROM. Com lote 25 e 22
ROMs ela é executada 22 vezes seguidas no flush final (~990 ms, a lacuna de ~1 s que sobrou); com lote 5 cada flush custa ≤ 56 ms e
o `max_gap` cai para 249–302 ms (não atribuído à publicação; não perseguido). Não há lacuna de vários segundos.
Cancelamento (B): 15 ROMs consolidadas antes, 7 na retomada (15 + 7 = 22), saída idêntica ao baseline, o app respondeu.

Não observado/pendente: a linha `Publishing: N` na tela (as cópias são rápidas demais; coberta só por testes locais) e uma publicação
lenta forçada. Sem `Engine workspace isolation unavailable`; `Engine bulk run: workspace isolation off` (serial, como esperado);
nada em `data/engine-workspaces`; sem `*.scrappy-tmp-*` em MDCD. Follow-up de um item: mover o grid para fora da UI (ou
amortizar `publication_spec` por quadro) se a lacuna do flush final importar.

### 2.3 Sonda do motor (baseline × workspace privado) — 20/12/2026

`workspace_probe.py --games 2 --platform-a atari2600 --rom-dir-a /mnt/sdcard/Roms/A2600 --platform-b segacd --rom-dir-b /mnt/sdcard/Roms/MDCD`
(o padrão neogeo/psp não tem cache no aparelho; 3do tem uma só ROM e não serve). Saída em
`/mnt/sdcard/scrappy-workspace-tests/probe-ayi4sup2`. Scrappy fechado, offline, cópias privadas de cache/HOME/saída.

Resultado: `passed: true`, todos os `checks` verdadeiros (`output_parity`, `cache_xml_valid`, `cache_xml_same_as_before`,
`sources_unchanged`, `isolated_home_untouched`, `workspaces_removed`, `no_workspace_failure`, `serial_ok`, `overlap_ok`,
`overlap_observed`, `same_cache_rejected`). `baseline_home_changed`, `baseline_cwd_changed`, `isolated_home_changed` e
`isolated_cwd_changed` vazios: nesta configuração o motor também não alterou o HOME no baseline, então a sonda prova que o
isolamento não quebra nada (paridade de PNG/XML, limpeza, sobreposição de dois caches, recusa do mesmo cache), mas não
exibiu um arquivo mutável do HOME que o isolamento evitasse. `locks`: `same_rejected=true distinct_ok=true`.

### 3.3 Smoke Classic e Consumer serial/sobreposição — 20/12/2026

MDCD/segacd, 22 ROMs, cache quente (0 downloads, 22 cache_hits), lote 25, `concurrentGeneration=4`, catálogos isolados em
`/mnt/sdcard/scrappy-ui-bench/async-smoke-{serial,overlap,classic}` (`ui_bench.sh prep/collect/report`).

| | Consumer serial | Consumer overlap | Classic |
|---|---|---|---|
| Resultado | Completed | Completed | Completed |
| ROMs feitas / falhas / skipped / cancelled | 22 / 0 / 0 / 0 | 22 / 0 / 0 / 0 | 22 / 0 / 0 / 0 |
| Destinos | 66/66 | 66/66 | 66/66 |
| Catálogo | 9856 KB | 9856 KB | 9856 KB |
| `diff_vs_base` (md5 × serial) | – | 0 | 0 |
| Duração | 52 s | 32 s | 32 s |
| `Engine bulk run` | isolation off | isolation on | isolation on (4 workers) |
| `isolation unavailable` | 0 | 0 | 0 |

`data/engine-workspaces` inexistente (vazio) depois de cada execução. As três saídas são idênticas byte a byte. A duração é de uma
execução única com cache quente e não mede ganho de vazão. Não coberto aqui: Classic com download real/include grande.
