# Consolidação incremental — evidências

## Validação local no aparelho (aprovada, 18/12/2026)

Sintaxe de `scenes/main.lua`, `helpers/artwork.lua` e `lib/skyscraper.lua` e
as suítes `test_catalogue_publish`, `test_consolidation_work`,
`test_consolidation_batch`, `test_rom_path_workers`, `test_scrape_pipeline`,
`test_pipeline_workers` e `test_fault_isolation` passaram com o LuaJIT do
Scrappy, em `/tmp/scrappy-consolidation-test/`.

## Tarefa 3.1 — execução real interrompida (em andamento)

Objetivo: no app real, com catálogo isolado e lote de 3 ROMs, interromper a
execução depois do primeiro lote e verificar que (a) as imagens já
consolidadas abrem, (b) nenhum arquivo incompleto conta como arte do
catálogo e (c) a contagem do log bate com os arquivos.

O catálogo real (`/run/muos/storage/info/catalogue`) não é tocado: o
`cataloguePath` de `[overrides]` aponta para uma pasta de teste. A instalação
real recebe a versão desta change, com backup antes e restauração depois.

### Passo 0 — inspeção somente leitura (muOS SSH shell)

Decide o que instalar (comparando com o repositório), qual plataforma usar e
se há espaço. Não cria nem altera arquivos.

```sh
cd /run/muos/storage/application/Scrappy/.scrappy
md5sum main.lua conf.lua globals.lua lib/*.lua lib/backend/*.lua lib/gui/*.lua helpers/*.lua scenes/*.lua
grep -nE '^\[|^(scrapePipelineMode|pipelineBatchTarget|pipelineOverlap|parseCache|concurrentGeneration|romPath|cataloguePath)=' config.ini
grep -nE '^(gameListFolder|cacheFolder)=' skyscraper_config.ini
for d in /mnt/sdcard/[Rr][Oo][Mm][Ss]/* /mnt/mmc/[Rr][Oo][Mm][Ss]/*; do [ -d "$d" ] && echo "$(ls "$d" | wc -l) $d"; done
df -h /mnt/sdcard /run/muos/storage
pidof love; ps | grep -i '[s]kyscraper'
```

### Resultado do passo 0 (18/12/2026)

- Os 46 arquivos Lua instalados batem exatamente com o commit `e0ced57`: o
  aparelho ainda não tem `6933838` (renderização) nem as quatro changes
  arquivadas. Como `scenes/main.lua` depende delas, instalamos `lib`,
  `helpers` e `scenes` inteiros da árvore de trabalho (`main.lua`, `conf.lua`
  e `globals.lua` não mudaram).
- `config.ini` não tem chaves de pipeline (padrão: classic, lote 25) e
  `[overrides]` está vazio. Definimos `romPath` e `cataloguePath`: sem os dois,
  uma união em `/mnt/union` faria o app ignorar o `cataloguePath`.
- Plataforma escolhida: PSP (17 ROMs em `/mnt/sdcard/Roms/PSP`, 6 lotes de 3).
- 8,2 GB livres em `/mnt/sdcard`; app e Skyscraper fechados.

### Passo 1 — Windows PowerShell (pasta `scrappy`)

```powershell
tar -cf "$env:TEMP\scrappy-consolidation-install.tar" lib helpers scenes
```

```powershell
scp "$env:TEMP\scrappy-consolidation-install.tar" root@192.168.100.19:/tmp/scrappy-consolidation-install.tar
```

### Passo 2 — muOS SSH shell: backup, instalação e configuração

O backup precisa dar certo antes de qualquer extração (`&&`). `mkdir` falha se
o backup já existir, para nunca sobrescrevê-lo.

```sh
cd /run/muos/storage/application/Scrappy/.scrappy && ! pidof love
B=/mnt/sdcard/scrappy-consolidation-backup
! pidof love && mkdir "$B" && tar -cf "$B/install-e0ced57.tar" lib helpers scenes config.ini && md5sum config.ini > "$B/config.md5" && tar -xf /tmp/scrappy-consolidation-install.tar -C . && echo INSTALADO
md5sum lib/catalogue_publish.lua lib/consolidation_batch.lua lib/consolidation_work.lua lib/scrape_pipeline.lua helpers/artwork.lua scenes/main.lua lib/skyscraper.lua
awk '{print} /^\[main\]/{print "pipelineBatchTarget=3"} /^\[overrides\]/{print "romPath=/mnt/sdcard/Roms"; print "cataloguePath=/mnt/sdcard/scrappy-consolidation-catalogue"}' config.ini > config.ini.new && mv config.ini.new config.ini
mkdir -p /mnt/sdcard/scrappy-consolidation-catalogue
grep -nE '^\[main\]|^\[overrides\]|pipelineBatchTarget|romPath|cataloguePath' config.ini
grep -nE 'gameListFolder|cacheFolder' skyscraper_config.ini
```

Hashes esperados:

```
97208459f72cc2a03a4a6138e13a130a  lib/catalogue_publish.lua
c154836d298e1b1bf43f7311c426d8e9  lib/consolidation_batch.lua
70c7625d4b48924e5535deb82210e35f  lib/consolidation_work.lua
769e30b157a6d75e6409072d93b047ad  lib/scrape_pipeline.lua
683905a9060bf2051b5841b16ad8ef2a  helpers/artwork.lua
c2738833602a55c0b88a52e25e18cfca  scenes/main.lua
5e8a71c225fbffad572061c3b44f8c8c  lib/skyscraper.lua
```

