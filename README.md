# TUST 校园网自动认证

用于天津科技大学校园网自动认证，支持 Dr.COM 和 ePortal。软件包包含命令行工具、procd 服务、WAN 热插拔脚本和 LuCI 配置页。

## 固件兼容性

`tust-auth_*_all.ipk` 的包架构为 `all`，内容只有 Shell、Lua 和 UCI 配置。只要固件使用 `opkg`，且软件源能提供 `curl`、`ca-bundle`、`luci-compat`、`luci-lua-runtime` 和 `luci-lib-nixio`，MIPS、ARM 和 x86 等架构都可以使用同一个包。

斐讯 K2P 是项目参考机型。ZN M2 的 Kwrt（`qualcommax/ipq60xx`）已通过模拟安装和升级验证。使用 `apk` 的固件需要对应的 `.apk` 包，例如官方 OpenWrt 25.12。 [Kwrt ZN M2 固件目录](https://dl.openwrt.ai/firmware/qualcommax-ipq60xx/zn_m2/) · [OpenWrt 25.12 发布说明](https://openwrt.org/releases/25.12/notes-25.12.0#switch_package_manager_from_opkg_to_apk)

## 安装

下载最新的 `tust-auth_*_all.ipk`，在 LuCI 的软件包页面上传安装。也可将包放到路由器的 `/tmp`，通过 SSH 安装。 [GitHub Releases](https://github.com/Xiaobai123977/k2p-tust-auth/releases/latest)

```sh
opkg install /tmp/tust-auth_1.0.0-r7_all.ipk
opkg status tust-auth
```

如果提示缺少依赖，先用 `opkg update` 刷新当前固件的软件源索引，再重试安装。

进入 LuCI 的 **服务 → 校园网认证**，填写学号和密码，选择运营商，勾选 **启用自动认证**，点击 **保存并应用**。新装时服务默认关闭，账号和密码留空。

升级时，`opkg` 会保留已修改的 `/etc/config/tust`，可能把新版默认配置另存为 `/etc/config/tust-opkg`。原配置中的学号、密码和检测间隔继续生效。若要把旧间隔改成 10 秒，可在 LuCI 中修改并保存应用。

## 自动重连

启用后，服务优先执行 HTTP 204 探测，常规间隔默认 10 秒，认证失败或无默认路由时先按 2 秒、5 秒间隔重试。逻辑接口 `wan` 收到 `ifup` 或 `ifupdate` 事件时会立即启动一次探测。使用其他逻辑接口时，可在 `/etc/config/tust` 中设置 `wan_interface`。认证所用的设备和地址通过默认路由动态获取。

## 构建

使用支持 `opkg` 的 OpenWrt 或 ImmortalWrt SDK 构建 `.ipk`，例如 OpenWrt 24.10 SDK。按 SDK 的流程准备软件源和依赖，然后在 SDK 根目录运行以下命令。将 `REPO` 设为本仓库的绝对路径。

```sh
cp -R "$REPO/package/tust-auth" package/
make defconfig
make package/tust-auth/compile V=s
find bin -name 'tust-auth_*.ipk'
```

## 本地测试

在 Linux 或 WSL 中安装 `curl`、`hexdump` 和 Python 3 后，从仓库根目录运行：

```sh
sh tests/test-tust-auth.sh
sudo sh tests/run-e2e.sh
```

端到端测试会在本机回环地址的 80、801 和 8080 端口运行模拟网关，使用测试账号和密码。Linux 默认需要管理员权限监听 80 和 801 端口。
