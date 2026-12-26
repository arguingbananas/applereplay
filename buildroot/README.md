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
what changed (`buildroot/build.sh make linux-reconfigure`, then again without arguments, after
editing `linux.config`).

Try it in QEMU, with throwaway keys, then run its tests:

```sh
env/get-qemu.sh             # QEMU into out/qemu, once
buildroot/mkimage.sh test
buildroot/qemu.sh
TEST_QEMU=1 tests/run buildroot
```

Write it to a **spare** stick (4 GB or more):

```sh
sudo bmaptool copy out/buildroot/applereplay.img /dev/sdX && sudo sgdisk -e /dev/sdX
```

## Updates

Like a motherboard with a backup BIOS, the stick holds two systems and boots
one; an update goes into the other, and the one that ran before stays as it
was, to go back to.

| Partition | What it holds |
|---|---|
| 1 `boot` (511 MB, FAT) | boot.efi, `mach_kernel` and the boot flags, which name the system to boot |
| 2 `applereplay-a` (1 GB) | a system: everything but what changes while it runs; read-only |
| 3 `applereplay-b` (1 GB) | the other system (empty on a new stick) |
| 4 `applereplay-data` (512 MB) | `/var`: Total Replay's saves, apple's home, the Wi-Fi network set over SSH, the journal, systemd's state |

```sh
buildroot/build.sh && buildroot/mkimage.sh
tools/update-box system --check     # which system the box runs, against out/buildroot's
tools/update-box system             # write it to the other partition, boot it
tools/update-box system --rollback  # boot the previous system again
```

- **What an update does.** It sends `out/buildroot/applereplay-system.ext4.gz`
  (66 MB) to the partition the box isn't running, reads it back from the
  stick (caches dropped) and compares its SHA-256, then puts the
  `mach_kernel` made with it and boot flags naming that partition in place,
  with the same pair swap as the Debian image's `tools/update-box kernel`: the
  running system's pair is kept as `.prev`. Then it reboots and checks that
  the box came back on the new partition, read-only, with linapple running.
  A record on the data partition (`/var/lib/applereplay/system-a`, `-b`) says
  which partition holds a complete system: it is deleted before a partition
  is written and made again once it reads back right and its boot files are
  in place, so a rollback never boots a half-written one.
- **When it goes wrong.** A failed write or check changes nothing the box
  boots. An update cut off while the boot files were being swapped (a lost
  connection, a power cut) is judged by what the boot partition holds, not by
  the error alone: don't reboot, and run the same command again (or
  `--rollback`), which first puts the running system's boot files back. A
  rollback cut off the same way is finished by running `--rollback` again.
  A box that doesn't come back from the new system needs its stick in
  the build host: `tools/boot-recover /dev/sdX` puts the `.prev` pair back, so
  it boots the previous system. The data partition is shared, so the saves are
  there either way. (boot.efi reads one `mach_kernel` and has no way to try
  one and fall back by itself.) A power cut in the instant between the two
  boot files' renames can boot a kernel on the other system, which has no
  modules for it when their versions differ: no picture or sound to count on,
  but the drivers for Ethernet and the boot partition are built into the kernel,
  so with the cable in it still answers SSH, and `--rollback` puts it right.
- **Read-only.** The kernel mounts the system read-only and nothing remounts
  it, so a power pull can't damage it; only the data partition is ever
  written, and it is checked (e2fsck) at each boot. Buildroot keeps the
  packages' `/var` in `/usr/share/factory/var` and copies what `/var` lacks at
  boot, so a new system brings new directories but never overwrites a save;
  the first boot of a new stick fills the empty data partition that way,
  Total Replay included. `/home`, `/etc/wpa_supplicant` and
  `/etc/resolv.conf` are links into `/var` and `/run`; the login key is read
  from `/etc/ssh/authorized_keys`, so it comes with each system; systemd's
  machine ID is made once (`out/buildroot/machine-id`), so the journal stays
  one machine's across updates.
