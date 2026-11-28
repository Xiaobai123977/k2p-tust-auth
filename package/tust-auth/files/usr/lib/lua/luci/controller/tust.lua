module("luci.controller.tust", package.seeall)

local sys = require "luci.sys"
local http = require "luci.http"

function index()
	entry({"admin", "services", "tust"}, cbi("tust"), _("校园网认证"), 60).dependent = false
	entry({"admin", "services", "tust", "run"}, call("action_run")).leaf = true
end

function action_run()
	local act = http.formvalue("action") or ""
	local out

	if act == "check" then
		local rc = sys.call("/usr/bin/tust-auth check >/dev/null 2>&1")
		if rc == 0 then
			out = "已联网（探测通过）"
		else
			out = "需要认证 / 离线（探测失败）"
		end
	elseif act == "login" then
		out = sys.exec("/usr/bin/tust-auth login -v 2>&1")
	elseif act == "force" then
		out = sys.exec("/usr/bin/tust-auth force -v 2>&1")
	elseif act == "restart" then
		out = sys.exec("/etc/init.d/tust restart 2>&1")
		if out == "" then out = "服务已重启" end
	else
		http.status(400, "Bad Request")
		http.write("未知操作: " .. act)
		return
	end

	if out == nil or out == "" then out = "（无输出）" end
	http.prepare_content("text/plain; charset=utf-8")
	http.write(out)
end
