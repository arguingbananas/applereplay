# buildroot/vuln-check on made-up data, with no downloads: what it counts as
# something to act on (a newer 6.18 release with fixes for what this kernel
# builds, a newer Buildroot point release, a package CVE nothing explains),
# what only for information (kernel CVEs no 6.18 release fixes), and what it
# leaves out (host tools, Buildroot's own patched list, buildroot/cve-ignore,
# kernel files not built, fixes the kernel already has). Also that the real
# buildroot/cve-ignore and kernel-sources.txt can be read.
V=$PROJECT/buildroot/vuln-check
T=$SCRATCH/buildroot-vuln
rm -rf "$T" && mkdir -p "$T/kv/cve/published/2026"
cd "$T" || exit 1

cat > sbom.json <<'EOF'
{"components": [
 {"bom-ref": "linux", "name": "linux", "version": "6.18.10"},
 {"bom-ref": "foo", "name": "foo", "version": "1.0"},
 {"bom-ref": "host-bar", "name": "bar", "version": "2.0", "scope": "excluded"}],
 "vulnerabilities": [
 {"id": "CVE-2026-1001", "description": "foo overflows", "ratings": [{"severity": "high"}],
  "analysis": {"state": "exploitable"}, "affects": [{"ref": "foo"}]},
 {"id": "CVE-2026-1002", "description": "a host tool's bug", "analysis": {"state": "exploitable"}, "affects": [{"ref": "host-bar"}]},
 {"id": "CVE-2026-1003", "description": "patched by Buildroot", "analysis": {"state": "resolved_with_pedigree"}, "affects": [{"ref": "foo"}]},
 {"id": "CVE-2026-1004", "description": "explained in the ignore file", "analysis": {"state": "exploitable"}, "affects": [{"ref": "foo"}]}]}
EOF
printf 'CVE-2026-1004 foo the code isn'"'"'t built\nCVE-2026-9999 foo a line nothing matches any more\n' > ignore
printf 'drivers/net/wireless/broadcom/b43/main.c\ninclude/linux/sched.h\nkernel/fork.c\n' > sources

# A kernel CVE record: default affected from 6.1, fixed in the 6.12 series at
# 6.12.40 (which says nothing about 6.18), in the 6.18 series at $2 (none: not
# fixed there), and in mainline 7.3; touching file $3.
record() {
    fix618=
    [ "$2" = none ] || fix618="{\"version\": \"$2\", \"lessThanOrEqual\": \"6.18.*\", \"status\": \"unaffected\", \"versionType\": \"semver\"},"
    cat > "kv/cve/published/2026/$1.json" <<EOF
{"containers": {"cna": {"descriptions": [{"value": "In the Linux kernel, the following vulnerability has been resolved:\n\n$4\n\nMore."}],
 "affected": [{"defaultStatus": "affected", "programFiles": ["$3"], "versions": [
  {"version": "6.1", "status": "affected"},
  {"version": "0", "lessThan": "6.1", "status": "unaffected", "versionType": "semver"},
  {"version": "6.12.40", "lessThanOrEqual": "6.12.*", "status": "unaffected", "versionType": "semver"},
  $fix618
  {"version": "7.3", "lessThanOrEqual": "*", "status": "unaffected", "versionType": "original_commit_for_fix"}]}]}}}
EOF
}
record CVE-2026-2001 6.18.12 kernel/fork.c "fork: fixed in 6.18.12"
record CVE-2026-2002 6.18.12 drivers/gpu/drm/amd/x.c "amd: not built here"
record CVE-2026-2003 none include/linux/sched.h "sched: no 6.18 fix yet"
record CVE-2026-2004 6.18.5 kernel/fork.c "fork: fixed long before 6.18.10"
# Only the original fix in mainline: affected only from 7.0, so not 6.18.
cat > kv/cve/published/2026/CVE-2026-2005.json <<'EOF'
{"containers": {"cna": {"descriptions": [{"value": "new in 7.0"}], "affected": [{"defaultStatus": "affected",
 "programFiles": ["kernel/fork.c"], "versions": [{"version": "0", "lessThan": "7.0", "status": "unaffected", "versionType": "semver"}]}]}}}