- **Tried in QEMU** (`TEST_QEMU=1 tests/run buildroot`): a box on system A
  updated to B (written and read back in 36 s, the whole update a minute),
  rolled back to A, a second rollback refused, and an update from a damaged
  download refused with A still running.
- **On the Apple TV** (2026-12-19, the USB 3.0 stick rewritten with this
  layout, Ethernet connected): the first boot filled the data partition
  (systemd 23.6 s, no failed services, 60 fps). An update from A to B took
  3 min 54 s: 166 s to write the system and read it back over Ethernet (the
  single core unpacking it, the stick at USB 2.0 speed), then the reboot; B
  came up read-only with the Wi-Fi network and Total Replay's saves from the
  data partition, 60 fps, and from boot.efi's logo to Total Replay's menu
  34.4 s (from a phone video; 33.5 s before the new layout). A rollback to A
  took a minute. Then the power cord was pulled while an update wrote B:
  update-box said the write failed and that the box still boots A; it booted
  A, the data partition's check found it clean, the saves were intact, and B
  no longer counted as a system (`--check` said so, and a rollback to it was
  refused). A rewritten
  stick still starts with Total Replay's own disk: keep a copy of the box's
  disk first, and put it back with `tools/update-box totalreplay` (next).
- **Total Replay has its own updates.** A new system never touches the disk
  with the saves, so a newer Total Replay goes on with
  `tools/update-box totalreplay [--check|--rollback]`, as on the Debian image.
  The previous disk and a record of the release (`/var/lib/applereplay/totalreplay`)
  are kept on the data partition. `TOTALREPLAY_HDV=FILE` puts back a disk saved
  from a box, saves and all.
  Tried on the Apple TV (2026-12-20; the box on 6.1, the newest release, so
  moved to 6.0.1 and back): `--check` listed both of its saves (cheat mode on,
  a level of Sand) as carried; the update took 31 s, linapple back a second
  after the new disk was in, and the saves were on the new disk; `--rollback`
  took 10 s and put the box's disk back byte for byte, and since the box had
  no record of its release before, it removed the one the update had written.

## Vulnerabilities

Debian's tools (debsecan, the security tracker) don't apply here, so
`buildroot/vuln-check` does their job from public data, with no build:

```sh
buildroot/vuln-check > report.md    # exit 0: nothing to act on; 1: something; 2: it failed
```

It needs what `build.sh` needs (to configure Buildroot, not to build), and
python3-setuptools on Python 3.12 or newer: Buildroot's cve-check imports
distutils.

- **Packages:** Buildroot's own check (`make show-info`, `utils/generate-cyclonedx`,
  `support/scripts/cve-check`) matches each package's version against the NVD
  (a mirror on GitHub, about 4 GB the first time, kept in `out/buildroot/vuln`).
  Host tools and the CVEs Buildroot marks as patched are left out, and so is
  what [`cve-ignore`](cve-ignore) explains, one line and a reason each: the
  NVD's version ranges are often wrong or open-ended, and some CVEs are in code
  not built here. Anything else is reported.
- **Packages, what the NVD hasn't analysed:** nearly 100,000 published CVEs have
  no products or versions from the NVD, most marked "Deferred" (it doesn't plan
  to add them), so Buildroot's check can't match them. The same files hold what
  each CVE's reporter wrote, which nearly always names the product and usually
  the versions; `vuln-check` matches those itself. Where they aren't in a form a
  program can read, Debian's security tracker decides (about 100 MB each run).
- **The kernel:** the kernel CVE team's own records (vulns.git, about 700 MB),
  which say for each CVE which stable releases fix it and which files it
  touches. Only CVEs touching what this kernel compiles count: the files and
  every header they include, from the build (`kernel-sources.txt`, written by
  `build.sh`; keep it with `buildroot/vuln-check --record`). A newer 6.18
  release with such fixes is reported; CVEs no 6.18 release has fixed yet are
  listed for information.
- **Buildroot:** a newer point release of the pinned version.

