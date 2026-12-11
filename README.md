# TUST 校园网自动认证

用于天津科技大学校园网自动认证，支持 Dr.COM 和 ePortal。软件包包含命令行工具、procd 服务、WAN 热插拔脚本和 LuCI 配置页。

## 固件兼容性

项目提供两种安装包，内容相同，都是与 CPU 架构无关的 `all`/`noarch` 包：

- `tust-auth_*_all.ipk`：用于使用 `opkg` 的固件，例如 OpenWrt 24.10、ImmortalWrt 和 Kwrt。
- `tust-auth-*.apk`：用于使用 `apk` 的固件，例如官方 OpenWrt 25.12 及更新版本。

包内容只有 Shell、Lua 和 UCI 配置。只要固件的软件源能提供 `curl`、`luci-compat`、`luci-lua-runtime` 和 `luci-lib-nixio`，MIPS、ARM 和 x86 等架构都可以使用同一个包。

斐讯 K2P 是项目参考机型。ZN M2 的 Kwrt（`qualcommax/ipq60xx`）已通过模拟安装和升级验证。 [Kwrt ZN M2 固件目录](https://dl.openwrt.ai/firmware/qualcommax-ipq60xx/zn_m2/) · [OpenWrt 25.12 发布说明](https://openwrt.org/releases/25.12/notes-25.12.0#switch_package_manager_from_opkg_to_apk)

## 安装

先确认固件使用 `opkg` 还是 `apk`，再下载对应格式的包。将包放到路由器的 `/tmp`，通过 SSH 安装。使用 `opkg` 的固件也可在 LuCI 的软件包页面上传安装。将示例中的文件名替换为下载的包名。 [GitHub Releases](https://github.com/Xiaobai123977/k2p-tust-auth/releases/latest)

```sh
# 使用 opkg 的固件
opkg install /tmp/tust-auth_1.0.0-r9_all.ipk
opkg status tust-auth

# 使用 apk 的固件
apk add --allow-untrusted /tmp/tust-auth-1.0.0-r9.apk
apk info -e tust-auth
```

如果提示缺少依赖，先用 `opkg update` 或 `apk update` 刷新当前固件的软件源索引，再重试安装。自行构建的 `.apk` 没有签名，因此 `apk add` 需要 `--allow-untrusted`，LuCI 的上传页面也可能因签名校验拒绝它；从已签名软件源安装时不需要该参数。

进入 LuCI 的 **服务 → 校园网认证**，填写学号和密码，选择运营商，勾选 **启用自动认证**，点击 **保存并应用**。新装时服务默认关闭，账号和密码留空。

升级时，`opkg` 会保留已修改的 `/etc/config/tust`，可能把新版默认配置另存为 `/etc/config/tust-opkg`。`apk` 也会按包内 `conffiles` 标记保留原配置，并把新默认配置保存为 `/etc/config/tust.apk-new`。原配置中的学号、密码和检测间隔继续生效。若要把旧间隔改成 10 秒，可在 LuCI 中修改并保存应用。

## 自动重连与手动操作

启用自动认证后，服务在每轮探测和认证结束后按配置等待，默认 10 秒。接口收到 `ifup` 或 `ifupdate` 时会异步触发认证，跳过 `loopback`、`lan` 和 `lan6`。认证出口由 IPv4 默认路由确定，稳定在线时后台轮询保持日志静默。

连通性探测使用华为和小米的两个明文 HTTP 204 端点。主端点连接失败或返回空正文的服务异常时尝试备用端点。遇到 HTTP 302 或非空正文时直接判为离线，可信网关的跳转可直接用于认证。

关闭自动认证后，LuCI 的 **探测连通性**、**立即认证** 和 **强制认证** 按钮仍可使用，对应 `tust-auth check`、`tust-auth login` 和 `tust-auth force`。LuCI 页面打开时显示本机状态和最近日志，点按钮才执行公网探测。收到网关明确的成功或已在线回执后，认证命令立即返回。可单独执行 `check` 验证公网连通性。

在 LuCI 的 **网络** 区域可固定认证网关，或指定认证用的 IPv4。固定网关只尝试所选网关。认证 IPv4 留空时从可信跳转或网关认证页获取。

## 构建

源码与包管理器无关，同一个 `package/tust-auth/Makefile` 会根据 SDK 的配置生成对应格式：

- OpenWrt 25.12 及更新版本的 SDK（`CONFIG_USE_APK=y`）生成 `.apk`。
- OpenWrt 24.10、ImmortalWrt 或 Kwrt 的 SDK 生成 `.ipk`。

可以直接用仓库脚本把包复制进 SDK、编译并收集到 `out/`：

```sh
sh scripts/build-package.sh /path/to/openwrt-sdk
find out \( -name 'tust-auth_*.ipk' -o -name 'tust-auth-*.apk' \)
```

也可在 SDK 根目录手动构建。将 `REPO` 设为本仓库的绝对路径：

```sh
cp -R "$REPO/package/tust-auth" package/
make defconfig
make package/tust-auth/compile V=s
find bin \( -name 'tust-auth_*.ipk' -o -name 'tust-auth-*.apk' \)
```

## 本地测试

在 Linux 或 WSL 中安装 `curl`、`hexdump` 和 Python 3 后，从仓库根目录运行：

```sh
sh tests/test-tust-auth.sh
sudo sh tests/run-e2e.sh
```

端到端测试会在本机回环地址的 80、801 和 8080 端口运行模拟网关，使用测试账号和密码。Linux 默认需要管理员权限监听 80 和 801 端口。
