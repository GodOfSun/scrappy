# Batched ROM fetch — trace (change `optimize-batched-rom-fetch`)

## 1.1 Baseline: mecanismo atual (20/12/2026)

- Motor no RG35XX: **Skyscraper v3.21.2** (`bin/Skyscraper.aarch64`).
- `pump_pipeline` (`scenes/main.lua`) admite **uma** ROM por fetch: cria um include de 1 nome (só como token de limpeza) e chama
  `skyscraper.fetch_artwork(..., {entry.filename}, run_id)`. O backend (`lib/backend/skyscraper_backend.lua`) percorre
  `input.filenames` e roda `outcomes.execute` **um processo por nome**, com o argumento posicional literal
  (`rom_paths.positional`). Resultado: "Starting platform → Fetching limits → 1 download → fim" por ROM.
- Comando de fetch (de `fetch_artwork`/`generate_command`):
  `-p <plataforma> -s <provedor> --verbosity 1 --stderr -c <config> -i <pasta> --flags unattend,onlymissing[,videos,manuals] -f pegasus '<rom>'`
  (`--refresh` quando houver refresh). O provedor vem de `get_default_module_for` (Ports → igdb/thegamesdb; senão a seleção do
  usuário; senão o primeiro de `peas.json`, preferindo screenscraper).
- Baseline observado no MDCD/segacd real (22 ROMs, online): 1095 s no total, ~2 s e depois 7–9 s entre o comando e `Fetching
  limits` (ver `tests/async_publication_trace.md`, 1.1).

## 1.2 Sonda de invocação (offline, sintética) — `scripts/batched_fetch_probe.py`

Provedor `import` com HOME/cache privados, 10 ROMs sintéticas de conteúdo único (espaço simples, **espaços adjacentes**, apóstrofo,
Unicode, `-` inicial, ` - `, duas com título repetido, uma em subpasta `sub/`) e um nome inexistente. ROMs reais e caches vivos não
são tocados (hash das fontes: `sources_unchanged=true`). Saída: `/mnt/sdcard/scrappy-batched-fetch-tests/probe-k0avt6kn`.
Evidência por ROM = cache persistido (`quickid.xml` caminho → id → recurso em `db.xml`), nunca o texto de progresso.

| Forma | Lançamentos | Tempo | ROMs com cache exato | Observação |
|---|---|---|---|---|
| `single` (um processo por ROM, hoje) | 10 | 54,2 s (5,4 s/lançamento, mesmo offline) | 10/10 | controle |
| `multi` (vários posicionais literais) | **1** | **5,7 s** | **10/10** | caminhos exatos no `quickid.xml` (inclui espaços duplos, Unicode, `'`, `-` inicial via caminho absoluto, `sub/…`); nada inesperado no cache |
| `include-safe` (`--includefrom`, sem espaços adjacentes) | 1 | 5,8 s | 9/9 | funciona para nomes seguros |
| `include-adjacent` (`--includefrom`, espaços adjacentes) | 1 | 0,3 s, rc 1 | 0/1 | o motor normaliza os espaços e rejeita (já sabido) |
| `multi-miss` (um nome inexistente no meio) | 1 | 0,3 s, rc 1 | 0/4 | **aborta o processo inteiro antes de qualquer trabalho** |

Conclusões que guiam a implementação:

1. **Forma escolhida: vários argumentos posicionais literais** (preserva espaços adjacentes, Unicode, apóstrofo; `-` inicial
   continua exigindo caminho absoluto, como em `paths.positional`). `--includefrom` não é usado (espaços adjacentes).
2. Um nome inexistente (ou rejeitado) **derruba o lote inteiro** sem processar nada: só entram em lote nomes já descobertos no
   diretório; se o processo falhar sem evidência, as ROMs não resolvidas voltam ao caminho individual (limitado, sem repetir
   sucessos).
