#!/bin/sh
# CPE 看门狗：单实例 cped + 保证唯一 cpe 主循环

[ -f /usr/share/cpe/defaults.sh ] && . /usr/share/cpe/defaults.sh
[ -f /usr/share/cpe/procmgr.sh ] && . /usr/share/cpe/procmgr.sh

CPE_SERVICE="${CPE_SERVICE:-cpe}"
CPE_DAEMON="${CPE_DAEMON:-cped}"
WATCHDOG_LOOP_SEC="${WATCHDOG_LOOP_SEC:-10}"
ZT_UCI_SECTION="${ZT_UCI_SECTION:-cpe_maint}"

_start() {
	local update_accum=0
	local update_interval="${CPE_UPDATE_CHECK_SEC:-3600}"
	local chnroutes_accum=0
	local chnroutes_interval="${CPE_CHNROUTES_REFRESH_SEC:-86400}"

	if ! _cpe_cped_acquire_lock; then
		echo "Daemon ${CPE_DAEMON} already running (pid $(_cpe_read_pidfile "$CPED_PIDFILE" 2>/dev/null || _cpe_cped_pids | head -1))."
		exit 0
	fi
	trap '_cpe_cped_release_lock' INT TERM EXIT

	while true; do
		# 1) 校时 → resolv 防黑洞 → 凭据 → 维护网 → VPN
		[ -x /usr/sbin/cpe-timesync ] && /usr/sbin/cpe-timesync
		[ -x /usr/sbin/cpe-resolv-guard ] && /usr/sbin/cpe-resolv-guard check
		[ -x /usr/sbin/cpe-cred ] && /usr/sbin/cpe-cred sync
		if [ -x /usr/sbin/cpe-cred ] && /usr/sbin/cpe-cred has; then
			[ -f /usr/share/cpe/zt-uci.sh ] && . /usr/share/cpe/zt-uci.sh
			# 无 join 时也启动 zerotier-one（仅 identity），供注册 API 取 node_id
			if ! uci -q get "zerotier.${ZT_UCI_SECTION}.join" >/dev/null 2>&1; then
				[ -x /usr/sbin/cpe-zt-identity ] && /usr/sbin/cpe-zt-identity sync 2>/dev/null
				zt_reload 2>/dev/null
			fi
			if [ -x /usr/sbin/cpe-maint-report ]; then
				(
					flock -n 9 || exit 0
					/usr/sbin/cpe-maint-report report
				) 9>/tmp/cpe_maint_report.lock
			fi
		fi
		_cpe_main_ensure_running
		if [ -x /usr/sbin/cpe-chnroutes-update ]; then
			chnroutes_accum=$((chnroutes_accum + WATCHDOG_LOOP_SEC))
			if [ "$chnroutes_accum" -ge "$chnroutes_interval" ]; then
				chnroutes_accum=0
				rm -f /tmp/cpe_chnroutes_fetch.stamp /tmp/cpe_chnroutes_fetch.fail
				/usr/sbin/cpe-chnroutes-update fetch 2>/dev/null
			fi
		fi
		if [ "${CPE_AUTO_UPDATE:-0}" = "1" ] && [ -x /usr/sbin/cpe-update ]; then
			update_accum=$((update_accum + WATCHDOG_LOOP_SEC))
			if [ "$update_accum" -ge "$update_interval" ]; then
				update_accum=0
				/usr/sbin/cpe-update check 2>/dev/null
			fi
		fi
		sleep "$WATCHDOG_LOOP_SEC"
	done
}

case "${1:-start}" in
	stop)
		_cpe_cped_stop_all
		;;
	status)
		_cpe_main_alive && echo "cpe_main=running" || echo "cpe_main=stopped"
		_cpe_cped_alive && echo "cped=running" || echo "cped=stopped"
		;;
	*)
		_start
		;;
esac
