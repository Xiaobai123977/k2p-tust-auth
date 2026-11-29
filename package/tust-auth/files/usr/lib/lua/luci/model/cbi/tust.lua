local sys = require "luci.sys"
local fs = require "nixio.fs"

local LOGFILE = "/tmp/tust/ui.log"

local function run(cmd)
	local out = sys.exec(cmd .. " 2>&1")
	return (out or ""):gsub("%s+$", "")
end

local function html_escape(s)
	return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- 把命令输出转成等宽文本块
local function preblock(text, color)
	return "<pre style='white-space:pre-wrap;word-break:break-all;background:#f5f5f5;" ..
		"border:1px solid #ddd;padding:8px;margin:4px 0;font-size:12px;" ..
		"color:" .. (color or "#333") .. ";max-height:300px;overflow:auto'>" ..
		html_escape(text) .. "</pre>"
end

m = Map("tust", translate("校园网认证"),
	translate("天津科技大学校园网自动认证。网页探测断线后，从认证页读取真实 IP，" ..
		"用 学号@运营商 + 密码 提交认证。"))

-- ---------------------------------------------------------------- 状态
s_status = m:section(NamedSection, "main", "tust", translate("运行状态"))
s_status.addremove = false
s_status.anonymous = true

o_run = s_status:option(DummyValue, "_run", translate("服务"))
o_run.rawhtml = true
function o_run.cfgvalue()
	if fs.access("/etc/init.d/tust") then
		local st = run("/etc/init.d/tust running && echo running || echo stopped")
		if st == "running" then
			return "<span style='color:#2e7d32;font-weight:bold'>运行中</span>"
		end
		return "<span style='color:#c62828;font-weight:bold'>已停止</span>"
	end
	return "<span style='color:#999'>未安装 init 脚本</span>"
end

o_net = s_status:option(DummyValue, "_net", translate("网络"))
o_net.rawhtml = true
function o_net.cfgvalue()
	local dev = run("ip -4 route show default | awk '{for(i=1;i<=NF;i++) if($i==\"dev\"){print $(i+1);exit}}'")
	if dev == "" then
		return "<span style='color:#c62828'>无默认路由（uplink 未连接）</span>"
	end
	local ip = run("ip -4 addr show dev " .. dev ..
		" | awk '/inet /{sub(/\\/.*/,\"\",$2);print $2;exit}'")
	return string.format("<code>%s</code> / <code>%s</code>",
		html_escape(dev), html_escape(ip))
end

o_state = s_status:option(DummyValue, "_state", translate("连通性"))
o_state.rawhtml = true
function o_state.cfgvalue()
	local rc = sys.call("/usr/bin/tust-auth check >/dev/null 2>&1")
	if rc == 0 then
		return "<span style='color:#2e7d32;font-weight:bold'>已联网</span>"
	end
	return "<span style='color:#ef6c00;font-weight:bold'>需要认证 / 离线</span>"
end

o_log = s_status:option(DummyValue, "_log", translate("最近日志"))
o_log.rawhtml = true
function o_log.cfgvalue()
	local txt = run("logread -e tust-auth | tail -n 12")
	if txt == "" then
		return "<span style='color:#999'>暂无日志</span>"
	end
	return preblock(txt)
end

-- ---------------------------------------------------------------- 账号
s_acct = m:section(NamedSection, "main", "tust", translate("账号"))
s_acct.addremove = false
s_acct.anonymous = true

o_en = s_acct:option(Flag, "enabled", translate("启用自动认证"))
o_en.rmempty = false

o_user = s_acct:option(Value, "account", translate("学号"),
	translate("只填裸学号，不要带 @运营商"))
o_user.placeholder = "25000000"
o_user.rmempty = false
function o_user.validate(self, value)
	if value == "" then
		m.message = "warning|请填写学号"
		return nil
	end
	if value:find("@", 1, true) or value:sub(1, 1) == "," then
		m.message = "error|学号不要带 @运营商 后缀，运营商请在下面单独选"
		return nil
	end
	return value
