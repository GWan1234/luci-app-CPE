# curl --resolve 辅助：经 cpe-dns-probe（含国内 DoH）解析，避免本地 DNS 错误

[ -f /usr/share/cpe/defaults.sh ] && . /usr/share/cpe/defaults.sh

cpe_get_base_url() {
	if [ -x /usr/sbin/cpe-url ]; then
		local u
		u=$(/usr/sbin/cpe-url get 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
		[ -n "$u" ] && echo "$u" && return 0
	fi
	echo "${CPE_DEFAULT_URL_FALLBACK:-https://cpe.gogogofuture.com}"
}

cpe_url_host() {
	echo "$1" | sed -e 's|^[a-zA-Z]*://||' -e 's|/.*||' -e 's|:.*||'
}

cpe_url_port() {
	local u="$1" p
	u=$(echo "$1" | sed -e 's|^[a-zA-Z]*://||' -e 's|/.*||')
	p=$(echo "$u" | sed -n 's/.*:\([0-9]*\)$/\1/p')
	if [ -n "$p" ]; then
		echo "$p"
	elif echo "$1" | grep -q '^https:'; then
		echo 443
	else
		echo 80
	fi
}

# 解析主机 A 记录（DoH 优先，见 cpe-dns-probe）
cpe_resolve_host() {
	local host="$1"
	[ -n "$host" ] || return 1
	case "$host" in
		[0-9]*.[0-9]*.[0-9]*.[0-9]*) echo "$host"; return 0 ;;
	esac
	if [ -x /usr/sbin/cpe-dns-probe ]; then
		/usr/sbin/cpe-dns-probe resolve "$host" 2>/dev/null && return 0
	fi
	return 1
}

# 输出 curl --resolve 参数（无则空）
cpe_curl_resolve_args() {
	local url="$1" host port ip
	[ -n "$url" ] || return 0
	host=$(cpe_url_host "$url")
	port=$(cpe_url_port "$url")
	ip=$(cpe_resolve_host "$host") || return 0
	echo "--resolve ${host}:${port}:${ip}"
}

# 用法: cpe_curl "$url" [curl 选项...]（优先 DoH + --resolve，失败则直连）
cpe_curl() {
	local url="$1" resolve
	[ -n "$url" ] || return 1
	shift
	resolve=$(cpe_curl_resolve_args "$url")
	if [ -n "$resolve" ]; then
		# shellcheck disable=SC2086
		curl $resolve "$@" "$url" && return 0
		logger -t cpe-curl "DoH resolve failed for $(cpe_url_host "$url"), fallback direct"
	fi
	curl "$@" "$url"
}
