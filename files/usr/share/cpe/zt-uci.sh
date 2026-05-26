# shellcheck shell=sh
# ZeroTier 维护网：UCI + /etc/init.d/zerotier；避免 reload（会 rm -rf 数据目录）

ZT_UCI_SECTION="${ZT_UCI_SECTION:-cpe_maint}"
ZT_DATA_DIR="${ZT_DATA_DIR:-/var/lib/zerotier-one_${ZT_UCI_SECTION}}"
ZT_DEFAULT_LINK="${ZT_DEFAULT_LINK:-/var/lib/zerotier-one}"
ZT_PORT_FILE="${ZT_DATA_DIR}/zerotier-one.port"
CPE_UBOOT_ZT_NETWORK_VAR="${CPE_UBOOT_ZT_NETWORK_VAR:-cpe_zt_network}"
ZT_PORT_MISS_MAX="${ZT_PORT_MISS_MAX:-3}"
ZT_RESTART_COOLDOWN_SEC="${ZT_RESTART_COOLDOWN_SEC:-120}"

# 返回 0=有改动需 commit，1=无改动
zt_disable_other_sections() {
	local sid changed=0
	for sid in $(uci show zerotier 2>/dev/null | sed -n 's/^\(zerotier\.[^=]*\)=zerotier$/\1/p'); do
		[ "$sid" = "zerotier.${ZT_UCI_SECTION}" ] && continue
		[ "$(uci -q get "${sid}.enabled" 2>/dev/null)" = "0" ] && continue
		uci -q set "${sid}.enabled=0" 2>/dev/null
		changed=1
	done
	[ "$changed" = "1" ] && return 0
	return 1
}

