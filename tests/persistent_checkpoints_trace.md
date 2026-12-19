# Checkpoints persistentes — evidências

## Validação local (Windows, LuaJIT 2.1 via `lupa`, 19/12/2026)

Sintaxe de `scenes/main.lua`, `lib/scrape_resume.lua`, `lib/scrape_checkpoint.lua`
e `lib/scrape_ledger.lua` e as 11 suítes de `tests/` passaram, incluindo:

- `test_scrape_checkpoint`: esquema sem segredos, gravação interrompida,
  gravação truncada informada como sucesso, slot corrompido com recuo para a
  geração anterior e preservação do arquivo corrompido para diagnóstico.
- `test_scrape_resume`: interrupção antes e depois da verificação (cache e
  publicação), agrupamento das fases não verificadas, ROM inalterada (pula),
  imagem ausente ou trocada (reparo), ROM alterada, perfil alterado (exige
  decisão), recomeço explícito sem tocar no catálogo, dono único do journal e
  journal ilegível (reconciliação só por evidência).

Journal no aparelho: `<instalação>/data/checkpoints/scrape-job.{0,1}` (mais
`.tmp`, `.previous` e `.corrupt-*` quando aplicável). `resumeJobs=0` em
`[main]` desativa a retomada. A tela de escolha para job incompatível fica para
a change `update-scraping-ui-and-dashboard` (tarefa 2.2); até lá o app recomeça
sem pular nada e registra a escolha no log.

## Tarefa 3.1 — interrupção e retomada no app real (aprovada e restaurada, 19/12/2026)

Mesmo método da consolidação incremental: catálogo isolado, PSP, lote de 3,
backup da instalação antes e restauração depois.

### Passo 1 — Windows PowerShell (pasta `scrappy`)

```powershell
tar -cf "$env:TEMP\scrappy-checkpoint-install.tar" lib helpers scenes
```

```powershell
scp "$env:TEMP\scrappy-checkpoint-install.tar" root@192.168.100.19:/tmp/scrappy-checkpoint-install.tar
```

### Passo 2 — muOS SSH shell: backup, instalação e configuração

```sh
cd /run/muos/storage/application/Scrappy/.scrappy && ! pidof love
B=/mnt/sdcard/scrappy-checkpoint-backup
! pidof love && mkdir "$B" && tar -cf "$B/install.tar" lib helpers scenes config.ini && md5sum config.ini > "$B/config.md5" && tar -xf /tmp/scrappy-checkpoint-install.tar -C . && echo INSTALADO
ls data/checkpoints 2>/dev/null; echo "checkpoints-antes=$?"
awk '{print} /^\[main\]/{print "pipelineBatchTarget=3"} /^\[overrides\]/{print "romPath=/mnt/sdcard/Roms"; print "cataloguePath=/mnt/sdcard/scrappy-checkpoint-catalogue"}' config.ini > config.ini.new && mv config.ini.new config.ini
mkdir -p /mnt/sdcard/scrappy-checkpoint-catalogue
grep -nE '^\[main\]|^\[overrides\]|pipelineBatchTarget|romPath|cataloguePath|resumeJobs' config.ini
```

### Passo 3 — no aparelho

Abrir o Scrappy, deixar marcada **só PSP** e iniciar o scrape.

### Passo 4 — muOS SSH shell: queda depois do primeiro lote

```sh
cd /run/muos/storage/application/Scrappy/.scrappy
L=$(ls -t logs/scrappy-*.log | head -1); echo "$L"
while :; do n=$(grep -c ') Consolidated ' "$L"); echo "$(date +%T) consolidated=$n"; [ "$n" -ge 3 ] && break; sleep 1; done
sleep 8; date +%T; kill -9 $(pidof love); sleep 1; pkill -9 -f "[Ss]kyscraper"; sleep 1; pidof love; ps | grep -i '[s]kyscraper'; echo ENCERRADO
ls -la data/checkpoints
for s in 0 1; do f=data/checkpoints/scrape-job.$s; [ -f "$f" ] && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); from collections import Counter; print(sys.argv[1], "gen", d["generation"], "finished", d["finished"], dict(Counter(r["phase"] for r in d["rows"].values())))' "$f"; done
grep -ciE 'password|passwd|user=|token' data/checkpoints/scrape-job.* ; echo "segredos(0=ok)"
```

Esperado: um slot com `finished False`, 3 linhas `consolidated` e o resto
`pending`/`generating`/`cache-ready`; contagem de segredos `0`.

### Passo 5 — no aparelho: retomada

Abrir o Scrappy de novo (mesma template, só PSP) e iniciar o scrape. Deixar
terminar normalmente.

### Passo 6 — muOS SSH shell: verificação

```sh
cd /run/muos/storage/application/Scrappy/.scrappy
L=$(ls -t logs/scrappy-*.log | head -1); echo "$L"
grep -E 'Checkpoint|Resumed|Generated [0-9]+ Skyscraper tasks' "$L"
grep -E ') (Consolidated|NOT consolidated) ' "$L" | sed 's/^\[[^]]*\] ([^)]*) //' | sort | uniq -c
grep -E 'Total: [0-9]+|Consolidated: [0-9]+ [|]' "$L" | tail -2
python3 - /mnt/sdcard/scrappy-checkpoint-catalogue <<'PY'
import os, sys
root = sys.argv[1]; ok = 0; bad = []; tmp = []
end = b"\x00\x00\x00\x00IEND\xaeB`\x82"
for d, _, files in os.walk(root):
    for f in files:
        p = os.path.join(d, f)
        if ".scrappy-tmp-" in f: tmp.append(p); continue
        if f.lower().endswith(".png"):
            b = open(p, "rb").read()
            if b[:8] == b"\x89PNG\r\n\x1a\n" and b[-12:] == end: ok += 1
            else: bad.append(p)
