#!/bin/sh
# Coleta comparativa Classic x Consumer no muOS (tarefa 3.1).
#
#   sh /tmp/ui_bench.sh prep <nome> <classic|consumer> [overlap 0|1] [lote]   (app FECHADO)
#   sh /tmp/ui_bench.sh mon <nome>        (2o SSH, antes do Start; Ctrl+C depois do resumo)
#   sh /tmp/ui_bench.sh collect <nome>    (depois do resumo na tela)
#   sh /tmp/ui_bench.sh report <nome> [<nome> ...]
#
# Cada execução publica num catálogo isolado: $OUT/<nome>/catalogue.
APP=${APP:-/run/muos/storage/application/Scrappy/.scrappy}
OUT=${OUT:-/mnt/sdcard/scrappy-ui-bench}
ROMS=${ROMS:-/mnt/sdcard/Roms}

die() { echo "ERRO: $*" >&2; exit 1; }

prep() {
    name=$1; mode=$2; ov=${3:-0}; batch=${4:-25}
    [ -n "$name" ] && [ -n "$mode" ] || die "uso: prep <nome> <classic|consumer> [overlap] [lote]"
    pidof love >/dev/null && die "feche o Scrappy antes (config.ini é regravado pelo app)"
    d=$OUT/$name
    [ -d "$d/catalogue" ] && [ -n "$(ls -A "$d/catalogue")" ] && die "$d/catalogue não está vazio; use outro nome"
    mkdir -p "$d/catalogue" || die "não criou $d"
    cd "$APP" || die "instalação não encontrada"
    [ -f "$OUT/config.ini.orig" ] || cp config.ini "$OUT/config.ini.orig"
    # O app regrava como "chave = valor"; o parser dele fica com a ÚLTIMA ocorrência.
    for k in scrapePipelineMode pipelineBatchTarget pipelineOverlap romPath cataloguePath; do
        sed -i "/^[[:space:]]*$k[[:space:]]*=/d" config.ini
    done
    awk -v m="$mode" -v o="$ov" -v b="$batch" -v r="$ROMS" -v c="$d/catalogue" '
        {print}
        /^\[main\]/ {print "scrapePipelineMode=" m; print "pipelineBatchTarget=" b; print "pipelineOverlap=" o}
        /^\[overrides\]/ {print "romPath=" r; print "cataloguePath=" c}' config.ini > config.ini.new \
        && mv config.ini.new config.ini || die "falha ao gravar config.ini"
    printf 'mode=%s\noverlap=%s\nbatch=%s\n' "$mode" "$ov" "$batch" > "$d/params"
    eff=$(effective config.ini)
    echo "$eff"
    want="scrapePipelineMode=$mode pipelineBatchTarget=$batch pipelineOverlap=$ov cataloguePath=$d/catalogue"
    for w in $want; do
        echo "$eff" | grep -qx "$w" || die "config.ini não ficou com $w"
    done
    echo "PRONTO: $name ($mode, overlap=$ov, lote=$batch)"
}

# Valor efetivo (última ocorrência, espaços removidos) das chaves do teste.
effective() {
    awk '{ line = $0; gsub(/[[:space:]]*=[[:space:]]*/, "=", line); sub(/^[[:space:]]+/, "", line)
           split(line, kv, "="); k = kv[1]
           if (k ~ /^(scrapePipelineMode|pipelineBatchTarget|pipelineOverlap|resumeJobs|concurrentGeneration|romPath|cataloguePath)$/) {
               v[k] = substr(line, length(k) + 2); if (!(k in seen)) { seen[k] = 1; order[++n] = k } } }
         END { for (i = 1; i <= n; i++) print order[i] "=" v[order[i]] }' "$1"
}

cpu_sample() { awk '/^cpu /{t=0; for(i=2;i<=NF;i++) t+=$i; print t, $5+$6}' /proc/stat; }
rss() { awk '/^VmRSS:/{print $2}' "/proc/$1/status" 2>/dev/null; }

