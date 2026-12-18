#!/bin/sh
# Build the Buildroot version of the image, rootless:
#   out/buildroot/rootfs.tar   the whole root filesystem
#   out/buildroot/bzImage      its kernel (no initramfs)
#
#   buildroot/build.sh               build (the first time: everything, from
#                                    the compiler up; later: what changed)
#   buildroot/build.sh config        only configure
#   buildroot/build.sh make ARGS...  any Buildroot target (linux-rebuild,
#                                    linapple-dirclean, show-info...)
#
# It needs no assets and no keys, so it can run on any machine; mkimage.sh adds
# those. Buildroot's tree, downloads and output are in out/buildroot/.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
OUT=$REPO/out/buildroot
BUILDROOT_REPO=https://gitlab.com/buildroot.org/buildroot.git
BUILDROOT_TAG=2026.11
BUILDROOT_REF=fdd5941e9753447802dc5fdcd67da3fc31f86659

die() { echo "buildroot/build.sh: $*" >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || die "run as your normal user, not root"
for tool in git gcc g++ make cpio unzip rsync bc file wget perl python3 patch; do
    command -v $tool >/dev/null || die "needs $tool"
done

mkdir -p "$OUT/dl"
if [ "$(git -C "$OUT/src" rev-parse HEAD 2>/dev/null)" != $BUILDROOT_REF ]; then
    [ ! -e "$OUT/src" ] || die "$OUT/src isn't Buildroot $BUILDROOT_TAG: move it away"
    git -c advice.detachedHead=false clone -q --depth 1 -b $BUILDROOT_TAG $BUILDROOT_REPO "$OUT/src"
    [ "$(git -C "$OUT/src" rev-parse HEAD)" = $BUILDROOT_REF ] ||
        die "tag $BUILDROOT_TAG isn't the pinned commit $BUILDROOT_REF"
fi

br() {
    make -C "$OUT/src" O="$OUT/output" BR2_EXTERNAL="$HERE" BR2_DL_DIR="$OUT/dl" "$@"
}

# What this image is, for /etc/applereplay-release. APPLEREPLAY_COMMIT and
# APPLEREPLAY_TREE in the environment say so for a copy without git.
commit=${APPLEREPLAY_COMMIT:-$(git -C "$REPO" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)}
tree=${APPLEREPLAY_TREE:-$(git -C "$REPO" rev-parse --short=12 'HEAD^{tree}' 2>/dev/null || echo unknown)}
if [ -z "${APPLEREPLAY_COMMIT:-}" ] && [ -n "$(git -C "$REPO" status --porcelain 2>/dev/null)" ]; then
    commit=$commit-dirty tree=$tree-dirty
fi
export APPLEREPLAY_RELEASE=$OUT/release
{
    echo "APPLEREPLAY_SYSTEM=buildroot-$BUILDROOT_TAG"
    echo "APPLEREPLAY_COMMIT=$commit"
    echo "APPLEREPLAY_TREE=$tree"
    echo "APPLEREPLAY_BUILT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "LINAPPLE_REF=$("$HERE/linapple-pin")"
} > "$APPLEREPLAY_RELEASE"

br applereplay_defconfig >/dev/null
# A line the defconfig asks for and Kconfig dropped (a renamed option, a missing
# dependency) would otherwise go unnoticed.
"$HERE/check-config" "$HERE/configs/applereplay_defconfig" "$OUT/output/.config"

case ${1:-all} in
config) exit 0 ;;
make) shift; br "$@"; exit ;;
all) ;;
*) die "unknown command $1" ;;
esac

br
"$HERE/check-config" "$HERE/board/appletv1/linux.config" "$OUT"/output/build/linux-[0-9]*/.config
"$HERE/check-config" "$HERE/board/appletv1/busybox.fragment" "$OUT"/output/build/busybox-[0-9]*/.config
cp "$OUT/output/images/rootfs.tar" "$OUT/output/images/bzImage" "$OUT/"
# The kernel's files this configuration compiles, and every header they
# include (from kbuild's .cmd files), for vuln-check, which counts only the
# CVEs touching them. `buildroot/vuln-check --record` keeps the list in
# buildroot/kernel-sources.txt.
(cd "$OUT"/output/build/linux-[0-9]* && {
    find . -name '*.o' ! -name '*.mod.o' ! -name '.tmp*' | sed 's,^\./,,; s,\.o$,,' |
        while read -r f; do
            for e in c S; do if [ -f "$f.$e" ]; then echo "$f.$e"; fi; done
        done
    find . -name '.*.o.cmd' ! -name '.tmp*' ! -name '*.mod.o.cmd' -exec \
        sed -n 's/^  \([A-Za-z0-9_./+-]*\.[chS]\) \\$/\1/p' {} +
} | LC_ALL=C sort -u) > "$OUT/kernel-sources.txt"
echo
echo "Built $OUT/rootfs.tar ($(du -h "$OUT/rootfs.tar" | cut -f1)) and bzImage ($(du -h "$OUT/bzImage" | cut -f1))"
echo "Next: buildroot/mkimage.sh"
