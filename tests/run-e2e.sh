#!/bin/sh
# 端到端测试：mock 网关 + 假 uci，验证完整认证流程
set -u
TESTS=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
TEST_DIR=$(mktemp -d) || exit 1
MPID=''
stop_mock() {
  [ -n "$MPID" ] || return 0
  kill "$MPID" 2>/dev/null || :
  wait "$MPID" 2>/dev/null || :
  MPID=''
}
trap 'stop_mock; rm -rf -- "$TEST_DIR"' EXIT
trap 'exit 1' HUP INT TERM
export TUST_TEST_CONFIG="$TEST_DIR/uci.conf"
cd "$TEST_DIR" || exit 1

PASS=0; FAIL=0
ok()   { printf 'PASS  %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf 'FAIL  %s: %s\n' "$1" "$2"; FAIL=$((FAIL+1)); }

# ---- 假 uci：从文件读配置 ----
mkdir -p fakebin
cat > fakebin/uci <<'EOF'
#!/bin/sh
# uci -q get tust.main.<key>
[ "$1" = "-q" ] && shift
[ "$1" = "get" ] || exit 1
key=${2##*.}
[ -f "$TUST_TEST_CONFIG" ] || exit 1
val=$(sed -n "s/^${key}=//p" "$TUST_TEST_CONFIG" | head -1)
[ -n "$val" ] || exit 1
printf '%s\n' "$val"
EOF
chmod +x fakebin/uci

# ---- 假 ip：固定 WAN ----
cat > fakebin/ip <<'EOF'
#!/bin/sh
[ ! -f no-default-route ] || exit 0
case "$*" in
  "-4 route show default"*) echo "default via 10.0.0.1 dev trm_wwan proto static" ;;
  "-4 addr show dev trm_wwan"*) echo "    inet 10.48.3.211/24 brd 10.48.3.255 scope global trm_wwan" ;;
  "-6 addr show dev trm_wwan"*) echo "    inet6 2001:db8::1/64 scope global" ;;
  *) exit 1 ;;
esac
EOF
chmod +x fakebin/ip

cat > fakebin/logger <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> system.log
EOF
cat > fakebin/sleep <<'EOF'
#!/bin/sh
[ "${TUST_TEST_DAEMON:-0}" = 1 ] || exec /bin/sleep "$@"
printf '%s\n' "$1" >> daemon.delays
case $(wc -l < daemon.delays) in
  2) rm -f no-default-route ;;
  3) printf 'online\n' > probe-mode ;;
  5) touch no-default-route ;;
  6) kill -TERM "$PPID" ;;
esac
EOF
chmod +x fakebin/logger fakebin/sleep