3. A saída traz `#n/N (Tn) ---- Game '<título>' found!` **fora de ordem** (várias threads) e o título vem do nome do arquivo:
   não há correlação por posição nem por título. A identidade por ROM é o **caminho exato no `quickid.xml` + recurso do id**,
   verificada depois da saída do filho.
4. O motor usa **4 threads** por padrão numa execução com várias ROMs; os limites reais de cada provedor (1.3) podem reduzi-las.
5. Não coberto: espaços iniciais/finais e controles no nome (não representáveis de forma confiável; ficam no caminho individual,
   assim como qualquer nome com `\r`, `\n` ou `\0`).


## 2.x/3.x Implementação (20/12/2026)

| Peça | Arquivo | O que faz |
|---|---|---|
| Configuração e gate | `lib/fetch_batch.lua`, `lib/scrape_settings.lua` | `pipelineFetchBatchSize` (padrão **1**, 1–25, inválido volta a 1 com aviso) e `pipelineFetchBatchProviders` (lista, **vazia por padrão**). O lote só existe com tamanho > 1 **e** provedor listado; nada é herdado entre provedores. Independente de `pipelineBatchTarget` (publicação) |
| Nomes seguros | `FetchBatch.name_safe` | vazio, controles, `\n`/`\r`/`\0` e espaços nas pontas ficam no caminho individual. Espaços adjacentes, Unicode, apóstrofo e `-` inicial (caminho absoluto) são aceitos (provados na sonda) |
| Manifesto homogêneo | `Pipeline:set_fetch_batch`, `next_fetch` | grupo contíguo, determinístico, só itens **pendentes, não cacheados**, do mesmo cache, plataforma, pasta física e refresh (`FetchBatch.compatible`); cada membro reserva uma vaga de `ready` (o grupo encolhe pela capacidade; admissão de cache offline conta as reservas) |
| Um lançamento | `lib/backend/skyscraper_backend.lua` (`execute_batch`) | um processo com todos os nomes como posicionais literais; eventos por ROM só **depois** da saída do filho; `Fetch batch started/finished: N ROMs` no log |
| Reconciliação | `FetchBatch.events` + `Pipeline:accept_terminal` | sucesso do processo só vale se todas as ROMs pedidas foram processadas (`members`); falha parcial vira `category = "batch"` e **cada ROM** é reconciliada pelo cache persistido (`cached_resources_for` por caminho exato): verificado → `success` com `cache_only` (conta como cache, não como download); sem evidência → volta **uma vez** ao caminho individual (`repaired`), depois falha final. Falha de infraestrutura/rate limit/transiente/cancelamento vale para todos, sem divisão nem repetição |
| Posse do cache | `Pipeline:complete` | a posse (dono = 1º membro) só é liberada quando o **último** membro é resolvido |
| Progresso | `scenes/main.lua`, `lib/scrape_progress.lua`, dashboard | `counts.fetch_batch` e ` | Fetch batch: N` na linha do cache enquanto houver > 1 ROM no processo; ROM a ROM continua por evento terminal |

Mensagens visíveis: log `[fetch] Fetch batch started: N ROMs` / `finished`; linha do cache com ` | Fetch batch: N`;
ROM reconduzida ao individual: `Batch fetch left no verified cache for <caminho>; retrying individually`.

**Configuração e reversão.** `config.ini` `[main]`: `pipelineFetchBatchSize = 5` e `pipelineFetchBatchProviders = screenscraper`
(exemplo). Reverter: remover as chaves ou `pipelineFetchBatchSize = 1` (comportamento anterior, byte a byte no comando). Classic não usa o
pipeline e não muda. **Compatibilidade de provedor observada: nenhuma validada com rede** (só `import` offline na sonda); por
isso a lista de provedores vem vazia.

### Evidência
- Local: todas as suítes Lua (inclui o novo `tests/test_fetch_batch.lua`: tamanho/provedores/nomes/posicionais, eventos por ROM,
  `finish` com `members`, grupos, capacidade, posse do cache, duplicados/identidade, reparo limitado, cancelamento, trabalho
  offline fora do grupo, rate limit/infra sem divisão) e os 8 testes do dashboard passam; sintaxe de `main`, `skyscraper` e backend OK.
