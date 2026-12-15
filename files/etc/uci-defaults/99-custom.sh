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
uci set network.wan.username=''
uci set network.wan.password=''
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
uci set network.lan.ipaddr='192.168.1.254'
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
uci set network.iptv.macaddr='E8:17:11:71:C1:97'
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
uci set firewall.iptv.input='REJECT'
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

# --------------------------------
# 7. Android TV hostname mapping
# --------------------------------

uci -q delete dhcp.@domain[0]

uci add dhcp domain
uci set "dhcp.@domain[-1].name=time.android.com"
uci set "dhcp.@domain[-1].ip=203.107.6.88"

uci commit dhcp

log "Configuration completed"

exit 0
