# Evidências do bloqueio por cache de plataforma

## Validação local (LuaJIT/lupa)

`tests/test_cache_lock.lua` cobre a identidade do cache (aliases de caminho e de
plataforma, `-d`, caminhos ambíguos ⇒ chave global) e a posse exclusiva
(fetch+geração, geração+geração, cancelamento, término incerto).
`tests/test_scrape_pipeline.lua` cobre o escalonador:

- modo serial (padrão, `pipelineOverlap=0`): nenhum processo simultâneo, nem em
  caches distintos;
- sobreposição habilitada: no máximo um produtor e um consumidor, somente em
  caches distintos; o produtor avança durante um lote longo em outro cache e o
  consumidor avança enquanto o produtor trabalha;
- mesmo cache com sobreposição habilitada: o lote em andamento termina antes do
  fetch, o fim do lote cede a vez ao produtor desse cache e o lote seguinte
  espera o fetch terminar (alternância sem acesso simultâneo);
- cancelamento com dois processos ativos retém os dois caches até o término
  confirmado.

`tests/test_pipeline_workers.lua` continua provando que Classic e Pipeline
serial produzem o mesmo resultado no ledger.

## Fallback

- `scrapePipelineMode=classic` continua sendo o padrão.
- No modo `pipeline`, a sobreposição só é ativada com `pipelineOverlap=1`; o
  padrão `0` mantém o escalonador serial.
- Qualquer chave ambígua (`cacheFolder` ausente, vazio, relativo, por plataforma
  ou `readlink` sem resposta) usa a chave global e serializa tudo, mesmo com a
  sobreposição ativa.

## Compartilhamento global do motor (a confirmar no aparelho)

O probe compara o HOME privado (`~/.skyscraper`) antes e depois de cada modo e
lista em `engine_global_shared` todo arquivo criado ou alterado durante a
execução com sobreposição. Esses arquivos ficam fora do bloqueio por cache:
qualquer item listado que seja escrito pelas duas fases precisa ser analisado
antes de recomendar `pipelineOverlap=1`. Até o resultado do aparelho, o
compartilhamento global é considerado **não validado** e a sobreposição fica
desligada por padrão.

Saídas: cada plataforma gera em pasta própria (`output/<plataforma>`), e o fetch
não grava lista de jogos de catálogo, portanto PSP e NEOGEO não compartilham
arquivos de saída.

## Teste isolado PSP/NEOGEO no RG35XX — PENDENTE

`scripts/cache_lock_probe.py` executa o escalonador real
(`lib/scrape_pipeline.lua` + `lib/cache_lock.lua`, com `readlink -f` do
aparelho) no LuaJIT instalado e o Skyscraper real. Cada modo (`serial` e
`overlap`) usa cópias próprias dos dois caches, HOME/configuração privados e
pastas de saída próprias; os caches, ROMs e o catálogo reais não são alterados.
Itens NEOGEO já em cache são gerados (offline) enquanto ROMs PSP são buscadas
online (`--refresh`), depois geradas. O relatório compara:

- sobreposições de processos (`serial` sem nenhuma; `overlap` com pelo menos
  uma entre caches distintos e nenhuma no mesmo cache);
- validade final de `db.xml`/`quickid.xml` e conjuntos de chaves por cache
  entre os dois modos;
- resultados por item e contagem de PNGs por plataforma;
- caches e ROMs de origem inalterados; chave igual para o link simbólico do
  cache (alias); leituras transitórias de XML (registradas, não tratadas como
  corrupção).

Pré-requisitos: Scrappy fechado, Wi-Fi ativo e credenciais ScreenScraper
configuradas no Scrappy (copiadas só para o diretório temporário privado). O
teste faz duas buscas online por ROM PSP escolhida (uma por modo).

### Passo 1 — Windows PowerShell (na pasta `scrappy` do repositório)

Empacota somente os arquivos necessários:

```powershell
tar -cf "$env:TEMP\scrappy-lock-test.tar" lib helpers scenes/main.lua scripts/run_lua_tests.py scripts/parallel_cache_probe.py scripts/cache_lock_probe.py tests
```

### Passo 2 — Windows PowerShell

```powershell
scp "$env:TEMP\scrappy-lock-test.tar" root@192.168.100.19:/tmp/scrappy-lock-test.tar
```

### Passo 3 — muOS SSH shell (`ssh root@192.168.100.19`)

Extração isolada, verificação de sintaxe e suítes Lua:

```sh
mkdir /tmp/scrappy-lock-test && tar -xf /tmp/scrappy-lock-test.tar -C /tmp/scrappy-lock-test && cd /tmp/scrappy-lock-test
LIB=/run/muos/storage/application/Scrappy/.scrappy/bin/libs.aarch64/libluajit-5.1.so.2
python3 scripts/run_lua_tests.py --lua-lib "$LIB" syntax:scenes/main.lua syntax:lib/scrape_pipeline.lua syntax:lib/cache_lock.lua tests/test_cache_lock.lua tests/test_scrape_pipeline.lua tests/test_pipeline_workers.lua
readlink -f -- /mnt/sdcard; readlink -f -- /run/muos/storage/application/Scrappy/.scrappy
```

