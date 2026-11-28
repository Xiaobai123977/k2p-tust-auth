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
case "$*" in
  "-4 route show default"*) echo "default via 10.0.0.1 dev trm_wwan proto static" ;;
  "-4 addr show dev trm_wwan"*) echo "    inet 10.48.3.211/24 brd 10.48.3.255 scope global trm_wwan" ;;
  "-6 addr show dev trm_wwan"*) echo "    inet6 2001:db8::1/64 scope global" ;;
  *) exit 1 ;;
esac
EOF
chmod +x fakebin/ip

run() {
  TUST_PATH="$TEST_DIR/fakebin:/usr/sbin:/usr/bin:/sbin:/bin" \
  TUST_STATE="$TEST_DIR/state" \
  TUST_DRCOM_GW=127.0.0.1 \
  TUST_PORTAL_GW=127.0.0.2 \
  TUST_EPORTAL_PORT=801 \
  TUST_REDIRECT_URL=http://127.0.0.2:8080/redirect \
  TUST_PROBE_HTTPS="http://127.0.0.2:8080/online" \
  TUST_PROBE_204=http://127.0.0.2:8080/generate_204 \
  TUST_PROBE_TEXT=http://127.0.0.2:8080/connecttest.txt \
  sh "$TESTS/../package/tust-auth/files/usr/bin/tust-auth" "$@"
}

cfgfile() { printf '%s\n' "$@" > "$TUST_TEST_CONFIG"; }

start_mock() {  # $1 = portal|drcom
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

echo
printf '=== PASS=%s FAIL=%s ===\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
