################################################################################
#
# linapple: the same commit, options and patches as the Debian image
#
################################################################################

# One pin for both images: build.sh's.
LINAPPLE_VERSION = $(shell $(BR2_EXTERNAL_APPLEREPLAY_PATH)/linapple-pin)
LINAPPLE_SITE = $(call github,linappleii,linapple,$(LINAPPLE_VERSION))
LINAPPLE_LICENSE = GPL-2.0+
LINAPPLE_LICENSE_FILES = COPYING.txt
LINAPPLE_DEPENDENCIES = host-imagemagick host-pkgconf libzip sdl2 zlib

# CMake's Release build is -O3 on Debian; Buildroot's toolchain file replaces
# that with its own level (-O2), so ask for it: moving pixels is this box's work.
LINAPPLE_CONF_OPTS = \
	-DFRONTEND=sdl2 \
	-DBUILD_TESTING=OFF \
	-DENABLE_FTP=OFF \
	-DENABLE_STRICT_WARNINGS=OFF \
	-DMAGICK_EXECUTABLE=$(HOST_DIR)/bin/magick \
	-DCMAKE_C_FLAGS="$(TARGET_CFLAGS) -O3" \
	-DCMAKE_CXX_FLAGS="$(TARGET_CXXFLAGS) -O3"

# The project's patches/, the same ones the Debian image applies (none today).
LINAPPLE_PROJECT_PATCHES = $(sort $(wildcard $(BR2_EXTERNAL_APPLEREPLAY_PATH)/../patches/linapple-*.patch))
define LINAPPLE_APPLY_PROJECT_PATCHES
	$(foreach p,$(LINAPPLE_PROJECT_PATCHES),$(APPLY_PATCHES) $(@D) $(dir $(p)) $(notdir $(p))$(sep))
endef
LINAPPLE_POST_PATCH_HOOKS += LINAPPLE_APPLY_PROJECT_PATCHES

# linapple-sdl2: the name every script here uses (pgrep -x, tools/fps).
define LINAPPLE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/linapple $(TARGET_DIR)/usr/local/bin/linapple-sdl2
	$(INSTALL) -D -m 0644 $(@D)/res/linapple.conf $(TARGET_DIR)/etc/totalreplay/linapple.conf
endef

$(eval $(cmake-package))
