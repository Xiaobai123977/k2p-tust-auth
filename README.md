# TUST 校园网自动认证

用于运行 ImmortalWrt/OpenWrt 的斐讯 K2P 路由器，通过天津科技大学校园网入口为配置的账号认证，并定期检测连接。软件包包含命令行工具、procd 服务和 LuCI 配置页。

## 构建与安装

使用与目标固件版本匹配、支持 `opkg` 的 ImmortalWrt SDK。按 SDK 的流程准备软件源和依赖，然后在 SDK 根目录运行以下命令。将 `REPO` 设为本仓库的绝对路径。

```sh
cp -R "$REPO/package/tust-auth" package/
make defconfig
make package/tust-auth/compile V=s
find bin -name 'tust-auth_*.ipk'
```

把构建好的 `.ipk` 放到路由器上后，使用路由器终端里的 `opkg install` 安装。进入 LuCI 的 **服务 → 校园网认证**，填写校园网账号和密码，选择运营商，保存并启用服务。仓库中的 UCI 默认配置关闭服务，账号和密码留空。

## 本地测试

在 Linux 或 WSL 中安装 `curl`、`hexdump` 和 Python 3 后，从仓库根目录运行：

```sh
sh tests/test-tust-auth.sh
sudo sh tests/run-e2e.sh
```

端到端测试会在本机回环地址的 80 和 801 端口运行模拟网关，使用测试账号和密码。Linux 默认需要管理员权限监听这两个端口。
