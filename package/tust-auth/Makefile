include $(TOPDIR)/rules.mk

PKG_NAME:=tust-auth
PKG_VERSION:=1.0.0
PKG_RELEASE:=7
PKG_LICENSE:=GPL-3.0-only
PKG_MAINTAINER:=local

include $(INCLUDE_DIR)/package.mk

define Package/tust-auth
	SECTION:=net
	CATEGORY:=Network
	TITLE:=TUST campus network auto authentication
	DEPENDS:=+curl +ca-bundle +luci-compat +luci-lua-runtime +luci-lib-nixio
	PKGARCH:=all
endef

define Package/tust-auth/description
	天津科技大学校园网自动认证。
	支持运行 ImmortalWrt/OpenWrt 的斐讯 K2P 和运行 Kwrt 的 ZN M2。
	网页探测断线，从认证页读取真实 IP，用 学号@运营商 + 密码 提交认证。
	支持 Dr.COM (59.67.0.245) 与 ePortal (10.10.102.50) 两种网关。
	自带 LuCI 管理页面。
endef

define Package/tust-auth/conffiles
/etc/config/tust
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/tust-auth/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) ./files/usr/bin/tust-auth $(1)/usr/bin/tust-auth
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/tust $(1)/etc/init.d/tust
	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface
	$(INSTALL_BIN) ./files/etc/hotplug.d/iface/99-tust-auth $(1)/etc/hotplug.d/iface/99-tust-auth
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/tust $(1)/etc/config/tust
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/controller
	$(INSTALL_DATA) ./files/usr/lib/lua/luci/controller/tust.lua $(1)/usr/lib/lua/luci/controller/tust.lua
	$(INSTALL_DIR) $(1)/usr/lib/lua/luci/model/cbi
	$(INSTALL_DATA) ./files/usr/lib/lua/luci/model/cbi/tust.lua $(1)/usr/lib/lua/luci/model/cbi/tust.lua
endef

$(eval $(call BuildPackage,tust-auth))
