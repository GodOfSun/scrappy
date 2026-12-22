# Inventário de temporários de testes no muOS (RG35XX)

Registro compartilhado entre as changes do Scrappy. **Não executar limpeza enquanto houver um teste em execução ou resultados pendentes de análise.** Atualizar este inventário a cada novo envio ou execução de diagnóstico.

## Situação atual: LIMPO (22/12/2026)

Limpeza pedida pelo usuário e executada com o app fechado. As tabelas abaixo são histórico: os caminhos em `/mnt/sdcard/scrappy-*`, as cópias `ScrappyProviderBench20261221` e `ScrappyReleaseSmoke20261222` e os temporários em `/tmp` não existem mais, com estas exceções:

| Caminho mantido no RG35XX | Motivo |
|---|---|
| `/mnt/sdcard/scrappy-lock-tests/probe-vqtal3yp/` | Origem a confirmar com o usuário antes de remover |
| `/mnt/sdcard/scrappy-ui-backup/` | Não constava neste inventário. Contém `config.md5` e `install.tar` (backup do app de 19/12/2026, com `config.ini`) |
| `<app>/data/checkpoints/` e `<app>/data/output/.scrappy-work/run-1/` | Dados do app principal. Há uma execução real do usuário inacabada. O formato antigo (`legacy/`) também ficou |

Antes da remoção, cada pasta foi inspecionada: nenhuma ROM sem original em `/mnt/sdcard/Roms`, nenhum arquivo estranho aos testes e nenhuma referência na configuração do app principal. Os relatórios foram salvos no computador em `evidencias-rg35xx-20261222.tar`, ao lado do repositório e fora do Git, sem credenciais.

## Inventário inicial — 18/12/2026

| Caminho no RG35XX | Origem / finalidade | Situação | Ação futura |
|---|---|---|---|
| `/tmp/parallel_cache_probe.py` | Script de testes de concorrência | Executado, conforme saídas recebidas | Remover após os testes que dependem dele |
| `/tmp/rom_path_probe.py` | Diagnóstico de nomes com espaços duplos; importa o script anterior | Envio e execução confirmados | Remover após validação da change `fix-rom-path-handling` |
| `/tmp/__pycache__/parallel_cache_probe.*.pyc` | Bytecode gerado pelo import no diagnóstico de nomes | Possível; confirmar presença e nome exato | Remover somente o bytecode identificado, não a pasta inteira |
| `/tmp/__pycache__/rom_path_probe.*.pyc` | Eventual bytecode do segundo diagnóstico | Possível; confirmar presença e nome exato | Remover somente o bytecode identificado |
| `/mnt/sdcard/scrappy-parallel-tests/probe-990jv__2/` | Teste NEOGEO com cache isolado; logs, imagens, cópia do cache e `report.json` | Execução confirmada | Preservar relatório e evidências úteis antes da remoção |
| `/mnt/sdcard/scrappy-parallel-tests/probe-kelffibg/` | Teste PSP (fetch) + NEOGEO (geração) com caches isolados | Execução confirmada | Preservar relatório e evidências úteis antes da remoção |
| `/mnt/sdcard/scrappy-parallel-tests/probe-*/` | Demais execuções do teste de concorrência | Listar e validar nomes exatos | Remover apenas diretórios de testes identificados |
| `/mnt/sdcard/scrappy-rom-path-probe/probe-*/` | Testes de caminho literal vs. lista de inclusão, quatro casos por execução | Diretório padrão do script; execução a confirmar | Preservar `report.json` e logs úteis antes da remoção |
| `/mnt/sdcard/scrappy-rom-path-probe/probe-*/private-*/` | Cópia isolada de ROM, cache, mídia e configuração temporária | Limpeza automática normalmente; pode sobrar após interrupção abrupta | Remover resíduos confirmados após fim do teste; podem conter credenciais |
| `/tmp/scrappy-probe-config-*/` | Ambiente privado de configuração do teste de concorrência | Limpeza automática normalmente; confirmar se há resíduos | Remover resíduos identificados, sem copiar/expor configuração ou credenciais |

Os padrões `*` servem exclusivamente para descoberta; antes de remover, registrar e verificar os caminhos exatos. O caminho de configuração temporária do Python pode variar se `TMPDIR` estiver configurado; `/tmp` é o local esperado no aparelho.

## Inspeção somente leitura

Executar no PowerShell do computador, com o RG35XX acessível via SSH:

```powershell
ssh root@192.168.100.19 'for p in /tmp/parallel_cache_probe.py /tmp/rom_path_probe.py /tmp/scrappy-probe-config-* /tmp/__pycache__/parallel_cache_probe.*.pyc /tmp/__pycache__/rom_path_probe.*.pyc /mnt/sdcard/scrappy-parallel-tests /mnt/sdcard/scrappy-rom-path-probe; do if [ -e "$p" ]; then du -sh "$p"; ls -ld "$p"; fi; done; for p in /mnt/sdcard/scrappy-parallel-tests/probe-* /mnt/sdcard/scrappy-rom-path-probe/probe-*; do if [ -d "$p" ]; then du -sh "$p"; ls -ld "$p"; fi; done'
```