**What a running box lacks:** each system carries the list of what is in it
(`/usr/share/applereplay`), so `tools/update-box packages --check` fetches that
list and checks it the same way, against the box's own versions rather than the
repository's. `cve-ignore`'s reasons are about the recorded versions, so they
count only for a package the box has at that version. The recorded list is
[`packages`](packages): after changing the packages or the kernel, run
`buildroot/vuln-check --record` and commit it with `kernel-sources.txt`
(`tests/run buildroot` fails until that is done).

A GitHub workflow (`.github/workflows/buildroot-vulnerabilities.yml`) runs it
every Monday and keeps an issue, "Fixes the Buildroot image lacks", open while
there is something to act on; on a pull request that touches `buildroot/` it only
reports. GitHub runs the weekly check only once the workflow is on `main`. The first run, 2026-12-18 (kernel 6.18.68,
Buildroot 2026.11, both the newest): nothing to act on; 16 package CVEs
explained in `cve-ignore` (5 already fixed in the versions built, 6 in code not
built or not used, 5 low: a local denial of service in avahi and BusyBox crashes
on crafted scripts); 42 kernel CVEs that no 6.18 release fixes yet, about 20 of
them in BPF. (It said 45 then: three were already fixed in 6.18.68, in records
written in a way the check misread until 2026-12-19.)

That "nothing" was wrong: until 2026-12-20 the check didn't read the reporters'
own sections, and missed everything the NVD hadn't analysed. With them
read, and three X.Org packages moved ahead of Buildroot's versions (`pins.mk`),
no package has anything to act on (2026-12-20).

## On GitHub

`.github/workflows/buildroot-build.yml` compiles the whole system from its pins
every Wednesday and for changes that reach it, then boots and updates it in
QEMU (`TEST_QEMU=1 tests/run buildroot`). It has neither Apple's boot.efi nor
Total Replay, so `buildroot/mkimage.sh standin` puts empty files in their place:
the emulator starts on an empty disk. What it can't show is the Apple TV itself.
The image isn't uploaded, since it holds the Wi-Fi card's firmware; the run's
summary gives hashes instead. `buildroot/build.sh contents` lists a build's
files without the release file, whose build time always differs, so two machines'
builds of a commit can be compared.

Compared 2026-12-19: a build from nothing in an Ubuntu 24.04 container on two
cores (four threads), 2 h 5 min, against the usual one on 28 threads of Ubuntu
26.04 in another directory. The kernel and linapple came out byte for byte the
same, as did 4,420 of 4,556 files. Of the 134 that differed, 128 programs and
libraries had the same code and data, and differed only where Buildroot had
blanked out the build directory's path, which is as long as that path; sshd
(three programs) names the build machine's xauth, which nothing here uses; SDL2
has a source path in a message; and two are descriptions (the package list
says whether ccache was used). One file was there in only one of them, a
dhcpcd hook for an NTP daemon the box doesn't have: it is now always left out.

`buildroot/build.sh lint` is Buildroot's own style check of our packages
(`tests/run buildroot` runs it when `env/root` has python3-magic and
python3-flake8).

## How it is put together

