# applereplay on Buildroot (experimental)

A second way to build the Apple TV's system: not Debian 12 packages, but a small
system compiled from source by [Buildroot](https://buildroot.org) 2026.11. It
is a proof of concept for the time after Debian 12 (see "Kernel after bookworm"
in [docs/NOTES.md](../docs/NOTES.md)); the Debian image in the repository's root
is the one to use. **It has only been booted in QEMU, never on an Apple TV.**

What it is for:

- **A kernel with a future.** Debian's i386 kernels end with Debian 12. This is
  kernel.org's 6.18 LTS series, configured for this one machine.
- **A faster start.** The firmware reads `mach_kernel` from the stick at about
  0.42 MB/s, which is half the boot. With the stick's drivers built in there is
  no initramfs.
- **Less in it.** Only what runs: no package manager, no compiler, no driver for
  the Apple TV's internal disk, no IPv6, no logins on the console.

## Build

From the repository's root, after the steps in the main README (assets, keys
made by one `./build.sh`, the toolchain in `env/root`):

```sh
buildroot/build.sh          # out/buildroot/rootfs.tar and bzImage
buildroot/mkimage.sh        # out/buildroot/applereplay.img, with your keys
```

`build.sh` needs a compiler, git, make, cpio, unzip, rsync, bc, file, wget,
perl, python3 and patch, about 15 GB of disk, and no assets or keys, so it can
run on another machine: copy `out/buildroot/rootfs.tar` and `bzImage` back.
The first build compiles everything, the compiler included; later ones only
what changed (`buildroot/build.sh make linux-rebuild`, for example, after
editing `linux.config`).

Try it in QEMU, with throwaway keys, then run its tests:

```sh
buildroot/mkimage.sh test
buildroot/qemu.sh
TEST_QEMU=1 tests/run buildroot
```

Write it to a **spare** stick (2 GB or more):

```sh
sudo bmaptool copy out/buildroot/applereplay.img /dev/sdX && sudo sgdisk -e /dev/sdX
```

## How it is put together

| File | What it does |
|---|---|
| `build.sh` | fetches Buildroot at a pinned commit, builds, checks that every option asked for took effect |
| `configs/applereplay_defconfig` | the packages and the toolchain |
| `board/appletv1/linux.config` | the kernel, every choice explained |
| `board/appletv1/post-build.sh` | takes the shared files from `../overlay`, `../tools` and `../logo` |
| `overlay/` | only what differs from the Debian image |
| `package/` | linapple (at `../build.sh`'s pin), `hda-verb` and the Wi-Fi card's firmware |
| `mkimage.sh` | adds the private parts and makes the stick's image |
| `qemu.sh` | boots the test image |

What was proven at the TV on Debian is used unchanged: X on the firmware's
framebuffer without a mode change, the write-combining and HDMI sound services,
the session script, the screen factor, the Apple Remote's keys, the firewall's
rules, `wifi.txt`, sshd's settings. What differs:

- The kiosk is a systemd service, not a login on tty1. X runs as root; the session
  inside it runs as `apple` and can't gain privileges, not even with sudo.
- The boot picture is drawn by BusyBox's `fbsplash`, not Plymouth.
- One dhcpcd looks after both interfaces; there is no ifupdown.
- systemd starts only what `10-applereplay.preset` names.

## Not there yet

- Anything on the Apple TV itself: boot.efi's hand-over to this kernel, the
  screen, sound, Wi-Fi, the remote, 60 fps.
- The boot picture's bar doesn't fill up; it lights when the address is known.
- `tools/update-box` knows Debian packages and can't update this system yet.
- A weekly vulnerability check. Buildroot's `make pkg-stats`, which
  lists the known CVEs of each package, can take debsecan's place.
- linapple-sdl1, `linux-perf` and the other debugging tools.