A inspeção mostra somente nomes, metadados e tamanho; não exibe conteúdo de configurações e não apaga nada. Confirmar resultados antes de preparar qualquer comando de remoção.

## Fora do escopo da limpeza

- ROMs originais em `/mnt/sdcard/Roms/`.
- Instalação Scrappy real em `/run/muos/storage/application/Scrappy/.scrappy/` e seus caches, configurações e arquivos em uso (incluindo caminhos equivalentes por alias/symlink).
- Artes e metadados reais do catálogo muOS.
- Scripts-fonte versionáveis `scripts/parallel_cache_probe.py` e `scripts/rom_path_probe.py` no repositório Windows, bem como testes e artefatos OpenSpec.
- Qualquer arquivo não reconhecido como criado especificamente por nossos diagnósticos.

## Encerramento futuro

- [x] Confirmar que não há processos de teste ativos.
- [x] Conferir listagem real e registrar novos caminhos.
- [x] Salvar relatórios/logs relevantes sem credenciais em local apropriado no projeto.
- [x] Conferir que cada alvo resolvido está dentro dos diretórios de testes conhecidos ou corresponde a um artefato individual de `/tmp`.
- [x] Solicitar confirmação para a limpeza definitiva e remover somente os caminhos aprovados.
- [x] Repetir inventário e registrar resultado e espaço recuperado.


## Atualização — probe de caminhos confirmado (18/12/2026)

| Caminho exato no RG35XX | Finalidade | Situação |
|---|---|---|
| `/mnt/sdcard/scrappy-rom-path-probe/probe-m9uksm5u/` | Probe com cópia isolada da ISO de 1,7 GB; quatro logs e relatório | Concluído; preservar `report.json` e log de rejeição antes de limpar |
| `/mnt/sdcard/scrappy-rom-path-probe/probe-cm7vzee3/` | Probe sintético offline; quatro casos | Concluído; preservar relatório e evidências |
| `/mnt/sdcard/scrappy-rom-path-probe/probe-m9uksm5u/private-k2mhtbvp/` | Cópia e ambiente temporários do primeiro teste | Limpeza automática esperada; confirmar ausência |
| `/mnt/sdcard/scrappy-rom-path-probe/probe-cm7vzee3/private-ta5ab1hh/` | Arquivo sintético e ambiente temporários do segundo teste | Limpeza automática esperada; confirmar ausência |

Os dois relatórios confirmaram `source_unchanged: true`. Nenhuma limpeza foi executada. A ROM original em `/mnt/sdcard/Roms/PSP/God of War  Chains of Olympus.iso` permanece fora do escopo de remoção.

## Testes de isolamento de falhas — 18/12/2026

| Caminho no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/scrappy-fault-test.tar` | Pacote dos testes Lua enviado manualmente | Envio confirmado |
| `/tmp/scrappy-fault-test/` | Cópia isolada dos módulos e testes Lua, sem alterações na instalação | Execução confirmada (testes passaram) |
| `/mnt/sdcard/scrappy-fault-tests/probe-8mlcqaak/` | Probe offline de geração mista com cache separado, logs, imagens e relatório | Concluído: 2 sucessos, 1 falha, cache e ROMs originais inalterados |
| `/tmp/scrappy-fault-config-*/` | HOME e configuração privada do probe | Limpeza automática esperada; confirmar ausência após execução |

Preservar relatórios e imagens de evidência até encerrar a change. Não apagar a instalação, ROMs originais ou cache ativo.

## Testes do pipeline - execução confirmada (18/12/2026)

| Caminho previsto no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/scrappy-pipeline-test.tar` | Pacote dos testes Lua e probe offline | Envio confirmado |
| `/tmp/scrappy-pipeline-test/` | Extração isolada do pacote | Execução confirmada; cinco suítes passaram |
| `/mnt/sdcard/scrappy-pipeline-tests/probe-7bybj7vg/` | Comparação Classic/Pipeline com cópias de cache, logs, PNGs e relatório | Concluído: ambos com 2 sucessos, 0 pendências e fontes inalteradas |
| `/tmp/scrappy-pipeline-config-*/` | Configuração privada temporária | Remoção automática esperada; confirmar ausência |

Preservar relatórios e não alterar a instalação ativa. O teste usa somente ROMs com cache e não solicita dados remotos.

## Testes de bloqueio por cache (PSP/NEOGEO) — execução confirmada (18/12/2026)

Comandos e resultado em `tests/platform_cache_locking_trace.md`. Total em
`/mnt/sdcard/scrappy-lock-tests`: 702,9 MB (inventário do passo 5).

