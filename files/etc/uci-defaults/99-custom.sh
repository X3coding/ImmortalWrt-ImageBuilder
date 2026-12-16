#!/bin/sh
# NanoPi R5S / ImmortalWrt 25.12.x
# Physical topology:
#   optical modem eth0 -> R5S eth0 (WAN / PPPoE)
#   optical modem eth2 -> R5S eth2 (IPTV / DHCP)
#   R5S eth1 -> LAN switch (LAN)
#
# This script runs once from /etc/uci-defaults. Keep it idempotent.

LOGFILE="/etc/config/uci-defaults-log.txt"

log() {
    echo "$(date) $*" >> "$LOGFILE"
}

log "Starting NanoPi R5S custom configuration"

# ------------------------------------------------------------
# 1. WAN: eth0 / PPPoE
# ------------------------------------------------------------
uci set network.wan='interface'
uci set network.wan.device='eth0'
uci set network.wan.proto='pppoe'
uci set network.wan.peerdns='1'

# PPPoE credentials are supplied only when explicitly enabled
# in the GitHub Actions workflow. Never print the password.
PPPOE_SETTINGS="/etc/config/pppoe-settings"
if [ -r "$PPPOE_SETTINGS" ]; then
    PPPOE_ENABLED="$(sed -n 's/^enable_pppoe=//p' "$PPPOE_SETTINGS" | head -n 1)"
    if [ "$PPPOE_ENABLED" = "yes" ]; then
        PPPOE_ACCOUNT="$(sed -n 's/^pppoe_account=//p' "$PPPOE_SETTINGS" | head -n 1)"
        PPPOE_PASSWORD="$(sed -n 's/^pppoe_password=//p' "$PPPOE_SETTINGS" | head -n 1)"
        if [ -z "$PPPOE_ACCOUNT" ] || [ -z "$PPPOE_PASSWORD" ]; then
            log "ERROR: PPPoE enabled but account or password is empty"
            exit 1
        fi
        uci set network.wan.username="$PPPOE_ACCOUNT"
        uci set network.wan.password="$PPPOE_PASSWORD"
        log "PPPoE credentials loaded from build settings"
    else
        log "PPPoE credentials not supplied; preserving existing credentials"
    fi
else
    log "PPPoE settings file not found; preserving existing credentials"
fi

uci set network.wan6='interface'
uci set network.wan6.device='@wan'
uci set network.wan6.proto='dhcpv6'
log "WAN configured on eth0"

# ------------------------------------------------------------
# 2. LAN: eth1 only
# ------------------------------------------------------------
BR_SECTION=""
for section in $(uci -q show network | sed -n "s/^network\\.\\([^=]*\\)\\.name='br-lan'$/\\1/p"); do
    BR_SECTION="$section"
    break
done

if [ -z "$BR_SECTION" ]; then
    log "ERROR: br-lan device section not found; refusing to guess LAN topology"
    exit 1
fi

uci -q delete "network.$BR_SECTION.ports"
uci add_list "network.$BR_SECTION.ports=eth1"

uci set network.lan='interface'
uci set network.lan.device='br-lan'
uci set network.lan.proto='static'

ROUTER_IP="192.168.1.254"
ROUTER_IP_FILE="/etc/config/custom_router_ip.txt"
if [ -r "$ROUTER_IP_FILE" ]; then
    CONFIGURED_IP="$(sed -n '1p' "$ROUTER_IP_FILE" | tr -d '\r')"
    if ! echo "$CONFIGURED_IP" | grep -Eq '^([0-9]{1,3}\\.){3}[0-9]{1,3}$'; then
        log "ERROR: invalid router IP format in custom_router_ip.txt"
        exit 1
    fi

    VALID_IP=1
    OLD_IFS="$IFS"
    IFS='.'
    set -- $CONFIGURED_IP
    IFS="$OLD_IFS"
    for octet in "$@"; do
        case "$octet" in
            ''|*[!0-9]*) VALID_IP=0 ;;
            *) [ "$octet" -le 255 ] 2>/dev/null || VALID_IP=0 ;;
        esac
    done

    if [ "$VALID_IP" != "1" ]; then
        log "ERROR: router IP octet out of range"
        exit 1
    fi
    ROUTER_IP="$CONFIGURED_IP"