mon() {
    [ -n "$1" ] || die "uso: mon <nome>"
    d=$OUT/$1; mkdir -p "$d"; f=$d/res.csv
    echo "time,cpu_pct,mem_used_mb,love_rss_kb,sky_rss_kb,sky_procs" > "$f"
    s=$(cpu_sample); pt=${s% *}; pi=${s#* }
    echo "Monitorando em $f (Ctrl+C depois do resumo final)"
    while :; do
        sleep 2
        s=$(cpu_sample); t=${s% *}; i=${s#* }
        dt=$((t - pt)); di=$((i - pi)); pt=$t; pi=$i
        cpu=0; [ "$dt" -gt 0 ] && cpu=$(( (dt - di) * 100 / dt ))
        mem=$(free -m | awk '/^Mem:/{print $3}')
        lp=$(pidof love | awk '{print $1}'); lr=0
        [ -n "$lp" ] && lr=$(rss "$lp")
        sr=0; sp=0
        for p in $(pidof Skyscraper Skyscraper.aarch64 2>/dev/null); do
            sp=$((sp + 1)); r=$(rss "$p"); sr=$((sr + ${r:-0}))
        done
        echo "$(date +%T),$cpu,$mem,${lr:-0},$sr,$sp" >> "$f"
    done
}

collect() {
    [ -n "$1" ] || die "uso: collect <nome>"
    d=$OUT/$1
    L=$(ls -t "$APP"/logs/scrappy-*.log 2>/dev/null | head -1)
    [ -n "$L" ] || die "nenhum log em $APP/logs"
    cp "$L" "$d/run.log"
    # Sem "find -exec {} +" (nem todo BusyBox tem) e tolerando espaços nos nomes.
    (cd "$d/catalogue" && find . -type f | sort | while IFS= read -r f; do md5sum "$f"; done) > "$d/catalogue.md5"
    n=$(wc -l < "$d/catalogue.md5")
    echo "Coletado: $L -> $d/run.log; $n arquivos no catálogo"
    [ "$n" -gt 0 ] || echo "AVISO: nenhum arquivo em $d/catalogue; o diff não terá valor" >&2
}

# Extrai métricas de uma execução em formato chave=valor.
metrics() {
    d=$OUT/$1
    # Modo e lote vêm do LOG (o que o app de fato usou); params só guarda o pedido.
    sed -n 's/^overlap=/overlap=/p; s/^mode=/asked_mode=/p; s/^batch=/asked_batch=/p' "$d/params" 2>/dev/null
    sed -n 's/.*(scrappy) Scrape mode: \([a-z]*\) (batch \([0-9]*\).*/mode=\1\
batch=\2/p' "$d/run.log" | head -2
    # Destino: cópias para o catálogo desta execução x para qualquer outro lugar.
    awk -v mine="$d/catalogue/" '/copied .* artwork to / { if (index($0, "artwork to " mine)) ok++; else bad++ }
        END { print "dest_ok=" ok + 0 "/" ok + bad }' "$d/run.log"
    awk '
        function secs(s) { split(substr(s, 2, 8), a, ":"); return a[1]*3600 + a[2]*60 + a[3] }
        /\(scrappy\) Scrape mode:/ && !start { start = secs($1) }
        /\(scrappy\) (Completed|Finished with issues|Partial run)/ {
            end = secs($1); line = $0
            sub(/.*\(scrappy\) /, "", line); split(line, h, ":")
            head = h[1]; match(line, /[0-9]+ of [0-9]+/); split(substr(line, RSTART, RLENGTH), v, " of ")
            done = v[1]; total = v[2]; want = 3; resumed = 0; next
        }
        want > 0 {
            want--
            if ($0 ~ /^Failed:/) { n = split($0, f, /[^0-9]+/); failed = f[2]; skipped = f[3]; cancelled = f[4]; pending = f[5] }
            else if ($0 ~ /^Cache-ready:/) { n = split($0, f, /[^0-9]+/); ready = f[2]; down = f[3]; hits = f[4]; gen = f[5]; cons = f[6] }
            else if ($0 ~ /^Resumed/) { n = split($0, f, /[^0-9]+/); resumed = f[2] }
        }
        END {
            if (!start || !end) { print "duration_s=?"; exit }
            if (end < start) end += 86400
            print "duration_s=" end - start; print "result=" head
            print "roms_total=" total; print "roms_done=" done; print "failed=" failed; print "skipped=" skipped
            print "cancelled=" cancelled; print "pending=" pending; print "resumed=" resumed
            print "cache_ready=" ready; print "downloaded=" down; print "cache_hits=" hits
            print "generated=" gen; print "consolidated=" cons
        }' "$d/run.log"
    awk -F, 'NR > 1 { n++; c += $2; if ($2 > mc) mc = $2; if ($3 > mm) mm = $3; if ($4 > ml) ml = $4
                      if ($5 > ms) ms = $5; if ($6 > mp) mp = $6 }
             END { printf "cpu_avg_pct=%d\ncpu_peak_pct=%d\nmem_used_peak_mb=%d\nlove_rss_peak_mb=%d\nsky_rss_peak_mb=%d\nsky_procs_peak=%d\n",
                   n ? c / n : 0, mc, mm, ml / 1024, ms / 1024, mp }' "$d/res.csv" 2>/dev/null
    echo "catalogue_files=$(wc -l < "$d/catalogue.md5")"
    echo "catalogue_kb=$(du -sk "$d/catalogue" | awk '{print $1}')"
    if [ "$1" != "$BASE" ] && [ -f "$OUT/$BASE/catalogue.md5" ]; then
        # Arquivos (por caminho) ausentes de um lado ou com md5 diferente.
        # Caminho = tudo após "<md5>  " (nomes de ROM costumam ter espaços).
        echo "diff_vs_base=$(awk 'NR == FNR { base[substr($0, 35)] = $1; next }
            { p = substr($0, 35); seen[p] = 1; if (base[p] != $1) n++ }
            END { for (p in base) if (!(p in seen)) n++; print n + 0 }' \
            "$OUT/$BASE/catalogue.md5" "$d/catalogue.md5")"
    else
        echo "diff_vs_base=-"
    fi
}

report() {
    [ -n "$1" ] || die "uso: report <nome> [<nome> ...]"
    BASE=$1
    tmp=/tmp/ui_bench.$$; mkdir -p "$tmp"
    for n in "$@"; do metrics "$n" > "$tmp/$n"; done
    keys="asked_mode mode asked_batch batch overlap dest_ok duration_s result roms_total roms_done failed skipped cancelled pending resumed cache_ready downloaded cache_hits generated consolidated cpu_avg_pct cpu_peak_pct mem_used_peak_mb love_rss_peak_mb sky_rss_peak_mb sky_procs_peak catalogue_files catalogue_kb diff_vs_base"
    printf '%-18s' "métrica"; for n in "$@"; do printf ' %-20s' "$n"; done; echo
    for k in $keys; do
        printf '%-18s' "$k"
        for n in "$@"; do printf ' %-20s' "$(sed -n "s/^$k=//p" "$tmp/$n" | head -1)"; done
        echo
    done
    rm -rf "$tmp"
    echo "(diff_vs_base: arquivos com md5 diferente em relação a '$BASE'; 0 = saída idêntica)"
}

restore() {
    pidof love >/dev/null && die "feche o Scrappy antes"
    [ -f "$OUT/config.ini.orig" ] || die "sem backup do config.ini"
    cp "$OUT/config.ini.orig" "$APP/config.ini" && echo "config.ini original restaurado"
}

cmd=$1; shift
case "$cmd" in
    prep) prep "$@" ;; mon) mon "$@" ;; collect) collect "$@" ;; report) report "$@" ;; restore) restore ;;
    *) sed -n '2,9p' "$0" ;;
esac