| Caminho no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/scrappy-lock-test.tar` | Pacote dos módulos Lua, testes e probes (641.024 bytes) | Envio confirmado |
| `/tmp/scrappy-lock-test/` | Extração isolada do pacote (732 KB; inclui `scripts/__pycache__/` gerado pelo import do probe); `scripts/cache_lock_probe.py` substituído pela versão corrigida | Execução confirmada; três suítes passaram |
| `/mnt/sdcard/scrappy-lock-tests/probe-7s2rf6h_/` | Execução válida: `serial/` e `overlap/` com cópias dos caches, link `cache-alias`, saídas, logs e `report.json` (357,8 MB) | Concluída e aprovada (13/13 checks); preservar `report.json` |
| `/mnt/sdcard/scrappy-lock-tests/probe-ew2ci2ke/` | Primeira tentativa, abortada pelo erro do probe após a primeira geração serial (171,3 MB) | Sem relatório; pode ser removida após confirmação |
| `/mnt/sdcard/scrappy-lock-tests/probe-vqtal3yp/` | Execução adicional (20:48) cuja saída não foi enviada (173,8 MB) | Origem a confirmar com o usuário antes de remover |
| `/tmp/scrappy-lock-config-*/` | HOME e configuração privados (podem conter credenciais) | Não apareceu no inventário do passo 5: removido automaticamente |

Nenhuma limpeza foi executada.

O probe não altera a instalação, os caches reais, as ROMs nem o catálogo. Faz uma busca online por ROM PSP escolhida em cada modo.

## Consolidação incremental — testes locais no aparelho (execução confirmada, 18/12/2026)

Change `add-incremental-consolidation`. Só as suítes Lua (sem probe, sem
rede, sem catálogo real). Sintaxe de `scenes/main.lua`, `helpers/artwork.lua`
e `lib/skyscraper.lua` e sete suítes passaram.

| Caminho no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/scrappy-consolidation-test.tar` | Pacote dos módulos Lua e testes | Envio confirmado |
| `/tmp/scrappy-consolidation-test/` | Extração isolada do pacote | Execução confirmada; todas as suítes passaram |
| `/tmp/lua_*` (diretório) | Criado por `tests/test_catalogue_publish.lua` para o teste de rename real | O teste passou, então foi removido pelo próprio teste; confirmar ausência na próxima inspeção |

Nenhuma limpeza foi executada.

## Consolidação incremental — tarefa 3.1 no app real (concluída e restaurada, 18/12/2026)

Roteiro em `tests/incremental_consolidation_trace.md`. Os passos 0 a 5 foram
executados, a verificação foi aprovada e a instalação foi restaurada (passo 6).
Nenhuma limpeza foi executada.

| Caminho no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/scrappy-consolidation-install.tar` | Pacote `lib`, `helpers`, `scenes` da árvore de trabalho | Envio confirmado |
| `/mnt/sdcard/scrappy-consolidation-backup/install-e0ced57.tar` e `config.md5` | Backup da instalação (`lib`, `helpers`, `scenes`, `config.ini`) no estado `e0ced57` | Restauração feita com ele; pode ser removido na limpeza |
| `/mnt/sdcard/scrappy-consolidation-catalogue/` | Catálogo isolado (`cataloguePath`) | Contém 3 jogos (9 arquivos); preservar como evidência até a limpeza |
| `<gameListFolder>/.scrappy-work/` | Diretórios de trabalho do app; ROMs não consolidadas ficam aqui após a interrupção | `data/output/.scrappy-work/run-1/` com 5 diretórios de tarefa; a versão restaurada (`e0ced57`) não limpa esta pasta: remover na limpeza |
| Instalação real `.scrappy/{lib,helpers,scenes,config.ini}` | Substituída temporariamente pela versão desta change | Restaurada no passo 6 (hashes de `e0ced57` conferidos) |
| Cache real do Skyscraper (PSP) | Pode receber dados novos se alguma ROM PSP ainda não estiver no cache | Mudança normal de uso, não é temporário |

## Checkpoints persistentes — tarefa 3.1 (concluída e restaurada, 19/12/2026)

Roteiro e resultado em `tests/persistent_checkpoints_trace.md`. Passos 1 a 6
e 7 executados; instalação restaurada (`config.ini: OK`). Nenhuma limpeza foi executada.

| Caminho no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/scrappy-checkpoint-install.tar` | Pacote `lib`, `helpers`, `scenes` da árvore de trabalho | Envio confirmado |
| `/mnt/sdcard/scrappy-checkpoint-backup/install.tar` e `config.md5` | Backup da instalação antes do teste | Criado (`INSTALADO`); remover só depois da restauração conferida |
| `/mnt/sdcard/scrappy-checkpoint-catalogue/` | Catálogo isolado (`cataloguePath`) | 16 jogos (16 box, 16 grid, textos); preservar como evidência até a limpeza |
| `.scrappy/data/checkpoints/scrape-job.{0,1}` (+ `.tmp`, `.previous`, `.corrupt-*`) | Journal do job; sem credenciais | Criado: slots 0 e 1 (geração 19 concluída); a versão restaurada não o lê; remover na limpeza |
| `<gameListFolder>/.scrappy-work/` | Diretórios de trabalho | `data/output/.scrappy-work/run-1/` existe; a versão restaurada não limpa: remover na limpeza |
| Instalação real `.scrappy/{lib,helpers,scenes,config.ini}` | Substituída temporariamente | Restaurada no passo 7 (`RESTAURADO`) |

