# shellcheck shell=sh
# ZeroTier 维护网：仅维护 UCI + 调用 /etc/init.d/zerotier（join 由 networks.d 自动加入）

ZT_UCI_SECTION="${ZT_UCI_SECTION:-cpe_maint}"

zt_disable_other_sections() {
	local sid
	for sid in $(uci show zerotier 2>/dev/null | sed -n 's/^\(zerotier\.[^=]*\)=zerotier$/\1/p'); do
		[ "$sid" = "zerotier.${ZT_UCI_SECTION}" ] && continue
		uci -q set "${sid}.enabled=0" 2>/dev/null
	done
}

# OpenWrt zerotier init 用 config_list_foreach join；option join 不会生成 networks.d
zt_fix_join_list() {
	local net i=0
	net=$(uci -q get "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null) || return 0
	[ -n "$net" ] || return 0
	# 已是 list 则跳过
	uci -q get "zerotier.${ZT_UCI_SECTION}.join[0]" >/dev/null 2>&1 && return 0
	uci -q delete "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null
	uci add_list "zerotier.${ZT_UCI_SECTION}.join=${net}"
	uci commit zerotier 2>/dev/null
}

zt_ensure_section() {
	if ! uci -q get "zerotier.${ZT_UCI_SECTION}" >/dev/null 2>&1; then
		uci set "zerotier.${ZT_UCI_SECTION}=zerotier"
	fi
	uci set "zerotier.${ZT_UCI_SECTION}.enabled=1"
	zt_fix_join_list
	zt_disable_other_sections
	uci commit zerotier 2>/dev/null
}

zt_set_join() {
	local net="$1"
	[ -n "$net" ] || return 1
	if ! uci -q get "zerotier.${ZT_UCI_SECTION}" >/dev/null 2>&1; then
		uci set "zerotier.${ZT_UCI_SECTION}=zerotier"
	fi
	uci set "zerotier.${ZT_UCI_SECTION}.enabled=1"
	while uci -q delete "zerotier.${ZT_UCI_SECTION}.join[0]" 2>/dev/null; do :; done
	uci -q delete "zerotier.${ZT_UCI_SECTION}.join" 2>/dev/null
	uci add_list "zerotier.${ZT_UCI_SECTION}.join=${net}"
	uci commit zerotier 2>/dev/null
}

# 从所有 firewall zone 中移除 zt* 接口（维护网与业务隔离）
zt_firewall_strip() {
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

zt_reload() {
	zt_ensure_section
	zt_firewall_strip
	[ -x /etc/init.d/zerotier ] || return 0
	/etc/init.d/zerotier enable 2>/dev/null
	if /etc/init.d/zerotier reload 2>/dev/null; then
		return 0
	fi
	/etc/init.d/zerotier restart 2>/dev/null || /etc/init.d/zerotier start 2>/dev/null
}
