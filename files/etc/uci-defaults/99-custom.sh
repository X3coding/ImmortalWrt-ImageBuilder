#!/bin/sh

# NanoPi R5S ImmortalWrt 25.12.2
# WAN=eth0, LAN1=eth1, IPTV=eth2

LOGFILE="/etc/config/uci-defaults-log.txt"

log() {
    echo "$(date) $*" >> "$LOGFILE"
}

log "Starting NanoPi R5S custom configuration"

# --------------------------------
# 1. WAN: PPPoE
# --------------------------------

uci set network.wan='interface'
uci set network.wan.device='eth0'
uci set network.wan.proto='pppoe'
# PPPoE credentials are injected by the build workflow into /etc/config/pppoe-settings.
# Do not overwrite credentials unless the workflow explicitly enables PPPoE inputs.
PPPOE_SETTINGS="/etc/config/pppoe-settings"
if [ -r "$PPPOE_SETTINGS" ]; then
    PPPOE_ENABLED="$(sed -n 's/^enable_pppoe=//p' "$PPPOE_SETTINGS" | head -n 1)"
    if [ "$PPPOE_ENABLED" = "yes" ]; then
        PPPOE_ACCOUNT="$(sed -n 's/^pppoe_account=//p' "$PPPOE_SETTINGS" | head -n 1)"
        PPPOE_PASSWORD="$(sed -n 's/^pppoe_password=//p' "$PPPOE_SETTINGS" | head -n 1)"
        if [ -n "$PPPOE_ACCOUNT" ] && [ -n "$PPPOE_PASSWORD" ]; then
            uci set network.wan.username="$PPPOE_ACCOUNT"
            uci set network.wan.password="$PPPOE_PASSWORD"
            log "PPPoE credentials loaded from build settings"
        else
            log "ERROR: PPPoE enabled but account or password is empty"
            exit 1
        fi
    else
        log "PPPoE credentials not supplied; existing WAN credentials preserved"
    fi
else
    log "PPPoE settings file not found; existing WAN credentials preserved"
fi
uci set network.wan.peerdns='1'

# IPv6 WAN
uci set network.wan6='interface'
uci set network.wan6.device='@wan'
uci set network.wan6.proto='dhcpv6'

log "WAN configured for PPPoE"

# --------------------------------
# 2. LAN: eth1
# --------------------------------

# Find br-lan device section
BR_SECTION=""

for section in $(uci show network | sed -n 's/^network\.\([^=]*\)\.name=.br-lan.*/\1/p'); do
    BR_SECTION="$section"
    break
done

if [ -n "$BR_SECTION" ]; then
    uci -q delete "network.$BR_SECTION.ports"
    uci add_list "network.$BR_SECTION.ports=eth1"
else
    log "ERROR: br-lan device section not found"
    exit 1
fi

uci set network.lan.proto='static'
ROUTER_IP="192.168.1.254"
ROUTER_IP_FILE="/etc/config/custom_router_ip.txt"
if [ -r "$ROUTER_IP_FILE" ]; then
    CONFIGURED_IP="$(sed -n '1p' "$ROUTER_IP_FILE" | tr -d '\r')"
    if echo "$CONFIGURED_IP" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}

# LAN DHCP
uci set dhcp.lan.interface='lan'
uci set dhcp.lan.start='100'
uci set dhcp.lan.limit='150'
uci set dhcp.lan.leasetime='12h'
uci set dhcp.lan.ignore='0'

log "LAN configured: $ROUTER_IP"

# --------------------------------
# 3. IPTV: eth2
# --------------------------------

uci -q delete network.iptv

uci set network.iptv='interface'
uci set network.iptv.device='eth2'
uci set network.iptv.proto='dhcp'
# MAC 地址应配置在 eth2 对应的底层 device 节，而不是逻辑 interface 节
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

# 清除之前错误地写在逻辑接口上的 MAC 设置
uci -q delete network.iptv.macaddr
uci set network.iptv.defaultroute='0'
uci set network.iptv.peerdns='0'

log "IPTV DHCP configured with custom MAC"

# --------------------------------
# 4. IPTV firewall isolation
# --------------------------------

uci -q delete firewall.iptv

uci set firewall.iptv='zone'
uci set firewall.iptv.name='iptv'
uci add_list firewall.iptv.network='iptv'
uci set firewall.iptv.input='ACCEPT'
uci set firewall.iptv.output='ACCEPT'
uci set firewall.iptv.forward='REJECT'
uci set firewall.iptv.masq='0'

log "IPTV firewall zone configured"

# --------------------------------
# 5. Keep LAN access to router
# --------------------------------

uci set firewall.@zone[0].input='ACCEPT'

# --------------------------------
# 6. SSH and terminal access
# --------------------------------

uci set dropbear.@dropbear[0].Interface=''

uci commit network
uci commit dhcp
uci commit firewall
uci commit dropbear

log "Network configuration committed"

exit 0
; then
        VALID_IP=1
        OLD_IFS="$IFS"
        IFS='.'
        set -- $CONFIGURED_IP
        IFS="$OLD_IFS"
        for octet in "$@"; do
            if [ "$octet" -gt 255 ] 2>/dev/null; then VALID_IP=0; fi
        done
        if [ "$VALID_IP" = "1" ]; then
            ROUTER_IP="$CONFIGURED_IP"
        else
            log "ERROR: invalid router IP in custom_router_ip.txt: $CONFIGURED_IP"
            exit 1
        fi
    else
        log "ERROR: invalid router IP format in custom_router_ip.txt"
        exit 1
    fi
fi
uci set network.lan.ipaddr="$ROUTER_IP"
uci set network.lan.netmask='255.255.255.0'

# LAN DHCP
uci set dhcp.lan.interface='lan'
uci set dhcp.lan.start='100'
uci set dhcp.lan.limit='150'
uci set dhcp.lan.leasetime='12h'
uci set dhcp.lan.ignore='0'

log "LAN configured: 192.168.1.254"

# --------------------------------
# 3. IPTV: eth2
# --------------------------------

uci -q delete network.iptv

uci set network.iptv='interface'
uci set network.iptv.device='eth2'
uci set network.iptv.proto='dhcp'
# MAC 地址应配置在 eth2 对应的底层 device 节，而不是逻辑 interface 节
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

# 清除之前错误地写在逻辑接口上的 MAC 设置
uci -q delete network.iptv.macaddr
uci set network.iptv.defaultroute='0'
uci set network.iptv.peerdns='0'

log "IPTV DHCP configured with custom MAC"

# --------------------------------
# 4. IPTV firewall isolation
# --------------------------------

uci -q delete firewall.iptv

uci set firewall.iptv='zone'
uci set firewall.iptv.name='iptv'
uci add_list firewall.iptv.network='iptv'
uci set firewall.iptv.input='ACCEPT'
uci set firewall.iptv.output='ACCEPT'
uci set firewall.iptv.forward='REJECT'
uci set firewall.iptv.masq='0'

log "IPTV firewall zone configured"

# --------------------------------
# 5. Keep LAN access to router
# --------------------------------

uci set firewall.@zone[0].input='ACCEPT'

# --------------------------------
# 6. SSH and terminal access
# --------------------------------

uci set dropbear.@dropbear[0].Interface=''

uci commit network
uci commit dhcp
uci commit firewall
uci commit dropbear

log "Network configuration committed"

exit 0
