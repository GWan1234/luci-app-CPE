# shellcheck shell=sh
# OpenWrt 多实例 ZeroTier：zerotier-cli 用 -D 指定数据目录（比 -p 更稳，port 文件可能尚未生成）

ZT_DATA_DIR="${ZT_DATA_DIR:-/var/lib/zerotier-one_${ZT_UCI_SECTION:-cpe_maint}}"

_zt_cli_port() {
	local f="${ZT_DATA_DIR}/zerotier-one.port"
	[ -f "$f" ] && cat "$f"
}

# 等待 zerotier-one 写出 control port（启动后数秒内可能缺失）
zt_wait_ready() {
	local i=0 max="${1:-30}"
	while [ "$i" -lt "$max" ]; do
		if zt_cli info 2>/dev/null | grep -q '^200 info '; then
			return 0
		fi
		sleep 1
		i=$((i + 1))
	done
	return 1
}

zt_cli() {
	if [ -d "$ZT_DATA_DIR" ]; then
		zerotier-cli -D"$ZT_DATA_DIR" "$@"
	else
		zerotier-cli "$@"
	fi
}

# 节点 ID：优先 CLI，否则从 identity.secret 首段读取（10 位十六进制）
zt_node_id() {
	local id f="${ZT_DATA_DIR}/identity.secret"
	id=$(zt_cli info 2>/dev/null | awk '/^200 info/ { print $3; exit }')
	if [ -n "$id" ] && [ "${#id}" -eq 10 ]; then
		echo "$id"
		return 0
	fi
	if [ -f "$f" ]; then
		id=$(cut -d: -f1 < "$f" | tr 'A-Z' 'a-z')
		if [ -n "$id" ] && [ "${#id}" -eq 10 ]; then
			echo "$id"
			return 0
		fi
	fi
	return 1
}

zt_uci_network() {
	local n i=0 sec="${ZT_UCI_SECTION:-cpe_maint}"
	while n=$(uci -q get "zerotier.${sec}.join[$i]"); do
		[ -n "$n" ] && echo "$n" | awk '{print $1}' && return 0
		i=$((i + 1))
	done
	n=$(uci -q get "zerotier.${sec}.join" 2>/dev/null)
	if [ -n "$n" ]; then
		echo "$n" | awk '{print $1}'
		return 0
	fi
	return 1
}

zt_uci_all_networks() {
	local n i=0 sec="${ZT_UCI_SECTION:-cpe_maint}"
	n=$(uci -q get "zerotier.${sec}.join" 2>/dev/null)
	[ -n "$n" ] && echo "$n"
	while n=$(uci -q get "zerotier.${sec}.join[$i]"); do
		[ -n "$n" ] && echo "$n"
		i=$((i + 1))
	done
}

# listnetworks 行：200 listnetworks <nwid> <name> ...
zt_network_joined() {
	local net="$1"
	[ -n "$net" ] || return 1
	zt_cli listnetworks 2>/dev/null | awk -v n="$net" \
		'$2 == "listnetworks" && $3 == n { found=1 } END { exit !found }'
}
