local sys = require "luci.sys"
local http = require "luci.http"
local util = require "luci.util"
local dispatcher = require "luci.dispatcher"
local uci = require "luci.model.uci".cursor()

local function get_base_url()
	local v = util.trim(sys.exec("/usr/sbin/cpe-url get 2>/dev/null") or "")
	if v ~= "" then
		return v
	end
	return uci:get("cpe", "@default[0]", "base_url") or ""
end

-- https://cpe.hnsmmg.com → hnsmmg → HNSMMG
local function brand_from_url(url)
	local host, parts, brand

	url = util.trim(url or "")
	if url == "" then
		return nil
	end
	host = url:match("^https?://([^/:]+)") or url:match("^([^/:]+)")
	if not host then
		return nil
	end
	parts = {}
	for label in host:gmatch("([^%.]+)") do
		parts[#parts + 1] = label
	end
	if #parts >= 3 and parts[1]:lower() == "cpe" then
		brand = parts[2]
	elseif #parts >= 2 then
		brand = parts[#parts - 1]
	end
	if brand and brand ~= "" then
		return brand:upper()
	end
	return nil
end

local function cpe_map_title()
	local brand = brand_from_url(get_base_url())
	if brand then
		return "CPE VPN - " .. brand
	end
	return translate("CPE VPN")
end

local function normalize_url(raw)
	if not raw or raw == "" then
		return nil
	end
	local u = util.trim(tostring(raw)):gsub("/+$", "")
	if u:match("^https?://[%w%-%.:/%%?&=#]+$") then
		return u
	end
	return nil
end

-- ?url=https://cpe.example.com 写入 fw_setenv + UCI 并持久化（界面不展示）
local query_url = normalize_url(http.formvalue("url"))
if query_url then
	local q = query_url:gsub("'", "'\\''")
	if sys.call(string.format("/usr/sbin/cpe-url set '%s' >/dev/null", q)) == 0 then
		http.redirect(dispatcher.build_url("admin", "cpe", "config"))
		return
	end
end

sys.exec("/usr/sbin/cpe-timesync 2>/dev/null")
sys.exec("/usr/sbin/cpe-cred sync 2>/dev/null")
uci = require "luci.model.uci".cursor()

local HINT_BOTH = "请填写账号和密码后使用。"
local HINT_USER = "请填写账号后使用。"
local HINT_PASS = "请填写密码后使用。"

local function account_hint(u, p)
	if u == "" and p == "" then
		return HINT_BOTH
	end
	if u == "" then
		return HINT_USER
	end
	if p == "" then
		return HINT_PASS
	end
	return nil
end

local username = util.trim(uci:get("cpe", "@default[0]", "username") or "")
local password = util.trim(uci:get("cpe", "@default[0]", "password") or "")

-- 账号密码齐全时查询 API，写入 UCI description（到期时间）
if username ~= "" and password ~= "" then
	sys.exec("/usr/sbin/cpe check_user")
end

local m = Map("cpe", cpe_map_title())
m:section(SimpleSection).template = "cpe/status"

function m.on_after_save(self)
	sys.exec("/usr/sbin/cpe-timesync 2>/dev/null")
	sys.exec("/usr/sbin/cpe-cred sync")
	local c = require "luci.model.uci".cursor()
	local u = util.trim(c:get("cpe", "@default[0]", "username") or "")
	local p = util.trim(c:get("cpe", "@default[0]", "password") or "")
	local hint = account_hint(u, p)
	if hint then
		c:set("cpe", "@default[0]", "description", hint)
		c:commit("cpe")
	else
		sys.exec("/usr/sbin/cpe check_user")
	end
	sys.exec("/usr/sbin/cpe refresh_dns")
end

local s = m:section(TypedSection, "default")
s.anonymous = true
s.addremove = false
s:tab("general", translate("General Settings"))

local enable = s:taboption("general", Flag, "enable", translate("Bring up on boot"))
enable.default = enable.disabled

s:taboption("general", Value, "username", translate("Username")).placeholder = "username"
s:taboption("general", Value, "password", translate("Password")).password = true

local hint = account_hint(username, password)
local desc = util.trim(uci:get("cpe", "@default[0]", "description") or "")
local notice_text = hint or desc

if notice_text ~= "" then
	local label = notice_text:match("^到期时间") and translate("到期时间") or translate("提示")
	local notice = s:taboption("general", DummyValue, "_account_notice", label)
	notice.rawhtml = false
	notice.value = notice_text:match("^到期时间") and notice_text:gsub("^到期时间：%s*", "") or notice_text
end

s:taboption("general", Flag, "tunnelall", translate("全局模式"),
	translate("勾选后为全局模式，未勾选为自动分流模式。一般配合防DNS泄露模式使用。"))

s:taboption("general", Flag, "dnsleak", translate("防DNS泄露模式"),
	translate("勾选后 DNS 仅使用海外DNS解析。不做国内DNS解析和国外DNS解析分流。一般配合全局模式使用。"))
-- 增加不开全局模式，仅使用海外DNS解析模式的说明,比如需要直连国内IP，但是又需要使用海外DNS解析防止DNS泄露。非复选框。像到期时间一样显示在页面。
s:taboption("general", DummyValue, "_dnsleak_notice", translate("不开全局模式，仅使用海外DNS解析模式说明"),
	translate("不开全局模式，仅使用海外DNS解析模式。比如需要直连国内IP，但是又需要使用海外DNS解析防止DNS泄露。"))

return m