# 返回 0=有改动，1=无改动
zt_fix_join_list() {
	local net
	net=$(uci -q get "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null) || return 1
	[ -n "$net" ] || return 1
	uci -q get "zerotier.${ZT_UCI_SECTION}.join[0]" >/dev/null 2>&1 && return 1
	uci -q delete "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null
	uci add_list "zerotier.${ZT_UCI_SECTION}.join=${net}"
	return 0
}

# network_id 持久化：UCI cpe.zt_network + U-Boot cpe_zt_network（仅值变化时 fw_setenv）
# UCI 已有而 U-Boot 为空（刷机后）仍会补写 U-Boot，便于无账号时 zt_join_saved_network 恢复
zt_persist_network() {
	local net="$1" local_net uboot_net
	net=$(echo "$net" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
	[ -n "$net" ] || return 0

	local_net=$(uci -q get cpe.@default[0].zt_network 2>/dev/null)
	local_net=$(echo "$local_net" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

	if [ "$local_net" != "$net" ]; then
		if uci -q get cpe.@default[0] >/dev/null 2>&1; then
			uci -q set "cpe.@default[0].zt_network=${net}" 2>/dev/null
			uci commit cpe 2>/dev/null
		fi
	fi

	if command -v fw_setenv >/dev/null 2>&1; then
		uboot_net=$(fw_printenv -n "$CPE_UBOOT_ZT_NETWORK_VAR" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
		if [ "$uboot_net" != "$net" ]; then
			fw_setenv "$CPE_UBOOT_ZT_NETWORK_VAR" "$net" 2>/dev/null
			if [ -n "$uboot_net" ]; then
				logger -t cpe-zt "network_id U-Boot ${uboot_net} -> ${net}"
			else
				logger -t cpe-zt "network_id persisted to U-Boot: ${net}"
			fi
		fi
	fi
}

zt_ensure_local_network() {
	local net="$1" local_net
	net=$(echo "$net" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
	[ -n "$net" ] || return 0
	local_net=$(uci -q get cpe.@default[0].zt_network 2>/dev/null)
	local_net=$(echo "$local_net" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
	[ -n "$local_net" ] && return 0
	uci -q get cpe.@default[0] >/dev/null 2>&1 || return 0
	uci -q set "cpe.@default[0].zt_network=${net}" 2>/dev/null
	uci commit cpe 2>/dev/null
}

zt_get_saved_network() {
	local net
	if command -v fw_printenv >/dev/null 2>&1; then
		net=$(fw_printenv -n "$CPE_UBOOT_ZT_NETWORK_VAR" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
		[ -n "$net" ] && echo "$net" && return 0
	fi
	net=$(uci -q get cpe.@default[0].zt_network 2>/dev/null)
	net=$(echo "$net" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
	[ -n "$net" ] && echo "$net" && return 0
	net="${CPE_ZT_NETWORK:-}"
	net=$(echo "$net" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
	[ -n "$net" ] && echo "$net" && return 0
	return 1
}

# 仅 UCI/配置变化时 commit，避免 procd 反复 reload zerotier
zt_ensure_section() {
	local need_commit=0 enabled

	if ! uci -q get "zerotier.${ZT_UCI_SECTION}" >/dev/null 2>&1; then
		uci set "zerotier.${ZT_UCI_SECTION}=zerotier"
		need_commit=1
	fi
	enabled=$(uci -q get "zerotier.${ZT_UCI_SECTION}.enabled" 2>/dev/null)
	if [ "$enabled" != "1" ]; then
		uci set "zerotier.${ZT_UCI_SECTION}.enabled=1"
		need_commit=1
	fi
	if zt_fix_join_list; then
		need_commit=1
	fi
	if zt_disable_other_sections; then
		need_commit=1
	fi
	[ "$need_commit" = "1" ] && uci commit zerotier 2>/dev/null
}

zt_ensure_moon_orbit() {
	local net="$1" moon
	[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh
	[ -n "$net" ] || net=$(zt_uci_network 2>/dev/null) || return 1
	zt_is_running || return 1
	zt_orbit_moon "$net"
}

zt_set_join() {
	local net="$1" cur old_moon new_moon
	[ -n "$net" ] || return 1
	[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh
	cur=$(zt_uci_network 2>/dev/null)
	if [ -n "$cur" ] && [ "$cur" = "$net" ]; then
		zt_persist_network "$net"
		return 0
	fi
	old_moon=$(zt_moon_id_from_network "$cur" 2>/dev/null)
	new_moon=$(zt_moon_id_from_network "$net" 2>/dev/null)
	if [ -n "$old_moon" ] && [ -n "$new_moon" ] && [ "$old_moon" != "$new_moon" ] && zt_is_running; then
		zt_deorbit_moon "$old_moon" 2>/dev/null
	fi
	if ! uci -q get "zerotier.${ZT_UCI_SECTION}" >/dev/null 2>&1; then
		uci set "zerotier.${ZT_UCI_SECTION}=zerotier"
	fi
	uci set "zerotier.${ZT_UCI_SECTION}.enabled=1"
	while uci -q delete "zerotier.${ZT_UCI_SECTION}.join[0]" 2>/dev/null; do :; done
	uci -q delete "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null
	uci add_list "zerotier.${ZT_UCI_SECTION}.join=${net}"
	uci commit zerotier 2>/dev/null
	zt_persist_network "$net"
	rm -f /tmp/cpe_zt.join.stamp /tmp/cpe_zt.moon.stamp
	return 0
}

zt_restore_join() {
	local net
	[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh
	if zt_uci_network >/dev/null 2>&1; then
		net=$(zt_uci_network 2>/dev/null)
		[ -n "$net" ] && zt_persist_network "$net"
		zt_sync_networks_d
		return 0
	fi
	net=$(zt_get_saved_network) || return 1
	zt_set_join "$net"
	zt_sync_networks_d
	rm -f /tmp/cpe_zt.join.stamp
}

# 确保 ZT 运行时实际已 join UCI 中的 network
zt_ensure_join_runtime() {
	local net joined=0
	[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh
	net=$(zt_uci_network 2>/dev/null) || return 1
	zt_sync_networks_d
	if ! zt_is_running; then
		return 1
	fi
	zt_orbit_moon "$net" 2>/dev/null
	if zt_network_joined "$net"; then
		return 0
	fi
	zt_cli join "$net" 2>/dev/null
	sleep 1
	if zt_network_joined "$net"; then
		joined=1
	fi
	[ "$joined" = "1" ] && return 0
	return 1
}

# 用 U-Boot / UCI / env 中 network_id 加网（注册 API 之前）
zt_join_saved_network() {
	local net cur action=0
	[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh
	net=$(zt_get_saved_network) || return 1
	cur=$(zt_uci_network 2>/dev/null)
	[ -n "$cur" ] && net="$cur"
	if ! zt_uci_network >/dev/null 2>&1; then
		zt_set_join "$net"
		action=1
	else
		zt_persist_network "$net"
	fi
	zt_apply_join
	if [ "$action" = "1" ]; then
		logger -t cpe-zt "joined saved network ${net}"
	fi
	return 0
}

zt_firewall_strip() {
	local changed=0 s nets n newnets stripped stamp="/tmp/cpe_zt.fw_strip.stamp"
	[ -f "$stamp" ] && return 0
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
	if [ "$changed" = "1" ]; then
		uci commit firewall 2>/dev/null
	fi
	touch "$stamp"
}

zt_is_running() {
	pgrep -f "zerotier-one.*${ZT_DATA_DIR}" >/dev/null 2>&1 && return 0
	[ -f "${ZT_DATA_DIR}/zerotier-one.pid" ] && kill -0 "$(cat "${ZT_DATA_DIR}/zerotier-one.pid" 2>/dev/null)" 2>/dev/null
}

zt_ensure_default_link() {
	[ -d "$ZT_DATA_DIR" ] || return 1
	if [ -L "$ZT_DEFAULT_LINK" ]; then
		[ "$(readlink "$ZT_DEFAULT_LINK" 2>/dev/null)" = "$ZT_DATA_DIR" ] && return 0
	fi
	rm -f "$ZT_DEFAULT_LINK"
	ln -sf "$ZT_DATA_DIR" "$ZT_DEFAULT_LINK"
}

zt_port_ready() {
	[ -s "$ZT_PORT_FILE" ]
}

zt_restart_safe() {
	local now last pid
	now=$(date +%s)
	last=$(cat /tmp/cpe_zt.restart.stamp 2>/dev/null)
	if [ -n "$last" ] && [ $((now - last)) -lt "$ZT_RESTART_COOLDOWN_SEC" ]; then
		return 0
	fi
	echo "$now" > /tmp/cpe_zt.restart.stamp
	logger -t cpe-zt "restarting zerotier-one (no control port)"

	pid=$(cat "${ZT_DATA_DIR}/zerotier-one.pid" 2>/dev/null)
	[ -n "$pid" ] && kill "$pid" 2>/dev/null
	pkill -f "zerotier-one.*${ZT_DATA_DIR}" 2>/dev/null
	sleep 2
	rm -f /tmp/cpe_zt.port_miss
	zt_ensure_default_link
	/etc/init.d/zerotier start 2>/dev/null
	zt_ensure_join_runtime 2>/dev/null
}

zt_health_check() {
	local miss

	zt_restore_join
	zt_ensure_default_link
	zt_sync_networks_d
	zt_ensure_join_runtime 2>/dev/null

	if ! zt_is_running; then
		rm -f /tmp/cpe_zt.port_miss
		zt_start
		return 0
	fi

	if zt_port_ready; then
		rm -f /tmp/cpe_zt.port_miss
		return 0
	fi

	miss=$(cat /tmp/cpe_zt.port_miss 2>/dev/null)
	miss=$(( ${miss:-0} + 1 ))
	echo "$miss" > /tmp/cpe_zt.port_miss
	[ "$miss" -ge "$ZT_PORT_MISS_MAX" ] && zt_restart_safe
	return 0
}

zt_sync_networks_d() {
	local net
	[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh
	mkdir -p "${ZT_DATA_DIR}/networks.d"
	for net in $(zt_uci_all_networks 2>/dev/null); do
		[ -n "$net" ] && touch "${ZT_DATA_DIR}/networks.d/${net}.conf"
	done
}

zt_start() {
	zt_ensure_section
	zt_restore_join
	zt_firewall_strip
	zt_sync_networks_d
	[ -x /etc/init.d/zerotier ] || return 0
	/etc/init.d/zerotier enable 2>/dev/null
	if zt_is_running; then
		zt_ensure_default_link
		zt_ensure_moon_orbit 2>/dev/null
		zt_ensure_join_runtime 2>/dev/null
		return 0
	fi
	/etc/init.d/zerotier start 2>/dev/null
	zt_ensure_default_link
	zt_ensure_moon_orbit 2>/dev/null
	zt_ensure_join_runtime 2>/dev/null
}

zt_apply_join() {
	local net stamp newstamp
	[ -f /usr/share/cpe/zt-cli.sh ] && . /usr/share/cpe/zt-cli.sh
	zt_firewall_strip
	zt_sync_networks_d
	net=$(zt_uci_network) || net="none"
	for n in $(zt_uci_all_networks 2>/dev/null); do
		[ -n "$n" ] && [ ! -f "${ZT_DATA_DIR}/networks.d/${n}.conf" ] && rm -f /tmp/cpe_zt.join.stamp
	done
	newstamp="$net"
	stamp=$(cat /tmp/cpe_zt.join.stamp 2>/dev/null)
	if [ "$stamp" = "$newstamp" ] && zt_is_running; then
		[ "$net" != "none" ] && zt_ensure_moon_orbit 2>/dev/null
		[ "$net" != "none" ] && zt_ensure_join_runtime 2>/dev/null
		return 0
	fi
	echo "$newstamp" > /tmp/cpe_zt.join.stamp
	if zt_is_running; then
		[ "$net" != "none" ] && zt_ensure_moon_orbit 2>/dev/null
		[ "$net" != "none" ] && zt_ensure_join_runtime 2>/dev/null
		return 0
	fi
	zt_start
}

zt_reload() {
	zt_apply_join
}