## Multi-provider compatibility — planned, not yet executed (19/12/2026)

| Path on RG35XX | Purpose | Status |
|---|---|---|
| `/tmp/scrappy-provider-test.tar` | Source/test package, no credentials | Planned transfer |
| `/tmp/scrappy-provider-test/` | Isolated Lua tests and probe | Planned extraction |
| `/mnt/sdcard/scrappy-provider-tests/<provider>-*/` | Cold/warm/offline test cache, PNGs and redacted report; separate modes | Planned; record exact path after execution |
| `/tmp/scrappy-provider-config-*/` | Private HOME/config; may contain live provider credentials | Temporary, auto-cleanup expected; never copy or reveal contents |

Do not test concurrently with the live scrape. No device files created or removed yet.

### First IGDB run (reported 19/12/2026)

- `/tmp/scrappy-provider-test.tar` and `/tmp/scrappy-provider-test/`: transfer and extraction confirmed; four Lua regression suites and two syntax checks passed.
- `/mnt/sdcard/scrappy-provider-tests/igdb-3au9inzo/`: Classic exited 1 before reporting scenarios. IGDB cover and screenshot cache entries exist; original cache and ROM metadata are unchanged. A missing `normalize_platform` stub in the probe explains the failure after cache creation. Preserve the directory until validation concludes.
- `/mnt/sdcard/scrappy-provider-tests/igdb-o36qe_wk/`: corrected probe passed all cold/warm/offline cases, both modes, 12/12 generated PNGs; source cache and ROM metadata unchanged. Preserve `report.json` until the change is archived.
- `/mnt/sdcard/scrappy-provider-tests/thegamesdb-c4v13fy6/`: TheGamesDB passed all cold/warm/offline cases in both modes, 12/12 generated PNGs, cache and ROM metadata unchanged. Preserve `report.json` until the change is archived.
- `/mnt/sdcard/scrappy-provider-tests/screenscraper-lqa10i2v/`: ScreenScraper passed all cold/warm/offline cases in both modes, 12/12 generated PNGs, source cache and ROM metadata unchanged.
- `/tmp/scrappy-provider-test/scripts/provider_recovery_probe.py`: planned transfer of final offline publication/recovery harness.
- `/mnt/sdcard/scrappy-provider-tests/recovery-*/`: planned isolated catalogue, inputs, persistent journal, generated Lua harness and report; register exact path after test.
- `/mnt/sdcard/scrappy-provider-tests/recovery-dx7sw5a1/`: final recovery probe executed successfully, 36 consolidated PNGs, persistent journal and all safety checks passed. Preserve `report.json` until archive; original caches, ROM metadata and generated PNGs unchanged.
- `/tmp/scrappy-provider-test/scripts/provider_recovery_probe.py`: transfer and execution confirmed by the reported successful probe. No cleanup performed.

## Responsividade da preparação — planejado, ainda não executado (19/12/2026)

Roteiro em `tests/ui_responsiveness_trace.md`. Nenhum arquivo foi criado no aparelho ainda; registrar os caminhos exatos após cada execução.

