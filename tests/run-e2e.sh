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
if [ "${TUST_TEST_DAEMON:-0}" = busy ]; then
  printf '%s\n' "$1" >> daemon.delays
  printf 'enabled=0\n' > "$TUST_TEST_CONFIG"
  exit 0
fi
[ "${TUST_TEST_DAEMON:-0}" = 1 ] || exec /bin/sleep "$@"
printf '%s\n' "$1" >> daemon.delays
case $(wc -l < daemon.delays) in
  2) rm -f no-default-route ;;
  3) printf 'online\n' > probe-mode ;;
  5) touch no-default-route ;;
  6) printf 'enabled=0\n' > "$TUST_TEST_CONFIG" ;;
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
  TUST_PROBE_HTTPS="http://127.0.0.2:8080/online" \
  TUST_PROBE_204=http://127.0.0.2:8080/generate_204 \
  TUST_PROBE_TEXT=http://127.0.0.2:8080/connecttest.txt \
  ${TUST_TEST_SHELL:-sh} "$TESTS/../package/tust-auth/files/usr/bin/tust-auth" "$@"
}

cfgfile() { printf '%s\n' "$@" > "$TUST_TEST_CONFIG"; }

start_mock() {  # $1 = portal|drcom, $2 = login delay
  printf 'redirect\n' > probe-mode
  : > mock.requests
  python3 -I "$TESTS/mock_gateway.py" "$1" 80 801 "${2:-0}" > mock.log 2>&1 &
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
echo "### 用例 3: 密码错误应失败"
cfgfile "enabled=1" "account=25000000" "password=wrongpass" "gateway=127.0.0.2" "carrier="
start_mock portal
OUT=$(run force -v 2>&1); RC=$?
stop_mock
[ $RC -ne 0 ] && ok "错误密码返回非 0" || bad "错误密码返回非 0" "rc=$RC"
echo "$OUT" | grep -q "认证失败" && ok "错误密码记录失败" || bad "错误密码记录失败" "$OUT"

# ================= 用例 4: 未配置账号 =================
echo "### 用例 4: 未配置账号"
cfgfile "enabled=1" "account=" "password=" "gateway=" "carrier="
OUT=$(run force -v 2>&1); RC=$?
[ $RC -ne 0 ] && ok "无账号返回非 0" || bad "无账号返回非 0" "rc=$RC"
echo "$OUT" | grep -q "未配置账号" && ok "无账号提示" || bad "无账号提示" "$OUT"

# ================= 用例 5: enabled=0 跳过 =================
echo "### 用例 5: enabled=0 应跳过"
cfgfile "enabled=0" "account=25000000" "password=secret123"
OUT=$(run login -v 2>&1); RC=$?
[ $RC -eq 0 ] && ok "禁用时返回 0" || bad "禁用时返回 0" "rc=$RC"

# ================= 用例 6: 账号带后缀应拒绝 =================
echo "### 用例 6: 账号带 @ 应拒绝"
cfgfile "enabled=1" "account=25000000@unicom" "password=secret123"
OUT=$(run force -v 2>&1); RC=$?
[ $RC -ne 0 ] && ok "带后缀账号返回非 0" || bad "带后缀账号返回非 0" "rc=$RC"
echo "$OUT" | grep -q "裸学号" && ok "带后缀账号提示" || bad "带后缀账号提示" "$OUT"

echo "### 用例 7: 探测短路与回退"
cfgfile "enabled=1" "account=25000000" "password=secret123"
start_mock portal
for probe_mode in redirect body; do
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
if run check && [ "$(cat mock.requests)" = "$(printf '/generate_204\n/online')" ]; then
  ok "HTTP 503 时回退探测"
else
  bad "HTTP 503 时回退探测" "$(cat mock.requests)"
fi
stop_mock

echo "### 用例 8: 并发 login 与无锁 check"
start_mock portal 2
run login -v > login.first 2>&1 &
first_login=$!
for i in 1 2 3 4 5 6 7 8 9 10; do
  grep -qx login-start mock.requests && break
  sleep 0.1
done
if grep -qx login-start mock.requests && ! run check && ! grep -qx login-end mock.requests; then
  ok "认证尚未完成时 check 已返回离线"
else
  bad "认证尚未完成时 check 已返回离线" "$(cat mock.requests)"
fi
run login -v > login.second 2>&1 &
second_login=$!
run login -v > login.third 2>&1 &
third_login=$!
wait "$first_login"; first_rc=$?
wait "$second_login"; second_rc=$?
wait "$third_login"; third_rc=$?
if [ "$first_rc:$second_rc:$third_rc" = 0:0:0 ] &&
   [ "$(grep -xc login-start mock.requests)" = 1 ] &&
   grep -q '复检通过' login.first && grep -q '已在线' login.second && grep -q '已在线' login.third; then
  ok "多路 login 只发起一次认证"
else
  bad "多路 login 只发起一次认证" "$(cat mock.requests login.first login.second login.third)"
fi
if ! grep -qx /redirect mock.requests && ! grep -qx / mock.requests; then
  ok "认证复用可信 HTTP 302 跳转"
else
  bad "认证复用可信 HTTP 302 跳转" "$(cat mock.requests)"
fi
[ -z "$(ls -A state)" ] && ok "并发结束后无临时目录或锁" || bad "清理临时目录" "$(ls -A state)"
stop_mock

echo "### 用例 9: 陈旧锁与正常争用"
start_mock portal
mkdir state/auth.lock
printf '99999999\n' > state/auth.lock/99999999
if run force && [ -z "$(ls -A state)" ]; then
  ok "陈旧锁自动清理并认证"
else
  bad "陈旧锁自动清理并认证" "$(ls -A state)"
fi
mkdir state/auth.lock
printf '%s\n' "$$" > "state/auth.lock/$$"
: > mock.requests
if ! run force -v > lock.wait && grep -q '等待超时' lock.wait &&
   [ -f "state/auth.lock/$$" ] && [ ! -s mock.requests ]; then
  ok "手动认证等待超时且保留有效锁"
else
  bad "手动认证等待超时" "$(cat lock.wait mock.requests)"
fi
printf 'redirect\n' > probe-mode
if TUST_TEST_DAEMON=busy run daemon && [ "$(cat daemon.delays)" = 10 ] &&
   [ "$(cat mock.requests)" = /generate_204 ] && [ -f "state/auth.lock/$$" ]; then
  ok "daemon 遇到有效锁立即跳过本轮"
else
  bad "daemon 遇到有效锁" "$(cat daemon.delays mock.requests)"
fi
rm -f daemon.delays
rm "state/auth.lock/$$"
rmdir state/auth.lock
stop_mock

echo "### 用例 10: 终止认证时释放锁并清理"
cfgfile "enabled=1" "account=25000000" "password=secret123"
start_mock portal 2
run force > login.interrupted 2>&1 &
interrupted_login=$!
for i in 1 2 3 4 5 6 7 8 9 10; do
  grep -qx login-start mock.requests && break
  sleep 0.1
done
if grep -qx login-start mock.requests && kill -TERM "$(cat state/auth.lock/*)" &&
   ! wait "$interrupted_login" && [ -z "$(ls -A state)" ]; then
  ok "TERM 后清理工作目录和认证锁"
else
  bad "TERM 后清理" "$(ls -A state)"
fi
stop_mock

echo "### 用例 11: daemon 退避与在线日志"
cfgfile "enabled=1" "account=25000000" "password=wrongpass" "interval=10"
start_mock portal
: > system.log
touch no-default-route
if TUST_TEST_DAEMON=1 run daemon &&
   [ "$(cat daemon.delays)" = "$(printf '2\n5\n10\n10\n10\n2')" ] &&
   [ "$(grep -xc login-start mock.requests)" = 1 ]; then
  ok "daemon 在无路由和认证失败时退避，联网后重置"
else
  bad "daemon 退避" "$(cat daemon.delays mock.requests system.log)"
fi
if [ "$(grep -c '网络已恢复' system.log)" = 1 ] && ! grep -q '已在线，无需认证' system.log; then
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
hotplug ifup wan
cfgfile "enabled=1"
hotplug ifdown wan
hotplug ifup lan
sleep 0.1
[ ! -e hotplug.calls ] && ok "hotplug 忽略禁用、ifdown 和 LAN" || bad "hotplug 忽略错误事件" "$(cat hotplug.calls)"
hotplug ifup wan
cfgfile "enabled=1" "wan_interface=uplink"
hotplug ifupdate wan
hotplug ifupdate uplink
for i in 1 2 3 4 5 6 7 8 9 10; do
  [ -f hotplug.calls ] && [ "$(wc -l < hotplug.calls)" -ge 2 ] && break
  sleep 0.1
done
if [ "$(cat hotplug.calls)" = "$(printf 'login\nlogin')" ]; then
  ok "hotplug 异步处理默认 WAN ifup 和自定义 WAN ifupdate"
else
  bad "hotplug 触发" "$(cat hotplug.calls)"
fi

echo
printf '=== PASS=%s FAIL=%s ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
