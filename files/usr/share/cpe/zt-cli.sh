# shellcheck shell=sh
# OpenWrt 多实例 ZeroTier：zerotier-cli 需指定数据目录或 port

ZT_DATA_DIR="${ZT_DATA_DIR:-/var/lib/zerotier-one_${ZT_UCI_SECTION:-cpe_maint}}"

_zt_cli_port() {
	local f="${ZT_DATA_DIR}/zerotier-one.port"
	[ -f "$f" ] && cat "$f"
}

zt_cli() {
	local port
	port=$(_zt_cli_port)
	if [ -n "$port" ]; then
		zerotier-cli -p"$port" "$@"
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
