#!/bin/sh
# Runs inside the image's chroot after hooks/customize.sh, once build.sh has
# saved the system as it stands (out/rootfs-dev.tar, for env/devroot): takes
# out what only building linapple needed. The box never compiles anything;
# fewer packages are fewer to keep patched and fewer ready-made tools for
# anyone who gets in (the attack-surface review before 1.0).
set -eu
export DEBIAN_FRONTEND=noninteractive

# Kept although the build tools pull them in: binutils (tools/fps reads
# linapple's symbols with nm and readelf) and linux-libc-dev (the kernel's
# headers: Debian's security tracker counts the kernel's fixes against it,
# which is how env/vuln-check and the weekly check see them).
apt-mark manual binutils linux-libc-dev > /dev/null
apt-get purge -y --autoremove \
    build-essential cmake pkg-config gcc gcc-12 g++ g++-12 cpp cpp-12 make \
    dpkg-dev libc6-dev libzip-dev zlib1g-dev libsdl2-dev libsdl1.2-dev \
    libsdl-image1.2-dev
apt-get clean

# What must still be there: linapple's libraries, and no compiler.
for bin in /usr/local/bin/linapple-sdl2 /usr/local/bin/linapple-sdl1; do
    if ldd "$bin" | grep 'not found'; then echo "$bin: missing libraries" >&2; exit 1; fi
done
for tool in gcc g++ cc c++ cmake make; do
    if command -v "$tool" > /dev/null; then echo "$tool is still installed" >&2; exit 1; fi
done
command -v nm > /dev/null && command -v readelf > /dev/null
echo "removed the build tools: $(dpkg-query -W -f '${db:Status-Abbrev}\n' | grep -c '^ii') packages left"