EOF
# As the newer records are written: one part gives every range from 0, one the
# fixed release of each series. Fixed in 6.18.5 (2006: not ours any more) and
# in 6.18.12 (2007: ours until then).
for c in 2006:6.18.5 2007:6.18.12; do
    cat > "kv/cve/published/2026/CVE-2026-${c%%:*}.json" <<EOF
{"containers": {"cna": {"descriptions": [{"value": "ranges from 0"}], "affected": [
 {"defaultStatus": "unaffected", "programFiles": ["kernel/fork.c"], "versions": [
  {"version": "0", "lessThan": "${c#*:}", "status": "affected", "versionType": "semver"},
  {"version": "0", "lessThan": "7.0.4", "status": "affected", "versionType": "semver"}]},
 {"defaultStatus": "affected", "programFiles": ["kernel/fork.c"], "versions": [
  {"version": "${c#*:}", "lessThanOrEqual": "6.18.*", "status": "unaffected", "versionType": "semver"},
  {"version": "7.0.4", "lessThanOrEqual": "7.0.*", "status": "unaffected", "versionType": "semver"}]}]}}}
EOF
done
echo '{"releases": [{"moniker": "longterm", "version": "6.18.12", "iseol": false}]}' > releases-new.json
echo '{"releases": [{"moniker": "longterm", "version": "6.18.10", "iseol": false}]}' > releases-same.json
printf '2026.11\n2026.11.1\n2026.08.3\n' > tags-new
printf '2026.11\n2026.08.3\n' > tags-same

vc() { "$V" --sbom sbom.json --kernel-vulns kv --ignore ignore --kernel-sources sources "$@"; }
vc --kernel-releases releases-new.json --buildroot-tags tags-new > report-new.md
echo $? > status-new
check "with a newer kernel and Buildroot out, it says to act (exit 1)" sh -c '[ "$(cat status-new)" = 1 ]'
check "the newer 6.18 release, with the fix it brings for a file this kernel builds" sh -c '
    grep -q "Kernel 6.18.12 is out" report-new.md && grep -q "CVE-2026-2001 (6.18.12)" report-new.md'
check "kernel CVEs in files not built, already fixed, or newer than 6.18 are left out" sh -c '
    ! grep -E "CVE-2026-200[2456]" report-new.md'
check "a record with ranges from 0 counts until its 6.18 release" grep -q "CVE-2026-2007 (6.18.12)" report-new.md
check "a kernel CVE no 6.18 release fixes is listed for information, through a header" sh -c '
    sed -n "/For information/,\$p" report-new.md | grep -q "CVE-2026-2003"'
check "the newer Buildroot point release" grep -q "Buildroot 2026.11.1 is out" report-new.md
check "a package CVE nothing explains, with its severity" grep -q "CVE-2026-1001\*\* in foo 1.0 (high)" report-new.md
check "host tools, Buildroot's patched list and buildroot/cve-ignore are left out" sh -c '
    ! sed -n "/To act on/,/For information/p" report-new.md | grep -E "CVE-2026-100[234]"'
check "an ignore line that matches nothing is pointed out" grep -q "CVE-2026-9999 foo" report-new.md

printf '{"components": [{"bom-ref": "linux", "name": "linux", "version": "6.18.10"}]}\n' > sbom-clean.json
"$V" --sbom sbom-clean.json --kernel-vulns kv --ignore ignore --kernel-sources sources \
    --kernel-releases releases-same.json --buildroot-tags tags-same > report-same.md
echo $? > status-same
check "nothing newer and no package CVE: nothing to act on (exit 0)" sh -c '
    [ "$(cat status-same)" = 0 ] && grep -qx "Nothing." report-same.md'
echo '{"releases": [{"moniker": "longterm", "version": "6.18.10", "iseol": true}]}' > releases-eol.json
check "a 6.18 series past its end is something to act on" sh -c '
    "$1" --sbom sbom-clean.json --kernel-vulns kv --ignore ignore --kernel-sources sources \
        --kernel-releases releases-eol.json --buildroot-tags tags-same > report-eol.md
    [ $? = 1 ] && grep -q "no longer maintained" report-eol.md' sh "$V"

echo 'CVE-2026-1 foo' > ignore-bad
check "a malformed ignore line stops the check (exit 2), not a quiet pass" sh -c '
    vc_status=0
    "$1" --sbom sbom.json --kernel-vulns kv --ignore ignore-bad --kernel-sources sources \
        --kernel-releases releases-new.json --buildroot-tags tags-new > /dev/null 2>&1 || vc_status=$?
    [ "$vc_status" = 2 ]' sh "$V"

