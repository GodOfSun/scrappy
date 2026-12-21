# Evidência — add-parallel-scrape-producers

Estado em 20/12/2026: **código, testes locais (1.1–1.5, 2.1–2.4, 3.1) e medições no aparelho (3.2, 3.3) concluídos.** Dois produtores
rodaram de verdade no RG35XX e deram **~20 % menos tempo** com saída idêntica, ao custo de **+~130 MB de RSS** e de **pausas longas da UI**
(maior intervalo entre quadros 6–12 s contra 0,3 s). Decisão: **o padrão continua em 1 produtor**; 2 é opt-in explícito (ver "Decisão").

## 1.1 Pré-requisitos, evidência anterior e configuração atual

- Predecessoras arquivadas em 20/12/2026: `openspec/changes/archive/2026-12-20-add-async-publication-and-isolated-workspaces` e
  `2026-12-20-optimize-batched-rom-fetch`.
- Do publicador/workspace (`tests/async_publication_trace.md`): um publicador FIFO fora da UI e HOME/XDG privados por slot
  (`e<época>-fetch`, `e<época>-gen<i>`), usados quando processos do motor podem se sobrepor. Isso é o que torna seguro o segundo
  processo de fetch; sem isolamento o pool não é habilitado.
- Do fetch em lote (`tests/batched_fetch_trace.md`), só o que importa aqui:
  - TheGamesDB, 22 ROMs: 206 s individual → 109 s com lote 10 (app, com B/Resume); RSS do motor 147 → **231 MB** (+57 %); lote 25 chegou a
    **253 MB** na sonda do motor. ScreenScraper ganhou pouco (1,12× / 1,56×); IGDB só na sonda do motor.
  - **Casos do app ainda não verificados (carregados, não dados como passados):** IGDB e ScreenScraper em lote no app; lotes 5 e 25 no app;
    execução offline no app; falha parcial real no app; latência até o primeiro progresso; RSS do app durante lote.
- Baseline do produtor único: as 22 suítes Lua anteriores, o dashboard Python e o simulador Classic × Consumer
  (`tests/test_pipeline_workers.lua`) passam **sem nenhuma alteração de expectativa** sobre o novo escalonador com `producers = 1`
  (só os dublês de canais dos testes ganharam `fetch_inputs`/`FETCH_STOP`). `Pipeline.new` + `set_fetch_batch` sem `set_producers`
  reproduz a espera na cabeça da fila de antes (um pendente bloqueado segura a admissão).
- Configuração atual: `pipelineProducers=1`, `pipelineOverlap=0`, lote de fetch 1, `pipelineFetchBatchProviders` vazio, Classic padrão.
  O `config.ini` do aparelho foi restaurado ao fim da change anterior (sem essas chaves).
- **Autorização de provedor:** nenhuma autorização para dois fetches simultâneos foi dada. Por isso `pipelineProducerProviders` é
  **vazio por padrão** e, vazio, o plano efetivo é 1 produtor. Provedor autorizado = escolha explícita do usuário em `config.ini`
  depois de conferir os limites do serviço; nada é inferido entre provedores.

## O que mudou

