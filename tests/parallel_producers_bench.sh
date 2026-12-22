#!/bin/sh
# Comparação 1 x 2 produtores no RG35XX (change add-parallel-scrape-producers, tarefas 3.2/3.3).
# Roda NO aparelho (shell SSH do muOS). Executado em 20/12/2026: resultados em tests/parallel_producers_trace.md.
#
#   sh /tmp/parallel_producers_bench.sh subset <pasta> <n>                 copia n ROMs reais (só leitura) para uma pasta isolada
#   sh /tmp/parallel_producers_bench.sh prep <nome> <1|2> <lote> <provedor> <pastaA> <pastaB> [provedorB]   (app FECHADO)
#   sh /tmp/parallel_producers_bench.sh mon <nome>                         (2º SSH, antes do Start; Ctrl+C depois do resumo)
#   sh /tmp/parallel_producers_bench.sh collect <nome>                     (depois do resumo na tela)
#   sh /tmp/parallel_producers_bench.sh report <nome> [<nome> ...]
#   sh /tmp/parallel_producers_bench.sh restore                            (app FECHADO; devolve config.ini e skyscraper_config.ini)
#
# Cada execução usa catálogo E cache isolados em $OUT/<nome>/{catalogue,cache}, ROMs copiadas em $OUT/roms/<pasta> e
# nunca toca o catálogo, o cache nem as ROMs reais. Cota e credenciais ficam no skyscraper_config.ini do usuário:
# este script não as imprime nem as copia para os resultados.
APP=${APP:-/run/muos/storage/application/Scrappy/.scrappy}
OUT=${OUT:-/mnt/sdcard/scrappy-parallel-producers}
ROMS=${ROMS:-/mnt/sdcard/Roms}

die() { echo "ERRO: $*" >&2; exit 1; }

# Grava/atualiza "chave = valor" numa seção do config.ini (CRLF, como o app grava).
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