| Caminho no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/scrappy-resp-test.tar` | Pacote `lib`, `helpers`, `scenes` desta change (sem credenciais) | Envio planejado |
| `/tmp/responsiveness_bench.sh`, `/tmp/ui_bench.sh` | Scripts de coleta | Envio planejado |
| `/mnt/sdcard/scrappy-resp-bench-app-antes.tar` | Backup da instalação (inclui `config.ini`, que pode conter credenciais: não copiar nem expor) | Planejado; remover só depois da restauração conferida |
| `/mnt/sdcard/scrappy-resp-bench/config.ini.orig` | Backup do `config.ini` antes do primeiro `prep` (pode conter credenciais) | Planejado; usado por `restore` |
| `/mnt/sdcard/scrappy-resp-bench/fixture/roms/PS/` | 15.000 arquivos `.zip` vazios sintéticos | Planejado; remover na limpeza |
| `/mnt/sdcard/scrappy-resp-bench/<nome>/` | Catálogo isolado, `run.log`, `timing.txt`, `sources.*`, `res.csv` | Planejado; preservar `timing.txt`/relatório até o arquivamento |
| `<gameListFolder>/.scrappy-work/` | Diretórios de trabalho da geração (Classic offline do fixture) | Esperado; a nova versão limpa ao iniciar; remover na limpeza |
| `.scrappy/data/checkpoints/scrape-job.*` | Journal das execuções de teste | Esperado; conferir antes da limpeza |

### Primeira tentativa (reportada 19/12/2026)

- `/mnt/sdcard/scrappy-resp-bench/fixture/roms/PS/`: fixture de 15.000 `.zip` vazios criado.
- `/mnt/sdcard/scrappy-resp-bench/config.ini.orig`: backup do `config.ini` criado pelo primeiro `prep` (pode conter credenciais; usado por `restore`).
- `/mnt/sdcard/scrappy-resp-bench/base-big-classic/`: `prep` incompleto (o muOS não tem `stat`); contém só `catalogue/` vazio, `params` e `sources.before` inválido. Não usar nos resultados; remover na limpeza. A medição usa o nome `base-big-classic2`.
- `config.ini` da instalação já ficou com as chaves de teste (`scrapePipelineMode`, `timingDiagnostics`, `cataloguePath`, `offlineMode`, `platformPaths`/`platformsSelected` de PS); `restore` devolve o original.
- `/mnt/sdcard/scrappy-resp-bench/base-big-classic2/`: inválida — o `prep` não desmarcou as outras plataformas (`config.ini` em CRLF) e a execução varreu a coleção real até ser encerrada com `kill -9`. Não usar; remover na limpeza.
- `/mnt/sdcard/scrappy-resp-bench/base-big-classic3/`: baseline válido (versão antiga, só PS = fixture), com monitor `ui_bench.sh mon` em segundo plano (PID em `/tmp/resp-mon.pid`, saída em `/tmp/resp-mon.out`).
- `/tmp/responsiveness_bench.sh`, `/tmp/ui_bench.sh`: enviados.
- `/mnt/sdcard/scrappy-resp-bench/base-big-classic3/`: baseline Classic coletado (`run.log`, `res.csv`, `sources.*`). `sources_unchanged=NO` foi só data ±1 s em 7.512 arquivos (exFAT, resolução de 2 s, após reinício); nomes e tamanhos idênticos. O app seguiu gerando até ~02:40 e o aparelho foi reiniciado; `/tmp` foi apagado e os scripts reenviados.
- **Escopo reduzido a Consumer (decisão do usuário, 20/12/2026).**
- `/mnt/sdcard/scrappy-resp-bench/fixture3k/roms/PS/`: 3.000 `.zip` vazios (criados em 8 s via python3). Remover na limpeza.
- `/mnt/sdcard/scrappy-resp-bench/base-3k-consumer/`: baseline Consumer (versão antiga), monitor em segundo plano (PID em `/tmp/resp-mon.pid`).
- O fixture de 15.000 (`fixture/roms/PS/`) fica sem uso; remover na limpeza.
- `base-3k-consumer/` coletado (sources_unchanged=yes). Resultado: 3.000 skipped (sem cache, esperado).
- `/mnt/sdcard/scrappy-resp-bench/base-real-consumer/`: baseline Consumer com a pasta real `/mnt/sdcard/Roms/SFC` (1.915 ROMs, só leitura; offline; catálogo isolado). Monitor em `/tmp/resp-mon.pid`.
- Medições de LuaJIT em `/tmp/scrappy-peek-bench/` e `/tmp/scrappy-peek-bench.tar` (somem no reinício).
- `base-real-consumer/` coletado (sources_unchanged=yes).
- **Versão nova instalada (20/12/2026)**: 14 arquivos sobre a instalação (lib/, helpers/, scenes/, scripts/), conferidos por md5. Inclui a change anterior `validate-multi-provider-compatibility`, que faltava no aparelho. Pacote em `/tmp/scrappy-resp-test.tar` e `/tmp/new.md5`. Restaurar com o backup `/mnt/sdcard/scrappy-resp-bench-app-antes.tar` (não remove os 4 arquivos novos: `lib/scrape_prep.lua`, `lib/cache_index.lua`, `lib/ui_metrics.lua`, `lib/backend/prep_backend.lua`, nem os `scripts/provider_*probe.py`).
- `/mnt/sdcard/scrappy-resp-bench/new-real-consumer/`: versão nova, Consumer, SFC real, offline. Monitor em `/tmp/resp-mon.pid`.
- `new-real-consumer/` coletado (2 linhas Timing; sources_unchanged=yes).
- `/mnt/sdcard/scrappy-resp-bench/new-3k-cancel/`: versão nova, Consumer, fixture 3k, teste de cancelamento com B durante a preparação. Monitor em `/tmp/resp-mon.pid`.

## simplify-scrape-checkpoint (20/12/2026)

- Instalados por cima da versão de `improve-ui-responsiveness`: `lib/scrape_checkpoint.lua`, `lib/scrape_resume.lua`, `lib/scrape_prep.lua`, `lib/dashboard_state.lua`, `lib/ui_metrics.lua`, `scenes/main.lua`, `scripts/scrape_dashboard.py` (md5 conferido). Backup dos anteriores: `/mnt/sdcard/scrappy-ckpt-antes.tar`. Pacote: `/tmp/scrappy-ckpt-test.tar`, `/tmp/ckpt.md5`.
- `.scrappy/data/checkpoints/`: no primeiro start, os `scrape-job.0/.1` dos testes anteriores vão para `legacy/`; o job novo fica em `current/` e o anterior em `previous/`.
- `/mnt/sdcard/scrappy-resp-bench/ckpt-a2600-consumer/`: Consumer, pasta real `/mnt/sdcard/Roms/A2600` (602 entradas, só leitura), offline com o cache `atari2600` (236 ROMs), catálogo isolado. Monitor em `/tmp/resp-mon.pid`.
- `/mnt/sdcard/scrappy-resp-bench/ckpt-a2600-consumer/` coletado (9 linhas Timing; sources_unchanged=yes).
- `/mnt/sdcard/scrappy-resp-bench/ckpt-a2600-classic/`: Classic, mesma pasta A2600, offline, catálogo isolado; B + Resume e corte de energia. Monitor em `/tmp/resp-mon.pid` (some no corte de energia).
- `ckpt-a2600-classic` coletado (B, corte de energia e Resume; o log fica em `.scrappy/logs/scrappy-2026-12-20-14-49.log` e `-14-52.log`).

## Atualização — add-async-publication-and-isolated-workspaces (20/12/2026)

Enviado e confirmado por SSH (somente cópia; nada executado ainda):

| Caminho exato no RG35XX | Finalidade | Situação |
|---|---|---|
| `/tmp/responsiveness_bench.sh` | Script de medição (baseline × build novo) | Copiado em 20/12/2026; some no reboot |
| `/tmp/ui_bench.sh` | Monitor de RSS/CPU e smoke Classic/Consumer | Copiado em 20/12/2026; some no reboot |

Previstos (criados só quando o usuário executar os passos de `tests/async_publication_trace.md`; confirmar nomes exatos antes de qualquer limpeza):

| Caminho | Finalidade |
|---|---|
| `/tmp/ui_metrics.lua`, `/tmp/scrappy-async.tar` | Arquivos de envio (instrumentação do baseline e build novo) |
| `/mnt/sdcard/scrappy-resp-bench/prev-build/` | Backup de `lib`, `helpers` e `scenes` do build anterior (reversão) |
| `/mnt/sdcard/scrappy-resp-bench/async-base-a2600/`, `async-new-a2600/`, `async-new-a2600-cancel/` | Execuções A2600 real (catálogo isolado em `<nome>/catalogue`) |
| `/mnt/sdcard/scrappy-ui-bench/async-smoke-classic/`, `async-smoke-serial/`, `async-smoke-overlap/` | Smoke 3.3 (catálogo isolado) |
| `/mnt/sdcard/scrappy-workspace-tests/probe-*/` | Sonda 2.3 (cópias privadas dos caches, saídas e `report.json`) |
| `/tmp/scrappy-ws-config-*/` | Config/HOME privados da sonda (limpeza automática) |
| `<app>/data/engine-workspaces/` | Workspaces do motor durante uma execução isolada; removido ao fim de cada processo e na inicialização |

`config.ini` do app é regravado pelos `prep`: restaurar com `restore` ao terminar. Fora do escopo da limpeza: ROMs, catálogo real e instalação real (exceto os arquivos desta change, que têm backup em `prev-build`).
- `/mnt/sdcard/scrappy-resp-bench/async-base-a2600/` (20/12/2026): baseline 1.1 coletado (MDCD/segacd, 22 ROMs, build antigo); o nome diz A2600, mas a plataforma usada foi MDCD. Monitor parado. `/mnt/sdcard/scrappy-resp-bench/prev-build/`: backup do build anterior (lib helpers scenes). `config.ini` ainda com o prep (rodar `responsiveness_bench.sh restore` com o app fechado ao fim da 3.2/3.3).
- `/mnt/sdcard/scrappy-resp-bench/async-new-mdcd/` (20/12/2026): 3.2 build novo (MDCD/segacd), monitor em `/tmp/resp-mon.pid`. `/tmp/scrappy-async.tar`: pacote do build novo (já extraído).
- `/mnt/sdcard/scrappy-resp-bench/async-new-mdcd-b5/` (20/12/2026): 3.2 rodada com cache quente, lote 5 (`pipelineBatchTarget = 5` no config.ini; remover/`restore` ao fim). Monitor em `/tmp/resp-mon.pid`.
- `/mnt/sdcard/scrappy-workspace-tests/probe-ayi4sup2/` (20/12/2026): saída da sonda 2.3 (cópias privadas de cache atari2600 e segacd; ROMs reais só leitura). Pode ser apagada. `config.ini` original restaurado antes da sonda (`responsiveness_bench.sh restore`).
- `/mnt/sdcard/scrappy-ui-bench/async-smoke-{serial,overlap,classic}/` (20/12/2026): smoke 3.3 (romPath=/mnt/sdcard/Roms, catálogo isolado em cada pasta). `config.ini` alterado por `ui_bench.sh prep`; `responsiveness_bench.sh restore`/`config.ini.orig` em `scrappy-ui-bench` ao fim (app fechado).
- `config.ini` do app limpo em 20/12/2026 (sem cataloguePath/romPath/pipelineOverlap; consumer, lote 25). Cópia anterior em `/mnt/sdcard/scrappy-ui-bench/config.ini.pre-clean-20261220`. Os `config.ini.orig` de scrappy-ui-bench/scrappy-resp-bench são de 19/12 (lote 5/10) e não representam a config do usuário.

## optimize-batched-rom-fetch (20/12/2026)
- `/mnt/sdcard/scrappy-batched-fetch-tests/probe-k0avt6kn/` — sonda 1.2 offline (fixtures sintéticos e caches privados; ROMs reais intactas). Pode ser apagada depois do trace.
- `/tmp/bf-probe.out` — saída da sonda; `scripts/batched_fetch_probe.py` copiado para `<app>/scripts/` (build de teste).
- `/mnt/sdcard/scrappy-batched-fetch-tests/probe-dtfb5el3/` (20/12/2026): sonda 1.2/2.3 com o código do produto; substitui o probe-k0avt6kn (apagado). `/tmp/scrappy-bf.tar`: pacote do build de teste (extraído em `<app>`).
- `/mnt/sdcard/scrappy-batched-fetch-tests/{providers-rg627umc,sweep-igdb-r04fgivf,sweep-thegamesdb-qcwotk4v,sweep-screenscraper-zj_kcgkm}/` (20/12/2026): 1.3 e 4.2 com rede real (caches frios isolados + report.json; credenciais removidas). ~167 MB, apagar depois do trace. `/tmp/bf-*.out|pid`: logs das varreduras.
- `/mnt/sdcard/scrappy-batched-fetch-tests/{config.ini.bak-20261220,skyscraper_config.ini.bak-20261220}`: backups para restaurar (cacheFolder, scraperModule, chaves do teste). Caches isolados `app-cache-size*` e `/mnt/sdcard/scrappy-resp-bench/bf-app-*`: 4.2 com o app.
- 20/12/2026 (limpeza de `optimize-batched-rom-fetch`): apagados `app-cache-size*`, `providers-*`, `sweep-*`, `scrappy-resp-bench/bf-app-*`, `/tmp/scrappy-{bf,async}.tar`, `/tmp/bf-*` e `/tmp/resp-mon.pid`. **Pendente (app aberto):** restaurar `cataloguePath`/`romPath` do `config.ini` (sobra do prep Classic) e então apagar `scrappy-batched-fetch-tests/` (backups) e `scrappy-ui-bench/bf-smoke-classic`.
- 20/12/2026: limpeza concluída (app fechado): `cataloguePath`/`romPath` removidos, `scrapePipelineMode = consumer` restaurado, `scrappy-batched-fetch-tests/` e `scrappy-ui-bench/bf-smoke-classic` apagados. Nada pendente desta mudança.

## add-multi-provider-scheduling (21/12/2026)

| Caminho no RG35XX | Conteúdo |
|---|---|
| `/mnt/mmc/MUOS/application/ScrappyProviderBench20261221/` | Cópia com launcher de benchmark, código de teste, configurações privadas e logs. A instalação `Scrappy` permanece separada. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/` | ROMs copiadas, caches, saídas, catálogos e métricas das rodadas. `serial/` e `paralelo/` na raiz são da tentativa lançada via SSH. `menu/` é a matriz lançada pelo menu do muOS. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-paralelo-1/` | Repetição instrumentada. Além dos resultados de benchmark, `paralelo/slow-calls.tsv` registra chamadas lentas e `paralelo/ui-thread.tsv` e `ui-thread.stacks` registram o estado da thread principal. O launcher da cópia foi configurado para essa rodada. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-1/` | Rodada com pilhas nativas em `paralelo/native-stacks.jsonl`, medidas das chamadas e dados da mesma amostra de ROMs. O launcher da cópia passou a iniciar esta rodada. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-no-overlay-1/` | Rodada com as mesmas oito ROMs e `DISABLE_HW_OVERLAY=1` definido para o processo da cópia. A cópia contém `provider_present_no_overlay.py`, que o launcher usa para esse ensaio. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-async-wifi-1/` | Rodada sem overlay com o verificador de Wi-Fi em um worker do LÖVE. A cópia contém `bench_wifi_async.lua`, `provider_present_async_wifi.py` e o launcher para essa rodada. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-present-planned-cache-1/` | Rodada sem overlay, Wi-Fi no worker e cache físico reaproveitado do plano. A cópia contém `provider_present_planned_cache.py` e contadores das chamadas `io.popen()` no despacho. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-ui-futex-1/` | Repetição com captura de esperas longas em toda a thread da interface. As pilhas ficam em `paralelo/ui-futex-stacks.jsonl`. O launcher usa `provider_ui_futex.py` e o coletor `ui_futex_sample.py` dentro da cópia. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-ui-futex-2/` | Segunda repetição com o mesmo coletor e oito cópias com hashes idênticos. O launcher da cópia usa `provider_ui_futex_retry.py`. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-ui-futex-large-1/` | Rodada ampliada para 24 ROMs copiadas, 12 por provedor, com manifesto `roms.sha256` e captura de futex em `paralelo/ui-futex-stacks.jsonl`. O launcher da cópia usa `provider_ui_futex_large.py`. |
| `/mnt/sdcard/scrappy-multi-provider-scheduling-20261221/profile-ui-futex-large-serial-1/` | Comparação serial com cache frio, as mesmas 24 ROMs do paralelo e as mesmas rotas. O launcher da cópia usa `provider_ui_futex_large_serial.py`. |
| `/tmp/scrappy-provider-scheduling-20261221.tar` e `/tmp/scrappy-provider-bench-20261221.py` | Arquivo de código transferido via SSH e automação da tentativa inicial. Somem no reboot. |