| Peça | Arquivo | Papel |
|---|---|---|
| Configuração e plano | `lib/scrape_producers.lua`, `lib/scrape_settings.lua` | `pipelineProducers` 1–2 (ausente/fracionário/fora da faixa → 1 com aviso). `Producers.plan` só devolve 2 com Consumer + `pipelineOverlap=1` + isolamento de workspace ativo + provedor em `pipelineProducerProviders`; senão 1 e uma linha de motivo no log. Com 2 produtores o lote de fetch efetivo cai a 1, salvo `pipelineProducerBatches=1` **e** `MemAvailable` medido ≥ 2×260 + 256 MB (memória desconhecida também reduz). Classic não é tocado |
| Escalonador | `lib/scrape_pipeline.lua` | `groups[slot]`: um claim imutável por produtor (grupo homogêneo, dono único do lock físico até o último membro), identidade `slot` + `attempt` (contador do run). Admissão: primeiro candidato elegível na ordem do plano; com vários produtores um cache ocupado (lock, alias, chave global, lote selecionado, provedor não autorizado) é **pulado** e volta a ser o primeiro quando liberar; varredura limitada (`SCAN_LIMIT` = 1024 pendentes). Reserva por ROM somando todos os claims (`ready + reservadas ≤ capacidade`; grupos encolhem ao orçamento). `accept_terminal` com vários produtores exige `worker` e `claim` iguais aos do grupo. `group`/`running.fetch` continuam como visão do slot de menor número (produtor único) |
| Workers e canais | `lib/backend/channels.lua`, `lib/skyscraper.lua`, `lib/backend/skyscraper_backend.lua` | Entrada própria por produtor (`skyscraper_input`, `skyscraper_input_2`); thread do produtor 2 só é criada quando o plano pede. Slot de workspace por produtor (`e<época>-fetch`, `e<época>-fetch2`). Todo evento do claim volta com `worker` e `claim`; `phase_finished` libera o slot exato. Falha de infraestrutura/limite/transitória/cancelamento num produtor publica `FETCH_STOP` (persistente via `peek`, escopado pelo `run_id`); o outro não inicia filho novo. `restart_threads` manda `exit` a cada entrada, mata o motor, espera todos e só confirma o término se todos pararam |
| Checkpoint | `lib/scrape_checkpoint.lua`, `lib/scrape_resume.lua` | Só com dois produtores: cabeçalho de plataforma `#scrappy-checkpoint 3` com três campos fixos opcionais (último worker, claim, provedor reservado; `-` = desconhecido) antes das saídas. v2 é lido como sempre; execução com um produtor continua gravando v2. `Job:claim` só marca a plataforma suja em memória (nenhuma gravação por claim, nunca o job inteiro). Recuperação ignora o diagnóstico: claim interrompido volta a `pending` e ganha claim novo. Versão desconhecida/campo malformado = arquivo corrupto (falha fechado) |
| UI | `scenes/main.lua`, `lib/scrape_progress.lua`, `lib/dashboard_state.lua`, `scripts/scrape_dashboard.py`, `scenes/settings.lua` | Com mais de um produtor a linha do cache mostra `Fetches: ativos/efetivos`; `counts.producers_active`/`producers` no dashboard (aditivo). Controle "fetch producers" (1/2) grava sempre valor válido; 2 sem os opt-ins continua 1. A posição da plataforma não implica que as anteriores terminaram |
| Docs | `config.ini.example`, `DOC/*` | chaves `pipelineProducers`, `pipelineProducerProviders`, `pipelineProducerBatches` |

Rollback: `pipelineProducers` ausente ou 1 reproduz o comportamento anterior. Um binário **anterior** lê os checkpoints v2 normalmente;
um arquivo de plataforma v3 (criado só com dois produtores) ele trata como ilegível e **re-planeja** aquela plataforma (nada é perdido do
cache/catálogo). Para evitar isso, volte a `pipelineProducers=1` antes de trocar de binário.

## 3.1 Verificação local (20/12/2026)

- Lua (LuaJIT 2.1 via lupa): **27 suítes** (22 anteriores + `test_scrape_producers`, `test_parallel_producers`, `test_parallel_stress`,
  `test_parallel_workers`, `test_parallel_checkpoint`), 0 falhas; checagem de sintaxe de todos os `lib/`, `lib/backend/`, `scenes/` e `helpers/`: OK.
