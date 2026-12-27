# applereplay on a 64-bit PC

The same thing as the Apple TV version, for an ordinary 64-bit PC with UEFI
firmware: a USB stick that boots straight to Total Replay. The first machine
it is meant for is a small Intel desktop (Skylake, Intel HD 530 graphics)
under a TV.

**State: it works on the first real PC it was tried on**, a ThinkCentre M900
Tiny on a 1080p TV over HDMI (2026-12-26): picture, sound, a wired Xbox
controller and the moving boot picture were all fine, at 60 frames a second with
the processor 96% idle. From power-on to Total Replay took about 53 seconds, 22
of them the PC's own firmware, from a slow stick. A wireless Xbox controller,
its menu buttons and switching off with the power button worked too.
Not tried on a real PC yet: Secure Boot switched on, and Wi-Fi.

## How it differs from the Apple TV version

| | Apple TV | PC |
|---|---|---|
| System | Debian 12, 32-bit | Debian 13, 64-bit |
| Boot loader | Apple's boot.efi | Debian's signed shim and GRUB, so Secure Boot can stay on |
| Picture | the firmware's frame buffer | the kernel's graphics driver, at the TV's own mode |
| Sound | the one HDMI output | the output whose TV says it takes sound (`sound-output`) |
| Boot picture | the logo, still | its own, moving: `pc/splash-animation.script` |
| Remote | the Apple Remote | none: keyboard or game controller, which works the menu too |
| Name on the network | applereplay.local | applereplay-pc.local |
| Switching off | pull the plug when it says so | the power button |

linapple (pin and patches), Total Replay, the session, Wi-Fi,
wireless controllers, their menu buttons, the firewall and SSH are the same files:
`pc/shared-overlay` lists what is taken from `../overlay`, and `pc/overlay` has
the rest. The PC's own disk is never mounted or written.

## Build it

It needs what the main README's build needs, except the Apple files in
`assets/atv-boot` and `env/build-cctools.sh`; of `assets/`, only
`total-replay.hdv`.

```sh
pc/build.sh && pc/mkimage.sh      # out/pc/applereplay-pc.img
env/get-qemu.sh && pc/qemu.sh     # try it in QEMU
tests/run pc                      # TEST_QEMU=1 boots it, Secure Boot off and on
```

Write it to a stick of 8 GB or more as the main README describes, with
`out/pc/applereplay-pc.img`, and choose the stick in the PC's boot menu: its
UEFI entry, if it is listed twice. On the ThinkCentre that menu is F12 (or
Enter) at power-on, and nothing had to change in the firmware setup, although
the PC's own system starts in legacy mode. If there is no UEFI entry, look in
the setup for a "Legacy" or "BIOS" setting and switch it to UEFI, or to the one
that allows both.

## Security fixes

`env/vuln-check --pc` lists what Debian has fixed since you built the image. On
GitHub the same check runs every Monday on the package list of the last recorded
build, `docs/image-packages-pc.status`, and keeps an issue open while there is
something to fix. After building an image you will use, record it with
`env/vuln-check --pc --record` and commit the file.

## Not there yet

- `tools/update-box`: it knows only the Apple TV systems. For now an update
  means writing the stick again, which loses the saves.
- A second person's PC: other graphics (AMD) and Wi-Fi chips have their
  firmware in the image, but nothing has been tried.
