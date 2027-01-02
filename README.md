# applereplay

![applereplay's boot logo: pixel art in Apple II colours](logo/BootLogo.png)

What if a 2007 Apple TV could play the Apple II games of the 1980s, with tools
from 2026?

applereplay turns an original Apple TV (first generation, model A1218) into an
Apple II games console. It boots Debian from a USB stick straight into
[linapple](https://github.com/linappleii/linapple), an Apple II emulator,
running [Total Replay](https://github.com/a2-4am/4cade), a collection of
hundreds of Apple II games behind one menu. Plug in a USB keyboard and play,
at full speed, with correct colours and stereo sound over HDMI.

applereplay is an independent hobby project. It is not affiliated with,
sponsored or endorsed by Apple Inc., Microsoft or anyone else whose products
it names. Apple, Apple TV, Apple II, AirPort and Apple Remote are trademarks
of Apple Inc.; Xbox and Xbox 360 are trademarks of Microsoft; HDMI is a
trademark of HDMI Licensing Administrator, Inc.; other names belong to their
owners. They are used here only to say what the project runs on and works
with.

> [!NOTE]
> **Made with AI.** This project was built with
> [Claude Code](https://claude.com/claude-code), Anthropic's AI coding
> assistant (Claude), working under my direction: the build scripts, patches,
> tools, tests and documentation. I directed the work, ran the steps that need
> root, and did what only a person at the TV can: judged the picture and the
> sound, filmed the boots, played the games and pulled the plug for the power
> tests. Commits Claude wrote or co-wrote name it in a `Co-Authored-By`
> trailer.

The build is rootless and runs on an ordinary Linux PC. Only writing the USB
stick needs root.

Nothing is installed on the Apple TV itself: everything lives on the stick,
and the Apple TV's internal hard disk, with Apple's own software on it, is
left untouched (never written, not even mounted). Take the stick out and
the Apple TV starts its own software as before. Once, the first time this
was tried, it came up in Apple TV Recovery instead; choosing Restart there
started it normally, and it hasn't happened again.

## What you need

- An original Apple TV: the first generation, **model A1218**, sold from 2007
  (the model number is on the underside). It is the silver one, about 8 inches
  (20 cm) square, with an Intel processor and a hard disk inside. **No later Apple TV
  will work:** the small black boxes that followed (second generation
  onwards, including Apple TV HD and 4K) are different, ARM-based machines
  that can't run this at all.
- A TV with HDMI, a network for SSH (wired Ethernet, or Wi-Fi through the
  Apple TV's own card; optional for playing) and a USB keyboard. The network
  needs IPv4 with DHCP, as home routers provide; the box has IPv6 switched off.
- A USB hub, because the Apple TV has a single USB port and it has to take
  both the stick and the keyboard. A powered hub (one with its own power
  supply) is strongly recommended: under USB's rules an unpowered hub may
  pass only 100 mA to each device, and a USB stick can ask for more (the one
  used here asks for 300 mA). An unpowered hub hasn't been tried. A USB 2.0
  hub is enough, since the Apple TV's port is USB 2.0.
- A USB stick of 8 GB or more. The image is 7.0 GB whatever it contains (a
  0.5 GB boot partition and a 6 GB system partition, about a fifth of it
  used); the rest of the stick is left alone. A USB 3.0 stick works, at
  USB 2.0 speed. Avoid the cheapest sticks: a no-name USB 2.0 one took three
  minutes to boot instead of about 30 seconds, because each write to it took
  over half a second.

  Tried and working together: a powered USB 2.0 hub, a USB 3.0 stick, an
  Apple USB keyboard from a 2006 iMac and a wired Xbox 360 controller.
- Optional: a wired Xbox 360 controller on the hub, for games that used the
  Apple II's joystick. A wired Xbox One one (PowerA) works on the 64-bit PC
  version; other USB controllers that Linux supports may work too. Its spare
  buttons work the menu.
- Optional: a USB Bluetooth adapter on the hub, for a wireless controller
  (the Apple TV has no Bluetooth of its own). Tried: an Xbox One S controller
  (the kind with a micro-USB port) with an old Broadcom Bluetooth 2.1 adapter.
- A Linux PC (x86_64) with `mmdebstrap`, `bubblewrap`, `uidmap` and `git`, and
  unprivileged user namespaces enabled, plus Python 3.11 or newer for the tests
  and `tools/keys`. Built and tested on Linux Mint 22 (Ubuntu 24.04 based),
  and built from a fresh clone on Ubuntu 26.04 by following this README;
  other distributions should work but are untested. Ubuntu's AppArmor
  restriction of unprivileged user namespaces (on by default since 24.04)
  doesn't stop the build: `bwrap` and `mmdebstrap` have profiles that allow
  them; only one test, the firewall rules' `nft -c`, is skipped. Extracting Apple's boot loader needs `7z`,
  writing the stick `bmap-tools` and `gdisk`. On Debian, Ubuntu or Mint:

  ```
  sudo apt install mmdebstrap bubblewrap uidmap git openssh-client 7zip bmap-tools gdisk
  ```

  (On Debian 12, install `p7zip-full` instead of `7zip`: Debian 12's `7zip`
  has no `7z` command.)

## Files you get yourself

These aren't ours to redistribute, so they stay out of the repository. Put them
in `assets/`:

- `assets/atv-boot/boot.efi`: Apple's boot loader, from an Apple TV update
  image. See
  [atv-linux-loader's instructions](https://github.com/DistroHopper39B/atv-linux-loader#gather-and-copy-necessary-files-this-should-be-done-on-linux)
  (download `2Z694-6013-013.dmg`, extract
  `OSBoot/System/Library/CoreServices/boot.efi` with `7z`).
- `assets/atv-boot/System/Library/Extensions/Dummy.kext`: from
  [DummyKext's releases](https://github.com/DistroHopper39B/DummyKext/releases).
- `assets/total-replay.hdv`: the Total Replay hard disk image, from
  [Total Replay's releases](https://github.com/a2-4am/4cade/releases), where
  it is called `Total.Replay.hdv`: rename it. It contains commercial games
  from the 1980s.

`assets.sha256` has the SHA-256 of each file this was built and tested with
(Total Replay 6.1, DummyKext 1.0). The build stops when your total-replay.hdv differs (`ALLOW_OTHER_ASSET=1` builds a newer
Total Replay anyway; a damaged download is not fine); for boot.efi and DummyKext, mkimage.sh only warns. To check by hand:
`sha256sum -c assets.sha256`.

## Build

```
git clone --recurse-submodules https://github.com/arguingbananas/applereplay
cd applereplay
env/bootstrap.sh         # once: a Debian toolchain in env/root (~1 GB)
env/build-cctools.sh     # once: Apple's linker, needed for the boot loader
./build.sh               # 3-5 min: out/rootfs.tar, kernel and initramfs
./mkimage.sh             # out/totalreplay.img, ready to write
```

To change linapple, edit `out/src/linapple` and use `env/devroot build` and
`env/devroot install`: it builds inside a copy of the box's own system on your
PC, in seconds, and puts the result on the box.

To bring a box that's already running up to date without rewriting its stick
(which would lose Total Replay's saves), use `tools/update-box`: `status` shows
what the box runs against this checkout, `linapple` builds and installs this
checkout's linapple (its pinned commit plus `patches/`), and `rollback` undoes
the last update, `packages` upgrades its Debian packages (`packages --check`
first shows what it would upgrade, and the security fixes the box lacks; when a
release replaces one Debian package with another, as 1.0.2 replaces ISC's DHCP
client with dhcpcd, it makes that swap too and reboots the box, after `overlay`
has brought the new package's settings), and
`overlay` installs changed files from `overlay/` (and `tools/fps` and the boot
logo) with the restarts they need, after `linapple` when they need its patches
(`overlay --check` shows them first, `overlay --rollback` undoes it), and
`totalreplay` puts the Total Replay release in `assets/` on the box with its
saves (high scores, levels, cheat mode) carried over (`--check` and
`--rollback` too). `kernel` puts a rebuilt `mach_kernel` and its boot flags on
the box and reboots it (`kernel --rollback` undoes it); if a box doesn't come
back, put its stick in your PC and run `tools/boot-recover /dev/sdX`, which
restores the previous ones and leaves the saves alone. (On the 64-bit PC,
`packages` and `kernel` differ a little: see [pc/README.md](pc/README.md).)

`build.sh` makes an SSH key for you in `out/ssh/` and the box's host keys in
`out/hostkeys/`; both survive rebuilds. Keep `out/` private, and don't pass
your image on to anyone: it holds the box's private host keys, lets your key
log in as root, and contains Apple's boot loader and the games, which aren't
yours to redistribute. Others should build their own.

Settings, as environment variables:

| Variable | For | Default |
| --- | --- | --- |
| `TMPDIR` | `build.sh`: where the system is unpacked (about 2 GB) | `/dev/shm` if it has 4 GB free, else `/tmp` |
| `LINAPPLE_REF` | `build.sh`: the linapple commit to build (warns when it isn't the tested one) | the tested commit |
| `ALLOW_OTHER_ASSET` | `build.sh`: `1` builds a `total-replay.hdv` that isn't in `assets.sha256` | stops |
| `REQUIRE_WIFI` | `build.sh`: `1` fails the build if the b43 firmware can't be downloaded | builds without Wi-Fi |
| `ROOT_SIZE_MIB` | `mkimage.sh`: size of the root partition | 6144 |
| `TOTALREPLAY_HDV` | `tools/update-box totalreplay`: the Total Replay disk to put on the box, a release in `tools/totalreplay-releases` or a box's own saved disk | `assets/total-replay.hdv` |
| `TEST_BOX` | `tests/run`: `1` also tests a running Apple TV over SSH | unset |
| `TEST_HOST` | `tests/run`: the Apple TV's SSH address | `apple@applereplay.local` |
| `TEST_PERF` | `tests/run`: `1` (with `TEST_BOX=1`) also measures linapple's speed on saved scenes, taking over the TV for about 5 minutes; `record` stores new reference screenshots | unset |

`env/devroot` also reads `DEVROOT`, `DEVROOT_SRC`, `DEVROOT_BUILD` and
`DEVROOT_TARBALL`, so the tests can point it at a scratch directory. Their
defaults are `out/devroot`, `out/src/linapple`, `out/devbuild/sdl2` and
`out/rootfs-dev.tar` (the image's system with the compiler and libraries
linapple is built with; `./build.sh` writes it alongside `out/rootfs.tar`
and then takes those tools out of the image, which never compiles
anything). `DEVROOT_FRONTEND=sdl1` builds the SDL1 frontend (the
image's fallback) instead, in `out/devbuild/sdl1`.

## Tests

```
tests/run                # everything that needs no Apple TV (see below for how long)
tests/run static         # one test by name (the files in tests/): static, image,
                         # stretch, screen-factor, keys, devroot, linapple-upstream,
                         # totalreplay, update-box, wifi, pad-pair, box, perf;
                         # buildroot, buildroot-splash, buildroot-vuln (see
                         # buildroot/); pc, update-box-pc (see pc/)
TEST_BOX=1 tests/run     # also checks a running box: services, display and sound setup, 60 fps
```

Tests skip what they can't check yet and say what to run first: most need
`env/bootstrap.sh` and a finished `./build.sh` and `./mkimage.sh`, and the
i386 checks need `env/devroot init` (run it once after each `./build.sh`).
Most tests take seconds; `tests/run` is about 2 minutes once
`linapple-upstream` has run before. That one builds and runs linapple's own
test suite on the patched linapple, for the box's system: its first run takes
from a few minutes to half an hour, depending on the number of CPU cores,
later ones about a minute and a half. The
shell scripts are checked with [shellcheck](https://www.shellcheck.net) and the
Python scripts with [pyflakes](https://github.com/PyCQA/pyflakes), both
installed by `env/bootstrap.sh`; the GitHub workflows with
[actionlint](https://github.com/rhysd/actionlint), where that is installed.

## Write the stick

Check which device the stick is (`lsblk`), and unmount any of its partitions
your desktop mounted. Then, with `/dev/sdX` replaced:

```
sudo bmaptool copy out/totalreplay.img /dev/sdX
sudo sgdisk -e /dev/sdX
```

This erases the stick, including anything left from its earlier use. Put it
in the Apple TV and power on: the applereplay logo for about half a minute
(while the Apple TV reads the kernel from the stick), a few seconds of black,
the logo again with a progress bar under it and then the box's network
address, then Total Replay, about a minute after power-on.

## Using the box

- **Play:** type to search Total Replay's menu, Return to start a game, `?` for
  help.
- **Leave a game:** Ctrl+F10 (the Apple II's Ctrl-Reset) goes back to Total
  Replay's menu. If a game ignores it, Ctrl+F2 restarts the Apple II, and F12
  quits the emulator, which starts again at the menu. F1 lists every emulator
  key, and Pause pauses. Mind F10 and F11 on their own: they load and save a
  snapshot.
- **Apple Remote:** the Apple TV's own remote (the white one) browses Total
  Replay's menu from the couch: left and right (or up and down) step through
  the games, the centre button starts the one shown, and Menu leaves a game
  for the menu (a quick restart of the Apple II, about 2 seconds). Games
  themselves still want the keyboard or a controller.
- **Joystick:** with a game controller plugged in, its left stick is the
  Apple II's joystick and its first two buttons (A and B on an Xbox pad) are
  the Apple II's two. You can plug it in or pull it out at any time, even
  during a game. The d-pad works as a stick pushed
  all the way, which suits many games better. With no controller, the
  numeric keypad is the joystick: 1-9 for directions while held, 0 and `.`
  for the buttons. Its Enter key is always the Apple II's Return.
- **The menu with a controller:** the shoulder buttons step to the previous
  and the next game (hold one to run through them), Start (Menu on an Xbox
  pad) starts the one shown, and Back (View) held for a second leaves a game
  for the menu.
- **Wireless controller:** plug a USB Bluetooth adapter into the hub, and
  Apple Replay looks for a controller for two minutes. Put the controller in
  pairing mode close to the adapter (on an Xbox one, hold the small pair
  button until its light flashes fast); when the light stays on, it is
  connected. From then on it connects by itself when you switch it on. To pair
  another one, unplug the adapter and plug it in again, or hold the Apple
  Remote's centre button for 5 seconds, or run `tools/update-box pad` on the
  computer you built with. If the light keeps flashing, start another search
  the same way.
- **Wi-Fi:** the Apple TV's built-in AirPort card works too (2.4 and 5 GHz).
  Tell it your network one of two ways. Either put a file called `wifi.txt`
  on the stick's `BOOT` partition (any computer can edit it) with two lines:

  ```
  ssid=Your network's name
  password=its password
  ```

  and the box joins it at every boot (leave the password empty for an open
  network). Or, with the box on Ethernet, run `tools/update-box wifi`: it asks
  for the name and password and stores only a hashed key on the box.
  `wifi.txt`, when present, wins; `tools/update-box wifi --check` says which
  is in use and how the connection is. With both connected, Ethernet stays
  the box's main route, and pulling its cable falls back to Wi-Fi (plugging
  it back in returns to Ethernet, no reboot needed). The password in
  `wifi.txt` sits on the stick as plain text: delete the file to rely on the
  hashed one alone. Use a network with a password, not an open one, which
  anyone nearby can imitate. The box speaks WPA2, which includes a router's
  WPA2/WPA3 mixed mode; a WPA3-only network won't work (WPA3 needs the
  password itself, and the box keeps only its hash). Until you set a network the
  radio stays off; if Ethernet reaches the box, it is the safer choice
  (see SECURITY.md). Wi-Fi needs
  Broadcom's firmware, which the build downloads (Debian's
  `firmware-b43-installer`, checked against a known checksum); if that
  download fails, the build carries on without Wi-Fi and says so.
- **SSH:** `ssh -i out/ssh/totalreplay_ed25519 apple@applereplay.local`. User
  `apple` has passwordless sudo, so the key is as good as root: keep it safe.
  `build.sh` makes it without a passphrase, so the first build runs
  unattended; give it one afterwards, so that copies of it (backups,
  snapshots) are no use to anyone else:

  ```
  ssh-keygen -p -f out/ssh/totalreplay_ed25519     # once: set a passphrase
  ssh-add -t 12h out/ssh/totalreplay_ed25519       # each session: load it
  ```

  The tools and tests then use it through ssh-agent, and say so when it
  isn't loaded (`env/box-key --status` tells which case you're in).
- **Security:** the box is meant for a home network. A firewall lets in only
  SSH, its name on the network (mDNS) and ping. It never updates itself:
  rebuild now and then, or run `tools/update-box packages` for it;
  `env/vuln-check` tells you when Debian has fixes your image lacks. A
  weekly check on GitHub does the same for the project's reference build and
  opens an issue when there is something to fix.
  [SECURITY.md](SECURITY.md) has the details and how to report a problem.
- **A bigger or smaller picture:** if your TV shows the whole picture and you
  want less border, or it crops more than most, put a zoom factor in
  `/etc/totalreplay/screen-factor` (for example
  `echo 1.875 | sudo tee /etc/totalreplay/screen-factor` fills 720 lines) and
  quit the emulator with F12 to restart it. Delete the file to go back to the
  automatic size.
- **A shell instead of the game:** `sudo touch /etc/totalreplay/no-kiosk` and
  reboot (remove the file to go back).
- **Speed check:** `sudo fps` prints linapple's frames per second (60 is full
  speed) and CPU use.
- **Picture and sound tests** for when something looks or sounds wrong:
  `tools/av-test` (colour screens) and `tools/sound-test` (a voice on each
  channel). Copy them to the box and run them while someone watches the TV.

## How it works

- **Boot:** Apple's `boot.efi` loads
  [atv-linux-loader](https://github.com/DistroHopper39B/atv-linux-loader)
  (`mach_kernel`), which starts Debian 12's i386 kernel with an embedded
  initramfs.
- **Picture:** Linux's nouveau driver is turned off. Whenever it sets a
  display mode, the Apple TV's HDMI chip sends colours the TV misreads, and
  everything turns purple. X draws on the 1280x720 screen Apple's firmware
  sets up instead, with write-combining turned on for that memory
  (`applereplay-fb-wc`).
- **Sound:** the HDMI chip never tells Linux a TV is connected, so Linux
  skips the HDMI audio setup. `applereplay-hdmi-audio` turns it on each time
  audio starts.
- **Speed:** linapple scales without per-pixel division and redraws only the
  rows that changed. On the Apple TV's 1 GHz CPU that's 60 fps with about half
  the CPU free. Both changes were made for this project and are part of
  linapple now, so `patches/` is empty.
- **Size:** the picture is fitted to the screen the Apple TV's firmware sets
  up, leaving a black border of about 7% because many TVs crop the edges
  (overscan): 980x672 on the usual 1280x720. Only that size has been tried on
  a real TV.

`docs/NOTES.md` has the full engineering notes: what was tried, what was
measured and why things are the way they are.

## The Buildroot system (experimental)

Debian stops supporting 32-bit kernels with Debian 12, in 2028. For the time
after that, [`buildroot/`](buildroot/README.md) builds the same games box
another way: a small system compiled from source with
[Buildroot](https://buildroot.org) and a current kernel. On the Apple TV it
reaches Total Replay's menu about 23 seconds sooner, and it is updated as a
whole, with the previous system kept to go back to. The Debian image described
on this page is still the one to use; this one is for trying, on a spare stick.

## The 64-bit PC version (experimental)

[`pc/`](pc/README.md) builds a USB stick that starts the same games box on an
ordinary 64-bit PC, with UEFI firmware or an older one with a BIOS. So far it
has run on two real PCs: one with UEFI, and a 2007 laptop with a BIOS.

## Which version has what

As of 2026-12-27. "Built" means it is in the image but hasn't been tried on the
real thing.

| | Apple TV (Debian, the released one) | Apple TV (Buildroot) | 64-bit PC |
|---|---|---|---|
| Wired game controller | yes | yes | yes |
| Wireless game controller | yes, not in a release yet | built | yes |
| Controller buttons for Total Replay's menu | yes, not in a release yet | built | yes |
| Apple Remote | yes | yes | no receiver |
| Wi-Fi | yes | yes | yes |
| Moving boot picture | no | no | yes |
| Switching off | pull the plug when it says so | the same | the power button |
| Updates that keep the saves (`tools/update-box`) | yes | yes | yes |
| Weekly check for vulnerabilities | yes | yes | yes |

## Working on this with Claude Code

The project was built with [Claude Code](https://claude.com/claude-code) (see
the note at the top), and it's set up for you to carry on the same way. Open
the repository in Claude Code and it reads `CLAUDE.md`, which loads `docs/NOTES.md`: the hardware
facts, every fix and measurement, the gotchas, and the list of what's next.
Put anything about your own setup (your build machine, your TV, the box's
address) in `CLAUDE.local.md`; Claude Code loads it too, and git ignores it.

## Thanks

applereplay stands on these projects:

- [linapple](https://github.com/linappleii/linapple), the Apple II emulator.
- [Total Replay](https://github.com/a2-4am/4cade) by 4am and qkumba, and the
  authors of every game in it.
- [atv-linux-loader](https://github.com/DistroHopper39B/atv-linux-loader) and
  [DummyKext](https://github.com/DistroHopper39B/DummyKext) by
  DistroHopper39B, which make Linux on the Apple TV possible.
- [cctools-port](https://github.com/tpoechtrager/cctools-port) by Thomas
  Pöchtrager, Apple's linker for Linux, which links `mach_kernel`.
- [Buildroot](https://buildroot.org), which builds the experimental second
  system, and the Linux kernel's long-term releases.
- [Debian](https://www.debian.org), still shipping a 32-bit kernel, and the
  authors of every package in the image: Linux, X.Org, SDL, avahi, Plymouth
  and the rest.
- The build and test tools: [mmdebstrap](https://gitlab.mister-muffin.de/josch/mmdebstrap),
  [bubblewrap](https://github.com/containers/bubblewrap),
  [ShellCheck](https://www.shellcheck.net),
  [pyflakes](https://github.com/PyCQA/pyflakes),
  [actionlint](https://github.com/rhysd/actionlint),
  [QEMU](https://www.qemu.org), and
  [doctest](https://github.com/doctest/doctest), which linapple's own tests use.

Our fixes to these projects are meant to go back upstream; `docs/NOTES.md` lists
them.

## License

applereplay's own files are under the [MIT License](LICENSE). The linapple
patches in `patches/` change GPL-2.0 code and are offered under linapple's
GPL-2.0, like the program they become part of.

What the build uses keeps its own license:

- linapple: GPL-2.0.
- atv-linux-loader (a submodule): GPL-2.0.
- Total Replay: MIT; the games in it belong to their authors.
- DummyKext: the Unlicense (public domain).
- cctools-port: the Apple Public Source License 2.0. It is a build tool only;
  nothing from it ends up in the image.
- Apple's `boot.efi`: Apple's, proprietary. That is why you fetch it yourself.
- The Buildroot system's packages: each under its own license, nearly all free
  software; `buildroot/build.sh make legal-info` collects the license texts and
  sources. The exception is the same Wi-Fi firmware as below, so don't share
  that image either. Buildroot itself is GPL-2.0-or-later.
- Debian's packages: each under its own license. All but two come from
  Debian's main archive, so they are free software (the GPL, LGPL, MIT, BSD
  and others). The two from Debian's contrib section are for Wi-Fi:
  `firmware-b43-installer` and `b43-fwcutter` are free software themselves,
  but at build time they download Broadcom's firmware for the Wi-Fi card,
  which is proprietary and may not be redistributed. It ends up in the image
  (`/usr/lib/firmware/b43`), one more reason not to share a built image. The
  image keeps Debian's notice for each package in
  `/usr/share/doc/<package>/copyright`.