- Python: `tests/test_scrape_dashboard.py` 8 testes OK (agora conferindo `producers_active`/`producers`); `sh -n tests/parallel_producers_bench.sh` OK.
- Cobertura (resumo): validação 1–2 (ausente, fracionário, fora da faixa, `inf`/`nan`), overlap desligado, isolamento ausente, provedor não
  autorizado, memória desconhecida/insuficiente, Classic inalterado; mesmo cache, alias por link simbólico, chave global (nos dois sentidos),
  caches distintos, candidato mais antigo bloqueado e retorno em ordem, limite de varredura, carga de um único cache serial; lote com reserva
  entre manifests, encolhimento ao orçamento, sucesso/falha/cache ausente fora de ordem, reparo individual único, capacidade 1, fila cheia
  no cancelamento; terminal de outro worker/claim, sem identidade, de outra execução, duplicado e tardio; comando literal multi-ROM e workspace
  por slot com o backend real e filho falso; parada entre produtores, escopo por execução, falha de lançamento, retry transitório;
  reinício com dois produtores (confirmado × incerto, slots novos por época); checkpoint v2 byte a byte, v3 ida e volta, truncado/malformado/versão
  desconhecida, recuperação de claim interrompido, limites de gravação.
- **Estresse (1.5)**, `tests/test_parallel_stress.lua`: 15.000 itens lógicos sem rede, semente fixa, cinco configurações
  (capacidade 50/50/5/1/50, lote de fetch 1/8/4/3/6, produtores 2/2/2/2/1), plataformas em blocos contíguos, ~10 % já em cache, falhas
  de membro/filho, lotes parciais com reparo, sucesso sem cache, um consumidor e fila do publicador limitada. Limites afirmados em **cada**
  transição (`ready + reservadas ≤ capacidade`, claims ≤ produtores, posses = claims + geração, cada claim com o próprio lock, um só publicador)
  e a conservação completa dos itens a cada ~1000 transições; no fim, cada identidade resolvida uma vez e nenhuma posse/reserva vazada.
  Resultado: 53.871–63.221 transições por execução, pico de 2 claims (1 com capacidade 1), 0 falhas de invariante.
  Tempo no PC: 5,4–7,9 s por execução com 2 produtores (a execução com 1 produtor levou 13–23 s por ruído do PC);
  heap do Lua depois de coletar o lixo: ~2–4 MB (antes 0,13 MB), sem vazamento. **Não** são números do RG35XX.
- Simulação isolada: Classic × Consumer com um produtor pelo comparador de contabilidade existente (idêntico); Consumer com dois produtores
  pelos testes de worker/escalonador/estresse (o comparador processa um filho por vez, então não prova sobreposição real).

Limitações registradas (sem perseguir): `Pipeline:next` ainda percorre a lista de ROMs a cada chamada (custo O(n) por quadro, anterior
a esta change; real com 2–3 mil ROMs por plataforma); a varredura multi-produtor é limitada a 1024 pendentes por chamada. O `restart_threads` e
os eventos entre threads tinham só dublês nos testes locais; o comportamento real foi confirmado no aparelho (3.3 c/e). `scenes/main.lua` só tem checagem de sintaxe e
revisão (não há testes automatizados de cena).

## 3.2 / 3.3 Aparelho (20/12/2026, medido por SSH)

Montagem: build novo extraído em `<app>` (backup do anterior em `prev-build/prev.tar`), RG35XX 973 MB de RAM, **sem swap**, 4 núcleos.
Provedor **TheGamesDB** (escolhido por mim em vez do ScreenScraper, que limita threads por conta; o usuário autorizou os dois fetches
simultâneos na troca de "Enviar e medir via SSH"; cota/credenciais não foram impressas). 12 ROMs copiadas de `GBC` e de `MD`
(as reais só de leitura), catálogo e cache frios e isolados por execução, `pipelineOverlap=1`, `pipelineProducerProviders=thegamesdb`,
lote de fetch 1, `timingDiagnostics=1`. O TheGamesDB encontrou só 6 das 24 ROMs (todas de GBC), igual em todas as execuções;
as demais terminam `skipped` (não achadas). Script: `tests/parallel_producers_bench.sh` (métrica de pedidos trocada por
`fetch_runs_completed`, que conta "Resource gathering run completed").