- Aparelho (build de teste instalado, Scrappy fechado): `scripts/batched_fetch_probe.py` roda o **código do produto**
  (`lib.fetch_batch` + `lib.scrape_outcome`, via `scripts/batch_fetch_command.lua`) contra o motor real, offline (`import`):
  `product-batch` = 1 processo, `RESULT:success`, 10/10 eventos `success` e 10/10 com cache exato, nada inesperado no cache, 6,7 s
  (contra 54 s com 10 processos); `product-miss` = 1 nome inexistente → `failed/rom`, eventos `failed/batch` nos 4 membros e 0/4 com cache
  (reparo individual os pegaria). Fontes inalteradas por hash. Saída: `/mnt/sdcard/scrappy-batched-fetch-tests/probe-dtfb5el3`.
- **Não verificado em execução real:** a integração de `scenes/main.lua` (admissão do grupo, reparo, contadores) só tem sintaxe e as suítes
  do escalonador; o fluxo no app (thread do backend, limpeza do token do manifesto, UI) depende de uma execução com provedor real (1.3/4.2).

## 1.3 Comparação real por provedor (20/12/2026, rede autorizada pelo usuário)

`scripts/batched_fetch_provider_probe.py`: MDCD/segacd, 3 ROMs conhecidas (`Sonic CD`, `Ecco the Dolphin`, `Final Fight CD`), cache frio
isolado por modo, HOME/config privados (só as credenciais do provedor; removidos no fim), ROMs só leitura (tamanho/mtime iguais antes e
depois: `roms_unchanged=true`), código do produto (`lib.fetch_batch` + `lib.scrape_outcome`) contra o motor real. Uma tentativa por processo,
sem repetição. Saída: `/mnt/sdcard/scrappy-batched-fetch-tests/providers-rg627umc`. Cada modo foi medido **uma vez** (variância de rede não medida).

| Provedor | Individual (3 processos) | Grupo (1 processo) | Consultas de limites | Cache exato | Warm (mesmos comandos, cache cheio) |
|---|---|---|---|---|---|
| ScreenScraper | 203,1 s (75,7 / 64,5 / 62,9) | 180,7 s (1,12×) | 3 → 1 | 3/3 e 3/3, XML válido | 26,9 s → 7,7 s; limites 3 → 1 (o motor consulta limites mesmo sem trabalho) |
| IGDB | 42,5 s | 21,3 s (2,0×) | não se aplica (0) | 3/3 e 3/3, XML válido | 19,4 s → 6,5 s |
| TheGamesDB | 53,4 s | 20,8 s (2,6×) | não se aplica (0) | 3/3 e 3/3, XML válido | 19,0 s → 6,3 s |

Em cada grupo o produto recebeu `RESULT:success`, `processed=3` e 3 eventos `success` por ROM; nenhum evento de infraestrutura, cota ou
credencial em nenhum provedor (sem bloqueios). Cada provedor foi verificado de forma independente; nada de um vale para outro.
**Evidência faltante:** latência até o primeiro progresso (o `date` do busybox não tem `%N`), atividade de rede real além da contagem de
consultas de limites e gravações de XML.

## 4.2 Varredura 1 × 5 × 10 × 25 (20/12/2026, rede autorizada)

`scripts/batched_fetch_sweep.py`: mesmas ROMs, cache frio isolado por tamanho, grupos de N pelo produto, pico de RSS do motor amostrado a 1 s.
Saída: `/mnt/sdcard/scrappy-batched-fetch-tests/sweep-{igdb,thegamesdb,screenscraper}-*`. Uma execução por tamanho.

**IGDB, 22 ROMs MDCD**

