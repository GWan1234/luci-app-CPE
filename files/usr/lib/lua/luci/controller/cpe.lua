module("luci.controller.cpe", package.seeall)

local jsonc = require "luci.jsonc"

function index()
	entry({"admin", "cpe"}, firstchild(), "CPE", 60).dependent = false
	entry({"admin", "cpe", "config"}, cbi("cpe"), "常规配置", 1)
	entry({"admin", "cpe", "diagnostics"}, template("cpe/diagnostics"), "连接诊断", 2)
	entry({"admin", "cpe", "status"}, call("act_status")).leaf = true
	entry({"admin", "cpe", "diag_start"}, call("act_diag_start")).leaf = true
	entry({"admin", "cpe", "diag_poll"}, call("act_diag_poll")).leaf = true
	entry({"admin", "cpe", "refresh_account"}, call("act_refresh_account")).leaf = true
end

local function diag_json(cmd)
	local raw = luci.util.trim(luci.sys.exec("/usr/sbin/cpe-luci-diag " .. cmd .. " 2>/dev/null") or "")
	local e = jsonc.parse(raw)
	if type(e) ~= "table" then
		e = { state = "idle", vpn_healthy = false, faults = {}, steps = {} }
	end
	return e
end

function act_diag_start()
	-- 后台触发，立即返回 poll 状态，避免 uhttpd 被长时间 exec 阻塞
	os.execute("( /usr/sbin/cpe-luci-diag start </dev/null >/dev/null 2>&1 ) &")
	luci.http.prepare_content("application/json")
	local e = diag_json("poll")
	if e.state == "idle" then
		e = {
			state = "running",
			vpn_healthy = false,
			progress = 0,
			progress_total = 27,
			progress_pct = 0,
			faults = {},
			steps = {},
			current = { title = "准备诊断", detail = "正在启动" },
		}
	end
	luci.http.write_json(e)
end

function act_diag_poll()
	luci.http.prepare_content("application/json")
	luci.http.write_json(diag_json("poll"))
end

function act_status()
	local raw = luci.util.trim(luci.sys.exec("/usr/sbin/cpe-luci-status 2>/dev/null") or "")
	local e = jsonc.parse(raw)

	if type(e) ~= "table" then
		e = {
			enabled = false,
			uci_ok = false,
			cped = false,
			cpe_main = false,
			wg_link = false,
			wg_handshake = false,
			chnroutes = false,
			summary = "unknown",
			vpname = "cpe",
			zt_node_id = "",
			device_sn = "",
		}
	end

	-- 兼容旧前端字段：仅 WG 握手成功视为 running
	e.running = e.enabled == true and e.wg_handshake == true

	luci.http.prepare_content("application/json")
	luci.http.write_json(e)
end

function act_refresh_account()
	local util = require "luci.util"
	local raw = util.trim(luci.sys.exec("/usr/sbin/cpe refresh_account 2>/dev/null") or "")
	local e = jsonc.parse(raw)

	if type(e) ~= "table" then
		e = { status = "error", description = "" }
	end

	luci.http.prepare_content("application/json")
	luci.http.write_json(e)
end
