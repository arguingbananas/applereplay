# applereplay on a 64-bit PC

The same thing as the Apple TV version, for an ordinary 64-bit PC: a USB stick
that boots straight to Total Replay, on UEFI firmware and on the BIOS that older
PCs have (since about 2006 their processors are 64-bit). The first machine
it is meant for is a small Intel desktop (Skylake, Intel HD 530 graphics)
under a TV.

**State: it works on the first real PC it was tried on**, a ThinkCentre M900
Tiny on a 1080p TV over HDMI (2026-12-26): picture, sound, a wired Xbox
controller and the moving boot picture were all fine, at 60 frames a second with
the processor 96% idle. From power-on to Total Replay took about 53 seconds, 22
of them the PC's own firmware, from a slow stick. A wireless Xbox controller,
its menu buttons and switching off with the power button worked too.
With Secure Boot switched on it starts just the same (2026-12-27), here with the
boot files `tools/update-box kernel` had put in place; the kernel reports
"Secure boot enabled".

An older PC with a BIOS works too: a ThinkPad T61 laptop (2007: Core 2 Duo, Intel
GM965 graphics, 4 GB), on its own 1280x800 screen and speakers (2026-12-27).
Picture, sound and Karateka were fine, at 60 frames a second with the processor
89% idle. The stick was a poor one, so the start was slow, and so were the first
keys in the menu. Wi-Fi works there (an Intel 7260 card, set with
`tools/update-box wifi`): with the Ethernet cable pulled during a game it carried
on over Wi-Fi without a hitch. A wireless Xbox One S controller did not pair with
its built-in Bluetooth 2.0, which is too old for it; a USB adapter with Bluetooth
2.1 pairs with the same controller on other machines. Not tried on a real PC yet: updating one with a
BIOS (in QEMU it works).

## How it differs from the Apple TV version

| | Apple TV | PC |
|---|---|---|
| System | Debian 12, 32-bit | Debian 13, 64-bit |
| Boot loader | Apple's boot.efi | Debian's signed shim and GRUB, so Secure Boot can stay on; GRUB alone on a BIOS |
| Picture | the firmware's frame buffer | the kernel's graphics driver, at the TV's own mode |
| Sound | the one HDMI output | the output whose TV says it takes sound (`sound-output`) |
| Boot picture | the logo, still | its own, moving: `pc/splash-animation.script` |
| Remote | the Apple Remote | none: keyboard or game controller, which works the menu too |
| Name on the network | applereplay.local | applereplay-pc.local, or one you give it (below) |
| Switching off | pull the plug when it says so | the power button |

linapple (pin and patches), Total Replay, the session, Wi-Fi,
wireless controllers, their menu buttons, the firewall and SSH are the same files:
`pc/shared-overlay` lists what is taken from `../overlay`, and `pc/overlay` has
the rest. The PC's own disk is never mounted or written.

## Joystick keys on a laptop

With no controller plugged in, the number pad is the joystick. Many older laptops
have one hidden in their letter keys, switched on and off with NumLock. On the
ThinkPad T61 that is Shift+ScrLk; then 8 is up, K down, U left and O right, and
M and the period key are the two buttons. Switch it off again to type. A laptop
without one needs a game controller.

## Build it

It needs what the main README's build needs, except the Apple files in
`assets/atv-boot` and `env/build-cctools.sh`; of `assets/`, only
`total-replay.hdv`.

```sh
pc/build.sh && pc/mkimage.sh      # out/pc/applereplay-pc.img
env/get-qemu.sh && pc/qemu.sh     # try it in QEMU
tests/run pc update-box-pc        # TEST_QEMU=1 boots it, Secure Boot off and on and on a BIOS, and updates it
```

Write it to a stick of 8 GB or more with the commands `pc/mkimage.sh` prints (as
the main README describes, plus `pc/bios-boot`, which some older PCs need), and
choose the stick in the PC's boot menu: its
UEFI entry, if it is listed twice. On the ThinkCentre that menu is F12 (or
Enter) at power-on, and nothing had to change in the firmware setup, although
the PC's own system starts in legacy mode. On a PC that has no UEFI, or only
lists the stick the older way, take that entry: it starts from there too. The
screen can stay black for a while there, as the BIOS reads about 95 MB from the
stick, slowly on some.

## More than one PC

Every stick starts as `applereplay-pc`, and two PCs on one network can't both
answer to that. Give each its own name, with only that one switched on:

```sh
tools/update-box name den-pc applereplay-pc.local    # from now on den-pc.local
```

Small letters, digits and hyphens. Total Replay restarts once; updates keep the
name, and a newly written stick needs it again, like Wi-Fi.

## Security fixes

`env/vuln-check --pc` lists what Debian has fixed since you built the image. On
GitHub the same check runs every Monday on the package list of the last recorded
build, `docs/image-packages-pc.status`, and keeps an issue open while there is
something to fix. After building an image you will use, record it with
`env/vuln-check --pc --record` and commit the file.

## Updates

`tools/update-box`, from the main folder, brings a running PC up to date over
SSH and keeps the saves. Name the PC in each command:

```sh
tools/update-box packages --check applereplay-pc.local   # shows, changes nothing
tools/update-box packages applereplay-pc.local           # Debian's, the kernel too
tools/update-box kernel applereplay-pc.local             # start it with the new kernel (reboots)
```

- `packages` needs no build. A new kernel is only installed by it: the PC goes on
  with the old one until `kernel`, which `packages` then asks for. There is no
  undo for `packages`, as on the Apple TV.
- `kernel` copies the PC's newest kernel and initramfs to the stick's first
  partition under names of their own, with `pc/grub.cfg`'s boot flags, and only
  then switches to them, in one step, so a power cut leaves the old or the new
  set, whole. `kernel --rollback` goes back. If the stick doesn't start any more,
  put it in the computer you build on: `tools/boot-recover /dev/sdX` does the same.
- The PC is asked to start from the stick again after that reboot. If it starts
  its own system instead, choose the stick in its boot menu.
- `overlay` (this folder's files and the shared ones), `linapple` (the one
  `pc/build.sh` made), `totalreplay`, `wifi` and `pad` work as on the Apple TV,
  with their `--check` and `--rollback`. A changed boot picture shows after
  `kernel` has been run too.
- The boot loaders (signed shim and GRUB for UEFI, GRUB for a BIOS) are only on
  the stick, not installed packages: its fixes come with a new stick, and
  `env/vuln-check` doesn't count them.

## Not there yet

- Laptops: the volume keys work (brightness keys do by themselves on the one
  tried); closing the lid for 10 seconds shuts it down cleanly, unless a TV or
  monitor is connected; and so does a nearly empty battery (5%). One laptop
  has been tried, not yet with a TV connected.
- A second person's PC: other graphics (AMD) and Wi-Fi chips have their
  firmware in the image, but nothing has been tried.