| Tamanho | Lançamentos | Tempo | Ganho | RSS pico do motor | Cache exato |
|---|---|---|---|---|---|
| 1 | 22 | 282,6 s | 1,0× | 146 MB | 21/22 |
| 5 | 5 | 114,4 s | 2,5× | 175 MB | 21/22 |
| 10 | 3 | 98,2 s | 2,9× | 179 MB | 21/22 |
| 25 (grupo de 22) | 1 | 78,5 s | 3,6× | 183 MB | 21/22 |

**TheGamesDB, 22 ROMs MDCD**

| Tamanho | Lançamentos | Tempo | Ganho | RSS pico do motor | Cache exato |
|---|---|---|---|---|---|
| 1 | 22 | 415,8 s | 1,0× | 160 MB | 22/22 |
| 5 | 5 | 117,3 s | 3,5× | 228 MB | 22/22 |
| 10 | 3 | 93,7 s | 4,4× | 237 MB | 22/22 |
| 25 (grupo de 22) | 1 | 65,4 s | 6,4× | 253 MB | 22/22 |

**ScreenScraper, só 10 ROMs** (mais caro e lento; amostra reduzida de propósito)

| Tamanho | Lançamentos | Tempo | Ganho | Consultas de limites | RSS pico | Cache exato |
|---|---|---|---|---|---|---|
| 1 | 10 | 557,1 s | 1,0× | 10 | 136 MB | 10/10 |
| 10 | 1 | 357,7 s | 1,56× | 1 | 138 MB | 10/10 |

Leituras: o ganho cresce com o tamanho e é muito maior em IGDB/TheGamesDB (o custo fixo por processo domina) do que em ScreenScraper (o custo
por ROM, ~35–65 s, domina). O motor roda um processo com 4 threads internas; o RSS do motor cresce com o grupo (até +58% em TheGamesDB
com 22 ROMs). Todos os XML ficaram válidos, ROMs intactas, nenhum bloqueio de provedor.
Uma ROM não encontrada no IGDB (21/22 em todos os modos, igual ao individual) faz o grupo sair com `processed < members`: no produto isso
vira `category = "batch"` e é reconciliado ROM a ROM pelo cache; com saída limpa (status 0) as ROMs verificadas contam como baixadas por
este lote e a sem evidência volta uma vez ao individual (custo: 1 lançamento extra por ROM não encontrada).

**Ainda pendente em 4.2:** lacunas de UI e RSS do app, cancelamento/retomada no app e a execução com o app real (integração de `scenes/main.lua`).

## Pendências (histórico, ver 4.1/4.3 abaixo)

4.1 (regressão Classic/Consumer no aparelho com o build novo), as medições com o app (4.2: lacunas de UI, B/retomada) e 4.3.

## 4.2 App: individual (referência) — `bf-app-size1`, 20/12/2026

App real (build novo, `pipelineFetchBatchSize = 1`, comportamento anterior), Consumer serial, MDCD 22 ROMs, **TheGamesDB**, cache frio e catálogo
isolados (`/mnt/sdcard/scrappy-batched-fetch-tests/app-cache-size1`, `/mnt/sdcard/scrappy-resp-bench/bf-app-size1`), lote de publicação 25.

| Métrica | Valor |
|---|---|
| Duração | 206 s |
| Baixadas / cache | 22 / 0 |
| Geradas | 22 |
| Consolidadas | 13 (as outras 9 falham em `box: missing`: o TheGamesDB não tem a caixa dessas ROMs — dado do provedor, não do fetch) |
| `max_gap` / `gaps_over_100ms` | 1091 ms / 2 (flush final: `maint_flush_idle_platforms` 1005 ms, `publication_spec` ≤ 80 ms) |
| `mean_gap` / `p95_gap` | 8,9 / 16 ms |
| CPU média / pico | 24 / 78 % |
| RSS love / Skyscraper (pico) | 148 / 147 MB |
| Falhas de fetch | 0 (o resumo "Finished with issues" vem só da consolidação) |

A comparação com o lote 10 deve repetir o mesmo resultado de consolidação (13/22).

## 4.2 App: lote 10 com B e retomada — `bf-app-size10`, 20/12/2026

