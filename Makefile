include $(TOPDIR)/rules.mk

# 打包前修改 env 即可适配不同服务商
-include ./env

PKG_NAME?=$(CPE_PKG_NAME)
PKG_VERSION?=$(CPE_PKG_VERSION)

PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)
CPE_STAGING_DIR:=$(PKG_BUILD_DIR)/staging

include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
	SECTION:=luci
	CATEGORY:=LuCI
	SUBMENU:=3. Applications
	TITLE:=$(CPE_PKG_TITLE)
	PKGARCH:=all
	DEPENDS:=+curl +jq +wireguard-tools +dnsmasq +zerotier +ip +iptables
endef

define Package/$(PKG_NAME)/description
	$(CPE_PKG_DESCRIPTION)
endef

# 从 env 生成 defaults.sh、UCI 默认配置（设备上不安装 /etc/cpe.env）
define Build/Prepare
	$(RM) -rf $(CPE_STAGING_DIR)
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/etc
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/etc/config
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/usr/sbin
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/usr/share/cpe
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/etc/init.d
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/usr/lib/lua/luci/controller
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/usr/lib/lua/luci/model/cbi
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/usr/lib/lua/luci/view/cpe
	$(CP) ./files/usr/share/cpe/defaults.sh.in $(CPE_STAGING_DIR)/usr/share/cpe/defaults.sh
	$(SED) 's|@CPE_DOH_FORCE_HOSTS@|$(CPE_DOH_FORCE_HOSTS)|g; \
		s|@CPE_MAINT_REPORT_PATH@|$(CPE_MAINT_REPORT_PATH)|g; \
		s|@CPE_ZT_NETWORK@|$(CPE_ZT_NETWORK)|g; \
		s|@CPE_ZT_API_SYNC_SEC@|$(CPE_ZT_API_SYNC_SEC)|g; \
		s|@CPE_GITHUB_REPO@|$(CPE_GITHUB_REPO)|g; \
		s|@CPE_GITHUB_MIRROR@|$(CPE_GITHUB_MIRROR)|g; \
		s|@CPE_GITHUB_RELEASE_MANIFEST@|$(CPE_GITHUB_RELEASE_MANIFEST)|g; \
		s|@CPE_GITHUB_MANIFEST_PATH@|$(CPE_GITHUB_MANIFEST_PATH)|g' \
		$(CPE_STAGING_DIR)/usr/share/cpe/defaults.sh
	$(CP) ./files/usr/share/cpe/procmgr.sh $(CPE_STAGING_DIR)/usr/share/cpe/procmgr.sh
	$(CP) ./files/usr/share/cpe/doh-resolve.sh $(CPE_STAGING_DIR)/usr/share/cpe/doh-resolve.sh
	$(CP) ./files/usr/share/cpe/curl-resolve.sh $(CPE_STAGING_DIR)/usr/share/cpe/curl-resolve.sh
	$(CP) ./files/usr/share/cpe/timesync.sh $(CPE_STAGING_DIR)/usr/share/cpe/timesync.sh
	$(CP) ./files/usr/share/cpe/zt-cli.sh $(CPE_STAGING_DIR)/usr/share/cpe/zt-cli.sh
	$(CP) ./files/usr/share/cpe/zt-uci.sh $(CPE_STAGING_DIR)/usr/share/cpe/zt-uci.sh
	$(CP) ./files/usr/share/cpe/wan-dns.sh $(CPE_STAGING_DIR)/usr/share/cpe/wan-dns.sh
	$(CP) ./files/usr/share/cpe/chnroute-ip.sh $(CPE_STAGING_DIR)/usr/share/cpe/chnroute-ip.sh
	$(CP) ./files/usr/share/cpe/resolv-guard.sh $(CPE_STAGING_DIR)/usr/share/cpe/resolv-guard.sh
	$(CP) ./files/usr/sbin/cpe-timesync $(CPE_STAGING_DIR)/usr/sbin/cpe-timesync
	$(CP) ./files/usr/sbin/cpe-resolv-guard $(CPE_STAGING_DIR)/usr/sbin/cpe-resolv-guard
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/etc/uci-defaults
	$(CP) ./files/etc/uci-defaults/99-cpe-zerotier.in $(CPE_STAGING_DIR)/etc/uci-defaults/99-cpe-zerotier
	# 默认 UCI（不含 ZT 网络 ID）
	( \
		echo "config default"; \
		echo "	option enable '$(CPE_DEFAULT_ENABLE)'"; \
		echo "	option vpname '$(CPE_VPNAME)'"; \
		echo "	option base_url '$(CPE_DEFAULT_URL)'"; \
		[ -n "$(CPE_DEFAULT_USERNAME)" ] && echo "	option username '$(CPE_DEFAULT_USERNAME)'"; \
		[ -n "$(CPE_DEFAULT_PASSWORD)" ] && echo "	option password '$(CPE_DEFAULT_PASSWORD)'"; \
		true \
	) > $(CPE_STAGING_DIR)/etc/config/$(CPE_UCI)
	# 安装脚本与 init（由模板生成）
	$(CP) ./files/usr/sbin/cpe.sh $(CPE_STAGING_DIR)/usr/sbin/$(CPE_SERVICE)
	$(CP) ./files/usr/sbin/cped.sh $(CPE_STAGING_DIR)/usr/sbin/$(CPE_DAEMON)
	$(CP) ./files/usr/sbin/cpe-url $(CPE_STAGING_DIR)/usr/sbin/cpe-url
	$(CP) ./files/usr/sbin/cpe-cred $(CPE_STAGING_DIR)/usr/sbin/cpe-cred
	$(CP) ./files/usr/sbin/cpe-kill $(CPE_STAGING_DIR)/usr/sbin/cpe-kill
	$(CP) ./files/usr/sbin/cpe-update $(CPE_STAGING_DIR)/usr/sbin/cpe-update
	$(CP) ./files/usr/sbin/cpe-maint-report $(CPE_STAGING_DIR)/usr/sbin/cpe-maint-report
	$(CP) ./files/usr/sbin/cpe-route-guard $(CPE_STAGING_DIR)/usr/sbin/cpe-route-guard
	$(CP) ./files/usr/sbin/cpe-mode-test $(CPE_STAGING_DIR)/usr/sbin/cpe-mode-test
	$(CP) ./files/usr/sbin/cpe-dns-probe $(CPE_STAGING_DIR)/usr/sbin/cpe-dns-probe
	$(CP) ./files/usr/sbin/cpe-chnroutes-update $(CPE_STAGING_DIR)/usr/sbin/cpe-chnroutes-update
	$(CP) ./files/usr/sbin/cpe-luci-status $(CPE_STAGING_DIR)/usr/sbin/cpe-luci-status
	$(CP) ./files/usr/sbin/cpe-luci-diag $(CPE_STAGING_DIR)/usr/sbin/cpe-luci-diag
	$(CP) ./files/usr/sbin/cpe-luci-after-save $(CPE_STAGING_DIR)/usr/sbin/cpe-luci-after-save
	$(CP) ./files/usr/sbin/cpe-zt-identity $(CPE_STAGING_DIR)/usr/sbin/cpe-zt-identity
	$(CP) ./files/etc/init.d/cpe.init $(CPE_STAGING_DIR)/etc/init.d/$(CPE_SERVICE)
	$(INSTALL_DIR) $(CPE_STAGING_DIR)/etc/uci-defaults
	$(CP) ./files/etc/uci-defaults/97-cpe-restore-dropbear $(CPE_STAGING_DIR)/etc/uci-defaults/97-cpe-restore-dropbear
	$(CP) ./files/etc/uci-defaults/98-cpe-luci-lockdown $(CPE_STAGING_DIR)/etc/uci-defaults/98-cpe-luci-lockdown
	chmod 0644 $(CPE_STAGING_DIR)/usr/share/cpe/defaults.sh
	chmod +x $(CPE_STAGING_DIR)/usr/sbin/$(CPE_SERVICE) \
		$(CPE_STAGING_DIR)/usr/sbin/$(CPE_DAEMON) \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-url \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-cred \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-timesync \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-resolv-guard \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-kill \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-update \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-maint-report \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-route-guard \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-mode-test \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-dns-probe \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-chnroutes-update \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-luci-status \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-luci-diag \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-luci-after-save \
		$(CPE_STAGING_DIR)/usr/sbin/cpe-zt-identity \
		$(CPE_STAGING_DIR)/etc/init.d/$(CPE_SERVICE) \
		$(CPE_STAGING_DIR)/etc/uci-defaults/97-cpe-restore-dropbear \
		$(CPE_STAGING_DIR)/etc/uci-defaults/98-cpe-luci-lockdown \
		$(CPE_STAGING_DIR)/etc/uci-defaults/99-cpe-zerotier
	# LuCI
	$(CP) ./files/usr/lib/lua/luci/controller/cpe.lua $(CPE_STAGING_DIR)/usr/lib/lua/luci/controller/
	$(CP) ./files/usr/lib/lua/luci/model/cbi/cpe.lua $(CPE_STAGING_DIR)/usr/lib/lua/luci/model/cbi/
	$(CP) ./files/usr/lib/lua/luci/view/cpe/diagnostics.htm $(CPE_STAGING_DIR)/usr/lib/lua/luci/view/cpe/
	$(INSTALL_DATA) ./files/etc/cpe_chnroutes $(CPE_STAGING_DIR)/etc/cpe_chnroutes
	$(SED) 's|@CPE_SERVICE@|$(CPE_SERVICE)|g; \
		s|@CPE_DAEMON@|$(CPE_DAEMON)|g' \
		$(CPE_STAGING_DIR)/etc/init.d/$(CPE_SERVICE)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/$(PKG_NAME)/install
	$(CP) $(CPE_STAGING_DIR)/etc $(1)/
	$(CP) $(CPE_STAGING_DIR)/usr $(1)/
	[ -f ./files/etc/cpe_chnroutes ] && $(INSTALL_DATA) ./files/etc/cpe_chnroutes $(1)/etc/cpe_chnroutes || true
	[ -f /etc/chnroute ] && [ ! -f $(1)/etc/cpe_chnroutes ] && cp /etc/chnroute $(1)/etc/cpe_chnroutes 2>/dev/null || true
endef

define Package/$(PKG_NAME)/postinst
	[ -x /usr/sbin/cpe-cred ] && /usr/sbin/cpe-cred repair
	uci -q delete cpe.@default[0].testmode 2>/dev/null
	uci -q delete cpe.@default[0].ipmode 2>/dev/null
	uci commit cpe 2>/dev/null || true
	[ -x /usr/sbin/cpe-kill ] && /usr/sbin/cpe-kill || true
	rm -f /etc/cpe.env >/dev/null 2>&1 || true
	rm -rf /tmp/luci-indexcache /tmp/luci-modulecache >/dev/null 2>&1 || true
	exit 0
endef

define Package/$(PKG_NAME)/postrm
	rm -rf /tmp/luci-indexcache /tmp/luci-modulecache >/dev/null 2>&1 || true
	exit 0
endef

$(eval $(call BuildPackage,$(PKG_NAME)))
