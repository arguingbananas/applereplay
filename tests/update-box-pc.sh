# tools/update-box-pc (what the 64-bit PC starts from its EFI partition) on
# directories standing in for that partition and /boot: installs, rollbacks,
# and both cut off at every step, as by a power cut. No build, no box.
T=$SCRATCH/update-box-pc
P=$PROJECT/tools/update-box-pc
rm -rf "$T"; mkdir -p "$T/fake"
export T P

# cp, mv, rm, mkdir and rmdir that count, and at the CUT'th kill the script
# (HALF=1: after half of the copy is written). FULL=N: the N'th cp fails.
for c in cp mv rm mkdir rmdir; do
    cat > "$T/fake/$c" <<EOF
#!/bin/sh
n=\$((\$(cat "\$T/n") + 1)); echo \$n > "\$T/n"
if [ "\$n" = "\${CUT:-0}" ]; then
    if [ "$c" = cp ] && [ -n "\${HALF:-}" ]; then
        s=\$1 d=\$2; head -c \$((\$(wc -c < "\$s") / 2)) "\$s" > "\$d"
    fi
    kill -9 \$PPID; exit 1
fi
if [ "$c" = cp ] && [ -n "\${FULL:-}" ]; then
    m=\$((\$(cat "\$T/m") + 1)); echo \$m > "\$T/m"
    [ "\$m" != "\$FULL" ] || { echo "cp: no space left (test)" >&2; exit 1; }
fi
exec $(command -v $c) "\$@"
EOF
    chmod +x "$T/fake/$c"
done

# fresh: a stick as pc/mkimage.sh makes it, and a newer kernel in /boot.
fresh() {
    rm -rf "${T:?}/efi" "${T:?}/boot" "${T:?}/modules"
    mkdir -p "$T/efi/EFI/debian" "$T/boot" "$T/modules/6.12.9+x-amd64" "$T/modules/6.12.10+x-amd64"
    echo "old kernel" > "$T/efi/vmlinuz"; echo "old initrd" > "$T/efi/initrd.img"
    cp "$T/efi/vmlinuz" "$T/boot/vmlinuz-6.12.9+x-amd64"; cp "$T/efi/initrd.img" "$T/boot/initrd.img-6.12.9+x-amd64"
    echo "new kernel" > "$T/boot/vmlinuz-6.12.10+x-amd64"; echo "new initrd" > "$T/boot/initrd.img-6.12.10+x-amd64"
    sed -e 's|@KVER@|6.12.9+x-amd64|' -e 's|@KERNEL@|/vmlinuz|' -e 's|@INITRD@|/initrd.img|' -e 's|@ROOT@|the-root|' "$PROJECT/pc/grub.cfg" > "$T/efi/EFI/debian/grub.cfg"
    echo 0 > "$T/n"; echo 0 > "$T/m"
}
ub() { PATH="$T/fake:$PATH" BOOT=$T/efi MOUNT=0 KDIR=$T/boot MODULES=$T/modules ROOT=the-root sh "$P" "$@"; }
real() { BOOT=$T/efi MOUNT=0 KDIR=$T/boot MODULES=$T/modules ROOT=the-root sh "$P" "$@"; }
# boots: what GRUB would start: "old", "new", or nothing when it isn't whole.
boots() {
    g=$T/efi/EFI/debian/grub.cfg
    k=$(sed -n 's/^linux \([^ ]*\) root=PARTUUID=the-root .*/\1/p' "$g") i=$(sed -n 's/^initrd //p' "$g")
    [ -n "$k" ] && [ -n "$i" ] && [ "$(tail -n1 "$g")" = boot ] || return 0
    a=$(cat "$T/efi$k" 2>/dev/null) b=$(cat "$T/efi$i" 2>/dev/null)
    case "$a+$b" in "old kernel+old initrd") echo old ;; "new kernel+new initrd") echo new ;; esac
}
G=$PROJECT/pc/grub.cfg