Mesma configuração da referência (TheGamesDB, MDCD 22 ROMs, cache frio e catálogo isolados novos, `pipelineFetchBatchSize = 10`,
`pipelineFetchBatchProviders = thegamesdb`). O usuário apertou **B** durante o segundo grupo e usou **Resume**.

| Métrica | Lote 1 (`bf-app-size1`) | Lote 10 (B + retomada) |
|---|---|---|
| Lançamentos do motor (fetch) | **22** (`Starting scraping run on 1 files` × 22) | **4**: 10 + 10 (interrompido pelo B) na 1ª execução; 10 + 2 na retomada |
| Duração total | 206 s | 109 s (inclui o cancelamento) |
| Catálogo | 57/57, 8704 KB | 57/57, 8704 KB, **`diff_vs_base` 0** (md5 idêntico) |
| Fetch final | 22 baixadas / 0 cache | 12 baixadas / 10 cache (os 10 do 1º grupo ficaram verificados no cache e foram reaproveitados) |
| Consolidadas / falhas | 13 / 9 (`box: missing`, TheGamesDB) | 13 / 9 (iguais) |
| `max_gap` / `gaps_over_100ms` | 1091 ms / 2 | 138 ms / 1 (cancelada); 1102 ms / 2 (retomada, flush final de 1021 ms) |
| `mean_gap` / `p95_gap` | 8,9 / 16 ms | 8,8–8,9 / 16 ms |
| CPU média / pico | 24 / 78 % | 31 / 54 % |
| RSS love / Skyscraper (pico) | 148 / 147 MB | 117 / **231 MB** (+57 % no motor; `sky_procs_peak` 2) |

Resultado do B: `Stop requested: stopping safely` → threads reiniciadas e confirmadas (`All threads terminated successfully`) → 22 ROMs
`cancelled`, **10 já com cache verificado**; a retomada refez só as 12 restantes (10 + 2), sem `Ignoring unmatched/duplicate terminal event` nem
reparo individual no log, e o catálogo final ficou idêntico ao da execução individual. A UI respondeu durante todo o fetch (sem lacuna > 138 ms
fora do flush final, que é a mesma lacuna de ~1 s da publicação, não do fetch).

Lacuna encontrada: as linhas `Fetch batch started/finished` só eram eventos de UI e **não iam para o arquivo de log**. Corrigido em
`lib/backend/skyscraper_backend.lua` (`log.write`); só a sintaxe foi checada, sem nova execução no app.

**Evidência faltante em 4.2:** latência até o primeiro progresso; atividade de rede real e gravações de XML do cache além das consultas de limites
(0 no TheGamesDB); lote 5 e 25 no app (medidos só na varredura do motor); execução offline no app. O pico de RSS do motor dobra o
cuidado com grupos grandes em plataformas com muita memória disponível: 25 ROMs chegou a 253 MB no TheGamesDB.

## 4.1 Regressão (20/12/2026)

Local (Windows, `.venv-tests`):
- `scripts/run_lua_tests_local.py tests/test_*.lua`: todas as suítes OK, 0 falhas (inclui `test_fetch_batch`, `test_scrape_pipeline`,
  `test_fault_isolation`, `test_scrape_outcome`, `test_scrape_settings`, `test_ui_metrics`, progresso/dashboard).
- Sintaxe OK: `scenes/main.lua`, `lib/skyscraper.lua`, `lib/backend/skyscraper_backend.lua`, `scripts/batch_fetch_command.lua`.
- `python -m unittest tests/test_scrape_dashboard.py`: 8 testes OK. `py_compile` OK nos três probes Python e em `scrape_dashboard.py`.
Aparelho (LuaJIT 2.1.0-beta3): `test_fetch_batch`, `test_scrape_pipeline` e a sintaxe de `scenes/main.lua` OK com o build novo.

