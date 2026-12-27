#!/bin/sh
# Fetch QEMU into out/qemu/root, rootless, for buildroot/qemu.sh and for trying
# boot changes (docs/NOTES.md). It is unpacked from Debian's packages (the
# toolchain's suite, checked by apt) rather than installed: one it depends on
# can't be configured under env/run's single user id. Needs env/bootstrap.sh.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p "$REPO/out/qemu"
"$REPO/env/run" sh -euc '
    A="-q -o APT::Sandbox::User=root"
    apt-get $A update >/dev/null
    rm -rf /work/out/qemu/debs
    mkdir -p /work/out/qemu/debs/partial
    apt-get $A -y --no-install-recommends --download-only -o Dir::Cache::archives=/work/out/qemu/debs \
        install qemu-system-x86 seabios ovmf >/dev/null
    rm -rf /work/out/qemu/root.new
    mkdir /work/out/qemu/root.new
    for d in /work/out/qemu/debs/*.deb; do dpkg-deb --fsys-tarfile "$d" | tar -x --no-same-owner -C /work/out/qemu/root.new; done
    rm -rf /work/out/qemu/debs
'
[ -x "$REPO/out/qemu/root.new/usr/bin/qemu-system-i386" ] || { echo "get-qemu.sh: no QEMU in what was fetched" >&2; exit 1; }
rm -rf "$REPO/out/qemu/root"
mv "$REPO/out/qemu/root.new" "$REPO/out/qemu/root"
echo "QEMU $("$REPO/env/run" env LD_LIBRARY_PATH=/work/out/qemu/root/usr/lib/x86_64-linux-gnu /work/out/qemu/root/usr/bin/qemu-system-i386 --version | sed -n 's/.*version \([0-9.]*\).*/\1/p') ready in out/qemu/root"
