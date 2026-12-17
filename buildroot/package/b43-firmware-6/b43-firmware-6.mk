################################################################################
#
# b43-firmware-6
#
################################################################################

B43_FIRMWARE_6_VERSION = 6.30.163.46
B43_FIRMWARE_6_SOURCE = broadcom-wl-$(B43_FIRMWARE_6_VERSION).tar.bz2
B43_FIRMWARE_6_SITE = https://github.com/minios-linux/b43-firmware/releases/download/b43-firmware
B43_FIRMWARE_6_LICENSE = PROPRIETARY
B43_FIRMWARE_6_REDISTRIBUTE = NO
B43_FIRMWARE_6_DEPENDENCIES = host-b43-fwcutter
# The archive is one file, with no directory around it.
B43_FIRMWARE_6_STRIP_COMPONENTS = 0

define B43_FIRMWARE_6_INSTALL_TARGET_CMDS
	$(INSTALL) -d -m 0755 $(TARGET_DIR)/usr/lib/firmware
	$(HOST_DIR)/bin/b43-fwcutter -w $(TARGET_DIR)/usr/lib/firmware \
		$(@D)/broadcom-wl-$(B43_FIRMWARE_6_VERSION).wl_apsta.o
endef

$(eval $(generic-package))