### Passo 4 — muOS SSH shell

Escolha duas ROMs PSP pequenas (evite ISOs grandes: o fetch calcula o checksum
do arquivo):

```sh
ls -laS /mnt/sdcard/Roms/PSP | tail -n 15
```

Substitua `<ROM1>` e `<ROM2>` pelos nomes exatos (entre aspas simples) e
execute com o Scrappy fechado:

```sh
cd /tmp/scrappy-lock-test && python3 scripts/cache_lock_probe.py --fetch-rom '<ROM1>' --fetch-rom '<ROM2>'
```

### Passo 5 — muOS SSH shell (inventário somente leitura)

```sh
for p in /tmp/scrappy-lock-test.tar /tmp/scrappy-lock-test /tmp/scrappy-lock-config-* /mnt/sdcard/scrappy-lock-tests /mnt/sdcard/scrappy-lock-tests/probe-*; do if [ -e "$p" ]; then du -sh "$p"; ls -ld "$p"; fi; done
```

### O que enviar de volta

1. Saída completa do passo 3 (cinco `OK` esperados e os dois `readlink`).
2. Saída completa do passo 4: linhas `start`/`end`, o caminho `Probe output` e o
   JSON final (`checks`, `passed`, `overlaps`, `xml_read_errors`,
   `engine_global_shared`).
3. Saída do passo 5.

O `report.json` completo fica em `<Probe output>/report.json` (pode ser grande:
contém as chaves dos caches). Se for pedido, copie-o com Windows PowerShell:
`scp root@192.168.100.19:<Probe output>/report.json "$env:TEMP\scrappy-lock-report.json"`.

### Resultado — executado no RG35XX em 18/12/2026

**Aprovado** (`passed: true`, 13/13 checks). Execução válida:
`/mnt/sdcard/scrappy-lock-tests/probe-7s2rf6h_/` (`report.json` na raiz).
NEOGEO: `2020bb.zip`, `3countb.zip`, `androdun.zip` (geração offline);
PSP: `Ridge Racer.cso`, `Bomberman (US).iso` (fetch online + geração).

- Passo 3: sintaxe de `scenes/main.lua`, `lib/scrape_pipeline.lua` e
  `lib/cache_lock.lua` OK; as três suítes Lua passaram no LuaJIT do aparelho.
- Modo `serial`: sete processos em sequência, nenhuma sobreposição.
- Modo `overlap`: três sobreposições, todas entre caches distintos
  (`fetch-4-psp` com `generate-1/2/3-neogeo`, de 14,0 s, 8,9 s e 9,0 s); nenhuma
  sobreposição no mesmo cache. O fetch de `Bomberman` só começou após o fim do
  fetch anterior (no máximo um produtor), e as gerações PSP só depois dos dois
  fetches (alternância no mesmo cache).
- Chaves de cache distintas e não globais; o link simbólico do cache PSP
  resolveu para a mesma chave nos dois modos.
- `db.xml`/`quickid.xml` finais válidos, mesmos conjuntos de chaves, mesmos
  resultados e mesma contagem de PNGs nos dois modos; nenhuma leitura
  transitória de XML inválido (`xml_read_errors: 0`).
- Caches de origem e ROMs inalterados.

Tentativa anterior `probe-ew2ci2ke`: o probe abortou após a primeira geração
serial (`Scheduler stalled with nothing running`) por um erro do próprio probe:
a checagem de travamento rodava logo após uma conclusão, antes de pedir o
próximo lançamento. Corrigido em `scripts/cache_lock_probe.py`; o escalonador
não foi alterado.

### Compartilhamento global do motor (observado)

Arquivos do HOME (`~/.skyscraper`) criados ou alterados na execução com
sobreposição:

| Arquivo | Escopo | Avaliação |
|---|---|---|
| `skipped-neogeo-cache.txt`, `skipped-psp-cache.txt` | Um por plataforma | Cada fase escreve o da sua plataforma; com caches distintos não há escrita concorrente no mesmo arquivo |
| `artwork.xml` | Global do motor | Não coberto pelo bloqueio por cache. Foi criado/alterado durante a execução mesmo com `-a` explícito na geração, e o relatório não identifica qual processo o escreveu; duas execuções simultâneas podem escrever o mesmo arquivo. Nesta execução o resultado final foi idêntico, mas isso não prova segurança geral |

Compartilhamento **não suportado** pelo bloqueio: `~/.skyscraper/artwork.xml`
(e qualquer arquivo global do HOME do motor). Por isso a sobreposição continua
opcional: `pipelineOverlap=0` por padrão (escalonador serial), `scrapePipelineMode=classic`
como modo padrão, e chaves ambíguas continuam serializando tudo. Não executar
Skyscraper manualmente enquanto o Scrappy estiver rodando.
