# Responsividade da preparação — evidências (change `improve-ui-responsiveness`)

## O que mudou

- **Ciclo de vida explícito.** `Start` agora só faz as validações baratas
  (configurações, rede, plataformas, lock suspenso). Depois abre a janela
  *Preparing scrape...* e devolve o controle ao LÖVE. O primeiro quadro é
  desenhado antes de qualquer E/S cara.
  - Estados: `idle -> preparing -> (done | failed | cancelled) -> idle`, e
    `preparing -> stopping -> cancelled`.
  - O dono único é o `prep_ctl` (`lib/scrape_prep.lua`).
- **Trabalho fatiado.** A preparação roda numa corrotina:
  1. checkpoint;
  2. cache (`quickid.xml`/`db.xml`);
  3. descoberta por plataforma;
  4. validação por ROM;
  5. montagem do ledger e do pipeline;
  6. limpeza do diretório de trabalho.

  Cada update gasta no máximo ~8 ms (`Prep.DEFAULT_BUDGET`) e cede a vez no
  próximo ponto seguro (por arquivo, por ROM, a cada 256 linhas de XML).
- **Operações indivisíveis no worker** (`lib/backend/prep_backend.lua`):
  - leitura dos XML de cache;
  - `rm -rf` do diretório de trabalho (recusa qualquer caminho que não
    termine em `/.scrappy-work`);
  - probe de IP do dashboard.

  O worker só devolve mensagens marcadas com `run_id`/`id`. Resposta de
  execução cancelada ou de pedido antigo é descartada (`Ignoring stale
  preparation result`). Sem worker, a mesma operação roda direto.
- **Plano montado antes de qualquer despacho.**
  - Ledger, pipeline e `game_file_map` são objetos locais até o plano ficar
    completo.
  - Os fetches Classic, que antes eram despachados durante a descoberta, saem
    todos juntos e na mesma ordem.
  - O Consumer só é selado no fim.
  - Cancelar ou falhar na preparação não despacha nada. O job de checkpoint é
    descartado sem gravar (`Job:discard`), então o journal em disco, o job
    anterior e a arte publicada ficam intactos.
  - O diretório de trabalho só é limpo depois que o plano está completo.
- **Sem início duplicado.** Start, popup de recuperação e Settings ficam
  bloqueados enquanto a preparação está em `preparing` ou `stopping`. Um
  segundo `start` é recusado (`Start ignored: ...`).
- **UI e dashboard verdadeiros.**
  - A janela mostra a fase (`Preparing: Discovering ROMs (platform 3/7)`) e
    `Discovered: N entries (total not known yet)`.
  - Barra em 0 e nenhum percentual.
  - B/Esc mostra *Stopping safely...* por um quadro e então assenta.
  - O dashboard ganhou o status `preparing` (anel com `--`).
  - Sem trabalho, aparece o aviso de sempre e não há preparação eterna.
- **Execução.**
  - A verificação pós-fetch do Consumer agora consulta só a ROM buscada
    (`artwork.cached_resources_for` / `CacheIndex.lookup`). Antes, o índice do
    cache inteiro da plataforma era refeito a cada ROM.
  - `flush_idle_platforms` passou a fazer uma única passada pelo ledger (antes
    era uma passada por plataforma pendente a cada evento).
  - Template, vídeos e manuais são lidos uma vez por preparação (antes: por
    ROM).
- **Diagnóstico opcional.**
  - Ligado por `timingDiagnostics=1` em `[main]` ou por `SCRAPPY_TIMING=1`.
  - Grava linhas `Timing:` no log (`lib/ui_metrics.lua`):
    - `start_to_first_render`;
    - `phase_<fase>`;
    - `max_gap` e `gaps_over_100ms`;
    - `cancel_response`;
    - `peak_kb`;
    - pior caso de `maint_*`: `checkpoint_flush`, `flush_idle_platforms`,
      `flush_consolidation`, `verify_cache`, `progress_counts`,
      `dashboard_write`, `recovery_check`, `worker_read`, `worker_rmrf` e
      `worker_ip`.
  - O log também registra `Preparation finished in N updates (Y yields,
    longest Z ms)`.

Sem mudança de formato de checkpoint, cache, configuração existente,
topologia de workers ou concorrência de rede.

## Limitações conhecidas (a confirmar no aparelho)

