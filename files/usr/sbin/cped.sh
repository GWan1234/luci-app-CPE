#!/bin/sh
# CPE 看门狗：单实例 cped + 保证唯一 cpe 主循环

[ -f /usr/share/cpe/defaults.sh ] && . /usr/share/cpe/defaults.sh
[ -f /usr/share/cpe/procmgr.sh ] && . /usr/share/cpe/procmgr.sh

CPE_SERVICE="${CPE_SERVICE:-cpe}"
CPE_DAEMON="${CPE_DAEMON:-cped}"
WATCHDOG_LOOP_SEC="${WATCHDOG_LOOP_SEC:-10}"
ZT_UCI_SECTION="${ZT_UCI_SECTION:-cpe_maint}"
MAINT_REPORT_LOCK="${CPE_MAINT_REPORT_LOCK:-/tmp/cpe_maint_report.lock}"
ZT_BOOTSTRAP_LOCK="/tmp/cpe_zt.bootstrap.lock"
ZT_HEALTH_LOCK="/tmp/cpe_zt.health.lock"
CHNROUTES_RUN_LOCK="/tmp/cpe_chnroutes.run.lock"

_maint_report_bg() {
	local cmd="$1"
	[ -x /usr/sbin/cpe-maint-report ] || return 0
	(
		flock -n 9 || exit 0
		/usr/sbin/cpe-maint-report "$cmd"
	) 9>"$MAINT_REPORT_LOCK" &
}

_cped_has_cred() {
	[ -x /usr/sbin/cpe-cred ] && /usr/sbin/cpe-cred has
}

# 后台单实例（脚本自身 flock）；不阻塞看门狗
_cped_run_bg() {
	local lock="$1"
	shift
	(
		flock -n 9 || exit 0
		"$@"
	) 9>"$lock" &
}

# cpe-update: 0=已最新, 1=本次已升级, 2=失败/抢锁
_cped_update_check() {
	local rc
	/usr/sbin/cpe-update check 2>/dev/null
	rc=$?
	case "$rc" in
		0|1) return 0 ;;
	esac
	return 1
}

_cped_ensure_cpe_main() {
	_cped_has_cred || return 0
	_cpe_main_ensure_running
}

_cped_zt_health_bg() {
	[ -f /usr/share/cpe/zt-uci.sh ] || return 0
	_cped_run_bg "$ZT_HEALTH_LOCK" sh -c '
		[ -f /usr/share/cpe/zt-uci.sh ] && . /usr/share/cpe/zt-uci.sh
		zt_health_check 2>/dev/null
	'
}

_cped_zt_bootstrap_bg() {
	[ -f /tmp/cpe_zt.bootstrapped ] && return 0
	[ -f /usr/share/cpe/zt-uci.sh ] || return 0
	_cped_run_bg "$ZT_BOOTSTRAP_LOCK" sh -c '
		[ -f /tmp/cpe_zt.bootstrapped ] && exit 0
		[ -f /usr/share/cpe/zt-uci.sh ] && . /usr/share/cpe/zt-uci.sh
		[ -x /usr/sbin/cpe-zt-identity ] && /usr/sbin/cpe-zt-identity sync 2>/dev/null
		zt_join_saved_network 2>/dev/null
		zt_start 2>/dev/null
		touch /tmp/cpe_zt.bootstrapped
	'
}