run() {
  TUST_PATH="$TEST_DIR/fakebin:${TUST_TEST_APPLETS:+$TUST_TEST_APPLETS:}/usr/sbin:/usr/bin:/sbin:/bin" \
  TUST_STATE="$TEST_DIR/state" \
  TUST_DRCOM_GW=127.0.0.1 \
  TUST_PORTAL_GW=127.0.0.2 \
  TUST_EPORTAL_PORT=801 \
  TUST_REDIRECT_URL=http://127.0.0.2:8080/redirect \
  TUST_PROBE_204=${TUST_TEST_PROBE_204:-http://127.0.0.2:8080/generate_204} \
  TUST_PROBE_204_BACKUP=http://127.0.0.2:8080/backup_204 \
  ${TUST_TEST_SHELL:-sh} "$TESTS/../package/tust-auth/files/usr/bin/tust-auth" "$@"
}

cfgfile() { printf '%s\n' "$@" > "$TUST_TEST_CONFIG"; }

start_mock() {  # $1 = portal|drcom
  printf 'redirect\n' > probe-mode
  printf 'online\n' > backup-mode
  printf '10.48.3.211\n' > login-ipv4
  rm -f hold-login already-online
  : > mock.requests
  python3 -I "$TESTS/mock_gateway.py" "$1" 80 801 > mock.log 2>&1 &
  MPID=$!
  for i in 1 2 3 4 5 6 7 8 9 10; do
    grep -q '^mock .* up$' mock.log && return 0
    kill -0 "$MPID" 2>/dev/null || break
    sleep 0.2
  done
  cat mock.log >&2
  exit 1
}

# ================= 用例 1: Portal 网关 (login_method=1) =================
echo "### 用例 1: Portal 网关，正确密码"
cfgfile "enabled=1" "account=25000000" "password=secret123" "gateway=127.0.0.2" "carrier="
start_mock portal
OUT=$(run force -v 2>&1); RC=$?
stop_mock
[ $RC -eq 0 ] && ok "portal force 返回 0" || bad "portal force 返回 0" "rc=$RC out=$OUT"
echo "$OUT" | grep -q "认证成功" && ok "portal 认证成功日志" || bad "portal 认证成功日志" "$OUT"
if printf '%s\n' "$OUT" | grep -Eq 'secret123|25000000|user_password='; then
  bad "portal 详细日志隐藏账号密码" "检测到测试凭据"
else
  ok "portal 详细日志隐藏账号密码"
fi

# ================= 用例 2: DrCOM 网关 (login_method=0) =================
echo "### 用例 2: DrCOM 网关，正确密码"
cfgfile "enabled=1" "account=25000000" "password=secret123" "gateway=127.0.0.1" "carrier="
start_mock drcom
OUT=$(run force -v 2>&1); RC=$?
stop_mock
[ $RC -eq 0 ] && ok "drcom force 返回 0" || bad "drcom force 返回 0" "rc=$RC out=$OUT"
echo "$OUT" | grep -q "认证成功" && ok "drcom 认证成功日志" || bad "drcom 认证成功日志" "$OUT"
if printf '%s\n' "$OUT" | grep -Eq 'secret123|25000000|upass='; then
  bad "drcom 详细日志隐藏账号密码" "检测到测试凭据"
else
  ok "drcom 详细日志隐藏账号密码"
fi

# ================= 用例 3: 密码错误 =================
echo "### 用例 3: 固定网关认证失败"
cfgfile "enabled=1" "account=25000000" "password=wrongpass" "gateway=127.0.0.2" "carrier="
start_mock portal
OUT=$(run force -v 2>&1); RC=$?
stop_mock
[ $RC -ne 0 ] && ok "错误密码返回非 0" || bad "错误密码返回非 0" "rc=$RC"
echo "$OUT" | grep -q "认证失败" && ok "错误密码记录失败" || bad "错误密码记录失败" "$OUT"
if [ "$(printf '%s\n' "$OUT" | sed -n 's/^网关 //p')" = 127.0.0.2 ]; then
  ok "固定网关失败时只尝试指定网关"
else
  bad "固定网关失败时只尝试指定网关" "$OUT"
fi

# ================= 用例 4: 未配置账号 =================
echo "### 用例 4: 未配置账号"
cfgfile "enabled=1" "account=" "password=" "gateway=" "carrier="
OUT=$(run force -v 2>&1); RC=$?
[ $RC -ne 0 ] && ok "无账号返回非 0" || bad "无账号返回非 0" "rc=$RC"
echo "$OUT" | grep -q "未配置账号" && ok "无账号提示" || bad "无账号提示" "$OUT"

# ================= 用例 5: 关闭自动认证后仍可手动执行 =================
echo "### 用例 5: enabled=0 时执行手动命令"
cfgfile "enabled=0" "account=25000000" "password=secret123"
start_mock portal
printf 'online\n' > probe-mode
if run check && [ "$(cat mock.requests)" = /generate_204 ]; then
  ok "关闭自动认证后 check 正常探测"
else
  bad "关闭自动认证后 check 正常探测" "$(cat mock.requests)"
fi
printf 'redirect\n' > probe-mode
: > mock.requests
OUT=$(run login -v 2>&1); RC=$?
if [ "$RC" -eq 0 ] && printf '%s\n' "$OUT" | grep -q '认证成功'; then
  ok "关闭自动认证后 login 实际完成认证"
else
  bad "关闭自动认证后 login 实际完成认证" "$OUT"
fi
touch already-online
: > mock.requests
OUT=$(run force -v 2>&1); RC=$?
if [ "$RC" -eq 0 ] && printf '%s\n' "$OUT" | grep -q '已在线' &&
   [ "$(cat mock.requests)" = "$(printf '/redirect\n/eportal/portal/login\nlogin-start\nlogin-end')" ]; then
  ok "关闭自动认证后 force 发起认证并接受 ret_code=2"
else
  bad "关闭自动认证后 force 发起认证并接受 ret_code=2" "$(cat mock.requests) $OUT"
fi
stop_mock

# ================= 用例 6: 账号带后缀应拒绝 =================
echo "### 用例 6: 账号带 @ 应拒绝"
cfgfile "enabled=1" "account=25000000@unicom" "password=secret123"
OUT=$(run force -v 2>&1); RC=$?
[ $RC -ne 0 ] && ok "带后缀账号返回非 0" || bad "带后缀账号返回非 0" "rc=$RC"
echo "$OUT" | grep -q "裸学号" && ok "带后缀账号提示" || bad "带后缀账号提示" "$OUT"

echo "### 用例 7: 探测短路与回退"
cfgfile "enabled=1" "account=25000000" "password=secret123"
start_mock portal
for probe_mode in redirect untrusted body error-body; do
  printf '%s\n' "$probe_mode" > probe-mode
  : > mock.requests
  if ! run check && [ "$(cat mock.requests)" = /generate_204 ]; then
    ok "$probe_mode 直接判离线"
  else
    bad "$probe_mode 直接判离线" "$(cat mock.requests)"
  fi
done
printf 'error\n' > probe-mode
: > mock.requests
if run check && [ "$(cat mock.requests)" = "$(printf '/generate_204\n/backup_204')" ]; then
  ok "主端点返回空正文 HTTP 503 时回退到备用 204"
else
  bad "主端点返回空正文 HTTP 503 时回退到备用 204" "$(cat mock.requests)"
fi
: > mock.requests
if TUST_TEST_PROBE_204=http://127.0.0.3:8080/generate_204 run check &&
   [ "$(cat mock.requests)" = /backup_204 ]; then
  ok "主端点连接失败时回退到备用 204"
else
  bad "主端点连接失败时回退到备用 204" "$(cat mock.requests)"
fi
printf 'redirect\n' > backup-mode
touch already-online
: > mock.requests
OUT=$(run login -v 2>&1); RC=$?
if [ "$RC" -eq 0 ] && printf '%s\n' "$OUT" | grep -q '已在线' &&
   [ "$(cat mock.requests)" = "$(printf '/generate_204\n/backup_204\n/eportal/portal/login\nlogin-start\nlogin-end')" ]; then
  ok "复用备用 HTTP 302，收到已在线回执后直接返回"
else
  bad "复用备用 HTTP 302，收到已在线回执后直接返回" "$(cat mock.requests) $OUT"
fi
printf 'error\n' > backup-mode
: > mock.requests
if ! run check && [ "$(cat mock.requests)" = "$(printf '/generate_204\n/backup_204')" ]; then
  ok "主备端点都异常时判离线"
else
  bad "主备端点都异常时判离线" "$(cat mock.requests)"
fi
stop_mock

echo "### 用例 8: 固定网关和手动 IPv4"
cfgfile "enabled=1" "account=25000000" "password=secret123" "gateway=127.0.0.2" "custom_ipv4=10.49.4.103"
start_mock portal
printf 'other-gateway\n' > probe-mode
printf '10.49.4.103\n' > login-ipv4
OUT=$(run login -v 2>&1); RC=$?
if [ "$RC" -eq 0 ] && printf '%s\n' "$OUT" | grep -Fq 'IP=10.49.4.103 (手动)' &&
   [ "$(cat mock.requests)" = "$(printf '/generate_204\n/eportal/portal/login\nlogin-start\nlogin-end')" ]; then
  ok "使用手动 IPv4 和固定网关完成认证，收到成功回执后直接返回"
else
  bad "使用手动 IPv4 和固定网关完成认证" "$(cat mock.requests) $OUT"
fi
cfgfile "enabled=1" "account=25000000" "password=secret123" "gateway=127.0.0.2" "custom_ipv4=not-an-ip"
: > mock.requests
OUT=$(run force -v 2>&1); RC=$?
if [ "$RC" -ne 0 ] && printf '%s\n' "$OUT" | grep -q '自定义 IPv4 无效' &&
   [ "$(cat mock.requests)" = /redirect ]; then
  ok "无效手动 IPv4 不提交认证请求"
else
  bad "无效手动 IPv4 不提交认证请求" "$(cat mock.requests) $OUT"
fi
stop_mock

echo "### 用例 9: 并发 login 与 check"
cfgfile "enabled=1" "account=25000000" "password=secret123"
start_mock portal
touch hold-login
run login -v > login.first 2>&1 & first_login=$!
run login -v > login.second 2>&1 & second_login=$!
run login -v > login.third 2>&1 & third_login=$!
for i in 1 2 3 4 5 6 7 8 9 10; do
  [ "$(grep -xc login-start mock.requests)" = 3 ] && break
  sleep 0.1
done
active_runs=$(ls -A state)
set -- state/run.*
if [ "$#" = 3 ] && [ "$(grep -xc login-start mock.requests)" = 3 ] &&
   [ -f "$1/login.jsonp" ] && [ -f "$2/login.jsonp" ] && [ -f "$3/login.jsonp" ]; then
  ok "三个并发 login 使用不同工作目录"
else
  bad "三个并发 login 使用不同工作目录" "$active_runs"
fi
run check -v > check.first 2>&1 & first_check=$!
run check -v > check.second 2>&1 & second_check=$!
wait "$first_check"; first_check_rc=$?
wait "$second_check"; second_check_rc=$?
if [ "$first_check_rc:$second_check_rc" = 1:1 ] &&
   grep -q '需要认证' check.first && grep -q '需要认证' check.second &&
   ! grep -qx login-end mock.requests && [ "$(ls -A state)" = "$active_runs" ]; then
  ok "两个 check 在认证等待中返回离线，只清理自己的目录"
else
  bad "两个 check 在认证等待中返回离线" "$(cat mock.requests check.first check.second)"
fi
rm hold-login
wait "$first_login"; first_rc=$?
wait "$second_login"; second_rc=$?
wait "$third_login"; third_rc=$?
if [ "$first_rc:$second_rc:$third_rc" = 0:0:0 ] &&
   [ "$(grep -xc '认证成功.*' login.first)" -eq 1 ] &&
   [ "$(grep -xc '认证成功.*' login.second)" -eq 1 ] &&
   [ "$(grep -xc '认证成功.*' login.third)" -eq 1 ]; then
  ok "并发 login 分别读到完整认证回执"
else
  bad "并发 login 分别读到完整认证回执" "$(cat login.first login.second login.third)"
fi
if [ "$(grep -xc /generate_204 mock.requests)" = 5 ] &&
   [ "$(grep -xc /eportal/portal/login mock.requests)" = 3 ] &&
   ! grep -Exq '/redirect|/backup_204|/' mock.requests; then
  ok "认证复用主端点的可信跳转，成功后无公网复检"
else
  bad "认证复用主端点的可信跳转，成功后无公网复检" "$(cat mock.requests)"
fi
[ -z "$(ls -A state)" ] && ok "并发退出后无临时目录残留" || bad "并发退出后无临时目录残留" "$(ls -A state)"
stop_mock

echo "### 用例 10: 终止认证时清理工作目录"
cfgfile "enabled=1" "account=25000000" "password=secret123"
start_mock portal
touch hold-login
run force > login.interrupted 2>&1 &
interrupted_login=$!
for i in 1 2 3 4 5 6 7 8 9 10; do
  grep -qx login-start mock.requests && break
  sleep 0.1
done
set -- state/run.*
run_pid=${1##*.}
if grep -qx login-start mock.requests && [ -d "$1" ] && kill -TERM "$run_pid"; then
  rm hold-login
  wait "$interrupted_login"; RC=$?
else
  rm -f hold-login
  wait "$interrupted_login"
  RC=0
fi
if [ "$RC" -eq 1 ] && [ -z "$(ls -A state)" ]; then
  ok "TERM 后清理工作目录"
else
  bad "TERM 后清理工作目录" "rc=$RC $(ls -A state)"
fi
stop_mock

echo "### 用例 11: daemon 的检测间隔与在线日志"
start_mock portal
for interval in '' 13; do
  cfgfile "enabled=1" "account=25000000" "password=wrongpass" "interval=$interval"
  printf 'redirect\n' > probe-mode
  : > mock.requests
  : > system.log
  : > daemon.delays
  touch no-default-route
  TUST_TEST_DAEMON=1 run daemon; RC=$?
  delay=${interval:-10}
  if [ "$RC" -eq 1 ] &&
     [ "$(cat daemon.delays)" = "$(printf '%s\n' "$delay" "$delay" "$delay" "$delay" "$delay" "$delay")" ] &&
     [ "$(grep -xc login-start mock.requests)" = 1 ] &&
     [ "$(grep -xc /generate_204 mock.requests)" = 3 ]; then
    ok "daemon 在无路由、认证失败和在线时均等待 $delay 秒"
  else
    bad "daemon 固定检测间隔" "rc=$RC $(cat daemon.delays mock.requests system.log)"
  fi
done
if [ "$(grep -c '探测或认证已恢复' system.log)" = 1 ] &&
   [ "$(grep -c '无默认路由' system.log)" = 2 ] &&
   [ "$(grep -c '认证失败' system.log)" = 1 ] &&
   [ "$(wc -l < system.log)" -eq 8 ]; then
  ok "daemon 稳态在线不刷日志"
else
  bad "daemon 稳态在线不刷日志" "$(cat system.log)"
fi
rm -f no-default-route
stop_mock

echo "### 用例 12: WAN hotplug"
cat > fakebin/tust-auth <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> hotplug.calls
EOF
chmod +x fakebin/tust-auth
sed 's|/usr/bin/tust-auth|tust-auth|' "$TESTS/../package/tust-auth/files/etc/hotplug.d/iface/99-tust-auth" > hotplug.sh
hotplug() {
  PATH="$TEST_DIR/fakebin:$PATH" ACTION="$1" INTERFACE="$2" ${TUST_TEST_SHELL:-sh} hotplug.sh
}
cfgfile "enabled=0"
hotplug ifup uplink
cfgfile "enabled=1"
hotplug ifdown uplink
hotplug ifupdate loopback
hotplug ifup lan
hotplug ifupdate lan6
sleep 0.1
[ ! -e hotplug.calls ] && ok "hotplug 忽略禁用、ifdown 和本地接口" || bad "hotplug 忽略错误事件" "$(cat hotplug.calls)"
for event in ifup ifupdate; do
  : > hotplug.calls
  hotplug "$event" uplink
  for i in 1 2 3 4 5 6 7 8 9 10; do
    [ -s hotplug.calls ] && break
    sleep 0.1
  done
  if [ "$(cat hotplug.calls)" = login ]; then
    ok "hotplug 收到 uplink $event 时启动 login"
  else
    bad "hotplug 收到 uplink $event 时启动 login" "$(cat hotplug.calls)"
  fi
done

echo
printf '=== PASS=%s FAIL=%s ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