- Ainda síncronos e só medidos:
  - `peek_recovery` (lê o journal antes do popup de recuperação; medido como
    `maint_recovery_check`);
  - o `Journal:load` + decodificação JSON na fase `checkpoint`;
  - cada `getDirectoryItems` de uma pasta de plataforma (uma chamada).

  Se o aparelho mostrar lacunas acima de 100 ms nesses pontos, o próximo
  passo é levá-los ao worker.
- `refresh_progress_ui` ainda percorre o ledger inteiro, no máximo 4x/s
  (`maint_progress_counts`).
- Os alvos de 250 ms até o primeiro quadro e de nenhuma lacuna repetida acima
  de 100 ms são de engenharia, não garantias medidas.

## Validação local (Windows, LuaJIT 2.1 via `lupa`, 19/12/2026)

O comando abaixo é para o PowerShell, na pasta `scrappy`. Usa o runner local
[`scripts/run_lua_tests_local.py`](../scripts/run_lua_tests_local.py), novo
nesta change.

```powershell
.\.venv-tests\Scripts\python.exe scripts\run_lua_tests_local.py (Get-ChildItem tests\test_*.lua | Resolve-Path -Relative) syntax:scenes/main.lua
```

- **19/19 suítes Lua passaram**: as 16 anteriores, sem regressão, mais 3 novas.
- **Sintaxe de 9 arquivos OK**: `scenes/main.lua`, `scenes/settings.lua`,
  `scenes/single_scrape.lua`, `helpers/artwork.lua`,
  `lib/backend/prep_backend.lua`, `lib/backend/channels.lua`,
  `lib/scrape_prep.lua`, `lib/cache_index.lua` e `lib/ui_metrics.lua`.
- **7/7 testes de `tests/test_scrape_dashboard.py` passaram**, incluindo o
  novo `preparing`.

Suítes novas:

- **`test_ui_metrics`** (1.1), com relógio determinístico:
  - primeiro quadro, duração por fase (somada quando a fase se repete), maior
    lacuna e contagem acima de 100 ms, resposta ao cancelamento, pior
    manutenção e pico de memória;
  - desligado, não registra nada e `measure` ainda devolve os retornos.
- **`test_cache_index`** (2.1/2.2):
  - parse fatiado igual ao direto: entidades, última ocorrência vence, só
    caminho absoluto é exato, CRLF e recurso ausente;
  - `lookup` igual ao parse para cada fonte;
  - cache sintético de 15.000 ROMs com mais de 50 pausas e índice idêntico.
