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
#   buildroot/build.sh lint          Buildroot's own style check (check-package)
#                                    on our packages; needs python3-magic and
#                                    python3-flake8, which env/run has
#   buildroot/build.sh contents      list rootfs.tar: every file's mode, owner,
#                                    and SHA-256 or target, but not the release
#                                    file (it has the build time), to compare
#                                    two builds
#
# It needs no assets and no keys, so it can run on any machine; mkimage.sh adds
# those. BUILDROOT_EXTRA_CONFIG=FILE adds options about this machine, not the
# image (GitHub's build: BR2_CCACHE). Buildroot's tree, downloads and output are in out/buildroot/.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(dirname "$HERE")
OUT=$REPO/out/buildroot
BUILDROOT_REPO=https://gitlab.com/buildroot.org/buildroot.git
BUILDROOT_TAG=2026.11
BUILDROOT_REF=fdd5941e9753447802dc5fdcd67da3fc31f86659

die() { echo "buildroot/build.sh: $*" >&2; exit 1; }
if [ "${1:-}" = lint ]; then
    [ -d "$OUT/src" ] || die "no Buildroot in out/buildroot/src yet (buildroot/build.sh config)"
    cd "$HERE"
    find Config.in external.mk pins.mk package patches configs -type f -exec \
        python3 "$OUT/src/utils/check-package" -b {} +
    exit
fi
[ "$(id -u)" -ne 0 ] || die "run as your normal user, not root"
for tool in git gcc g++ make cpio unzip rsync bc file wget perl python3 patch; do
    command -v $tool >/dev/null || die "needs $tool"
done

if [ "${1:-}" = contents ]; then
    exec python3 -I - "$OUT/rootfs.tar" <<'EOF'
import hashlib, sys, tarfile
with tarfile.open(sys.argv[1]) as t:
    for m in sorted(t, key=lambda m: m.name):
        if m.name == "./etc/applereplay-release":
            continue
        what = hashlib.sha256(t.extractfile(m).read()).hexdigest() if m.isreg() else m.linkname
        print(m.name, m.type.decode(), oct(m.mode), m.uid, m.gid, what)
EOF
fi

mkdir -p "$OUT/dl"
if [ "$(git -C "$OUT/src" rev-parse HEAD 2>/dev/null)" != $BUILDROOT_REF ]; then
    [ ! -e "$OUT/src" ] || die "$OUT/src isn't Buildroot $BUILDROOT_TAG: move it away"
    git -c advice.detachedHead=false clone -q --depth 1 -b $BUILDROOT_TAG $BUILDROOT_REPO "$OUT/src"
    [ "$(git -C "$OUT/src" rev-parse HEAD)" = $BUILDROOT_REF ] ||
        die "tag $BUILDROOT_TAG isn't the pinned commit $BUILDROOT_REF"
fi

# pins.mk is for versions newer than Buildroot's: once it has caught up, a pin
# would only hold the package back.
sed -n 's/^override \([A-Z0-9_]*\) = \(.*\)$/\1 \2/p' "$HERE/pins.mk" | while read -r var pin; do
    own=$(find "$OUT/src/package" -name '*.mk' -exec sed -n "s/^$var = //p" {} +)
    [ -n "$own" ] || die "pins.mk: Buildroot has no $var"
    [ "$own" != "$pin" ] && [ "$(printf '%s\n' "$own" "$pin" | sort -V | tail -n 1)" = "$pin" ] ||
        die "pins.mk: Buildroot $BUILDROOT_TAG has $var $own, so the pin to $pin can go"
done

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
linapple_patches=$("$REPO/env/linapple-src" describe | grep '^LINAPPLE_PATCHES=') || die "can't list patches/"
export APPLEREPLAY_RELEASE=$OUT/release
{
    echo "APPLEREPLAY_SYSTEM=buildroot-$BUILDROOT_TAG"
    echo "APPLEREPLAY_COMMIT=$commit"
    echo "APPLEREPLAY_TREE=$tree"
    echo "APPLEREPLAY_BUILT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "LINAPPLE_REF=$("$HERE/linapple-pin")"
    echo "$linapple_patches"
} > "$APPLEREPLAY_RELEASE"

br applereplay_defconfig >/dev/null
if [ -n "${BUILDROOT_EXTRA_CONFIG:-}" ]; then
    cat "$BUILDROOT_EXTRA_CONFIG" >> "$OUT/output/.config"
    br olddefconfig >/dev/null
fi
# A line the defconfig asks for and Kconfig dropped (a renamed option, a missing
# dependency) would otherwise go unnoticed.
"$HERE/check-config" "$HERE/configs/applereplay_defconfig" "$OUT/output/.config"

case ${1:-all} in
config) exit 0 ;;
make) shift; br "$@"; exit ;;
all) ;;
*) die "unknown command $1" ;;
esac

# The packages in the image, for the image itself (post-build.sh) and for
# buildroot/packages: Buildroot's own description of them, which vuln-check
# turns into the list the CVEs are matched against, and "name version" lines.
br -s show-info > "$OUT/show-info.json"
python3 -I -c '
import json, sys
for name, p in sorted(json.load(sys.stdin).items()):
    if p.get("type") == "target" and not p.get("virtual"):
        print(name, p.get("version") or "-")
' < "$OUT/show-info.json" > "$OUT/packages"
grep -q '^linux ' "$OUT/packages" || die "no kernel in Buildroot's show-info"
export APPLEREPLAY_PACKAGES=$OUT/packages APPLEREPLAY_SHOW_INFO=$OUT/show-info.json

# Buildroot leaves an earlier version's files behind when a pin moves: the old
# kernel's modules would go into the image, and its build directory would be
# the one read below.
kernel=$(sed -n 's/^linux //p' "$OUT/packages") busybox=$(sed -n 's/^busybox //p' "$OUT/packages")
for d in "$OUT"/output/build/linux-[0-9]* "$OUT"/output/build/busybox-[0-9]* "$OUT"/output/target/usr/lib/modules/*; do
    case ${d##*/} in
    "linux-$kernel" | "busybox-$busybox" | "$kernel"-*) ;;
    *) [ ! -d "$d" ] || { echo "Removing an earlier version's ${d#"$OUT"/}"; rm -rf "$d"; } ;;
    esac
done
# Nor does it notice a change to patches/, which aren't part of the package's
# version: linapple would stay as it was built. .patches says what went in.
for d in "$OUT"/output/build/linapple-*; do
    [ -d "$d" ] && [ "$(cat "$d/.patches" 2>/dev/null)" != "$linapple_patches" ] || continue
    echo "Rebuilding linapple with patches/ as they are now"
    rm -rf "$d"
done

br
echo "$linapple_patches" > "$OUT/output/build/linapple-$("$HERE/linapple-pin")/.patches"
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