installs() {
    fresh; real state > "$T/s" || return 1
    grep -q '^installed 6.12.10+x-amd64 ' "$T/s" && grep -q '^live 6.12.9+x-amd64 ' "$T/s" && grep -qx 'prev none -' "$T/s" || { cat "$T/s"; return 1; }
    [ "$(sed -n 's/^cfg //p' "$T/s")" = "$(real template "$G" | sed -n 's/^cfg //p')" ] || { echo "flags differ"; return 1; }
    ub install "$G" || return 1
    [ "$(boots)" = new ] && real state > "$T/s" && grep -q '^prev 6.12.9+x-amd64 ' "$T/s" || { find "$T/efi" -type f; cat "$T/s"; return 1; }
    [ "$(sed -n 's/^live //p' "$T/s")" = "$(sed -n 's/^installed //p' "$T/s")" ]
}
rolls_back() {
    [ "$(boots)" = new ] && ub rollback && [ "$(boots)" = old ] || return 1
    # Only what is named is left, and there is nothing more to go back to.
    [ "$(find "$T/efi" -type f | wc -l)" = 3 ] && ! real rollback 2> /dev/null
}
again_is_nothing() {
    fresh; real install "$G" > /dev/null && real install "$G" | grep -qx 'already in place' && real rollback > /dev/null && [ "$(boots)" = old ]
}
two_updates() { # the kept one is always the one before; older files go
    fresh; real install "$G" > /dev/null || return 1
    echo "third initrd" > "$T/boot/initrd.img-6.12.10+x-amd64"
    real install "$G" > /dev/null && [ "$(find "$T/efi" -name 'sys-*' | wc -l)" = 2 ] && [ ! -e "$T/efi/vmlinuz" ] || { find "$T/efi"; return 1; }
    real rollback > /dev/null && [ "$(boots)" = new ]
}
new_flags() {
    fresh; real install "$G" > /dev/null; sed 's/ quiet / quiet extra=1 /' "$G" > "$T/g2"
    real install "$T/g2" > /dev/null && grep -q ' extra=1 ' "$T/efi/EFI/debian/grub.cfg" && [ "$(boots)" = new ] &&
        real rollback > /dev/null && ! grep -q ' extra=1 ' "$T/efi/EFI/debian/grub.cfg" && [ "$(boots)" = new ]
}
# cut_anywhere COMMAND FROM TO: killed at each file operation in turn, what it
# starts is always whole, and running it again finishes.
cut_anywhere() {
    for half in '' 1; do
        n=1
        while :; do
            fresh
            if [ "$1" = rollback ]; then real install "$G" > /dev/null || return 1; fi
            set -- "$1" "$2" "$3"
            arg=; [ "$1" = rollback ] || arg=$G
            rc=0; (CUT=$n HALF=$half; export CUT HALF; ub "$1" ${arg:+"$arg"}) > "$T/log" 2>&1 || rc=$?
            now=$(boots)
            case $now in "$2" | "$3") ;; *) echo "cut at $n${half:+ (half)}: starts nothing whole"; find "$T/efi" -type f; return 1 ;; esac
            [ $rc != 0 ] || break
            if [ "$1" = install ]; then
                real install "$G" > "$T/log" 2>&1 || { echo "cut at $n: the next install failed"; cat "$T/log"; return 1; }
                [ "$(boots)" = new ] && real rollback > /dev/null 2>&1 && [ "$(boots)" = old ] || { echo "cut at $n: no way back after it"; return 1; }
            else
                real rollback > "$T/log" 2>&1 || grep -q 'nothing to roll back to' "$T/log" || { cat "$T/log"; return 1; }
                [ "$(boots)" = old ] || { echo "cut at $n: the next rollback didn't finish"; return 1; }
            fi
            n=$((n + 1))
        done
        [ $n -gt 4 ] || { echo "only $n steps?"; return 1; }
    done
}
kept_gone_bad() { # the kernel to install is there already, kept, but damaged
    fresh; real install "$G" > /dev/null; echo "third initrd" > "$T/boot/initrd.img-6.12.10+x-amd64"
    real install "$G" > /dev/null; echo "new initrd" > "$T/boot/initrd.img-6.12.10+x-amd64"
    for f in "$T"/efi/sys-*/initrd.img; do ! grep -q new "$f" || echo "nEw initrd" > "$f"; done
    real install "$G" > /dev/null && [ "$(boots)" = new ]
}
full() { # a stick with no room, at each copy
    for n in 1 2 3; do
        fresh; ! (FULL=$n; export FULL; ub install "$G") > "$T/log" 2>&1 && [ "$(boots)" = old ] && grep -q 'it boots what it did' "$T/log" &&
            [ -z "$(find "$T/efi" -name '*.new*')" ] || { echo "copy $n"; cat "$T/log"; return 1; }
    done
}
refuses() {
    fresh; rm "$T/efi/initrd.img"; ! real install "$G" 2> "$T/log" && grep -q "aren't there" "$T/log" || return 1
    fresh; rm -r "$T/modules"; mkdir "$T/modules"; ! real install "$G" 2> "$T/log" && [ "$(boots)" = old ] && grep -q 'no whole kernel' "$T/log" || return 1
    fresh; sed 's/@ROOT@/another/' "$G" > "$T/g2"; ! real install "$T/g2" 2> "$T/log" && [ "$(boots)" = old ] || return 1
}
bootnext() { # the firmware's next start is the entry it started from
    g=8be4df61-93ca-11d2-aa0d-00e098032b8c; rm -rf "$T/ev"; mkdir "$T/ev"
    printf '\006\000\000\000\032\001' > "$T/ev/BootCurrent-$g"
    EFIVARS=$T/ev sh "$P" bootnext && [ "$(od -An -tx1 "$T/ev/BootNext-$g" | tr -d ' ')" = 070000001a01 ] || return 1
    rm "$T/ev/BootCurrent-$g"; ! EFIVARS=$T/ev sh "$P" bootnext 2> /dev/null || return 1
    ! EFIVARS=$T/none sh "$P" bootnext 2> "$T/log" && grep -q "older BIOS way" "$T/log"
}
check "an install starts the newest kernel and keeps the one before" installs
check "a rollback starts the one before again, and leaves nothing else" rolls_back
check "installing what is there already changes nothing" again_is_nothing
check "after two updates, one step back is kept and older files are gone" two_updates
check "new boot flags alone go in and come back" new_flags
check "an install cut off at any step starts the old or the new, whole, and can run again" cut_anywhere install old new
check "a rollback cut off at any step, the same" cut_anywhere rollback new old
check "a kept kernel that has gone bad on the stick is written again" kept_gone_bad
check "a full stick changes nothing" full
check "it refuses a stick, kernel or flags that aren't right" refuses
check "the firmware is asked to start the same stick again, once" bootnext

