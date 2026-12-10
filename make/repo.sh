BACKUP_DIR='backups'
GEOSERVER_WAIT_MAX=180

wait_geoserver() {
    local attempts=0
    until docker exec sextante curl -sf http://localhost:8080/${GEOSERVER_CONTEXT_ROOT:-sextante}/web/ >/dev/null 2>&1; do
        attempts=$((attempts + 1))
        if [ "$attempts" -ge "$GEOSERVER_WAIT_MAX" ]; then
            printf '\n'
            docker logs sextante --tail 20 2>&1 | while IFS= read -r line; do
                printf '         %s\n' "$line"
            done
            fail "GeoServer:no respondio despues de $((GEOSERVER_WAIT_MAX * 5))s" \
                 'Revisa los logs de arriba: make logs'
        fi
        sleep 5
    done
}

warm_capabilities() {
    docker exec sextante curl -sf -m 300 -o /dev/null \
        "http://localhost:8080/${GEOSERVER_CONTEXT_ROOT:-sextante}/ows?service=WMS&version=1.3.0&request=GetCapabilities"
}

ensure_data_dirs() {
    local cache image dir
    cache=$( [ -f .env ] && ( set -a; . ./.env; set +a; printf '%s' "${GWC_CACHE_HOST_DIR:-}" ) )
    image=$(grep -m1 -oE 'ghcr\.io/ghegar/sacbe:[^[:space:]]+' compose.yaml)
    for dir in geoserver_data $cache; do
        [ -e "$dir" ] && continue
        mkdir -p "$(dirname "$dir")"
        docker run --rm --network none --user 0 --entrypoint sh -v "$(cd "$(dirname "$dir")" && pwd):/p" "$image" \
            -c "mkdir -p '/p/$(basename "$dir")' && chown 2000:2000 '/p/$(basename "$dir")'" >/dev/null \
            || fail "Directorio:no se pudo crear $dir con uid 2000"
        row 'Directorio' 'creado' "$C_GREEN" "($dir, uid 2000)"
    done
}

set_charset() {
    docker exec -i sextante sh -c '
        auth=$(printf "%s:%s" "$GEOSERVER_ADMIN_USER" "$GEOSERVER_ADMIN_PASSWORD" | base64 -w0)
        printf "header = \"Authorization: Basic %s\"\n" "$auth" | curl -sf -K - -X PUT \
            -H "Content-Type: application/json" \
            -d "{\"global\":{\"settings\":{\"charset\":\"UTF-8\"}}}" \
            "http://localhost:8080/$GEOSERVER_CONTEXT_ROOT/rest/settings"
    ' >/dev/null 2>&1 || true
}

post_up_profile() {
    [ -f .env ] || { printf '%s' "${POST_UP_PROFILE:-}"; return 0; }
    (
        set -a
        . ./.env
        set +a
        printf '%s' "${POST_UP_PROFILE:-}"
    )
}

init_all() {
    local perfil archivo etiqueta comando
    perfil=$(post_up_profile)
    if [ -z "$perfil" ]; then
        row 'Post-arranque' 'sin perfil' "$C_YELLOW" 'POST_UP_PROFILE vacio: no se publico nada'
        return 0
    fi
    archivo="config/post-up.${perfil}.txt"
    if [ ! -f "$archivo" ]; then
        fail "Post-arranque:el perfil '$perfil' no existe" "Se esperaba $archivo"
    fi
    while IFS= read -r linea || [ -n "$linea" ]; do
        linea=${linea%%#*}
        [ -n "${linea// /}" ] || continue
        etiqueta=${linea%%|*}
        comando=${linea#*|}
        read -r -a partes <<< "$comando"
        [ ${#partes[@]} -gt 0 ] || continue
        run_step "$etiqueta" bash "scripts/${partes[0]}" "${partes[@]:1}"
    done < "$archivo"
    cron_ensure
}

cron_install() {
    local dir
    dir=$(pwd)
    mkdir -p "$dir/logs"
    {
        crontab -l 2>/dev/null | grep -v 'sextante-gwc-seed' || true
        echo "30 4 * * * cd $dir && make gwc-seed ARGS=--auto >> $dir/logs/gwc-seed.log 2>&1 # sextante-gwc-seed"
    } | crontab -
    row 'Cron' 'instalado' "$C_GREEN" 'seed de GWC 04:30'
    crontab -l | grep 'sextante-gwc-seed' | while IFS= read -r line; do
        printf '         %s\n' "$line"
    done || true
}

cron_remove() {
    { crontab -l 2>/dev/null | grep -v 'sextante-gwc-seed' || true; } | crontab -
    row 'Cron' 'desinstalado' "$C_GREEN"
}

cron_ensure() {
    if crontab -l 2>/dev/null | grep -q 'sextante-gwc-seed'; then
        row 'Cron' 'ya instalado' "$C_DIM" 'seed de GWC 04:30'
        return 0
    fi
    cron_install
}

clean_data_dir() {
    docker run --rm -v "$(pwd)":/data alpine rm -rf /data/geoserver_data
    row 'Data dir' 'eliminado' "$C_GREEN" 'geoserver_data/'
}

backup_data_dir() {
    docker exec sextante geoserver-backup > "$1"
}

restore_data_dir() {
    dc prod run --rm -T --no-deps --entrypoint geoserver-restore sextante < "$1"
}

pick_backup() {
    local -a files
    mapfile -t files < <(ls -1t restore/geoserver_data_*.tar.gz "$BACKUP_DIR"/geoserver_data_*.tar.gz 2>/dev/null)
    if [ ${#files[@]} -eq 0 ]; then
        fail 'Backup:no hay archivos en restore/ ni en backups/' \
             'Copia un geoserver_data_*.tar.gz a restore/ y vuelve a intentar.'
    fi
    pick 'Archivo' "${files[@]}"
}
