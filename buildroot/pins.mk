################################################################################
#
# pins
#
################################################################################

# Versions ahead of Buildroot's own, for security fixes it doesn't have yet.
# Buildroot reads this before its packages (BR2_PACKAGE_OVERRIDE_FILE), and
# "override" makes these win. Each one needs its hashes in
# patches/PACKAGE/VERSION/PACKAGE.hash. build.sh stops when Buildroot has
# caught up with one: delete it then, with its hashes.

# https://lists.x.org/archives/xorg-announce/2026-November/003760.html
override XSERVER_XORG_SERVER_VERSION = 21.1.26
# https://lists.x.org/archives/xorg-announce/2026-November/003765.html
override XLIB_LIBXFONT2_VERSION = 2.0.10
override XLIB_LIBFONTENC_VERSION = 1.1.10
# CVE-2026-80186 and others (5.88's code, and Debian's tracker, have the fixes)
override BLUEZ5_UTILS_VERSION = 5.88