# skyscraper_config.ini: fim de linha LF (é lido pelo motor), só a chave main/cacheFolder.
set_cache_folder() {
    file=$1; folder=$2
    awk -v v="cacheFolder=\"$folder\"" '
        { sub(/\r$/, "") }
        /^\[/ { if (insec && !done) { print v; done = 1 } insec = ($0 == "[main]") }
        insec && /^[[:space:]]*cacheFolder[[:space:]]*=/ { next }
        { print }
        END { if (!done) { if (!insec) print "[main]"; print v } }' "$file" > "$file.new" && mv "$file.new" "$file"
}

subset() {
    folder=$1; n=$2
    [ -n "$folder" ] && [ -n "$n" ] || die "uso: subset <pasta> <n>"
    [ -d "$ROMS/$folder" ] || die "sem $ROMS/$folder"
    dst=$OUT/roms/$folder
    [ -d "$dst" ] && die "$dst já existe"
    mkdir -p "$dst" || die "não criou $dst"
    # Só arquivos diretos da pasta, em ordem de nome, copiados (exFAT não tem link simbólico).
    ls -1 "$ROMS/$folder" | while IFS= read -r f; do [ -f "$ROMS/$folder/$f" ] && printf '%s\n' "$f"; done | head -n "$n" |
        while IFS= read -r f; do cp "$ROMS/$folder/$f" "$dst/$f"; done
    (cd "$dst" && ls -1 | while IFS= read -r f; do md5sum "$f"; done) > "$OUT/roms/$folder.md5"
    echo "SUBSET: $(ls -1 "$dst" | wc -l) ROMs em $dst (md5 em $OUT/roms/$folder.md5)"
}

prep() {
    name=$1; producers=$2; batch=$3; provider=$4; fa=$5; fb=$6; provider_b=$7
    [ -n "$name" ] && [ -n "$producers" ] && [ -n "$batch" ] && [ -n "$provider" ] && [ -n "$fa" ] && [ -n "$fb" ] ||
        die "uso: prep <nome> <1|2> <lote> <provedor> <pastaA> <pastaB>"
    [ "$producers" = 1 ] || [ "$producers" = 2 ] || die "produtores deve ser 1 ou 2"
    if [ -n "$provider_b" ]; then
        case "$provider:$provider_b" in
            screenscraper:screenscraper|screenscraper:thegamesdb|screenscraper:igdb|thegamesdb:screenscraper|thegamesdb:thegamesdb|thegamesdb:igdb|igdb:screenscraper|igdb:thegamesdb|igdb:igdb) ;;
            *) die "provedor desconhecido" ;;
        esac
        [ "$batch" = 1 ] || die "use lote 1 no primeiro teste com rotas explícitas"
        [ -n "$APP" ] && [ "$APP" != /run/muos/storage/application/Scrappy/.scrappy ] || die "use uma instalação isolada"
        [ "$fa" != "$fb" ] || die "use duas pastas diferentes"
    fi
    pidof love >/dev/null && die "feche o Scrappy antes (config.ini é regravado pelo app)"
    [ -d "$OUT/roms/$fa" ] && [ -d "$OUT/roms/$fb" ] || die "rode antes: subset $fa <n> e subset $fb <n>"
    d=$OUT/$name
    [ -d "$d" ] && die "$d já existe; use outro nome (cache frio por execução)"
    mkdir -p "$d/catalogue" "$d/cache" "$d/output" || die "não criou $d"
    cd "$APP" || die "instalação não encontrada"
    mkdir -p "$OUT"
    [ -f "$OUT/config.ini.orig" ] || cp config.ini "$OUT/config.ini.orig"
    [ -f "$OUT/skyscraper_config.ini.orig" ] || cp skyscraper_config.ini "$OUT/skyscraper_config.ini.orig"
    set_key main scrapePipelineMode consumer config.ini
    set_key main pipelineOverlap 1 config.ini
    set_key main pipelineProducers "$producers" config.ini
    if [ -n "$provider_b" ]; then
        set_key pipelineProviderRoutes "$fa" "$provider" config.ini
        set_key pipelineProviderRoutes "$fb" "$provider_b" config.ini
        set_key pipelineProviderCaps "$provider" 1 config.ini
        set_key pipelineProviderCaps "$provider_b" 1 config.ini
    else
        set_key main pipelineProducerProviders "$provider" config.ini
    fi
    set_key main pipelineFetchBatchSize "$batch" config.ini
    set_key main pipelineFetchBatchProviders "$provider" config.ini
    set_key main pipelineProducerBatches 0 config.ini
    set_key main scraperModule "$provider" config.ini
    set_key main offlineMode 0 config.ini
    set_key main timingDiagnostics 1 config.ini
    set_key overrides cataloguePath "$d/catalogue" config.ini
    set_key platformPaths "$fa" "$OUT/roms/$fa" config.ini
    set_key platformPaths "$fb" "$OUT/roms/$fb" config.ini
    # Só as duas pastas escolhidas ficam selecionadas.
    awk -v a="$fa" -v b="$fb" '
        BEGIN { ORS = "\r\n" }
        { sub(/\r$/, "") }
        /^\[/ { insec = ($0 == "[platformsSelected]") }
        insec && /=/ { k = $0; sub(/[[:space:]]*=.*/, "", k); sub(/^[[:space:]]+/, "", k)
                      print k " = " ((k == a || k == b) ? 1 : 0); next }
        { print }' config.ini > config.ini.new && mv config.ini.new config.ini
    set_key platformsSelected "$fa" 1 config.ini
    set_key platformsSelected "$fb" 1 config.ini
    set_cache_folder skyscraper_config.ini "$d/cache"
    set_key main gameListFolder "\"$d/output\"" skyscraper_config.ini
    printf 'producers=%s\nbatch=%s\nprovider=%s\nfolderA=%s\nfolderB=%s\n' "$producers" "$batch" "$provider" "$fa" "$fb" > "$d/params"
    if [ -n "$provider_b" ]; then printf 'providerB=%s\n' "$provider_b" >> "$d/params"; fi
    (cd "$OUT/roms/$fa" && ls -1 | while IFS= read -r f; do md5sum "$f"; done) > "$d/sources.before"
    (cd "$OUT/roms/$fb" && ls -1 | while IFS= read -r f; do md5sum "$f"; done) >> "$d/sources.before"
    echo "PRONTO: $name (produtores=$producers, lote=$batch, provedor=$provider, $fa + $fb, cache frio em $d/cache)"
    echo "Abra o Scrappy (modo Consumer), escolha o template e Start. Confira no log: 'Producers: N (requested M)'."
}

cpu_sample() { awk '/^cpu /{t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6, $6}' /proc/stat; }
rss() { awk '/^VmRSS:/{print $2}' "/proc/$1/status" 2>/dev/null; }
psi_sample() { awk '/^some/{for(i=2;i<=NF;i++) if ($i ~ /^avg10=/) {sub(/avg10=/, "", $i); print $i}}' "$1" 2>/dev/null; }

