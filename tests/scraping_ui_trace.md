# UI de scraping e dashboard — evidências

## Validação local (Windows, LuaJIT 2.1 via `lupa`, 19/12/2026)

As 15 suítes de `tests/*.lua` passaram (incluindo as 11 anteriores, sem
regressão), mais a sintaxe de `scenes/main.lua` e `scenes/settings.lua`, e os 6
testes de `tests/test_scrape_dashboard.py` (`python -m unittest`).

- `test_scrape_settings` (1.1): config antiga sem chaves novas → Classic com
  `concurrentGeneration` preservado; Consumer sem override → lote 25 e
  concorrência 1 (um produtor + um consumidor); `pipeline` aceito como
  Consumer; lote inválido (`0`, `-3`, `51`, `2.5`, `abc`, `inf`, `nan`, `1e9`)
  rejeitado e restaurado para 25; alternância de modo grava só valores
  válidos; retomada desativável.
- `test_scrape_progress` (1.2): cache hit contado como *cached*, não download;
  gerada e não copiada avança *Generated* e não *Consolidated*; falha parcial
  (geração e consolidação) sem dupla contagem — categorias por ROM somam o
  total; cancelamento nunca vira "Completed"; estado *Stopping safely*;
  linhas de contagem curtas com 400 nomes longos (o label trunca o resto).
- `test_dashboard_state` + `test_scrape_dashboard.py` (2.1): campos v1
  intactos, `schema: 2` com `status`, `mode`, `counts`, `recovery`;
  fixtures `tests/fixtures/dashboard/v1_*.json` (cliente antigo) e
  `v2_stopping.json`; contagens consistentes; `userCreds`/config nunca saem
  (lista branca no Lua e no Python); valores hostis saneados.
- `test_scrape_recovery` (2.2): job compatível → Retomar (padrão), Execução
  nova ou Cancelar; Cancelar não abre job nem altera o journal; job
  incompatível → só Re-planejar ou Cancelar (retomada recusada); retomada
  desativada não pergunta.

Cancelamento cooperativo (2.2): B/Esc marca *Stopping safely...*, para de
admitir trabalho e encerra os processos no quadro seguinte; o término não
confirmado mantém o cache bloqueado e aparece no resumo; o dashboard recebe
`status: stopping` e depois `cancelled`/`stopped`, nunca `finished`.

## Tarefa 3.1 — aceitação no RG35XX (19/12/2026)

Aparelho com o código da branch `feat/scraping-ui-and-dashboard` (versão
anterior salva em `/mnt/sdcard/scrappy-ui-bench/app-antes-deploy.tar`),
seleção PS + PSP (56 ROMs, a mesma 1 pulada em todas; inclui caminhos PSP e
uma subpasta com espaços e parênteses), cache já aquecido, catálogo isolado
por execução em `/mnt/sdcard/scrappy-ui-bench/<nome>/catalogue`, um gerador
(`concurrentGeneration = 1`). Coleta com [`tests/ui_bench.sh`](ui_bench.sh):
`prep` grava e confere o config, `mon` amostra CPU/memória a cada 2 s,
`collect` guarda log e md5 do catálogo, `report` lê modo/lote/destino do log.

| métrica | classic2 | consumer2 | consumer-ov2 | retomada |
|---|---|---|---|---|
| modo (log) / lote / overlap | classic / 25 / 0 | consumer / 25 / 0 | consumer / 25 / 1 | consumer / 3 / 0 |
| cópias no catálogo certo | 165/165 | 165/165 | 165/165 | 165/165 |
| duração | 222 s | **107 s** | **105 s** | 126 s (com pausa) |
| resultado | Completed 55/56 | Completed 55/56 | Completed 55/56 | Completed 55/56 |
| cache hits / downloads | 55 / 0 | 55 / 0 | 55 / 0 | 46 / 0 |
| gerados / consolidados | 55 / 55 | 55 / 55 | 55 / 55 | 46 / 46 |
| retomados (sem regerar) | 0 | 0 | 0 | **9** |
| CPU média / pico | 41% / 80% | 32% / 52% | 31% / 53% | — |
| pico mem. sistema | 258 MB | 282 MB | 259 MB | — |
| pico love / Skyscraper | 156 / 131 MB | 152 / 127 MB | 131 / 127 MB | — |
| Skyscrapers simultâneos | 1 | 1 (0/82 amostras com 2) | 1 (0/85) | — |
| md5 vs classic2 | base | **0 diferenças** | **0 diferenças** | **0 diferenças** |

- **Saída:** os quatro catálogos (165 arquivos, 24 448 KB) são idênticos byte
  a byte.
- **Tempo:** Consumer levou 52% menos que Classic com o mesmo número de
  geradores, e com menos CPU.
- **Recursos:** sem regressão. O app e o Skyscraper ficaram iguais ou menores.
  O pico do sistema oscila cerca de 25 MB entre execuções.
- **Retomada:**
  - B no meio da execução mostrou *Stopping safely* e depois `Partial run (not
    complete): 9 of 56` (`Cancelled: 47`).
  - Start de novo abriu o popup. A escolha *Resume* retomou o mesmo job
    (`1797703830-7328`) e terminou com `Completed: 55 of 56` e
    `Resumed (verified, not regenerated): 9`.
  - Foram 9 tarefas Skyscraper antes da parada e 46 depois. Nenhuma das 9 ROMs
    retomadas foi regerada.
- **Limitação:**
  - Com o cache cheio não houve busca para sobrepor à geração. Por isso a
    execução com `pipelineOverlap=1` nunca teve 2 processos e não mediu o ganho
    da sobreposição entre caches. Medir isso exige uma execução com cache frio
    (rede e cotas do ScreenScraper).
  - O que esta bateria garante para o OV é só a ausência de regressão: mesma
    saída, mesmos recursos e no máximo 2 processos.

Achados do roteiro, já corrigidos no script:
- O app grava `chave = valor` e o parser fica com a última ocorrência. O
  `prep` antigo só apagava `chave=`, e por isso as três primeiras execuções
  rodaram como classic com lote 5. Agora o `prep` confere os valores efetivos
  e o `report` lê o modo do log.
- `find -exec {} +` não funciona no BusyBox, e os md5 saíam vazios.

### Restauração

Config original em `/mnt/sdcard/scrappy-ui-bench/config.ini.orig`
(`sh /tmp/ui_bench.sh restore`, com o app fechado). Código anterior em
`app-antes-deploy.tar`.

Critério: Consumer continua opt-in (padrão Classic, rótulo "experimental").