print("png_completos", ok, "png_incompletos", len(bad), "temporarios", len(tmp))
for p in bad + tmp: print("  ", p)
PY
ls /mnt/sdcard/scrappy-checkpoint-catalogue/*/box | wc -l
for s in 0 1; do f=data/checkpoints/scrape-job.$s; [ -f "$f" ] && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); from collections import Counter; print(sys.argv[1], "gen", d["generation"], "finished", d["finished"], dict(Counter(r["phase"] for r in d["rows"].values())))' "$f"; done
```

Aprovação: log com `Checkpoint job … (resume)` e `Resumed (verified, not
regenerated): 3`; nenhum dos 3 jogos do primeiro lote aparece de novo como
`Consolidated` na segunda execução; os demais jogos PSP terminam
`Consolidated` (ou com falha explicada); `png_incompletos 0`,
`temporarios 0`; journal mais recente com `finished True`.

### Passo 7 — muOS SSH shell: restauração

```sh
cd /run/muos/storage/application/Scrappy/.scrappy && ! pidof love
B=/mnt/sdcard/scrappy-checkpoint-backup
! pidof love && tar -tf "$B/install.tar" > /dev/null && rm -rf lib helpers scenes && tar -xf "$B/install.tar" -C . && md5sum -c "$B/config.md5" && echo RESTAURADO
```

O journal em `data/checkpoints/` fica como evidência até a limpeza (a versão
restaurada não o lê).

### Resultado (19/12/2026) — **aprovado**

Três execuções em PSP (16 ROMs, todas já no cache), com catálogo isolado:

| Execução | Log / job | O que aconteceu |
|---|---|---|
| A | `scrappy-2026-12-19-10-21.log`, job `1797690093-cbca` | Terminou normalmente antes do passo 4: às 10:22:19 o log já tinha 16 `Consolidated`. O `kill -9` das 10:22:27 atingiu o app parado. Journal: geração 8, `finished True`, 16 `consolidated`. |
| B | job `1797690205-8f26` (começou como `fresh`, porque A estava concluída) | Interrompida no meio: o usuário saiu do app durante o scrape. `love.quit` só encerra os processos (`skyscraper.shutdown`), sem `halt_scraping` nem gravação do journal, então para o checkpoint é o mesmo que uma queda. Journal: gerações 12/13, `finished False`, 8 `consolidated` e 8 `generating`. |
| C | `scrappy-2026-12-19-10-24.log` | `Checkpoint job 1797690205-8f26 (resume)`. |

Resultado da execução C (a retomada):

- `Resumed (verified, not regenerated): 8`: são exatamente as 8 ROMs
  `consolidated` em B (Bloons, Bomberman, Castlevania X, God of War, GTA VCS,
  Mega Man MHX, MGS Peace Walker e Metal Slug XX). Nenhuma delas tem
  `Consolidated` no log de C.
- As 8 que estavam `generating` em B (Tekken 6, Wipeout Pulse, WipEout Pure,
  tekken 5, Ridge Racer, Pac-Man CE, NFS ProStreet e Ultimate Ghosts n
  Goblins) foram geradas e consolidadas uma vez cada.
- Resumo: `Total: 16 | Success: 8 | Failed: 0 | Skipped: 8 | Pending: 0` e
  `Consolidated: 8 | Not consolidated: 0`.
- Catálogo: `png_completos 32 png_incompletos 0 temporarios 0` (16 `box` + 16
  `grid`), com 16 arquivos em `box`.
- Journal final: geração 19, `finished True`, 16 `consolidated`. A geração
  anterior (18, `finished False`) ficou no outro slot.
- Nenhuma ocorrência de `password|passwd|user=|token` nos dois slots.

Observações:

- Com tudo no cache, a execução termina em menos de 1 minuto e a espera do
  passo 4 (`≥ 3 Consolidated`) não pega o meio dela. Para repetir com
  `kill -9`, comece a monitorar antes de iniciar o scrape, ou use uma
  plataforma com mais ROMs.
- O `uniq -c` original do passo 6 cortava os nomes com parênteses (`.*)` é
  guloso). O comando já foi corrigido acima.
- Os arquivos do journal ficam com modo 755 no cartão (FAT/exFAT). Colar as
  linhas de saída de volta no shell fez o `sh` tentar executá-los como script:
  deu só erros de sintaxe e nada foi alterado.

### Restauração (19/12/2026)

O passo 7 imprimiu `config.ini: OK` e `RESTAURADO`. Continuam no aparelho
como evidência: o catálogo isolado, o backup, o journal em
`data/checkpoints/` e `data/output/.scrappy-work/run-1/`. A execução C terminou
normalmente e removeu os diretórios das tarefas consolidadas, mas não a pasta
`run-1`. A versão restaurada não lê nem limpa nenhum deles.
