#!/bin/sh
# Medição de responsividade da preparação (change improve-ui-responsiveness).
# Roda NO RG35XX (shell SSH do muOS). Não toca as ROMs reais nem o catálogo real.
#
#   sh /tmp/responsiveness_bench.sh fixture <n> [pasta]           cria <n> ROMs sintéticas vazias
#   sh /tmp/responsiveness_bench.sh prep <nome> <classic|consumer> <fixture|real> [pasta]   (app FECHADO)
#   sh /tmp/responsiveness_bench.sh collect <nome>                depois do resumo/cancelamento na tela
#   sh /tmp/responsiveness_bench.sh report <nome> [<nome> ...]
#   sh /tmp/responsiveness_bench.sh restore                       devolve o config.ini original (app FECHADO)
#
# Para memória/CPU ao longo do tempo use em paralelo: sh /tmp/ui_bench.sh mon <nome>
# (OUT=/mnt/sdcard/scrappy-resp-bench para gravar na mesma pasta).
APP=${APP:-/run/muos/storage/application/Scrappy/.scrappy}
OUT=${OUT:-/mnt/sdcard/scrappy-resp-bench}
ROMS=${ROMS:-/mnt/sdcard/Roms}
# Raiz das ROMs sintéticas (ex.: FIXTURE=$OUT/fixture3k/roms para outro tamanho).
FIXTURE=${FIXTURE:-$OUT/fixture/roms}

die() { echo "ERRO: $*" >&2; exit 1; }

# ROMs sintéticas (arquivos .zip vazios) numa pasta isolada; nunca em $ROMS.
fixture() {
    n=$1; folder=${2:-PS}
    [ -n "$n" ] || die "uso: fixture <n> [pasta]"
    d=$FIXTURE/$folder
    mkdir -p "$d" || die "não criou $d"
    if command -v python3 >/dev/null 2>&1; then
        # Sem um subprocesso por arquivo (o laço em sh levou ~15 min para 15.000).
        python3 -c '
import os, sys
d, n = sys.argv[1], int(sys.argv[2])
for i in range(1, n + 1):
    p = os.path.join(d, "Synthetic Game %05d.zip" % i)
    if not os.path.exists(p):
        open(p, "w").close()
' "$d" "$n" || die "falha ao criar o fixture"
    else
        i=1
        while [ "$i" -le "$n" ]; do
            : > "$d/$(printf 'Synthetic Game %05d.zip' "$i")"
            i=$((i + 1))
        done
    fi
    echo "FIXTURE: $(ls "$d" | wc -l) arquivos em $d"
}

# Tamanho, data (s) e caminho de cada arquivo, em ordem estável. O muOS não
# tem `stat`; usa python3 (já exigido pelo dashboard) ou, sem ele, `ls -lR`.
snapshot() {
    [ -d "$1" ] || return 1
    if command -v python3 >/dev/null 2>&1; then
        python3 -c '
import os, sys
root = sys.argv[1]
rows = []
for d, _, files in os.walk(root):
    for f in files:
        p = os.path.join(d, f)
        st = os.lstat(p)
        rows.append("%d %d %s" % (st.st_size, int(st.st_mtime), os.path.relpath(p, root)))
for r in sorted(rows):
    print(r)
' "$1"
    else
        ls -lAR "$1"
    fi
}