### 3.2 — pares 1 × 2 produtores (GBC + MD, lote 1, ordem alternada)

| Execução | Produtores | Duração | Fetches | Pico motores | RSS motor | RSS app+motor | RAM livre mín. | CPU média | PSI máx. | maior pausa da UI | pausas > 100 ms |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `p1-b1-r1` | 1 | 90 s | 24 | 1 | 132 MB | 221 MB | 724 MB | 25 % | 0 | 274 ms | 1 |
| `p2-b1-r1` | 2 | 65 s | 24 | 2 | 262 MB | 347 MB | 623 MB | 23 % | 0 | 6 435 ms | 24 |
| `p2-b1-r2` | 2 | 70 s | 24 | 2 | 261 MB | 348 MB | 624 MB | 22 % | 0 | 11 559 ms | 23 |
| `p1-b1-r2` | 1 | 78 s | 24 | 1 | 132 MB | 218 MB | 721 MB | 26 % | 0 | 285 ms | 1 |

- Média 84 s → 68 s (**−20 %**; entre repetições do mesmo tipo a variação foi 12 s e 5 s). Tempo por ROM com resultado: 14 s → 11 s.
- **Saída idêntica:** catálogo com 18 arquivos e mesmos nomes e md5 nas quatro execuções; 6 XML do cache bem formados, 0 ruins; hashes das fontes
  inalterados (`sources_unchanged=yes`); workspaces `engine-workspaces/` vazios ao fim; nenhum `Skyscraper` sobrando.
- No log das execuções de 2: `Producers: 2 (requested 2), fetch batch 1` e as plataformas GBC/MD **alternam** a cada poucos segundos
  (com 1 produtor foram em sequência: GBC 54 s, depois MD 28 s).
- **Custo:** o segundo motor soma ~130 MB; a RAM livre mínima caiu ~100 MB (ainda 620 MB), sem swap (o aparelho não tem) e sem pressão.
- **Custo na UI (achado novo):** com dois motores **rodando ao mesmo tempo** a UI para por segundos (até 11,6 s) ~1 vez por fetch,
  contra 1 pausa de ~280 ms com um motor. Com 2 produtores **serializados** (mesmo cache, abaixo) o maior intervalo foi 72 ms; offline, 289 ms.
  Ou seja, vem da sobreposição de dois motores, não da lógica do escalonador. Os componentes `maint_*` somam < 1,2 s, então a causa **não foi**
  localizada (hipótese não verificada: UI bloqueada por E/S no cartão SD saturado por dois motores). Não persegui (regra do projeto); fica para
  uma change própria se 2 produtores voltar a ser desejado.
- Não medido: latência de SD por operação; 2 produtores com lote 10 só em um caso (3.3 d), sem repetição.
- **Lote > 1 com 2 produtores:** `p2-mixed` (abaixo) rodou com `pipelineProducerBatches=1`; `MemAvailable` medido no plano bastou
  (≥ 776 MB com o app ainda sem motores), então o lote 10 foi mantido; o mínimo durante a execução foi 595 MB.

### 3.3 — robustez com 2 produtores

