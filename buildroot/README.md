# applereplay on Buildroot (experimental)

A second way to build the Apple TV's system: not Debian 12 packages, but a small
system compiled from source by [Buildroot](https://buildroot.org) 2026.11. It
is a proof of concept for the time after Debian 12 (see "Kernel after bookworm"
in [docs/NOTES.md](../docs/NOTES.md)); the Debian image in the repository's root
is the one to use. **It has booted on an Apple TV once (2026-12-18), from a
slow stick; see "On the Apple TV" below.**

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

## On the Apple TV

First boot, 2026-12-18, from a Kingston DataTraveler 3.0 (31 GB) through the
usual powered hub, Ethernet connected, no Wi-Fi network set:

- **It works.** boot.efi hands over to the 6.18 kernel; no failed services;
  Ethernet by DHCP and applereplay.local; the picture on the firmware's
  1280x720 framebuffer with the write-combining MTRR, linapple at 980x672
  (factor 1.75); HDMI sound; the pad as the joystick; the Apple Remote; Caps
  Lock on at startup. Judged at the TV: picture, sound, pad, remote, Caps Lock
  all fine. 40 of 238 MB of memory in use, 170 MB of the root partition.
- **The firmware's part shrinks as hoped.** Timed from a phone video at 10
  frames a second: boot.efi's logo for 11.6 s (29.1 s with the Debian image's
  11.7 MB `mach_kernel`), and Total Replay's menu 49.4 s after the logo
  appeared (56.2 s for Debian's 1.0.0). The logo stays on screen while the
  kernel starts, without Debian's 5 s of black.
- **Linux's part was slower, and so was the stick.** From the kernel's start
  to the menu took about 38 s, against about 27 s on Debian: `systemd-analyze`
  gave 3.7 s for the kernel but 30.8 s for userspace, most of it waiting on
  the disk (the root partition's device 17.4 s, the journal flush 11.6 s,
  the root's remount 3.6 s). Writes to this stick averaged 208 ms
  (/proc/diskstats), where the USB 3.0 stick Debian is measured on averages
  about 6 ms.
- **Freezes.** `sudo fps -s 60`, twice: the median second 60 fps, but the
  picture stopped for 2 to 5 seconds at a time (0 to 1 frames a second) with
  the CPU 75% idle, at or near bursts of writes that took about 6 s each
  (Total Replay writes to its disk even in attract mode). Most likely the
  stick (Debian on a slow stick, see docs/NOTES.md, also crawled), but
  unproven until this image runs from a fast stick.

## Not there yet

- A fair comparison with Debian: the boot time and the freezes again, from a
  fast stick; and Wi-Fi.
- The boot picture's bar doesn't fill up; it lights when the address is known.
- `tools/update-box` knows Debian packages and can't update this system yet.
- A weekly vulnerability check. Buildroot's `make pkg-stats`, which
  lists the known CVEs of each package, can take debsecan's place.
- linapple-sdl1, `linux-perf` and the other debugging tools.
