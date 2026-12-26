#!/bin/sh
# Ouvre automatiquement la page de portail captif dans Firefox lors d'une connexion Wi-Fi.
# Zéro faux positif sur les Wi-Fi normaux (Pixel, Freebox, eduroam) grâce à la sonde detectportal.firefox.com.

IFACE="${1:-wlp3s0}"
if [ -z "${XDG_RUNTIME_DIR:-}" ]; then
    export XDG_RUNTIME_DIR="/tmp/run-user-$(id -u)"
fi
mkdir -p "$XDG_RUNTIME_DIR" 2>/dev/null || true

PIDFILE="$XDG_RUNTIME_DIR/captive-portal-watch.pid"
STATEFILE="$XDG_RUNTIME_DIR/captive-portal.last"

# Instance unique
if [ -f "$PIDFILE" ]; then
    OLD_PID=$(cat "$PIDFILE" 2>/dev/null || true)
    if [ -n "$OLD_PID" ] && kill -0 "$OLD_PID" 2>/dev/null && [ "$OLD_PID" != "$$" ]; then
        exit 0
    fi
fi
printf '%s\n' "$$" > "$PIDFILE"
trap 'rm -f "$PIDFILE"' EXIT INT TERM

extract_url() {
    resp="$1"
    # 1. En-tête HTTP Location:
    url=$(printf '%s\n' "$resp" | awk 'BEGIN{IGNORECASE=1} /^[[:space:]]*location:[[:space:]]*/ { sub(/^[[:space:]]*[Ll][Oo][Cc][Aa][Tt][Ii][Oo][Nn]:[[:space:]]*/, ""); sub(/\r$/, ""); print; exit }')
    if [ -n "$url" ]; then
        printf '%s' "$url"
        return 0
    fi
    # 2. Balise HTML <meta http-equiv="refresh" content="...; URL=...">
    url=$(printf '%s\n' "$resp" | tr -d '\r' | grep -ioE 'url=[^"'\'' >]+' | head -n1 | sed -E 's/^url=//I')
    if [ -n "$url" ]; then
        printf '%s' "$url"
        return 0
    fi
    return 1
}

open_portal() {
    url="$1"
    state_key="$2"
    printf '%s\n' "$state_key" > "$STATEFILE"
    if command -v notify-send >/dev/null 2>&1; then
        notify-send -u normal -t 5000 "Portail captif détecté" "$url" >/dev/null 2>&1 &
    fi
    if command -v firefox >/dev/null 2>&1; then
        firefox "$url" >/dev/null 2>&1 &
    elif command -v xdg-open >/dev/null 2>&1; then
        xdg-open "$url" >/dev/null 2>&1 &
    fi
}

probe_and_open() {
    # Vérifier que l'interface est bien connectée avec une IPv4 et une route par défaut
    state=$(nmcli -t -f GENERAL.STATE dev show "$IFACE" 2>/dev/null | head -n1 | cut -d: -f2-)
    case "$state" in
        100*) ;;
        *)
            rm -f "$STATEFILE"
            return 0
            ;;
    esac

    conn_uuid=$(nmcli -t -f GENERAL.CON-UUID dev show "$IFACE" 2>/dev/null | head -n1 | cut -d: -f2-)
    ipv4=$(nmcli -t -f IP4.ADDRESS dev show "$IFACE" 2>/dev/null | head -n1 | cut -d: -f2- | cut -d/ -f1)
    [ -n "$conn_uuid" ] && [ -n "$ipv4" ] || return 0

    state_key="${conn_uuid}:${ipv4}"
    if [ -f "$STATEFILE" ] && [ "$(cat "$STATEFILE" 2>/dev/null)" = "$state_key" ]; then
        return 0
    fi

    # Sonde principale : endpoint standard Firefox (renvoie "200 OK" + "success" sur un réseau normal)
    resp=$(curl -4 -sS -m 5 -i http://detectportal.firefox.com/success.txt 2>/dev/null)
    rc=$?

    if [ "$rc" -eq 0 ] && [ -n "$resp" ]; then
        http_code=$(printf '%s\n' "$resp" | awk 'NR==1 { print $2 }')
        body=$(printf '%s\n' "$resp" | tr -d '\r' | awk 'BEGIN{b=0} /^$/{b=1; next} b{print}')
        if [ "$http_code" = "200" ] && [ "$body" = "success" ]; then
            # Internet normal : rien à ouvrir
            printf '%s\n' "$state_key" > "$STATEFILE"
            return 0
        fi
        portal_url=$(extract_url "$resp" || true)
        case "$portal_url" in
            http://*|https://*) ;;
            *) portal_url="http://detectportal.firefox.com/canonical.html" ;;
        esac
        open_portal "$portal_url" "$state_key"
        return 0
    fi

    # Repli si DNS bloqué avant portail : sonde IP directe (ex. WLC Cisco CentraleSupélec / Lumen)
    if ip route show dev "$IFACE" 2>/dev/null | grep -q '^default '; then
        resp_ip=$(curl -4 -sS -m 5 -i http://1.1.1.1 2>/dev/null)
        if [ -n "$resp_ip" ]; then
            portal_url=$(extract_url "$resp_ip" || true)
            case "$portal_url" in
                *one.one.one.one*|*1.1.1.1/*|http://1.1.1.1|https://1.1.1.1)
                    # Redirection normale de Cloudflare (pas un portail captif)
                    printf '%s\n' "$state_key" > "$STATEFILE"
                    return 0
                    ;;
                http://*|https://*)
                    open_portal "$portal_url" "$state_key"
                    return 0
                    ;;
            esac
        fi
    fi
}

# Vérification initiale au démarrage de la session X
sleep 2
probe_and_open

# Écoute événementielle de NetworkManager (zéro polling)
while :; do
    nmcli monitor 2>/dev/null | while IFS= read -r line; do
        case "$line" in
            *"$IFACE:"*"déconnecté"*|*"$IFACE:"*"disconnected"*|*"$IFACE:"*"indisponible"*|*"$IFACE:"*"unavailable"*)
                rm -f "$STATEFILE"
                ;;
            *"$IFACE:"*"connecté"*|*"$IFACE:"*"connected"*|*"portail"*|*"portal"*|*"limitée"*|*"limited"*)
                sleep 2
                probe_and_open
                ;;
        esac
    done
    sleep 5
done