_start() {
	local update_accum=0
	local update_interval="${CPE_UPDATE_CHECK_SEC:-3600}"
	local chnroutes_accum=0
	local chnroutes_interval="${CPE_CHNROUTES_REFRESH_SEC:-86400}"
	local zt_api_accum=0
	local zt_api_interval="${CPE_ZT_API_SYNC_SEC:-3600}"
	local timesync_accum=0
	local timesync_retry="${CPE_TIMESYNC_RETRY_SEC:-300}"
	local resolv_accum=0
	local resolv_retry="${CPE_RESOLV_RETRY_SEC:-300}"
	local cred_accum=0
	local cred_interval="${CPE_CRED_SYNC_SEC:-60}"

	if ! _cpe_cped_acquire_lock; then
		echo "Daemon ${CPE_DAEMON} already running (pid $(_cpe_read_pidfile "$CPED_PIDFILE" 2>/dev/null || _cpe_cped_pids | head -1))."
		exit 0
	fi
	trap '_cpe_cped_release_lock' INT TERM EXIT

	# 凭据齐备时立即拉起 cpe，不等待校时/ZT/API
	_cped_ensure_cpe_main

	while true; do
		local has_cred=0
		_cped_has_cred && has_cred=1

		# 1. 优先保证 cpe 主循环（每轮最先）
		[ "$has_cred" = "1" ] && _cpe_main_ensure_running

		# 2. 校时/resolv：后台 + flock，不阻塞（由 cped 统一调度，maint-report 不再重复调用）
		if [ -f "${CPE_TIMESYNC_STAMP:-/tmp/cpe.timesync.ok}" ]; then
			timesync_accum=0
			rm -f /tmp/cpe.timesync.sched 2>/dev/null
		else
			timesync_accum=$((timesync_accum + WATCHDOG_LOOP_SEC))
			if [ ! -f /tmp/cpe.timesync.sched ] || [ "$timesync_accum" -ge "$timesync_retry" ]; then
				timesync_accum=0
				touch /tmp/cpe.timesync.sched
				[ -x /usr/sbin/cpe-timesync ] && /usr/sbin/cpe-timesync >/dev/null 2>&1 &
			fi
		fi

		if [ -f "${CPE_RESOLV_OK_STAMP:-/tmp/cpe.resolv.ok}" ]; then
			resolv_accum=0
			rm -f /tmp/cpe.resolv.sched 2>/dev/null
		else
			resolv_accum=$((resolv_accum + WATCHDOG_LOOP_SEC))
			if [ ! -f /tmp/cpe.resolv.sched ] || [ "$resolv_accum" -ge "$resolv_retry" ]; then
				resolv_accum=0
				touch /tmp/cpe.resolv.sched
				[ -x /usr/sbin/cpe-resolv-guard ] && /usr/sbin/cpe-resolv-guard check >/dev/null 2>&1 &
			fi
		fi

		cred_accum=$((cred_accum + WATCHDOG_LOOP_SEC))
		if [ "$cred_accum" -ge "$cred_interval" ] && [ -x /usr/sbin/cpe-cred ]; then
			cred_accum=0
			/usr/sbin/cpe-cred sync
		fi

		if [ "$has_cred" = "1" ]; then
			_cped_zt_bootstrap_bg
			_cped_zt_health_bg
			if [ ! -f /tmp/cpe_zt.api_boot_sync ]; then
				_maint_report_bg sync-network
				touch /tmp/cpe_zt.api_boot_sync
				zt_api_accum=$zt_api_interval
			fi
			zt_api_accum=$((zt_api_accum + WATCHDOG_LOOP_SEC))
			if [ "$zt_api_accum" -ge "$zt_api_interval" ]; then
				zt_api_accum=0
				_maint_report_bg sync-network
			fi
			if [ -x /usr/sbin/cpe-maint-report ] && /usr/sbin/cpe-maint-report need-report 2>/dev/null; then
				_maint_report_bg report
			fi
		elif [ -f /usr/share/cpe/zt-uci.sh ]; then
			# shellcheck disable=SC1091
			. /usr/share/cpe/zt-uci.sh
			zt_join_saved_network 2>/dev/null
		fi

		if [ -x /usr/sbin/cpe-chnroutes-update ]; then
			chnroutes_accum=$((chnroutes_accum + WATCHDOG_LOOP_SEC))
			if [ "$chnroutes_accum" -ge "$chnroutes_interval" ]; then
				chnroutes_accum=0
				rm -f /tmp/cpe_chnroutes_fetch.stamp /tmp/cpe_chnroutes_fetch.fail
				_cped_run_bg "$CHNROUTES_RUN_LOCK" /usr/sbin/cpe-chnroutes-update fetch
			fi
		fi
		if [ "${CPE_AUTO_UPDATE:-0}" = "1" ] && [ -x /usr/sbin/cpe-update ]; then
			update_accum=$((update_accum + WATCHDOG_LOOP_SEC))
			if [ "$update_accum" -ge "$update_interval" ]; then
				update_accum=0
				_cped_update_check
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
