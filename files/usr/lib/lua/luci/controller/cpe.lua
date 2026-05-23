module("luci.controller.cpe", package.seeall)

function index()
	entry({"admin", "cpe"}, firstchild(), "CPE", 60).dependent = false
	entry({"admin", "cpe", "config"}, cbi("cpe"), "常规配置", 1)
	entry({"admin", "cpe", "status"}, call("act_status")).leaf = true
end

function act_status()
	local e = {}
	local vpname = luci.util.trim(luci.sys.exec("uci -q get cpe.@default[0].vpname")) or ""
	if vpname == "" then
		vpname = "cpe"
	end
	if vpname == "" then
		vpname = "cpe"
	end

	local enabled = luci.util.trim(luci.sys.exec("uci -q get cpe.@default[0].enable")) == "1"
	local running = false
	if enabled then
		if luci.sys.call("pgrep -f '/usr/sbin/cpe' >/dev/null") == 0 then
			running = true
		elseif vpname ~= "" and luci.sys.call("ip link show '" .. vpname:gsub("'", "") .. "' >/dev/null") == 0 then
			running = true
		end
	end
	e.running = running
	e.enabled = enabled
	luci.http.prepare_content("application/json")
	luci.http.write_json(e)
end
