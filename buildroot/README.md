# applereplay on Buildroot (experimental)

A second way to build the Apple TV's system: not Debian 12 packages, but a small
system compiled from source by [Buildroot](https://buildroot.org) 2026.11. It
is a proof of concept for the time after Debian 12 (see "Kernel after bookworm"
in [docs/NOTES.md](../docs/NOTES.md)); the Debian image in the repository's root
is the one to use. **It has run on an Apple TV (2026-12-18), passed the
checks at the TV, and reached Total Replay 23 s sooner than the Debian image;
see "On the Apple TV" below.**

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

Tried 2026-12-18 from two sticks through the usual powered hub, Ethernet
connected, no Wi-Fi network set: the USB 3.0 stick the Debian image is measured
on (57.8 GB, "USB DISK 3.0"), and a Kingston DataTraveler 3.0 (31 GB).

- **It works.** boot.efi hands over to the 6.18 kernel; no failed services;
  Ethernet by DHCP and applereplay.local; the picture on the firmware's
  1280x720 framebuffer with the write-combining MTRR, linapple at 980x672
  (factor 1.75); HDMI sound; the pad as the joystick; the Apple Remote; Caps
  Lock on at startup; the shutdown screen at power-off. Judged at the TV:
  picture, sound, pad, remote, Caps Lock all fine. 40 of 238 MB of memory in
  use, 170 MB of the root partition.
- **The boot, from the USB 3.0 stick** (timed from phone videos at 10 frames
  a second, against the Debian 1.0.0 image on the same stick):

  | | Debian 1.0.0 | Buildroot |
  |---|---|---|
  | boot.efi's logo (the firmware reading `mach_kernel`) | 29.1 s | 11.5 s |
  | kernel start to Total Replay's menu | about 27 s | about 22 s |
  | logo to Total Replay's menu | 56.2 s | 33.5 s |
  | TV signal to Total Replay's menu | 59.3 s | 36.9 s |

  `systemd-analyze`: 18.5 s (3.8 s kernel, 14.7 s userspace). The logo stays
  on screen while the kernel starts, without Debian's 5 s of black; the splash
  shows for 12.4 s, with the address near its end.
- **Speed, from the USB 3.0 stick:** `sudo fps -s 60`, twice, in attract mode:
  the median second 60 fps both times, the lowest 59 and 49 (short dips to
  49-55 every 10 s or so in heavy attract scenes, as on Debian), the CPU
  60-68% idle.
- **The slow stick.** The Kingston's writes averaged 208 ms (/proc/diskstats;
  26 ms on the USB 3.0 stick). From it, Linux took about 38 s from the
  kernel's start to the menu (`systemd-analyze` 34.5 s, most of it waiting on
  the disk), and the picture froze for 2 to 5 seconds at a time with the CPU
  idle, at bursts of writes that took about 6 s (Total Replay writes to its
  disk even in attract mode). From the USB 3.0 stick there were no freezes,
  so they were the stick's. boot.efi's logo was 11.6 s from either stick.

## Not there yet

- Wi-Fi, untried on the Apple TV.
- The boot picture's bar doesn't fill up; it lights when the address is known
  (noticed at the TV: with the splash on screen for 12 s, a bar that fills
  would be worth having).
- `tools/update-box` knows Debian packages and can't update this system yet.
- A weekly vulnerability check. Buildroot's `make pkg-stats`, which
  lists the known CVEs of each package, can take debsecan's place.
- linapple-sdl1, `linux-perf` and the other debugging tools.