- **`test_scrape_prep`** (1.2, 2.1–2.3, 3.1, 3.3):
  - **Referência síncrona.** É uma cópia do laço original de
    `scrape_platforms` sobre o mesmo FS falso. O plano novo dá as mesmas
    entradas (todos os campos), fila Classic na mesma ordem, itens do
    pipeline (cache, cached, estado), lotes de fetch Classic (pasta, arquivos,
    refresh), tarefas, falhas e retomadas.
    - Casos: Classic e Consumer, "só arte faltando", Consumer offline,
      plataforma sem caminho, m3u em subpasta, pasta oculta, pasta como ROM no
      `pc`, nome com quebra de linha, fonte duplicada e plataforma não
      mapeada.
    - Também com checkpoint (`skip`/`repair`/`pending`).
  - **15.000 ROMs sintéticas** (cada E/S custa 0,5 ms no relógio falso):
    - plano idêntico nos dois modos;
    - 939 updates, nenhum acima de 8 ms + o custo de uma ROM;
    - plano ~9,2 MB de heap Lua no PC, só as entradas, sem cópias por fase.
  - **Primeiro quadro.** `start()` não faz nenhuma E/S. O trabalho começa no
    update seguinte.
  - **Cancelamento** em vários pontos da descoberta e da validação:
    - estado `stopping`, depois `cancelled`/`idle`;
    - nenhum despacho;
    - início duplicado recusado enquanto para;
    - a próxima preparação roda normalmente.
  - **Falha de armazenamento** no meio: `failed`, nada despachado, controlador
    livre.
  - **Worker:**
    - aceita só a resposta esperada;
    - descarta execução antiga, id desconhecido e resposta duplicada;
    - descarta resposta tardia depois de cancelar, mesmo com uma nova
      preparação em curso;
    - worker indisponível leva à execução direta.
  - **Checkpoint real** (`Journal` + `Resume` com FS em memória). Cancelar a
    preparação e chamar `discard` deixa todos os arquivos do journal
    byte-idênticos e nenhum arquivo novo. O job anterior continua retomável.
  - **Sem trabalho:** plano vazio termina (`any_selected` distingue "nenhuma
    plataforma" de "nada a fazer").
  - **Linhas da janela:** fase + contagem, sem total e sem `%`.
- **`test_dashboard_state`** e **`test_scrape_dashboard.py`**: `preparing`
  serializado e normalizado, sem contadores e sem `finished`.

O que os testes locais **não** cobrem:

- desenho real no LÖVE;
- canais entre threads;
- tempo de SD/CPU do RG35XX;
- comportamento da UI com a mão do usuário.

Fica pendente a verificação no aparelho (abaixo).

## Verificação no RG35XX — roteiro (pendente; aguardando resultados)

Roteiro em [`tests/responsiveness_bench.sh`](responsiveness_bench.sh). O
script não altera ROMs reais nem o catálogo real:

- cada execução usa um catálogo isolado;
- o teste grande usa ROMs sintéticas vazias numa pasta própria;
- `offlineMode=1` evita rede.

Não use *Rescan platforms* em Settings durante o teste: ele regrava
`platformPaths`.

1. **PowerShell (Windows):** enviar o script e o pacote. Na pasta `scrappy`:

   ```powershell
   tar -cf scrappy-resp-test.tar lib helpers scenes
   ```

   ```powershell
   scp scrappy-resp-test.tar tests/responsiveness_bench.sh tests/ui_bench.sh root@192.168.100.19:/tmp/
   ```

2. **SSH (muOS), baseline com a versão instalada atual** (antes do deploy),
   com o app fechado:

   ```sh
   cd /run/muos/storage/application/Scrappy/.scrappy && tar -cf /mnt/sdcard/scrappy-resp-bench-app-antes.tar lib helpers scenes config.ini
   ```

   ```sh
   sh /tmp/responsiveness_bench.sh fixture 15000 PS
   ```

   ```sh
   sh /tmp/responsiveness_bench.sh prep base-big-classic classic fixture PS
   ```

   Abra o Scrappy e dê Start. Anote quanto tempo a tela fica sem resposta até
   a janela aparecer. Depois pressione B para cancelar a geração. Feche o
   Scrappy e rode:

   ```sh
   sh /tmp/responsiveness_bench.sh collect base-big-classic
   ```

   Repita com `base-big-consumer consumer fixture PS`; o Consumer offline
   termina sozinho, pulando ROMs sem cache. Repita também com uma pasta real
   pequena e cache quente: `base-real-classic classic real <pasta>` e
   `base-real-consumer consumer real <pasta>`.

3. **SSH, instalar a versão nova** (app fechado):

   ```sh
   cd /run/muos/storage/application/Scrappy/.scrappy && tar -xf /tmp/scrappy-resp-test.tar
   ```

4. **SSH, mesmas execuções com a versão nova:** `new-big-classic`,
   `new-big-consumer`, `new-real-classic` e `new-real-consumer`.
   - Em `new-big-classic`, pressione B **durante** *Preparing scrape...* e
     confira *Stopping safely...* e a mensagem "Nothing was sent to the
     scraper".
   - Rode de novo e deixe a preparação terminar.
   - Para a retomada: interrompa uma execução real (B durante a geração) e dê
     Start de novo com *Resume* (`new-real-resume`).
   - Em outra sessão SSH, durante cada execução:
     `OUT=/mnt/sdcard/scrappy-resp-bench sh /tmp/ui_bench.sh mon <nome>`.

5. **SSH, comparar:**

   ```sh
   sh /tmp/responsiveness_bench.sh report base-big-classic new-big-classic base-big-consumer new-big-consumer base-real-classic new-real-classic base-real-consumer new-real-consumer
   ```

   Compare:
   - `start_to_plan_ms`: na versão antiga é o tempo de tela congelada;
   - `prep_start_to_first_render` e `prep_max_gap`;
   - `prep_gaps_over_100ms`, `prep_cancel_response` e `prep_peak_kb`;
   - `run_maint_*` e `start_to_end_ms`;
   - `love_rss_peak_mb` e `sources_unchanged=yes`.

   Em pastas reais, compare também o resumo final (mesmos números).

6. **SSH, restaurar** (app fechado):

   ```sh
   cd /run/muos/storage/application/Scrappy/.scrappy && tar -xf /mnt/sdcard/scrappy-resp-bench-app-antes.tar && sh /tmp/responsiveness_bench.sh restore
   ```

Resultados: *pendentes* (nenhuma execução no aparelho ainda).

## Baseline no RG35XX — versão antiga, Classic, fixture de 15.000 ROMs (19/12/2026)

- Start às 21:51:45, Re-plan escolhido às 21:51:45; tela congelada até 22:14:36 (**22 min 51 s**):
  busca/validação 21:51:45 → 22:07:30 (15 min 45 s, ~63 ms por ROM) e criação de 15.000
  arquivos de inclusão em `start_generation_phase` 22:07:30 → 22:14:36 (7 min 06 s, ~28 ms por arquivo).
- Love: ~30% CPU (um núcleo), RSS ~130 MB durante a preparação.

**Decisão do usuário (20/12/2026):** o modo Classic vem do projeto original e não será
otimizado além do que esta change já faz na preparação; o uso real é só Consumer. O
travamento de `start_generation_phase` (Classic cria todas as inclusões de uma vez) fica
registrado como limitação conhecida e fora do escopo. O Consumer já cria cada inclusão só
no despacho (`pump_pipeline`). As medições seguintes no aparelho cobrem só o Consumer.

- Coleta: nomes e tamanhos das 15.000 fontes idênticos; 7.512 datas ±1 s (exFAT arredonda para 2 s
  e o aparelho foi reiniciado entre o antes e o depois). O script passou a tolerar até 2 s.
- Pico de RSS do love: 190 MB; CPU média 42% (ao longo da geração que seguiu até ~02:40).

As medições seguintes usam o fixture de **3.000 ROMs** (`FIXTURE=$OUT/fixture3k/roms`), que corresponde
ao tamanho máximo de uma plataforma real do usuário (2 a 3 mil ROMs).

## Achado: o fixture sintético é um caso patológico do LuaJIT do aparelho (20/12/2026)

O aparelho roda **LuaJIT 2.1.0-beta3 (arm64)**, cujo hash de strings longas amostra só alguns
caracteres. Strings que diferem apenas perto do fim colidem no mesmo bucket e a internação fica
quadrática. Medido no RG35XX (só criação de strings, sem E/S):

| strings | padrão `.../Synthetic Game %05d.zip` | número no início | curtas |
|---|---|---|---|
| 2.000 | 0,856 s | 0,006 s | 0,003 s |
| 4.000 | 3,347 s | 0,012 s | 0,008 s |
| 8.000 | 13,474 s | 0,025 s | 0,018 s |

Com os **nomes reais** das maiores pastas do usuário o efeito não aparece: SFC (1.915) 0,005 s,
GBA (1.692) 0,003 s, Sharp X68000 (1.197) 0,003 s para montar os caminhos completos.

Consequências para as medições:

- `json.decode` do journal de 15.000 linhas sintéticas: **124 s por slot** no aparelho (0,02 s no PC,
  LuaJIT mais novo); `Journal:load` lê os dois slots: 260 s. Isso explica os ~3 min 20 s entre Start e o
  aviso de Re-plan (`peek_recovery`) e de novo no início da preparação (`open_checkpoint`).
- Os ~63 ms por ROM da preparação Classic e os ~6 min para 3.000 ROMs do baseline Consumer
  (12:24:14 → 12:30:19) são, em boa parte, esse mesmo efeito (caminhos, chaves do ledger e do journal).
- Baseline Consumer 3k (versão antiga): Start ~12:15:40 → aviso 12:19:02; Re-plan 12:20:42 →
  cache 12:24:13 (3,5 min no journal) → plano 12:30:19. **Não representativo** pelos nomes sintéticos.

Decisão de teste: refazer o fixture com nomes reais (copiados das pastas do usuário, arquivos vazios) e
repetir o baseline. O journal sintético de 15.000 linhas deve ser descartado antes (é ele que trava o
`peek_recovery`).
- Baseline Consumer 3k terminou: plano 12:30:19, pipeline até 12:34:57 (4,6 min para pular 3.000 ROMs sem
  cache), resumo "Skipped: 3000". `sources_unchanged=yes`.
- Próximo: pasta real SFC (1.915 ROMs). Não há cache `snes` no aparelho (só `3do` e `atari2600`, 236 ROMs),
  então em offline todas são puladas; a medição vale para a preparação e o despacho, não para a geração.

### Baseline Consumer — pasta real SFC, 1.915 ROMs (versão antiga, 20/12/2026)

| Etapa | Horário | Duração |
|---|---|---|
| Start | 12:38:04,9 | — |
| `peek_recovery` (journal anterior, ainda o sintético de 3k já concluído) | 12:38:04,9 → 12:38:07,4 | 2,4 s |
| Cache (`Processing cached data`) | 12:38:07,4 → 12:38:07,5 | 0,1 s |
| Descoberta + plano | 12:38:07,5 → 12:38:10,2 | 2,6 s |
| Pipeline (todas puladas, sem cache `snes`) | 12:38:10,2 → 12:38:11,6 | 1,4 s |

Sem aviso de recuperação (o job anterior estava concluído). **Tela congelada ~5,3 s** do Start até a
primeira tela de progresso. Com nomes reais, a versão antiga já é rápida: o travamento de minutos vinha do
fixture sintético.

### Versão nova — Consumer, pasta real SFC, 1.915 ROMs (20/12/2026)

Mesma configuração do baseline (offline, sem cache `snes`, catálogo isolado). O journal anterior agora
era o real de 1.915 linhas, gravado pelo baseline (no baseline era o sintético de 3k).

| Medida | Antiga | Nova |
|---|---|---|
| Start → primeira tela | ~5,3 s (congelada até o plano) | **466 ms** (`start_to_first_render`) |
| Checagem do journal anterior (`peek_recovery`) | 2,4 s (sintético 3k) | 460 ms (real 1.915), síncrona |
| Preparação total | ~5,3 s, sem desenhar | 2,0 s, 112 atualizações, 106 cessões |
| Start → resumo final | 6,7 s | **3,6 s** |
| Maior intervalo sem desenhar | ~5,3 s | 468 ms (`max_gap`), 2 intervalos > 100 ms |
| Pico de memória Lua da preparação | — | 8,6 MB (`peak_kb=8639`) |
| Resumo | Skipped 1915 | Skipped 1915 (idêntico) |

Fases (`Timing: prepare consumer`): checkpoint 401 ms, cache 172 ms, descoberta 713 ms, validação 662 ms,
selagem 28 ms, workdir 18 ms. Os dois intervalos acima de 100 ms são os trechos ainda síncronos já listados
nas limitações: `recovery_check` (460 ms, antes da primeira tela) e a carga do journal em `phase_checkpoint`
(395 ms, maior atualização). Ambos são o `json.decode` do journal e crescem com o número de linhas.
`checkpoint_flush` no fim: 796 ms acumulados.

Observação manual do usuário (versão nova, SFC): a janela de preparação apareceu rápida e logo foi
substituída pela tela de execução, com a lista de ROMs puladas ocupando a tela (log de saída). Aceito
como observação da tarefa 3.3 para o Consumer.

### Versão nova — Consumer, fixture 3k, teste de cancelamento (20/12/2026)

A preparação terminou antes de o usuário apertar B: **13,8 s** (902 atualizações, 896 cessões, maior 424 ms),
contra ~10 min congelados na versão antiga no mesmo fixture (3,5 min de journal + 6 min de plano).
Fases: checkpoint 429 ms, cache 164 ms, descoberta 4.348 ms, validação 8.646 ms, selagem 181 ms, workdir 350 ms;
`start_to_first_render=474ms`, `max_gap=476ms`, 3 lacunas > 100 ms, pico Lua 11,3 MB.
Start → resumo: 23 s (versão antiga: ~14 min). Resumo idêntico (Skipped 3000).

**Travamento encontrado depois da preparação.** De 12:46:37,1 a 12:46:45,8 (8,6 s) o app ficou preso num único
update: `install_plan` força a gravação do journal inteiro (`checkpoint_flush(true)`, 3.420 ms) e, como todas as
ROMs já saem puladas do plano, o primeiro `pump_pipeline` chama `finish_pipeline`, que fecha o journal
(`close`, outra gravação completa). No SFC real o mesmo trecho custou ~1,6 s (0,8 s + 0,8 s).

**Erro na instrumentação (corrigido):** `report` não contava o intervalo em aberto desde o último `tick`, por isso
a linha `Timing: run consumer` mostrou `max_gap=0ms`. Agora `report` fecha o intervalo antes de escrever
(teste novo em `tests/test_ui_metrics.lua`), e o fechamento do journal passou a ser medido como
`maint_checkpoint_close`.

## Encerramento (20/12/2026)

Change arquivada a pedido do usuário com duas tarefas deixadas em aberto de propósito (3.3 e 4.2): a
verificação no aparelho cobriu só o Consumer. Não executados: Classic na versão nova, retomada, geração com
cache quente e cancelamento com B. O travamento de gravação do journal segue para `simplify-scrape-checkpoint`.
A versão nova continua instalada no RG35XX; a restauração e a limpeza dos caminhos de teste estão pendentes
(ver `tests/MUOS_TEMP_INVENTORY.md`).
