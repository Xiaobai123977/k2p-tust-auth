#!/bin/sh
# 单元测试：验证 tust-auth 里的纯函数
set -eu
TESTS=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TEST_DIR=$(mktemp -d)
trap 'rm -rf -- "$TEST_DIR"' EXIT
TUST_LIB_ONLY=1
. "$TESTS/../package/tust-auth/files/usr/bin/tust-auth"

pass=0; fail=0
chk() {
	if [ "$2" = "$3" ]; then
		printf 'PASS  %s\n' "$1"
		pass=$((pass + 1))
	else
		printf 'FAIL  %s: got [%s] want [%s]\n' "$1" "$2" "$3"
		fail=$((fail + 1))
	fi
}

echo "== urlencode (Java URLEncoder) =="
chk "basic"   "$(urlencode '25000000@unicom')" '25000000%40unicom'
chk "space"   "$(urlencode 'a b')" 'a+b'
chk "keep"    "$(urlencode 'a.b-c_d*e')" 'a.b-c_d*e'
chk "special" "$(urlencode 'a&b+#=?中文')" 'a%26b%2B%23%3D%3F%E4%B8%AD%E6%96%87'
chk "empty"   "$(urlencode '')" ''
chk "slash"   "$(urlencode 'a/b')" 'a%2Fb'

echo "== urldecode =="
chk "decode" "$(urldecode 'a%26b%2Bc+d')" 'a&b+c d'

echo "== query_get 优先级 =="
U='http://10.10.102.50/a79.htm?wlanuserip=10.48.3.211&wlanacip=10.10.102.49&vlan=7'
chk "userip"  "$(query_get "$U" wlanuserip wlan_user_ip)" '10.48.3.211'
chk "acip"    "$(query_get "$U" wlanacip wlan_ac_ip)" '10.10.102.49'
chk "vlan"    "$(query_get "$U" vlan vlanid)" '7'
chk "missing" "$(query_get "$U" nope)" ''
chk "no query" "$(query_get 'http://59.67.0.245/' ip)" ''

echo "== trusted_gateway =="
chk "drcom"       "$(trusted_gateway 'http://59.67.0.245/')" '59.67.0.245'
chk "portal"      "$(trusted_gateway 'http://10.10.102.50/a79.htm?x=1')" '10.10.102.50'
chk "evil suffix" "$(trusted_gateway 'http://59.67.0.245.evil.test/')" ''
chk "userinfo"    "$(trusted_gateway 'http://10.10.102.50@evil.test/a79.htm')" ''
chk "bad port"    "$(trusted_gateway 'http://10.10.102.50:9999/')" ''
chk "非 HTTP 网关跳转不可信" "$(trusted_gateway 'https://59.67.0.245/')" ''
chk "unknown"     "$(trusted_gateway 'http://192.168.1.1/')" ''
chk "port80"      "$(trusted_gateway 'http://59.67.0.245:80/x')" '59.67.0.245'

echo "== valid_ipv4 =="
t() { if valid_ipv4 "$2"; then r=yes; else r=no; fi; chk "$1" "$r" "$3"; }
t "valid"      10.48.3.211     yes
t "999"        999.48.3.211    no
t "zero"       0.0.0.0         no
t "linklocal"  169.254.1.1     no
t "loopback"   127.0.0.1       no
t "mcast"      224.0.0.1       no
t "short"      10.48.3         no
t "empty"      ""              no
t "text"       abc             no

echo "== jsonp_extract =="
chk "jsonp"  "$(jsonp_extract 'dr1001({"code":1,"data":{"x":2}})')" '{"code":1,"data":{"x":2}}'
chk "jsonp2" "$(jsonp_extract 'cb({"result":"ok"})')" '{"result":"ok"}'
chk "nojson" "$(jsonp_extract 'hello')" ''

echo "== page_address =="
chk "v4ip"      "$(page_address "<script>v4ip='172.18.208.169'; // v4ip='192.168.100.100';
</script>")" '172.18.208.169'
chk "commented" "$(page_address "<script>/* ss5='10.48.3.211'; */</script>")" ''
chk "v46ip"     "$(page_address "<script>v46ip = '10.1.2.3';</script>")" '10.1.2.3'
chk "ss5"       "$(page_address "<script>ss5=\"10.9.9.9\";</script>")" '10.9.9.9'
chk "outside"   "$(page_address "v4ip='10.1.1.1'")" ''
chk "placeholder" "$(page_address "<script>v4ip='0.0.0.0';</script>")" ''

echo "== jf (JSON 字段提取，不依赖 jsonfilter) =="
printf '%s' '{"result":"ok","msg":"认证成功"}' > "$TEST_DIR/j1.json"
chk "str"     "$(jf "$TEST_DIR/j1.json" result)" 'ok'
chk "utf8"    "$(jf "$TEST_DIR/j1.json" msg)" '认证成功'
printf '%s' '{"result":"1"}' > "$TEST_DIR/j2.json"
chk "num"     "$(jf "$TEST_DIR/j2.json" result)" '1'
printf '%s' '{"msg":"a\"b"}' > "$TEST_DIR/j3.json"
chk "escquote" "$(jf "$TEST_DIR/j3.json" msg)" 'a"b'
printf '%s' '{"msg":"ok了"}' > "$TEST_DIR/j4.json"
chk "unicode" "$(jf "$TEST_DIR/j4.json" msg)" 'ok了'
printf '%s' '{"a":1}' > "$TEST_DIR/j5.json"
chk "missing" "$(jf "$TEST_DIR/j5.json" result)" ''
printf '%s' 'dr1005({"result":0,"msg":"已经在线！","ret_code":2})' > "$TEST_DIR/j7.jsonp"
jsonp_extract "$(cat "$TEST_DIR/j7.jsonp")" > "$TEST_DIR/j7.json"
chk "ret_code=2" "$(jf "$TEST_DIR/j7.json" ret_code)" '2'
chk "ret_code result" "$(jf "$TEST_DIR/j7.json" result)" '0'
printf '%s' 'dr1005({"result": "ok", "msg": "成功"})' > "$TEST_DIR/j6.jsonp"
jsonp_extract "$(cat "$TEST_DIR/j6.jsonp")" > "$TEST_DIR/j6.json"
chk "jsonp+ok" "$(jf "$TEST_DIR/j6.json" result)" 'ok'
chk "jsonp+msg" "$(jf "$TEST_DIR/j6.json" msg)" '成功'

echo "== carrier_name =="
chk "campus"  "$(carrier_name '')" '校园网'
chk "unicom"  "$(carrier_name '@unicom')" '中国联通'
chk "lt"      "$(carrier_name '@lt')" '中国联通'
chk "cmcc"    "$(carrier_name '@cmcc')" '中国移动'
chk "telecom" "$(carrier_name '@telecom')" '中国电信'
chk "dx"      "$(carrier_name '@dx')" '中国电信'
chk "other"   "$(carrier_name '@foo')" '@foo'

echo
printf '=== PASS=%s FAIL=%s ===\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
