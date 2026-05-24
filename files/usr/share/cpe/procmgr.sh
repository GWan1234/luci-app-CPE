# CPE 进程管理：flock 文件锁 + PID 文件 + /proc cmdline 校验（单实例 cpe / cped）

CPE_MAIN_LOCK="${CPE_MAIN_LOCK:-/tmp/cpe.main.flock}"
CPE_MAIN_PIDFILE="${CPE_MAIN_PIDFILE:-/tmp/cpe.pid}"
CPED_LOCK="${CPED_LOCK:-/tmp/cped.flock}"
CPED_PIDFILE="${CPED_PIDFILE:-/tmp/cped.pid}"

# 兼容旧路径清理
CPE_START_LOCK="${CPE_START_LOCK:-/tmp/cpe.start.lock}"

_cpe_cmdline_n() {
	local pid="$1" n="${2:-1}"
	tr '\0' '\n' < "/proc/${pid}/cmdline" 2>/dev/null | sed -n "${n}p"
}

# 仅匹配：/bin/sh /usr/sbin/cpe start 或 /usr/sbin/cpe start
_cpe_is_main_pid() {
	local pid="$1" a0 a1 a2
	[ -n "$pid" ] || return 1
	[ -d "/proc/${pid}" ] || return 1
	a0=$(_cpe_cmdline_n "$pid" 1)
	a1=$(_cpe_cmdline_n "$pid" 2)
	a2=$(_cpe_cmdline_n "$pid" 3)
	case "$a0" in
		/bin/sh|/bin/ash)
			case "$a1" in
				/usr/sbin/cpe|/sbin/cpe) [ "$a2" = "start" ] && return 0 ;;
			esac
			return 1
			;;
	esac
	case "$a0" in
		/usr/sbin/cpe|/sbin/cpe) [ "$a1" = "start" ] && return 0 ;;
	esac
	return 1
}

_cpe_is_cped_pid() {
	local pid="$1" a0 a1 a2
	[ -n "$pid" ] || return 1
	[ -d "/proc/${pid}" ] || return 1
	a0=$(_cpe_cmdline_n "$pid" 1)
	a1=$(_cpe_cmdline_n "$pid" 2)
	a2=$(_cpe_cmdline_n "$pid" 3)
	case "$a0" in
		/bin/sh|/bin/ash)
			case "$a1" in
				/usr/sbin/cped|/sbin/cped) [ "$a2" = "start" ] && return 0 ;;
			esac
			return 1
			;;
	esac
	case "$a0" in
		/usr/sbin/cped|/sbin/cped) [ "$a1" = "start" ] && return 0 ;;
	esac
	return 1
}