Os backups `*.orig` e os arquivos de configuração dentro da cópia podem conter credenciais. Compartilhar apenas os resumos e diagnósticos filtrados. As amostras reais de ROM foram apenas lidas e copiadas.

### Smoke de release (22/12/2026)

| Caminho no RG35XX | Conteúdo |
|---|---|
| `/mnt/mmc/MUOS/application/ScrappyReleaseSmoke20261222/` | Cópia isolada com `lib/`, `scenes/` e `helpers/` iguais ao repositório, mais `release_smoke.py` e `release_smoke_driver.lua`. Pode conter credenciais. |
| `/mnt/sdcard/scrappy-release-smoke-20261222/` | Quatro ROMs copiadas, `base/` (configurações de partida, com credenciais), `runner.log` e `run-161055/` (35/35). |
| `/tmp/scrappy-release-smoke.tar` e `/tmp/smoke-init/` | Pacote e scripts de preparação. Somem no reboot. |

## add-parallel-scrape-producers (20/12/2026)

**Criados em 20/12/2026 via SSH** (build novo extraído em `<app>`, backup do anterior em `prev-build/prev.tar`; `roms/GBC` e `roms/MD` com 12 ROMs copiadas cada;
execuções `p1-b1-r1`, ... conforme o trace; provedor TheGamesDB). Confirmar os nomes exatos antes de qualquer limpeza:

