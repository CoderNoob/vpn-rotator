#!/bin/bash
# VPN Rotator privileged helper.
# Runs as root (via sudo -n or an administrator prompt from the app).
#
#   vpn-helper.sh up <prepared.conf> <ip:port[,ip:port...]>
#   vpn-helper.sh down
#   vpn-helper.sh status
#   vpn-helper.sh cleanup
#
# "up" installs the WireGuard tunnel named "vpnrot" and a pf kill switch that
# only lets WireGuard packets to the configured endpoint, DHCP and tunnel
# traffic leave the machine. "down" removes the tunnel and kill switch and
# restores every network service's original DNS settings.

export PATH="/opt/local/bin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C

RUN="/private/var/run/vpnrotator"
IFACE="vpnrot"
CONF="$RUN/$IFACE.conf"
WG_QUICK="/opt/local/bin/wg-quick"
WG="/opt/local/bin/wg"

iface_up() {
    # wg-quick on Darwin names the real device utunN and records it in
    # /var/run/wireguard/<config-name>.name. "wg show interfaces" reports the
    # utunN name, not the config name.
    local namefile="/var/run/wireguard/$IFACE.name" real
    [ -f "$namefile" ] || return 1
    real="$(cat "$namefile" 2>/dev/null)"
    [ -n "$real" ] || return 1
    "$WG" show interfaces 2>/dev/null | tr ' ' '\n' | grep -qx "$real"
}

load_session() {
    PF_WAS_ENABLED="0"
    REAL_IFACE=""
    ENDPOINTS=""
    if [ -f "$RUN/session.env" ]; then
        # shellcheck disable=SC1090
        . "$RUN/session.env"
    fi
}

# ---- DNS snapshot / restore -------------------------------------------------

backup_dns() {
    : > "$RUN/dns.bak"
    chmod 600 "$RUN/dns.bak"
    {
        read -r _ # skip "An asterisk (*) denotes..." header
        while IFS= read -r svc; do
            [ -z "$svc" ] && continue
            svc="${svc#\*}"
            local dns search
            dns="$(networksetup -getdnsservers "$svc" 2>/dev/null | tr '\n' ',' | sed 's/,$//')"
            search="$(networksetup -getsearchdomains "$svc" 2>/dev/null | tr '\n' ',' | sed 's/,$//')"
            case "$dns" in "There aren't any"*|"") dns="Empty" ;; esac
            case "$search" in "There aren't any"*|"") search="Empty" ;; esac
            printf '%s\t%s\t%s\n' "$svc" "$dns" "$search" >> "$RUN/dns.bak"
        done
    } < <(networksetup -listallnetworkservices 2>/dev/null)
}

restore_dns() {
    [ -f "$RUN/dns.bak" ] || return 0
    while IFS=$'\t' read -r svc dns search; do
        [ -z "$svc" ] && continue
        local -a dns_arr search_arr
        IFS=',' read -r -a dns_arr <<< "$dns"
        IFS=',' read -r -a search_arr <<< "$search"
        if [ "${#dns_arr[@]}" -gt 0 ]; then
            networksetup -setdnsservers "$svc" "${dns_arr[@]}" >/dev/null 2>&1 || true
        fi
        if [ "${#search_arr[@]}" -gt 0 ]; then
            networksetup -setsearchdomains "$svc" "${search_arr[@]}" >/dev/null 2>&1 || true
        fi
    done < "$RUN/dns.bak"
    dscacheutil -flushcache >/dev/null 2>&1 || true
    killall -HUP mDNSResponder >/dev/null 2>&1 || true
}

# ---- pf kill switch ---------------------------------------------------------

