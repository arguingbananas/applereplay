################################################################################
#
# hda-verb (one program out of alsa-tools)
#
################################################################################

HDA_VERB_VERSION = 1.2.15
HDA_VERB_SOURCE = alsa-tools-$(HDA_VERB_VERSION).tar.bz2
HDA_VERB_SITE = https://www.alsa-project.org/files/pub/tools
HDA_VERB_LICENSE = GPL-2.0+
HDA_VERB_LICENSE_FILES = hda-verb/README

define HDA_VERB_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) \
		-o $(@D)/hda-verb/hda-verb $(@D)/hda-verb/hda-verb.c
endef

define HDA_VERB_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/hda-verb/hda-verb $(TARGET_DIR)/usr/bin/hda-verb
endef

$(eval $(generic-package))