# Grava/atualiza "chave = valor" numa seção do config.ini. O app grava o
# arquivo com CRLF; as comparações ignoram o \r e a saída sai toda em CRLF.
set_key() {
    section=$1; key=$2; value=$3; file=$4
    awk -v s="[$section]" -v k="$key" -v v="$value" '
        BEGIN { ORS = "\r\n"; insec = 0; done = 0 }
        { sub(/\r$/, "") }
        /^\[/ { if (insec && !done) { print k " = " v; done = 1 } insec = ($0 == s) }
        { t = $0; sub(/^[[:space:]]+/, "", t)
          if (insec && (index(t, k "=") == 1 || index(t, k " =") == 1)) next
          print }
        END { if (!done) { if (!insec) print s; print k " = " v } }' "$file" > "$file.new" && mv "$file.new" "$file"
}

prep() {
    name=$1; mode=$2; src=$3; folder=${4:-PS}
    [ -n "$name" ] && [ -n "$mode" ] && [ -n "$src" ] || die "uso: prep <nome> <classic|consumer> <fixture|real> [pasta]"
    pidof love >/dev/null && die "feche o Scrappy antes (config.ini é regravado pelo app)"
    d=$OUT/$name
    [ -d "$d" ] && die "$d já existe; use outro nome"
    mkdir -p "$d/catalogue" || die "não criou $d"
    cd "$APP" || die "instalação não encontrada"
    [ -f "$OUT/config.ini.orig" ] || cp config.ini "$OUT/config.ini.orig"
    set_key main scrapePipelineMode "$mode" config.ini
    set_key main timingDiagnostics 1 config.ini
    set_key overrides cataloguePath "$d/catalogue" config.ini
    if [ "$src" = fixture ]; then
        fx=$FIXTURE/$folder
        [ -d "$fx" ] || die "rode antes: fixture <n> $folder"
        # Sem rede: Consumer pula ROMs sem cache; Classic vai direto à geração.
        set_key main offlineMode 1 config.ini
        set_key platformPaths "$folder" "$fx" config.ini
        roms=$fx
    else
        roms=$ROMS/$folder
    fi
    # Só a pasta escolhida fica selecionada.
    awk -v f="$folder" '
        BEGIN { ORS = "\r\n" }
        { sub(/\r$/, "") }
        /^\[/ { insec = ($0 == "[platformsSelected]") }
        insec && /=/ { k = $0; sub(/[[:space:]]*=.*/, "", k); sub(/^[[:space:]]+/, "", k)
                      print k " = " (k == f ? 1 : 0); next }
        { print }' config.ini > config.ini.new && mv config.ini.new config.ini
    set_key platformsSelected "$folder" 1 config.ini
    # Confere: exatamente uma pasta selecionada, e é a pedida.
    sel=$(awk '{ sub(/\r$/, "") } /^\[/ { insec = ($0 == "[platformsSelected]"); next }
        insec && /=[[:space:]]*1[[:space:]]*$/ { k = $0; sub(/[[:space:]]*=.*/, "", k); sub(/^[[:space:]]+/, "", k); print k }' config.ini)
    [ "$sel" = "$folder" ] || die "seleção ficou errada: [$sel]; rode restore e me avise"
    printf 'mode=%s\nsource=%s\nfolder=%s\nroms=%s\n' "$mode" "$src" "$folder" "$roms" > "$d/params"
    # Fontes antes da execução (tamanho e data; prova de que não mudam).
    snapshot "$roms" > "$d/sources.before" || die "não listou $roms"
    echo "PRONTO: $name ($mode, $src, $(wc -l < "$d/sources.before") fontes em $roms)"
    echo "Abra o Scrappy, escolha o template e Start. Anote se a janela 'Preparing scrape...' aparece de imediato."
}

collect() {
    [ -n "$1" ] || die "uso: collect <nome>"
    d=$OUT/$1
    [ -f "$d/params" ] || die "sem $d/params"
    roms=$(sed -n 's/^roms=//p' "$d/params")
    L=$(ls -t "$APP"/logs/scrappy-*.log 2>/dev/null | head -1)
    [ -n "$L" ] || die "nenhum log em $APP/logs"
    cp "$L" "$d/run.log"
    snapshot "$roms" > "$d/sources.after" || die "não listou $roms"
    # Nome e tamanho iguais; data com tolerância de 2 s (o exFAT grava datas com
    # resolução de 2 s e, depois de um reinício, mostra o valor arredondado).
    if cmp -s "$d/sources.before" "$d/sources.after"; then
        echo "sources_unchanged=yes" > "$d/sources.result"
    else
        paste -d '|' "$d/sources.before" "$d/sources.after" | awk -F'|' '
            { gsub(/\r/, ""); split($1, a, " "); split($2, b, " ")
              na = $1; sub(/^[^ ]+ [^ ]+ /, "", na); nb = $2; sub(/^[^ ]+ [^ ]+ /, "", nb)
              dt = b[2] - a[2]; if (dt < 0) dt = -dt
              if (a[1] != b[1] || na != nb || dt > 2) bad++ }
            END { print (bad ? "sources_unchanged=NO (" bad " arquivos)" : "sources_unchanged=yes (datas dentro de 2 s, exFAT)") }' \
            > "$d/sources.result"
        [ "$(wc -l < "$d/sources.before")" = "$(wc -l < "$d/sources.after")" ] \
            || echo "sources_unchanged=NO (número de arquivos mudou)" > "$d/sources.result"
    fi
    grep -h "Timing:" "$d/run.log" > "$d/timing.txt"
    echo "Coletado: $L -> $d/run.log; $(wc -l < "$d/timing.txt") linhas Timing; $(cat "$d/sources.result")"
}

metrics() {
    d=$OUT/$1
    grep -E '^(mode|source|folder)=' "$d/params"
    # Duração do início ("Scraping artwork") até o plano pronto ("Generated N
    # Skyscraper tasks"). Na versão antiga isso era UMA chamada síncrona: é o
    # tempo de tela congelada (baseline). Na nova, a janela aparece antes.
    awk '
        function ms(s) { split(substr(s, 2, 12), a, ":"); return ((a[1]*60 + a[2])*60 + a[3])*1000 + a[4] }
        /\(scrappy\) Scraping artwork/ && !start { start = ms($1) }
        /\(scrappy\) Generated [0-9]+ Skyscraper tasks/ && start && !plan { plan = ms($1); n = $0; sub(/.*Generated /, "", n); sub(/ .*/, "", n) }
        /\(scrappy\) Preparation (cancelled|failed)/ && start && !plan { cancel = ms($1) }
        /\(scrappy\) (Completed|Finished with issues|Partial run)/ && start { end = ms($1) }
        END {
            if (plan) { d = plan - start; if (d < 0) d += 86400000; print "start_to_plan_ms=" d; print "tasks=" n }
            if (cancel) { d = cancel - start; if (d < 0) d += 86400000; print "start_to_prep_cancel_ms=" d }
            if (end) { d = end - start; if (d < 0) d += 86400000; print "start_to_end_ms=" d }
        }' "$d/run.log"
    # Linhas Timing: (só na versão nova, com timingDiagnostics=1).
    grep -v 'recovery prompt' "$d/timing.txt" | sed -n 's/.*Timing: prepare[^]]*\] //p' | head -1 | tr ' ' '\n' | sed 's/^/prep_/'
    sed -n 's/.*Timing: run[^]]*\] //p' "$d/timing.txt" | tail -1 | tr ' ' '\n' | sed 's/^/run_/'
    cat "$d/sources.result" 2>/dev/null
    if [ -f "$d/res.csv" ]; then
        awk -F, 'NR > 1 { if ($4 > ml) ml = $4 } END { printf "love_rss_peak_mb=%d\n", ml / 1024 }' "$d/res.csv"
    fi
}

report() {
    [ -n "$1" ] || die "uso: report <nome> [<nome> ...]"
    for n in "$@"; do echo "== $n"; metrics "$n"; done
}

restore() {
    pidof love >/dev/null && die "feche o Scrappy antes"
    [ -f "$OUT/config.ini.orig" ] || die "sem backup do config.ini"
    cp "$OUT/config.ini.orig" "$APP/config.ini" && echo "config.ini original restaurado"
}

cmd=$1; shift
case "$cmd" in
    fixture) fixture "$@" ;; prep) prep "$@" ;; collect) collect "$@" ;; report) report "$@" ;;
    restore) restore ;;
    *) sed -n '2,12p' "$0" ;;
esac