build_pf() {
    local real="$1" endpoints="$2" ep ip port fam fams i
    local rules="$RUN/pf.anchor"
    {
        echo "# vpnrotator kill switch (generated)"
        # Loopback must pass in BOTH directions: macOS evaluates local
        # connections a second time as inbound on lo0. Without the inbound
        # pass, localhost apps (OpenCode's background server, databases, etc.)
        # time out while the kill switch is active.
        echo "pass quick on lo0 all"
        for i in $(seq 0 31); do
            echo "pass quick on utun$i all"
        done
        # DHCPv4 renewals so the physical link stays alive.
        echo "pass out quick on $real inet proto udp from any port 68 to any port 67 keep state"
        local -a eps
        IFS=',' read -r -a eps <<< "$endpoints"
        for ep in "${eps[@]}"; do
            [ -z "$ep" ] && continue
            ip="${ep%:*}"
            port="${ep##*:}"
            if [[ "$ip" == \[*\] ]]; then
                fam="inet6"
                ip="${ip#[}"
                ip="${ip%]}"
            elif [[ "$ip" == *:* ]]; then
                fam="inet6"
            else
                fam="inet"
            fi
            echo "pass out quick on $real $fam proto udp from any to $ip port $port keep state"
        done
        echo "block drop out quick all"
    } > "$rules"
    chmod 600 "$rules"

    cat > "$RUN/pf.conf" <<EOF
set skip on lo0
scrub-anchor "com.apple/*"
nat-anchor "com.apple/*"
rdr-anchor "com.apple/*"
dummynet-anchor "com.apple/*"
anchor "vpnrotator"
anchor "com.apple/*"
load anchor "com.apple" from "/etc/pf.anchors/com.apple"
load anchor "vpnrotator" from "$rules"
EOF
    chmod 600 "$RUN/pf.conf"
}

pf_enable_killswitch() {
    if ! pfctl -n -f "$RUN/pf.conf" >/dev/null 2>"$RUN/pf.err"; then
        echo "ERR kill switch rules rejected: $(tr '\n' ' ' < "$RUN/pf.err")"
        return 1
    fi
    pfctl -E >/dev/null 2>&1 || true
    if ! pfctl -f "$RUN/pf.conf" >/dev/null 2>"$RUN/pf.err"; then
        echo "ERR could not load pf rules: $(tr '\n' ' ' < "$RUN/pf.err")"
        return 1
    fi
    if ! pfctl -a vpnrotator -f "$RUN/pf.anchor" >/dev/null 2>"$RUN/pf.err"; then
        echo "ERR could not load kill switch anchor: $(tr '\n' ' ' < "$RUN/pf.err")"
        return 1
    fi
    local rules
    rules="$(pfctl -a vpnrotator -sr 2>/dev/null | grep -c -E '^(pass|block)')"
    if [ "${rules:-0}" -lt 3 ]; then
        echo "ERR kill switch did not load"
        return 1
    fi
    return 0
}

pf_disable_killswitch() {
    if pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; then
        pfctl -a vpnrotator -F all >/dev/null 2>&1 || true
        pfctl -f /etc/pf.conf >/dev/null 2>&1 || true
        if [ "${PF_WAS_ENABLED:-0}" = "0" ]; then
            pfctl -d >/dev/null 2>&1 || true
        fi
    else
        pfctl -a vpnrotator -F all >/dev/null 2>&1 || true
    fi
}

# ---- teardown ---------------------------------------------------------------

do_down() {
    local quiet="${1:-}"
    load_session

    if [ -f "$CONF" ] && iface_up; then
        "$WG_QUICK" down "$CONF" >"$RUN/wg-down.log" 2>&1 || true
    fi

    # If the interface is somehow still around, remove its socket/name file so
    # the next "up" can start cleanly.
    if iface_up; then
        local realname
        realname="$(cat "/var/run/wireguard/$IFACE.name" 2>/dev/null)"
        [ -n "$realname" ] && rm -f "/var/run/wireguard/$realname.sock"
        rm -f "/var/run/wireguard/$IFACE.name"
    fi

    pf_disable_killswitch
    restore_dns

    rm -f "$CONF" "$RUN/session.env" "$RUN/pf.conf" "$RUN/pf.anchor" \
          "$RUN/dns.bak" "$RUN/pf.err" "$RUN/wg-up.log" "$RUN/wg-down.log"
    [ "$quiet" = "quiet" ] || echo "OK down"
    return 0
}

# ---- commands ---------------------------------------------------------------