fi

uci set network.lan.ipaddr="$ROUTER_IP"
uci set network.lan.netmask='255.255.255.0'

uci set dhcp.lan.interface='lan'
uci set dhcp.lan.start='100'
uci set dhcp.lan.limit='150'
uci set dhcp.lan.leasetime='12h'
uci set dhcp.lan.ignore='0'
log "LAN configured: eth1 / $ROUTER_IP"

# ------------------------------------------------------------
# 3. IPTV: physical eth2 / DHCP / fixed hardware MAC
# ------------------------------------------------------------
uci -q delete network.iptv
uci set network.iptv='interface'
uci set network.iptv.device='eth2'
uci set network.iptv.proto='dhcp'
uci set network.iptv.defaultroute='0'
uci set network.iptv.peerdns='0'
uci set network.iptv.delegate='0'

# MAC belongs to the netifd device section, not the logical interface.
IPTV_DEVICE_SECTION=""
for section in $(uci -q show network | sed -n "s/^network\\.\\([^=]*\\)\\.name='eth2'$/\\1/p"); do
    IPTV_DEVICE_SECTION="$section"
    break
done

if [ -z "$IPTV_DEVICE_SECTION" ]; then
    IPTV_DEVICE_SECTION="iptv_eth2_device"
    uci set "network.$IPTV_DEVICE_SECTION=device"
    uci set "network.$IPTV_DEVICE_SECTION.name=eth2"
fi

uci set "network.$IPTV_DEVICE_SECTION.macaddr=E8:17:11:71:C1:97"
uci -q delete network.iptv.macaddr
log "IPTV configured: eth2 / DHCP / MAC E8:17:11:71:C1:97"

# ------------------------------------------------------------
# 4. Firewall: keep IPTV isolated from WAN and LAN forwarding.
#    Permit IGMP and multicast UDP to local IPTV receiver daemons.
# ------------------------------------------------------------
uci -q delete firewall.iptv
uci set firewall.iptv='zone'
uci set firewall.iptv.name='iptv'
uci add_list firewall.iptv.network='iptv'
uci set firewall.iptv.input='REJECT'
uci set firewall.iptv.output='ACCEPT'
uci set firewall.iptv.forward='REJECT'
uci set firewall.iptv.masq='0'

uci -q delete firewall.allow_iptv_igmp
uci set firewall.allow_iptv_igmp='rule'
uci set firewall.allow_iptv_igmp.name='Allow-IGMP-from-IPTV'
uci set firewall.allow_iptv_igmp.src='iptv'
uci set firewall.allow_iptv_igmp.proto='igmp'
uci set firewall.allow_iptv_igmp.target='ACCEPT'

uci -q delete firewall.allow_iptv_multicast
uci set firewall.allow_iptv_multicast='rule'
uci set firewall.allow_iptv_multicast.name='Allow-IPTV-Multicast-UDP-to-Router'
uci set firewall.allow_iptv_multicast.src='iptv'
uci set firewall.allow_iptv_multicast.proto='udp'
uci set firewall.allow_iptv_multicast.dest_ip='224.0.0.0/4'
uci set firewall.allow_iptv_multicast.target='ACCEPT'

# Ensure LAN can reach router services (LuCI, DNS, SSH, rtp2httpd).
LAN_ZONE=""
for section in $(uci -q show firewall | sed -n "s/^firewall\\.@zone\\[\\([0-9][0-9]*\\)\\]\\.name='lan'$/@zone[\\1]/p"); do
    LAN_ZONE="$section"
    break
done
if [ -n "$LAN_ZONE" ]; then
    uci set "firewall.$LAN_ZONE.input=ACCEPT"
else
    log "WARNING: named LAN firewall zone not found; leaving existing firewall defaults"
fi

# ------------------------------------------------------------
# 5. SSH access on all interfaces (LAN management / recovery)
# ------------------------------------------------------------
if uci -q get dropbear.@dropbear[0] >/dev/null 2>&1; then
    uci set dropbear.@dropbear[0].Interface=''
fi

uci commit network
uci commit dhcp
uci commit firewall
uci commit dropbear

log "R5S network configuration committed successfully"
exit 0