end

o_pass = s_acct:option(Value, "password", translate("密码"))
o_pass.password = true
o_pass.rmempty = false
function o_pass.validate(self, value)
	if value == "" then
		m.message = "warning|请填写密码"
		return nil
	end
	return value
end

o_carrier = s_acct:option(ListValue, "carrier", translate("运营商"),
	translate("会拼在学号后面，例如 <code>25000000@unicom</code>"))
o_carrier:value("", translate("校园网（不加后缀）"))
o_carrier:value("@unicom", translate("中国联通 @unicom"))
o_carrier:value("@cmcc", translate("中国移动 @cmcc"))
o_carrier:value("@telecom", translate("中国电信 @telecom"))
o_carrier.default = ""
o_carrier.rmempty = false

-- ---------------------------------------------------------------- 网络
s_net = m:section(NamedSection, "main", "tust", translate("网络"))
s_net.addremove = false
s_net.anonymous = true

o_gw = s_net:option(ListValue, "gateway", translate("认证网关"),
	translate("选固定的网关时只试这一个，不会自动换另一个"))
o_gw:value("", translate("自动（按跳转 / WAN 网段）"))
o_gw:value("59.67.0.245", translate("Dr.COM — 59.67.0.245"))
o_gw:value("10.10.102.50", translate("ePortal — 10.10.102.50"))
o_gw.default = ""
o_gw.rmempty = false

o_ip4 = s_net:option(Value, "custom_ipv4", translate("认证 IPv4"),
	translate("留空自动从认证页读取。路由器 NAT 环境下一般不用填"))
o_ip4.datatype = "ip4addr"
o_ip4.placeholder = translate("自动")

o_ip6 = s_net:option(Value, "custom_ipv6", translate("认证 IPv6"),
	translate("留空自动。没有 IPv6 就不用填"))
o_ip6.datatype = "ip6addr"
o_ip6.placeholder = translate("自动")

o_int = s_net:option(Value, "interval", translate("检测间隔（秒）"),
	translate("常规探测间隔，失败后先按 2 秒、5 秒间隔重试"))
o_int.datatype = "and(uinteger,min(1))"
o_int.default = "10"
o_int.rmempty = false

-- ---------------------------------------------------------------- 操作
s_act = m:section(NamedSection, "main", "tust", translate("操作"))
s_act.addremove = false
s_act.anonymous = true

o_act = s_act:option(DummyValue, "_actions", translate("立即执行"))
o_act.rawhtml = true
function o_act.cfgvalue()
	return [[
<div style="display:flex;flex-wrap:wrap;gap:8px;margin:6px 0">
  <button type="button" class="btn cbi-button cbi-button-action"
    onclick="tustRun('check')">探测连通性</button>
  <button type="button" class="btn cbi-button cbi-button-apply"
    onclick="tustRun('login')">立即认证</button>
  <button type="button" class="btn cbi-button cbi-button-reset"
    onclick="tustRun('force')">强制认证</button>
  <button type="button" class="btn cbi-button"
    onclick="tustRun('restart')">重启服务</button>
</div>
<div id="tust-out"></div>
<script type="text/javascript">
function tustRun(act) {
  var box = document.getElementById('tust-out');
  box.innerHTML = '<em>执行中…</em>';
  var xhr = new XMLHttpRequest();
  xhr.open('POST', '/cgi-bin/luci/admin/services/tust/run', true);
  xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded');
  xhr.onreadystatechange = function() {
    if (xhr.readyState !== 4) return;
    var t = xhr.responseText || '';
    box.innerHTML = '<pre style="white-space:pre-wrap;word-break:break-all;' +
      'background:#f5f5f5;border:1px solid #ddd;padding:8px;font-size:12px;' +
      'max-height:300px;overflow:auto"></pre>';
    box.firstChild.textContent = t;
  };
  xhr.send('action=' + encodeURIComponent(act));
}
</script>]]
end

return m