| Caso | Execução | Resultado |
|---|---|---|
| (a) um cache só | `p2-samecache`: `MD` + `MDBR` (ambos `megadrive`), 2 produtores, 64 s | MD 19:51:33–19:52:02, MDBR até 19:52:37: **em sequência**, pico de **1** motor, 24 fetches, sem sobreposição, maior pausa da UI 72 ms. "Finished with issues" = 1 ROM (Alien Soldier) com resultado mas sem `box` no provedor (conteúdo, não concorrência) |
| (b) offline | `p2-offline`: `offlineMode=1`, cópia do cache quente de `p2-b1-r1`, 2 produtores, 8 s | **0** linhas de fetch no log, 0 "Resource gathering run", 6 ROMs geradas só do cache, 0 falhas, pico 1 motor (só geração). Prova de "sem rede" = ausência de fetch no log (sem captura de tráfego) |
| (c)+(e) B no meio, término tardio e Resume | `p2-cancel`: B ~19 s após o Start com os dois fetches ativos; depois Resume | `Stop requested: stopping safely` → `All threads terminated successfully` no mesmo segundo; **nenhum** `Skyscraper` sobrou; `engine-workspaces/` inexistente/vazio; resumo `Partial run`: 10 puladas, 14 canceladas, 0 falhas. Checkpoint `#scrappy-checkpoint 3` nas duas plataformas (5 `cache-ready`, 2 `fetching`, 17 `pending`). Resume: "interrupted job found", mesmo job `…-711d`, `Producers: 2`, **6 de 24**, 0 canceladas, 0 pendentes; catálogo **igual** ao das execuções sem interrupção; o próximo Start funcionou |
| (d) claims únicos + em lote | `p2-mixed`: lote 10, `pipelineProducerBatches=1`, GBC com 13 ROMs (uma ` Pocket's Pool Test (USA).zip`, nome inseguro) + MD, 60 s | `fetch batch 10` mantido. A ROM insegura foi buscada **sozinha** (`#1/1`) enquanto MD e GBC iniciavam lotes de 10 **ao mesmo tempo**; sem cache verificado, "retrying individually"; reparo em lotes de 2; 6 de 25, 0 falhas, pico 2 motores, RSS motor 282 MB, app+motor 366 MB, RAM livre mín. 595 MB, PSI máx. 0,72, 19 pausas > 100 ms (máx. 5,8 s) |

Propriedade do cache e recuperação de lote parcial: cobertas pelos casos (a), (c) e (d) acima e pelos testes locais; `restart_threads`
real confirmado no (c)/(e) (todos os threads terminaram, sem motor órfão).

Ressalvas: um provedor, ROMs de dois sistemas, 24–25 ROMs, duas repetições por contagem; só 6 ROMs geram trabalho completo.
Lado, uma linha: ROMs `skipped` (não achadas) ficam `pending` no checkpoint com `finished=1` (já ocorria com 1 produtor).
Casos do app da change anterior que seguem **não verificados** (IGDB/ScreenScraper em lote no app, lotes 5 e 25 no app, falha parcial real
no app, latência ao primeiro progresso, RSS do app durante lote): não foram exercitados aqui e não são dados como passados.

### Decisão

Manter **1 produtor como padrão** (já é): o ganho medido é de ~20 % (65–70 s contra 78–90 s) com saída idêntica, mas custa ~130 MB de RSS e
**pausas da UI de vários segundos** enquanto dois motores rodam juntos. Para um aparelho de 1 GB que o usuário opera enquanto o app roda,
isso não compensa como padrão. 2 produtores seguem como opt-in (`pipelineProducers=2` + `pipelineProducerProviders` + Consumer + overlap).
Antes de reavaliar `add-multi-provider-scheduling`, vale entender a pausa da UI com dois motores (hipótese de E/S no SD) — o ganho real
de tempo dependerá de resolver isso.

### Limpeza e restauração (feitas em 20/12/2026)

`bench.sh restore` devolveu `config.ini` e `skyscraper_config.ini` (conferido: sem chaves `pipelineProducers*`, `scraperModule = screenscraper`,
`cacheFolder` original). Apagados no aparelho: `roms/` (cópias), `cache/` e `catalogue/` de cada execução e `/tmp/scrappy-parallel.tar`.
Ficaram: o build novo instalado (padrão 1 produtor), `prev-build/prev.tar` (reversão), `config.ini.orig`/`skyscraper_config.ini.orig`
e `run.log`/`res.csv`/`params` de cada execução em `/mnt/sdcard/scrappy-parallel-producers/` (~11 MB), mais `/tmp/parallel_producers_bench.sh`
(some no reboot). Caminhos: `tests/MUOS_TEMP_INVENTORY.md`.