# tools/update-box name: the PC's side on files standing in for its /etc, and
# the build host's side against an ssh that only notes it was called.
N=$PROJECT/tools/update-box-name
etc() { rm -rf "$T/pc"; mkdir -p "$T/pc/etc"; cp "$PROJECT/pc/overlay/etc/hostname" "$PROJECT/pc/overlay/etc/hosts" "$PROJECT/pc/overlay/etc/issue" "$T/pc/etc/"; }
give() { ROOT=$T/pc RUN=0 sh -s "$1" < "$N"; }
is_named() { # as tools/update-box overlay writes them for a PC of that name
    for f in hostname hosts issue; do
        sed "s/applereplay-pc/$1/" "$PROJECT/pc/overlay/etc/$f" | cmp - "$T/pc/etc/$f" || return 1
    done
    [ "$(find "$T/pc/etc" -type f | wc -l)" = 3 ]
}
names() {
    etc; give den-pc && is_named den-pc && give den-pc && is_named den-pc && give laptop2 && is_named laptop2 && give applereplay-pc && is_named applereplay-pc
}
name_cut() { # cut off after the second file: running it again finishes
    etc; give den-pc && cp "$PROJECT/pc/overlay/etc/hostname" "$T/pc/etc/hostname" && give den-pc && is_named den-pc
}
printf '#!/bin/sh\necho "$*" >> "%s/asked"\ncase $* in *applereplay-release*) echo TARGET=atv ;; esac\n' "$T" > "$T/ssh-pc"; chmod +x "$T/ssh-pc"
bad_names() {
    for n in '' applereplay Den den.pc 'den pc' 'x;reboot' "x'" -den den- den_pc "$(printf 'a%.0s' $(seq 64))"; do
        rm -f "$T/asked"
        ! UPDATE_BOX_SSH=$T/ssh-pc "$PROJECT/tools/update-box" name "$n" a-box 2> "$T/log" && grep -q "can't be a PC's name" "$T/log" && [ ! -e "$T/asked" ] || { echo "'$n'"; cat "$T/log"; return 1; }
    done
}
name_not_atv() {
    ! UPDATE_BOX_SSH=$T/ssh-pc "$PROJECT/tools/update-box" name den-pc a-box 2> "$T/log" && grep -q "isn't the 64-bit PC" "$T/log" && ! grep -q sudo "$T/asked"
}
check "a PC's new name goes into all three files, as an overlay update would write them, and can change again" names
check "a naming cut off halfway is finished by the next" name_cut
check "update-box name refuses what can't be a name, before asking the PC anything" bad_names
check "update-box name leaves the Apple TV alone" name_not_atv
