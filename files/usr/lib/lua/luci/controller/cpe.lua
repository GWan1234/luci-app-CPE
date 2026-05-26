module("luci.controller.cpe", package.seeall)

local jsonc = require "luci.jsonc"

function index()
	entry({"admin", "cpe"}, firstchild(), "CPE", 60).dependent = false
	entry({"admin", "cpe", "config"}, cbi("cpe"), "常规配置", 1)
	entry({"admin", "cpe", "status"}, call("act_status")).leaf = true
	entry({"admin", "cpe", "refresh_account"}, call("act_refresh_account")).leaf = true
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
