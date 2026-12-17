include $(TOPDIR)/rules.mk
PKG_NAME:=luci-app-waninfo
PKG_VERSION:=1.0
PKG_RELEASE:=1
include $(INCLUDE_DIR)/package.mk
define Package/$(PKG_NAME)
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=SR1010 luci-app-waninfo
  PKGARCH:=all
  DEPENDS:=+luci-base +mwan3 +luci-app-mwan3 +curl +jsonfilter +rpcd-mod-file
endef
define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef
define Build/Configure
endef
define Build/Compile
endef
define Package/$(PKG_NAME)/install
	$(INSTALL_DIR) $(1)
	$(CP) ./files/* $(1)/
	chmod 0755 $(1)/usr/bin/waninfo
	chmod 0755 $(1)/usr/bin/netspeed
endef
$(eval $(call BuildPackage,$(PKG_NAME)))
