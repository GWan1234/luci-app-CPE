#!/bin/sh
# ZeroTier 维护通道：network_id 由 cpe-maint-report 注册写入 UCI，不在固件/env 中固化

[ -f /usr/share/cpe/defaults.sh ] && . /usr/share/cpe/defaults.sh
[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh

ZT_UCI_SECTION="${ZT_UCI_SECTION:-cpe_maint}"

ZT_DATA_DIR="${ZT_DATA_DIR:-/var/lib/zerotier-one_${ZT_UCI_SECTION:-cpe_maint}}"

_log() {
	echo "cpe-zerotier: $*" >&2
}

_zt_network() {
	local n i=0
	n=$(uci -q get "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null)
	if [ -n "$n" ]; then
		echo "$n" | awk '{print $1}'
		return 0
	fi
	while n=$(uci -q get "zerotier.${ZT_UCI_SECTION}.join[$i]"); do
		[ -n "$n" ] && echo "$n" && return 0
		i=$((i + 1))
	done
	return 1
}

_zt_enabled() {
	[ "$(uci -q get "zerotier.${ZT_UCI_SECTION}.enabled" 2>/dev/null)" = "1" ] && _zt_network >/dev/null
}

# 从所有 firewall zone 中移除 zt* 接口（维护网与业务隔离）
_firewall_strip_zt() {
	local changed=0 s nets n newnets stripped
	for s in $(uci show firewall 2>/dev/null | grep '=zone$' | cut -d= -f1); do
		nets=$(uci -q get "${s}.network" 2>/dev/null) || continue
		newnets=""
		stripped=0
		for n in $nets; do
			case "$n" in
				zt*) stripped=1 ;;
				*) newnets="$newnets $n" ;;
			esac
		done
		if [ "$stripped" = "1" ]; then
			changed=1
			uci -q delete "${s}.network" 2>/dev/null
			for n in $newnets; do
				n=$(echo "$n" | sed 's/^ *//')
				[ -n "$n" ] && uci add_list "${s}.network=$n"
			done
		fi
	done
	[ "$changed" = "1" ] && uci commit firewall 2>/dev/null
}

_disable_other_zt_sections() {
	local sid
	for sid in $(uci show zerotier 2>/dev/null | sed -n 's/^\(zerotier\.[^=]*\)=zerotier$/\1/p'); do
		[ "$sid" = "zerotier.${ZT_UCI_SECTION}" ] && continue
		uci -q set "${sid}.enabled=0" 2>/dev/null
	done
}

_zt_service_running() {
	pgrep -f "zerotier-one.*${ZT_DATA_DIR}" >/dev/null 2>&1
}

_setup_uci() {
	local net cur

	if ! uci -q get "zerotier.${ZT_UCI_SECTION}" >/dev/null 2>&1; then
		uci set "zerotier.${ZT_UCI_SECTION}=zerotier"
	fi

	if ! _zt_network >/dev/null; then
		uci set "zerotier.${ZT_UCI_SECTION}.enabled=1"
		_disable_other_zt_sections
		uci commit zerotier
		_log "waiting for network id (cpe-maint-report enroll)"
		return 0
	fi
	net=$(_zt_network)
	cur=$(uci -q get "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null)

	uci set "zerotier.${ZT_UCI_SECTION}.enabled=1"
	if [ "$cur" != "$net" ]; then
		uci -q delete "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null
		uci set "zerotier.${ZT_UCI_SECTION}.join=${net}"
		_disable_other_zt_sections
		uci commit zerotier
	fi
}

_zt_joined() {
	local net="$1"
	[ -n "$net" ] || return 1
	zt_cli listnetworks 2>/dev/null | awk -v n="$net" '$3 == n { found=1 } END { exit !found }'
}

_zt_cli_join() {
	local net="$1"
	[ -n "$net" ] || return 1
	command -v zerotier-cli >/dev/null 2>&1 || return 1
	if _zt_joined "$net"; then
		return 0
	fi
	zt_cli join "$net" 2>/dev/null
	sleep 2
	_zt_joined "$net"
}

_start_service() {
	local net reload=0
	if ! _zt_enabled; then
		return 0
	fi
	if [ -x /etc/init.d/zerotier ]; then
		/etc/init.d/zerotier enable 2>/dev/null
		if ! _zt_service_running; then
			/etc/init.d/zerotier start 2>/dev/null || true
		fi
	fi
	net=$(_zt_network)
	[ -n "$net" ] && _zt_cli_join "$net"
}

_setup() {
	local net
	if ! command -v zerotier-one >/dev/null 2>&1; then
		_log "zerotier-one not installed, skip"
		return 1
	fi
	_setup_uci
	_firewall_strip_zt
	_start_service
	if _zt_network >/dev/null; then
		net=$(_zt_network)
		_log "maintenance network ${net} (section ${ZT_UCI_SECTION})"
	fi
	return 0
}

_maintain() {
	local net
	_firewall_strip_zt
	if _zt_enabled; then
		net=$(_zt_network)
		if ! _zt_joined "$net"; then
			_start_service
			_zt_cli_join "$net" || _log "join $net failed, retry later"
		fi
	fi
}

action="${1:-setup}"
case "$action" in
	setup) _setup ;;
	maintain) _maintain ;;
	stop)
		uci -q set "zerotier.${ZT_UCI_SECTION}.enabled=0" 2>/dev/null
		uci commit zerotier 2>/dev/null
		[ -x /etc/init.d/zerotier ] && /etc/init.d/zerotier reload 2>/dev/null
		;;
	*)
		_log "unknown action: $action"
		exit 1
		;;
esac