check "buildroot/cve-ignore: every line is CVE-ID PACKAGE REASON" sh -c '
    grep -v "^#" "$1" | grep . | while read -r id pkg reason; do
        echo "$id" | grep -qE "^CVE-[0-9]{4}-[0-9]+$" && [ -n "$pkg" ] && [ -n "$reason" ] || { echo "$id $pkg"; exit 1; }
    done' sh "$PROJECT/buildroot/cve-ignore"
check "buildroot/kernel-sources.txt: sorted kernel paths, .c files and headers among them" sh -c '
    LC_ALL=C sort -c "$1" && grep -q "^kernel/fork.c$" "$1" && grep -q "^include/linux/sched.h$" "$1" &&
    ! grep -vE "^[A-Za-z0-9_./+-]+\.[chS]$" "$1"' sh "$PROJECT/buildroot/kernel-sources.txt"
check "buildroot/packages: name and version lines, sorted, with the kernel the configuration names" sh -c '
    ! grep -vE "^[A-Za-z0-9_.+-]+ [^ ]+$" "$1/packages" && cut -d" " -f1 "$1/packages" | LC_ALL=C sort -c &&
    k=$(sed -n "s/^BR2_LINUX_KERNEL_CUSTOM_VERSION_VALUE=\"\(.*\)\"/\1/p" "$1/configs/applereplay_defconfig") &&
    grep -qx "linux $k" "$1/packages"' sh "$PROJECT/buildroot"

# --image: a system's own list. cve-ignore's reasons are about the recorded
# versions: foo 1.0 is the recorded one, so 1004 stays explained; on a system
# with foo 0.9 it must be reported. The Buildroot release is the image's.
mkdir -p img
echo 'APPLEREPLAY_SYSTEM=buildroot-2026.08' > img/applereplay-release
echo 'foo 1.0' > packages
image() {
    echo "{\"foo\": {\"version\": \"$1\"}, \"linux\": {\"version\": \"6.18.10\"}}" | gzip > img/show-info.json.gz
    vc --image img --packages packages --kernel-releases releases-same.json --buildroot-tags tags-new > "report-img-$1.md"
}
image 1.0
image 0.9
check "--image: cve-ignore counts only for the versions it was written about" sh -c '
    ! grep -q "CVE-2026-1004\*\*" report-img-1.0.md && grep -q "CVE-2026-1004\*\*" report-img-0.9.md'
check "--image: the newer point release is judged from that system's own Buildroot release" sh -c '
    grep -q "Buildroot 2026.08.3 is out\*\* (the image is built from 2026.08)" report-img-1.0.md'

# An image may have been built on another machine: its list names our packages'
# .hash files by their path there. Buildroot's real SBOM script, when a build
# left it here, must get through such a list; without it, only ours is checked.
G=$PROJECT/out/buildroot/src/utils/generate-cyclonedx
check "--image: a list from another build machine, naming files that aren't here" env PYTHONDONTWRITEBYTECODE=1 python3 -c '
import importlib.machinery, importlib.util, json, os, subprocess, sys
loader = importlib.machinery.SourceFileLoader("vc", sys.argv[1])
vc = importlib.util.module_from_spec(importlib.util.spec_from_loader("vc", loader))
loader.exec_module(vc)
foo = {"type": "target", "name": "foo", "virtual": False, "version": "1.0", "licenses": "MIT",
       "downloads": [{"source": "foo-1.0.tar.gz", "uris": ["https+https://example.org"]}],
       "hashes": ["/nowhere/foo.hash"], "patches": [], "dependencies": [], "reverse_dependencies": []}
info = vc.without_hashes(json.dumps({"foo": foo}).encode())
assert b"/nowhere" not in info and json.loads(info)["foo"]["version"] == "1.0"
if os.path.exists(sys.argv[2]):
    out = subprocess.run([sys.executable, sys.argv[2]], input=info, stdout=subprocess.PIPE, check=True).stdout
    assert [c["version"] for c in json.loads(out)["components"] if c["name"] == "foo"] == ["1.0"]
' "$V" "$G"