| Caminho | Finalidade |
|---|---|
| `/tmp/scrappy-parallel.tar`, `/tmp/parallel_producers_bench.sh` | Pacote do build de teste e script de medição (somem no reboot) |
| `/mnt/sdcard/scrappy-parallel-producers/prev-build/prev.tar` | Backup do build anterior (reversão) |
| `/mnt/sdcard/scrappy-parallel-producers/roms/<pasta>/` e `roms/<pasta>.md5` | Cópias das ROMs de teste (as reais ficam só de leitura) |
| `/mnt/sdcard/scrappy-parallel-producers/<nome>/{catalogue,cache,params,res.csv,run.log,...}` | Uma execução 1×2 produtores: catálogo e cache frios isolados |
| `/mnt/sdcard/scrappy-parallel-producers/{config.ini.orig,skyscraper_config.ini.orig}` | Backups para `restore` (o `prep` regrava `config.ini` e o `cacheFolder` do `skyscraper_config.ini`) |
| `<app>/data/engine-workspaces/` | Workspaces do motor durante a execução; removidos ao fim de cada processo |

- 20/12/2026 (fim das medições de `add-parallel-scrape-producers`): `config.ini` e `skyscraper_config.ini` restaurados; apagados `roms/`, `cache/`, `catalogue/` de cada execução e `/tmp/scrappy-parallel.tar`. **Restam** em `/mnt/sdcard/scrappy-parallel-producers/`: `prev-build/prev.tar` (reverter o build), `*.orig`, e `p1-b1-r1|r2`, `p2-b1-r1|r2`, `p2-cancel`, `p2-samecache`, `p2-offline`, `p2-mixed` (só `run.log`, `res.csv`, `params`, md5; ~11 MB), mais `/tmp/parallel_producers_bench.sh`. Apagar a pasta inteira depois de conferir o trace.
