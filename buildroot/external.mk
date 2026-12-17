include $(sort $(wildcard $(BR2_EXTERNAL_APPLEREPLAY_PATH)/package/*/*.mk))

# Buildroot's systemd package turns these on, as systemd would like. Ours come
# after it: no IPv6, no user namespaces, no raw SCSI access (systemd works
# without them). build.sh checks the kernel's final .config.
define APPLEREPLAY_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_DISABLE_OPT,CONFIG_IPV6)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USER_NS)
	$(call KCONFIG_DISABLE_OPT,CONFIG_BLK_DEV_BSG)
endef
PACKAGES_LINUX_CONFIG_FIXUPS += $(APPLEREPLAY_LINUX_CONFIG_FIXUPS)$(sep)
