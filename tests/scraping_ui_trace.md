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

## Tarefa 3.1 — aceitação no RG35XX (pendente)

Requer o aparelho. Mesmo método das changes anteriores: catálogo isolado,
backup da instalação antes e restauração depois.

### Passo 1 — Windows PowerShell (pasta `scrappy`)

```powershell
tar -cf "$env:TEMP\scrappy-ui-install.tar" lib helpers scenes scripts
```

```powershell
scp "$env:TEMP\scrappy-ui-install.tar" root@192.168.100.19:/tmp/scrappy-ui-install.tar
```

### Passo 2 — muOS SSH: backup e instalação

```sh
cd /run/muos/storage/application/Scrappy/.scrappy && ! pidof love
B=/mnt/sdcard/scrappy-ui-backup
mkdir "$B" && tar -cf "$B/install.tar" lib helpers scenes scripts config.ini && md5sum config.ini > "$B/config.md5" && tar -xf /tmp/scrappy-ui-install.tar -C . && echo INSTALADO
```

### Passo 3 — roteiro (para cada modo: Settings > Performance > Classic / Consumer)

1. Catálogo isolado (`cataloguePath` em `[overrides]`), só PSP marcada (nomes
   com espaço/colchetes), "Scrape All". Medir em paralelo:
   `while pidof love >/dev/null; do date +%T; free -m | sed -n 2p; top -bn1 | head -15; sleep 5; done > /tmp/ui-<modo>.res`
2. Consumer com `pipelineBatchTarget=3`: conferir no log lotes do mesmo cache
   (`Consolidated`) e, com duas plataformas, sobreposição entre caches
   distintos (`pipelineOverlap=1`).
3. Interromper (B) depois do primeiro lote: tela mostra *Stopping safely...*,
   resumo "Partial run"; dashboard mostra *Cancelled (partial run)*. Iniciar de
   novo: popup oferece Retomar; conferir *Resumed* > 0 e nada regerado.
4. Comparar saídas Classic × Consumer:
   `cd <catálogo>/<PSP> && find . -type f -exec md5sum {} + | sort -k2 > /tmp/ui-<modo>.md5`,
   depois `diff /tmp/ui-classic.md5 /tmp/ui-consumer.md5`.
5. Registrar tempo total, pico de memória/CPU e o resumo final de cada modo
   neste arquivo.

### Passo 4 — restauração

```sh
cd /run/muos/storage/application/Scrappy/.scrappy && ! pidof love && tar -xf /mnt/sdcard/scrappy-ui-backup/install.tar -C . && md5sum -c /mnt/sdcard/scrappy-ui-backup/config.md5
```

Critério: Consumer continua opt-in (padrão Classic, rótulo "experimental")
até este roteiro passar sem diferença de saída e sem regressão de recursos.