# 1 s: CPU, RAM disponível, swap livre, pressão de memória (se existir), RSS do app e de todo o motor.
mon() {
    [ -n "$1" ] || die "uso: mon <nome>"
    d=$OUT/$1; mkdir -p "$d"; f=$d/res.csv
    echo "time,cpu_pct,mem_avail_mb,swap_free_mb,psi_some_avg10,love_rss_kb,sky_rss_kb,sky_procs,iowait_pct,psi_io_avg10,screenscraper_procs,thegamesdb_procs,igdb_procs" > "$f"
    read -r pt pi pw <<EOF
$(cpu_sample)
EOF
    echo "Monitorando em $f (Ctrl+C depois do resumo final)"
    while :; do
        sleep 1
        read -r t i w <<EOF
$(cpu_sample)
EOF
        dt=$((t - pt)); di=$((i - pi)); dw=$((w - pw)); pt=$t; pi=$i; pw=$w
        cpu=0; [ "$dt" -gt 0 ] && cpu=$(( (dt - di) * 100 / dt ))
        io=0; [ "$dt" -gt 0 ] && io=$(( dw * 100 / dt ))
        avail=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo)
        swap=$(awk '/^SwapFree:/{printf "%d", $2/1024}' /proc/meminfo)
        psi=$(psi_sample /proc/pressure/memory)
        psi_io=$(psi_sample /proc/pressure/io)
        lp=$(pidof love | awk '{print $1}'); lr=0
        [ -n "$lp" ] && lr=$(rss "$lp")
        sr=0; sp=0; ss=0; tg=0; ig=0
        for p in $(pidof Skyscraper Skyscraper.aarch64 2>/dev/null); do
            sp=$((sp + 1)); r=$(rss "$p"); sr=$((sr + ${r:-0}))
            case $(tr '\000' '\n' < "/proc/$p/cmdline" 2>/dev/null | awk 'flag {print; exit} $0 == "-s" {flag=1}') in
                screenscraper) ss=$((ss + 1)) ;;
                thegamesdb) tg=$((tg + 1)) ;;
                igdb) ig=$((ig + 1)) ;;
            esac
        done
        echo "$(date +%T),$cpu,$avail,$swap,${psi:--},${lr:-0},$sr,$sp,$io,${psi_io:--},$ss,$tg,$ig" >> "$f"
    done
}

collect() {
    [ -n "$1" ] || die "uso: collect <nome>"
    d=$OUT/$1
    [ -f "$d/params" ] || die "sem $d/params"
    L=$(ls -t "$APP"/logs/scrappy-*.log 2>/dev/null | head -1)
    [ -n "$L" ] || die "nenhum log em $APP/logs"
    cp "$L" "$d/run.log"
    fa=$(sed -n 's/^folderA=//p' "$d/params"); fb=$(sed -n 's/^folderB=//p' "$d/params")
    (cd "$OUT/roms/$fa" && ls -1 | while IFS= read -r f; do md5sum "$f"; done) > "$d/sources.after"
    (cd "$OUT/roms/$fb" && ls -1 | while IFS= read -r f; do md5sum "$f"; done) >> "$d/sources.after"
    if cmp -s "$d/sources.before" "$d/sources.after"; then echo "sources_unchanged=yes" > "$d/sources.result"
    else echo "sources_unchanged=NO" > "$d/sources.result"; fi
    (cd "$d/catalogue" && find . -type f | sort | while IFS= read -r f; do md5sum "$f"; done) > "$d/catalogue.md5"
    # Integridade dos XML do cache (db.xml/quickid.xml bem formados) e contagem de recursos.
    if command -v python3 >/dev/null 2>&1; then
        python3 -c '
import os, sys, xml.etree.ElementTree as ET
bad = good = 0
for root, _, files in os.walk(sys.argv[1]):
    for f in files:
        if f.endswith(".xml"):
            try:
                ET.parse(os.path.join(root, f)); good += 1
            except Exception:
                bad += 1
print("cache_xml_ok=%d cache_xml_bad=%d" % (good, bad))
' "$d/cache" > "$d/cache.xml.result"
    else
        echo "cache_xml=python3-ausente" > "$d/cache.xml.result"
    fi
    echo "Coletado: $L -> $d/run.log; $(wc -l < "$d/catalogue.md5") arquivos no catálogo; $(cat "$d/sources.result"); $(cat "$d/cache.xml.result")"
}