cmd_up() {
    local src="${1:-}" endpoints="${2:-}"
    if [ "$(id -u)" != "0" ]; then
        echo "ERR helper must run as root"
        exit 1
    fi
    if [ -z "$src" ] || [ ! -f "$src" ]; then
        echo "ERR prepared config not found"
        exit 1
    fi
    if [ -z "$endpoints" ]; then
        echo "ERR no endpoint supplied"
        exit 1
    fi

    install -d -m 700 "$RUN"

    # Tear down any leftover session before taking a fresh DNS snapshot.
    load_session
    if [ -f "$CONF" ] || [ -f "$RUN/session.env" ] || iface_up; then
        do_down quiet >/dev/null 2>&1 || true
    fi
    mkdir -p "$RUN"
    chmod 700 "$RUN"

    backup_dns

    REAL_IFACE="$(route -n get default 2>/dev/null | awk '/interface:/{print $2; exit}')"
    if [ -z "$REAL_IFACE" ]; then
        echo "ERR no default network route (are you online?)"
        rm -f "$RUN/dns.bak"
        exit 1
    fi
    case "$REAL_IFACE" in
        utun*|lo*|gif*|stf*)
            echo "ERR default route is already a tunnel ($REAL_IFACE); disconnect other VPNs first"
            rm -f "$RUN/dns.bak"
            exit 1
            ;;
    esac

    if pfctl -s info 2>/dev/null | grep -q '^Status: Enabled'; then
        PF_WAS_ENABLED="1"
    else
        PF_WAS_ENABLED="0"
    fi
    ENDPOINTS="$endpoints"
    {
        printf 'REAL_IFACE=%q\n' "$REAL_IFACE"
        printf 'ENDPOINTS=%q\n' "$ENDPOINTS"
        printf 'PF_WAS_ENABLED=%q\n' "$PF_WAS_ENABLED"
    } > "$RUN/session.env"
    chmod 600 "$RUN/session.env"

    install -m 600 -o root -g wheel "$src" "$CONF"
    rm -f "$src"

    build_pf "$REAL_IFACE" "$ENDPOINTS"
    if ! pf_enable_killswitch; then
        pf_disable_killswitch
        restore_dns
        rm -f "$CONF" "$RUN/session.env" "$RUN/pf.conf" "$RUN/pf.anchor" "$RUN/dns.bak" "$RUN/pf.err"
        exit 1
    fi

    if ! "$WG_QUICK" up "$CONF" >"$RUN/wg-up.log" 2>&1; then
        echo "ERR WireGuard failed: $(tail -4 "$RUN/wg-up.log" | tr '\n' ' ')"
        do_down quiet >/dev/null 2>&1 || true
        exit 1
    fi
    sleep 0.3
    if ! iface_up; then
        echo "ERR WireGuard interface did not come up: $(tail -4 "$RUN/wg-up.log" | tr '\n' ' ')"
        do_down quiet >/dev/null 2>&1 || true
        exit 1
    fi

    local rules outif
    rules="$(pfctl -a vpnrotator -sr 2>/dev/null | grep -c -E '^(pass|block)')"
    outif="$(cat "/var/run/wireguard/$IFACE.name" 2>/dev/null)"
    echo "OK up tunnel=${outif:-unknown} real=$REAL_IFACE rules=$rules"
    exit 0
}

cmd_status() {
    local up=0 pfen=0 rules=0 session=0
    iface_up && up=1
    pfctl -s info 2>/dev/null | grep -q '^Status: Enabled' && pfen=1
    rules="$(pfctl -a vpnrotator -sr 2>/dev/null | grep -c -E '^(pass|block)')"
    [ -f "$RUN/session.env" ] && session=1
    load_session
    echo "tunnel=$up"
    echo "session=$session"
    echo "pf_enabled=$pfen"
    echo "killswitch_rules=${rules:-0}"
    echo "real_iface=$REAL_IFACE"
    echo "endpoints=$ENDPOINTS"
    echo "pf_was_enabled=${PF_WAS_ENABLED:-0}"
}

cmd_cleanup() {
    do_down
}

case "${1:-}" in
    up)      shift; cmd_up "$@" ;;
    down)    shift; do_down ;;
    status)  shift; cmd_status ;;
    cleanup) shift; cmd_cleanup ;;
    *)
        echo "usage: $0 {up <conf> <ip:port,...>|down|status|cleanup}" >&2
        exit 2
        ;;
esac