### Passo 3 — no aparelho

Abrir o Scrappy, deixar marcada **só a plataforma PSP** e iniciar o scrape
(Wi-Fi ligado, caso alguma ROM ainda não esteja no cache). Não interromper
pelo app.

### Passo 4 — muOS SSH shell: interrupção abrupta

Rodar assim que o scrape começar. Espera o primeiro lote (3 linhas
`Consolidated` no log), aguarda 8 s para o segundo lote estar em geração
e encerra o app à força, como uma queda.

```sh
cd /run/muos/storage/application/Scrappy/.scrappy
L=$(ls -t logs/scrappy-*.log | head -1); echo "$L"
while :; do n=$(grep -c ') Consolidated ' "$L"); echo "$(date +%T) consolidated=$n"; [ "$n" -ge 3 ] && break; sleep 1; done
sleep 8; date +%T; kill -9 $(pidof love); sleep 1; pkill -9 -f "[Ss]kyscraper"; sleep 1; pidof love; ps | grep -i '[s]kyscraper'; echo ENCERRADO
```

Resultado (18/12/2026): o log chegou a 1 linha `Consolidated` às 22:08:50 e
a 3 às 22:08:51 (primeiro lote). O app foi encerrado com `kill -9` às
22:08:59; depois disso nenhum processo `love` ou Skyscraper continuou rodando.

### Passo 5 — muOS SSH shell: verificação

```sh
cd /run/muos/storage/application/Scrappy/.scrappy
L=$(ls -t logs/scrappy-*.log | head -1); echo "$L"
grep -E ') (Consolidated|NOT consolidated|Copying artwork) ' "$L"
python3 - /mnt/sdcard/scrappy-consolidation-catalogue <<'PY'
import os, sys
root = sys.argv[1]; ok = 0; bad = []; tmp = []
end = b"\x00\x00\x00\x00IEND\xaeB`\x82"
for d, _, files in os.walk(root):
    for f in files:
        p = os.path.join(d, f)
        if ".scrappy-tmp-" in f:
            tmp.append(p); continue
        if f.lower().endswith(".png"):
            b = open(p, "rb").read()
            if b[:8] == b"\x89PNG\r\n\x1a\n" and b[-12:] == end: ok += 1
            else: bad.append(p)
print("png_completos", ok, "png_incompletos", len(bad), "temporarios", len(tmp))
for p in bad + tmp: print("  ", p)
PY
find /mnt/sdcard/scrappy-consolidation-catalogue -type f | sort
W=$(sed -n 's/^gameListFolder *= *"\{0,1\}\([^"]*\)"\{0,1\}.*/\1/p' skyscraper_config.ini | head -1)/.scrappy-work; echo "$W"; ls "$W"/* 2>/dev/null | head -20
```

Aprovação: `png_incompletos 0`, `temporarios 0` (ou só temporários, nunca
contados como `<título>.png`), cada título `Consolidated` com suas imagens e
nenhum título sem `Consolidated` no catálogo.

Resultado (18/12/2026) — **aprovado**:

- Log `logs/scrappy-2026-12-18-21-40.log`: exatamente 3 linhas `Consolidated`
  (Bloons, Bomberman (US) e Castlevania X, entre 22:08:50.143 e 22:08:50.770)
  e nenhum `NOT consolidated`.
- Catálogo isolado: só esses 3 jogos, cada um com `box`, `grid` e `text`. A
  template atual gera apenas a capa, por isso não há `preview` nem `splash`.
- `png_completos 6 png_incompletos 0 temporarios 0`. Os textos têm 453, 906 e
  775 bytes.
- `.scrappy-work/run-1/` tem 5 diretórios de tarefa. Os 3 consolidados ainda
  estão lá porque a limpeza só roda no fim normal da execução; a próxima
  execução apaga a pasta inteira. Pelo menos um jogo do segundo lote
  (`God of War  Chains of Olympus`, com dois espaços no nome) tem capa gerada
  na sua pasta e **não** está no catálogo.
- O Skyscraper 3.21.2 grava `metadata.pegasus.txt` direto na pasta passada em
  `-g`, sem subpasta da plataforma; `metadata_files` já testa esse caminho
  primeiro.

### Passo 6 — muOS SSH shell: restauração

Volta a instalação e o `config.ini` ao estado do passo 0. O catálogo isolado
e o backup ficam como evidência até a limpeza.

```sh
cd /run/muos/storage/application/Scrappy/.scrappy && ! pidof love
B=/mnt/sdcard/scrappy-consolidation-backup
! pidof love && tar -tf "$B/install-e0ced57.tar" > /dev/null && rm -rf lib helpers scenes && tar -xf "$B/install-e0ced57.tar" -C . && md5sum -c "$B/config.md5" && echo RESTAURADO
md5sum scenes/main.lua helpers/artwork.lua lib/skyscraper.lua
```

Esperado: `84c166c240d5df3f21c1f96b3299f015` (main),
`4051452eccf0db10c005fb5a0a831407` (artwork),
`7e8d7e8db73046447111d0cdead05be2` (skyscraper).

Resultado (18/12/2026): `config.ini: OK`, `RESTAURADO` e os três hashes
batem com `e0ced57`. A instalação voltou ao estado do passo 0. Backup,
catálogo isolado e `.scrappy-work/run-1/` continuam no aparelho como
evidência.