metrics() {
    d=$OUT/$1
    [ -f "$d/run.log" ] || die "sem $d/run.log (rode collect)"
    cat "$d/params"
    sed -n 's/.*(scrappy) \(Producers: .*\)/\1/p' "$d/run.log" | head -2
    sed -n 's/.*(scrappy) \(Settings: Producers.*\|Settings: Fetch batch.*\)/\1/p' "$d/run.log" | head -3
    awk '
        function secs(s) { split(substr(s, 2, 8), a, ":"); return a[1]*3600 + a[2]*60 + a[3] }
        /\(scrappy\) Scrape mode:/ && !start { start = secs($1) }
        /\(scrappy\) (Completed|Finished with issues|Partial run)/ { end = secs($1); line = $0; sub(/.*\(scrappy\) /, "", line); res = line }
        END { if (start && end) { if (end < start) end += 86400; print "duration_s=" end - start; print "result=" res } else print "duration_s=?" }' "$d/run.log"
    echo "fetch_runs_completed=$(grep -c '\[fetch\] ---- Resource gathering run completed' "$d/run.log")"
    awk '/\(scrappy\) Fetch provider / { n[$5]++ } END { for (p in n) print "fetch_dispatches", p, n[p] }' "$d/run.log"
    awk '/\(scrappy\) Platform [0-9]+ of [0-9]+:/ { print "platform_mark " $1 " " $4 " " $5 " " $6 }' "$d/run.log" | head -8
    awk -F, 'NR > 1 { n++; c += $2; if ($2 > mc) mc = $2; if (min == "" || $3 < min) min = $3; if (smin == "" || $4 < smin) smin = $4
                      if ($6 > ml) ml = $6; if ($7 > ms) ms = $7; if ($8 > mp) mp = $8; if ($6 + $7 > mt) mt = $6 + $7 }
             END { printf "cpu_avg_pct=%d\ncpu_peak_pct=%d\nmem_avail_min_mb=%d\nswap_free_min_mb=%d\nlove_rss_peak_mb=%d\nengine_rss_peak_mb=%d\nsky_procs_peak=%d\ntotal_rss_peak_mb=%d\n",
                   n ? c / n : 0, mc, min, smin, ml / 1024, ms / 1024, mp, mt / 1024 }' "$d/res.csv" 2>/dev/null
    echo "psi_some_avg10_max=$(awk -F, 'NR > 1 && $5 != "-" { if ($5 + 0 > m) m = $5 + 0 } END { print m + 0 }' "$d/res.csv" 2>/dev/null)"
    awk -F, 'NR > 1 && NF >= 13 { if ($9 > w) w=$9; if ($10 != "-" && $10+0 > io) io=$10+0;
        if ($11 > s) s=$11; if ($12 > t) t=$12; if ($13 > i) i=$13;
        if (($11>0)+($12>0)+($13>0) > 1) overlap++ }
        END { printf "iowait_peak_pct=%d\npsi_io_avg10_peak=%.2f\nprovider_peaks=%d/%d/%d\nmixed_overlap_samples=%d\n", w, io, s, t, i, overlap }' "$d/res.csv" 2>/dev/null
    cat "$d/sources.result" "$d/cache.xml.result" 2>/dev/null
    echo "catalogue_files=$(wc -l < "$d/catalogue.md5")"
}

report() {
    [ -n "$1" ] || die "uso: report <nome> [<nome> ...]"
    for n in "$@"; do echo "== $n"; metrics "$n"; done
}

restore() {
    pidof love >/dev/null && die "feche o Scrappy antes"
    [ -f "$OUT/config.ini.orig" ] && [ -f "$OUT/skyscraper_config.ini.orig" ] || die "sem backups em $OUT"
    cp "$OUT/config.ini.orig" "$APP/config.ini" && cp "$OUT/skyscraper_config.ini.orig" "$APP/skyscraper_config.ini" &&
        echo "config.ini e skyscraper_config.ini originais restaurados"
}

cmd=$1; shift
case "$cmd" in
    subset) subset "$@" ;; prep) prep "$@" ;; mon) mon "$@" ;; collect) collect "$@" ;; report) report "$@" ;;
    restore) restore ;;
    *) sed -n '2,12p' "$0" ;;
esac
