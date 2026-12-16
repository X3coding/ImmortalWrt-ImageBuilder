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

[ "$(cat /tmp/sysinfo/board_name 2>/dev/null)" = 'friendlyarm,nanopi-r5s' ] || exit 0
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
    if ! echo "$CONFIGURED_IP" | grep -Eq '^([0-9]{1,3}[.]){3}[0-9]{1,3}$'; then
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

uci -q delete firewall.allow_iptv_dhcp
uci set firewall.allow_iptv_dhcp='rule'
uci set firewall.allow_iptv_dhcp.name='Allow-IPTV-DHCP'
uci set firewall.allow_iptv_dhcp.src='iptv'
uci set firewall.allow_iptv_dhcp.proto='udp'
uci set firewall.allow_iptv_dhcp.dest_port='68'
uci set firewall.allow_iptv_dhcp.family='ipv4'
uci set firewall.allow_iptv_dhcp.target='ACCEPT'

# rtp2httpd FCC replies use the configured local UDP range.
uci -q delete firewall.allow_iptv_fcc_udp
uci set firewall.allow_iptv_fcc_udp='rule'
uci set firewall.allow_iptv_fcc_udp.name='Allow-IPTV-FCC-UDP-Replies'
uci set firewall.allow_iptv_fcc_udp.src='iptv'
uci set firewall.allow_iptv_fcc_udp.proto='udp'
uci set firewall.allow_iptv_fcc_udp.dest_port='40000-40100'
uci set firewall.allow_iptv_fcc_udp.target='ACCEPT'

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
# 5. rtp2httpd: enable HTTP IPTV relay and bind upstream to eth2.
#    rtp2httpd needs the actual Linux device name, not the UCI
#    logical interface name. Its HTTP listener is available on LAN.
# ------------------------------------------------------------
RTP2HTTPD_SECTION=""
if uci -q get rtp2httpd.@rtp2httpd[0] >/dev/null 2>&1; then
    RTP2HTTPD_SECTION="@rtp2httpd[0]"
else
    uci set rtp2httpd.main='rtp2httpd'
    RTP2HTTPD_SECTION="main"
fi

uci set "rtp2httpd.$RTP2HTTPD_SECTION.disabled=0"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.respawn=1"
uci -q delete "rtp2httpd.$RTP2HTTPD_SECTION.listen"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.port=5140"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.use_config_file=0"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.advanced_interface_settings=0"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.upstream_interface=eth2"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.verbose=3"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.maxclients=10"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.workers=1"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.fcc_listen_port_range=40000-40100"

if [ -x /etc/init.d/rtp2httpd ]; then
    /etc/init.d/rtp2httpd enable
    log "rtp2httpd enabled on TCP port 5140; IPTV upstream device eth2"
else
    log "WARNING: rtp2httpd init script not found; package may not be installed"
fi

# ------------------------------------------------------------
# 6. SSH access on all interfaces (LAN management / recovery)
# ------------------------------------------------------------
if uci -q get dropbear.@dropbear[0] >/dev/null 2>&1; then
    uci set dropbear.@dropbear[0].Interface=''
fi

uci commit network
uci commit dhcp
uci commit firewall
uci commit dropbear
uci commit rtp2httpd
rm -f "$PPPOE_SETTINGS"

log "R5S network configuration committed successfully"
exit 0
; then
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

uci -q delete firewall.allow_iptv_dhcp
uci set firewall.allow_iptv_dhcp='rule'
uci set firewall.allow_iptv_dhcp.name='Allow-IPTV-DHCP'
uci set firewall.allow_iptv_dhcp.src='iptv'
uci set firewall.allow_iptv_dhcp.proto='udp'
uci set firewall.allow_iptv_dhcp.dest_port='68'
uci set firewall.allow_iptv_dhcp.family='ipv4'
uci set firewall.allow_iptv_dhcp.target='ACCEPT'

# rtp2httpd FCC replies use the configured local UDP range.
uci -q delete firewall.allow_iptv_fcc_udp
uci set firewall.allow_iptv_fcc_udp='rule'
uci set firewall.allow_iptv_fcc_udp.name='Allow-IPTV-FCC-UDP-Replies'
uci set firewall.allow_iptv_fcc_udp.src='iptv'
uci set firewall.allow_iptv_fcc_udp.proto='udp'
uci set firewall.allow_iptv_fcc_udp.dest_port='40000-40100'
uci set firewall.allow_iptv_fcc_udp.target='ACCEPT'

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
# 5. rtp2httpd: enable HTTP IPTV relay and bind upstream to eth2.
#    rtp2httpd needs the actual Linux device name, not the UCI
#    logical interface name. Its HTTP listener is available on LAN.
# ------------------------------------------------------------
RTP2HTTPD_SECTION=""
if uci -q get rtp2httpd.@rtp2httpd[0] >/dev/null 2>&1; then
    RTP2HTTPD_SECTION="@rtp2httpd[0]"
else
    uci set rtp2httpd.main='rtp2httpd'
    RTP2HTTPD_SECTION="main"
fi

uci set "rtp2httpd.$RTP2HTTPD_SECTION.disabled=0"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.respawn=1"
uci -q delete "rtp2httpd.$RTP2HTTPD_SECTION.listen"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.port=5140"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.use_config_file=0"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.advanced_interface_settings=0"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.upstream_interface=eth2"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.verbose=3"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.maxclients=10"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.workers=1"
uci set "rtp2httpd.$RTP2HTTPD_SECTION.fcc_listen_port_range=40000-40100"

if [ -x /etc/init.d/rtp2httpd ]; then
    /etc/init.d/rtp2httpd enable
    log "rtp2httpd enabled on TCP port 5140; IPTV upstream device eth2"
else
    log "WARNING: rtp2httpd init script not found; package may not be installed"
fi

# ------------------------------------------------------------
# 6. SSH access on all interfaces (LAN management / recovery)
# ------------------------------------------------------------
if uci -q get dropbear.@dropbear[0] >/dev/null 2>&1; then
    uci set dropbear.@dropbear[0].Interface=''
fi

uci commit network
uci commit dhcp
uci commit firewall
uci commit dropbear
uci commit rtp2httpd
rm -f "$PPPOE_SETTINGS"

log "R5S network configuration committed successfully"
exit 0