Comparações no aparelho (app real, build novo):
- **Consumer, lote 1 (padrão)** `bf-app-size1`: 22 lançamentos (um por ROM), 22 baixadas, 13 consolidadas (9 × `box: missing` do provedor), catálogo
  57/57. O lote 10 produziu catálogo **md5 idêntico** (`diff_vs_base` 0), então caminhos, roteamento do provedor, checkpoints e publicação
  assíncrona não regrediram nesses fluxos.
- **Consumer, lote 10 + B + Resume** `bf-app-size10`: cancelamento seguro com grupo ativo, cache dos 10 já prontos reaproveitado, retomada só
  das 12 restantes, sem evento duplicado/desconhecido nem reparo individual.
- **Classic** `bf-smoke-classic` (cache vivo quente, 22 ROMs): `Completed` em 33 s, 22/22 geradas e consolidadas, 0 falhas, catálogo 66/66,
  nenhuma referência a lote no log (o Classic não passa pelo caminho novo). O monitor de CPU/RSS não foi iniciado nesta execução, então não há
  números de CPU/RSS do Classic; só resultado funcional.

Não verificado (nenhum dos dois pedido pela mudança como bloqueante, e não executados): provedor offline/sem rede no app; a UI do contador
`Fetch batch: N` na tela (só pelo log e testes); lote 5 e 25 no app (só varredura do motor); falha parcial real no app (o reparo individual
só tem teste de escalonador e o probe do helper com `product-miss`, não uma execução do app que o exercitasse).

## 4.3 Revisão e recomendação

**Portões (desenho), por provedor** — cada um independente, sem fallback automático entre provedores, sem esgotar cota de propósito:

| Provedor | Compatível (cache exato, XML válido, sem bloqueio) | Ganho medido | Recomendação |
|---|---|---|---|
| TheGamesDB | sim (3/3 e 22/22; app com B/Resume e catálogo idêntico) | 2,6× (3 ROMs); 3,5× / 4,4× / 6,4× com 5/10/25 em 22 ROMs; app 206 s → 109 s (inclui B/Resume) | opt-in com tamanho **10** (RSS do motor 160 → 237 MB; 25 chega a 253 MB) |
| IGDB | sim (3/3 e 21/22, a ROM ausente também falha no individual) | 2,0× (3 ROMs); 2,5× / 2,9× / 3,6× com 5/10/25 | opt-in com tamanho **10** é razoável; **não** exercitado no app (só motor/varredura), então manter fora até uma execução do app |
| ScreenScraper | sim (3/3 e 10/10; limites 3 → 1 e 10 → 1) | só 1,12× (3 ROMs) e 1,56× (10 ROMs): o custo por ROM domina | **manter 1**; o ganho é pequeno e a cota é do provedor (menos consultas de limites ajuda, mas não foi provado em volume) |

Resumo: o padrão fica **1** (comportamento anterior, verificado idêntico). Habilitar é uma escolha do usuário em `config.ini`:
`pipelineFetchBatchSize = 10` e `pipelineFetchBatchProviders = thegamesdb` (o único provedor exercitado no app). O arquivo
`config.ini` do aparelho já foi restaurado sem essas chaves.

**Limitações das medições:** uma tentativa por modo/tamanho (variância de rede e do provedor não medida); mesma plataforma/coleção (MDCD, CHD,
22 ROMs) e título muito populares; cache frio criado por mim, não o do usuário; só TheGamesDB no app; sem latência até o primeiro progresso
(`date +%s.%N` não existe no busybox); RSS do motor amostrado a 1 s (o pico pode ser maior); ScreenScraper só com 10 ROMs; sem teste offline no
app; `scenes/main.lua` coberto por log do app e testes do escalonador, não por testes automatizados de cena.

**Rollback:** `pipelineFetchBatchSize` ausente ou 1 (ou provedor fora da lista) reproduz o caminho individual sem alterar nada.

**Pendências:** execução do app com IGDB/ScreenScraper em lote; lote 5/25 no app; offline no app; falha parcial real no app. Limpeza do aparelho:
ver `tests/MUOS_TEMP_INVENTORY.md`.