| File | What it does |
|---|---|
| `build.sh` | fetches Buildroot at a pinned commit, builds, checks that every option asked for took effect |
| `configs/applereplay_defconfig` | the packages and the toolchain |
| `board/appletv1/linux.config` | the kernel, every choice explained |
| `board/appletv1/post-build.sh` | takes the shared files from `../overlay`, `../tools` and `../logo` |
| `overlay/` | only what differs from the Debian image |
| `pins.mk`, `patches/` | versions ahead of Buildroot's, for fixes it doesn't have yet, and their checksums; `build.sh` stops when a pin is no longer needed |
| `package/` | linapple (at `../build.sh`'s pin), `hda-verb` and the Wi-Fi card's firmware |
| `mkimage.sh` | adds the private parts and makes the stick's image (see Updates) and the system image `tools/update-box system` sends |
| `qemu.sh` | boots the test image |
| `vuln-check`, `cve-ignore`, `packages`, `kernel-sources.txt` | what has been fixed that the image lacks (see Vulnerabilities) |

What was proven at the TV on Debian is used unchanged: X on the firmware's
framebuffer without a mode change, the write-combining and HDMI sound services,
the session script, the screen factor, the Apple Remote's keys, the firewall's
rules, `wifi.txt`, sshd's settings. What differs:

- The kiosk is a systemd service, not a login on tty1. X runs as root; the session
  inside it runs as `apple` and can't gain privileges, not even with sudo.
- The boot picture is drawn by BusyBox's `fbsplash`, not Plymouth. Its bar
  fills the same way, by the clock: in the time the last boot took (kept in
  `/var/lib/applereplay/splash-time`; 10 s on a first boot), the last block when
  the address is known.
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
- **Wi-Fi** (the same day, from the USB 3.0 stick). The 6.18 kernel's b43
  drives the built-in BCM4321 with the same firmware as Debian (784.2); a scan
  heard 11 networks. `tools/update-box wifi` and `wifi --check` work unchanged
  (the `ifup` here starts wpa_supplicant): it joined a WPA2 network on 2.4 GHz
  channel 1 at -42 dBm in about a second, and dhcpcd had an address 9 s
  later, its route behind Ethernet's. With both connected, replies to the
  Wi-Fi address still leave through Ethernet (its route comes first), so Wi-Fi
  was measured with the cable out: pulled during attract mode, dhcpcd dropped
  Ethernet's routes at once and the Wi-Fi address and applereplay.local kept
  answering; 16 MB from the box in 9.4 s (1.7 MB/s; Debian measured 0.6 MB/s on
  2026-12-03, same channel, another day); `sudo fps -s 40` during it, median
  60, lowest 59, 65% idle; no b43 errors. A reboot without the cable (filmed):
  Wi-Fi joined 19.5 s after the kernel started and had its address at 25.0 s,
  the splash showed it, `systemd-analyze` 28.3 s, no failed services, Total
  Replay's menu 46.6 s after the TV's signal, 10 s later than with the cable
  (the splash waits for the address; Debian's cable-less boot took about 82 s
  from power-on). The cable back in: Ethernet's address 6 s later, its route
  first again.
- **Kernel 6.18.70 and the pinned X.Org packages** (2026-12-20, the same stick,
  updated in place from B to A in 3 min 46 s). Judged at the TV: picture,
  sound, pad, remote and Caps Lock all fine, and most of a game of Karateka
  without a stutter. `TEST_BOX=1 tests/run box` passed; `sudo fps -s 60` in
  attract mode: median 60, lowest 34 (two dips of 2 to 3 seconds, cause not
  looked into), 66% idle. The kernel's two hardening options are on
  (`randomize_va_space` 2, `legacy_tiocsti` 0). The splash's bar, filmed for
  the first time: it starts 0.7 s after the splash, fills evenly in about
  13 s and is full as the address appears, 3 s before the splash ends.
  boot.efi's logo to Total Replay's menu took 37.7 s, against 34.4 s filmed
  the day before: the journal was ready 2.3 s later (why isn't known) and
  DHCP took 0.8 s longer; the kernel's own part was the same
  (`systemd-analyze` 22.7 s; the four boots before it 19.4 to 21.1 s).

The same checks as for the Debian image run against a box on this system:
`TEST_BOX=1 tests/run box`. `tests/run keys` skips its part on the box, which has no
python3.

## Not there yet

- Trying a wireless controller. The pairing is the Debian image's
  (`tools/update-box pad`, the remote's centre button, or plugging the adapter
  in), but it hasn't been used with an adapter on this system yet.
- What `tests/perf.sh` (linapple's speed on fixed scenes) and screenshots need:
  python3 and ImageMagick aren't on the box. A second, larger system for the
  other partition could carry them.
- linapple-sdl1, `linux-perf` and the other debugging tools.
- A long-term Buildroot. 2026.11 gets fixes only until the next release; the
  first release of each odd year is supported for three years. Move the pin to
  2027.02 when it is out, and stay on that series.
- The Apple TV's front light: nothing here controls it, and whether Linux can
  hasn't been looked into. Optional.