_cpe_main_pids() {
	local pid
	for pid in /proc/[0-9]*; do
		pid=${pid#/proc/}
		_cpe_is_main_pid "$pid" && echo "$pid"
	done
}

_cpe_cped_pids() {
	local pid
	for pid in /proc/[0-9]*; do
		pid=${pid#/proc/}
		_cpe_is_cped_pid "$pid" && echo "$pid"
	done
}

_cpe_read_pidfile() {
	local f="$1" p
	[ -f "$f" ] || return 1
	p=$(cat "$f" 2>/dev/null | tr -d '[:space:]')
	[ -n "$p" ] || return 1
	echo "$p"
}

_cpe_main_alive() {
	local pid
	pid=$(_cpe_read_pidfile "$CPE_MAIN_PIDFILE") || return 1
	_cpe_is_main_pid "$pid" && kill -0 "$pid" 2>/dev/null
}

_cpe_cped_alive() {
	local pid
	pid=$(_cpe_read_pidfile "$CPED_PIDFILE") || return 1
	_cpe_is_cped_pid "$pid" && kill -0 "$pid" 2>/dev/null
}

_cpe_lock_try() {
	# $1=fd $2=lockfile；成功占用返回 0（须在同一 shell 保持 fd 打开）
	eval "exec $1>\"\$2\""
	flock -n "$1" 2>/dev/null
}

_cpe_lock_release() {
	# $1=fd
	flock -u "$1" 2>/dev/null
	eval "exec $1>&-"
}

_cpe_cleanup_legacy_lock() {
	rmdir "$CPE_START_LOCK" 2>/dev/null
}

# cpe 主循环：获取独占锁（由 cpe.sh _start 调用，锁持有至进程结束）
_cpe_main_acquire_lock() {
	local pid

	_cpe_cleanup_legacy_lock

	if _cpe_main_alive; then
		return 1
	fi

	if ! _cpe_lock_try 9 "$CPE_MAIN_LOCK"; then
		if _cpe_main_alive; then
			return 1
		fi
		_cpe_main_stop_all
		if ! _cpe_lock_try 9 "$CPE_MAIN_LOCK"; then
			return 1
		fi
	fi

	pid=$$
	echo "$pid" > "$CPE_MAIN_PIDFILE"
	_cpe_kill_duplicate_mains "$pid"
	return 0
}

_cpe_main_release_lock() {
	rm -f "$CPE_MAIN_PIDFILE" 2>/dev/null
	_cpe_lock_release 9
	_cpe_cleanup_legacy_lock
}

_cpe_kill_duplicate_mains() {
	local keep="${1:-}" pid
	keep=${keep:-$(_cpe_read_pidfile "$CPE_MAIN_PIDFILE")}
	[ -z "$keep" ] && keep=$(_cpe_main_pids | sort -n | head -1)
	[ -z "$keep" ] && return 0
	for pid in $(_cpe_main_pids); do
		[ "$pid" = "$keep" ] && continue
		kill -9 "$pid" 2>/dev/null
	done
	echo "$keep" > "$CPE_MAIN_PIDFILE"
}

_cpe_main_stop_all() {
	local pid wait="${CPE_KILL_WAIT_SEC:-1}"
	for pid in $(_cpe_main_pids); do
		kill "$pid" 2>/dev/null
	done
	[ "$wait" != "0" ] && sleep "$wait"
	for pid in $(_cpe_main_pids); do
		kill -9 "$pid" 2>/dev/null
	done
	rm -f "$CPE_MAIN_PIDFILE" "$CPE_MAIN_LOCK" 2>/dev/null
	_cpe_cleanup_legacy_lock
}

# cped 看门狗单实例
_cpe_cped_acquire_lock() {
	local pid

	if _cpe_cped_alive; then
		return 1
	fi

	if ! _cpe_lock_try 8 "$CPED_LOCK"; then
		if _cpe_cped_alive; then
			return 1
		fi
		_cpe_cped_stop_all
		if ! _cpe_lock_try 8 "$CPED_LOCK"; then
			return 1
		fi
	fi

	pid=$$
	echo "$pid" > "$CPED_PIDFILE"
	_cpe_kill_duplicate_cped "$pid"
	return 0
}

_cpe_cped_release_lock() {
	rm -f "$CPED_PIDFILE" 2>/dev/null
	_cpe_lock_release 8
}

_cpe_kill_duplicate_cped() {
	local keep="${1:-}" pid
	keep=${keep:-$(_cpe_read_pidfile "$CPED_PIDFILE")}
	[ -z "$keep" ] && keep=$(_cpe_cped_pids | sort -n | head -1)
	[ -z "$keep" ] && return 0
	for pid in $(_cpe_cped_pids); do
		[ "$pid" = "$keep" ] && continue
		kill -9 "$pid" 2>/dev/null
	done
	echo "$keep" > "$CPED_PIDFILE"
}

_cpe_cped_stop_all() {
	local pid wait="${CPE_KILL_WAIT_SEC:-1}"
	for pid in $(_cpe_cped_pids); do
		kill "$pid" 2>/dev/null
	done
	[ "$wait" != "0" ] && sleep "$wait"
	for pid in $(_cpe_cped_pids); do
		kill -9 "$pid" 2>/dev/null
	done
	rm -f "$CPED_PIDFILE" "$CPED_LOCK" 2>/dev/null
}

# 看门狗：仅在无主进程时拉起（BusyBox flock 无 -w，用 flock FILE -c + 重试）
_cpe_main_ensure_running() {
	local spawn_lock="/tmp/cpe.spawn.lock" i=0

	_cpe_main_alive && return 0

	while [ "$i" -lt 8 ]; do
		flock -n "$spawn_lock" sh -c '
			. /usr/share/cpe/procmgr.sh 2>/dev/null
			_cpe_main_alive && exit 0
			[ -x /usr/sbin/cpe ] && /usr/sbin/cpe start >/dev/null 2>&1 &
		' 2>/dev/null || true
		_cpe_main_alive && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

# 兼容旧名
_is_cpe_main_cmd() { _cpe_is_main_pid "$1"; }
_cpe_pick_main_pid() { _cpe_main_pids | sort -n | head -1; }
_cpe_acquire_start_lock() { _cpe_main_acquire_lock; }
_cpe_release_start_lock() { _cpe_main_release_lock; }
_cpe_start_lock_held() { _cpe_main_alive; }

# flock -n 单实例执行；锁被占用则静默跳过（exit 0）
_cpe_flock_run() {
	local lock="$1"
	shift
	(
		flock -n 9 || exit 0
		"$@"
	) 9>"$lock"
}
