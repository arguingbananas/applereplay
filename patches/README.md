# patches/

Changes to linapple that the image applies on top of the commit `build.sh`
pins (`LINAPPLE_REF`), in name order, as `linapple-*.patch` files. Today:

- `linapple-joystick-fallback.patch`: a `Joystick 0 Fallback` setting for what
  drives the joystick while no controller is connected. linapple always used
  the mouse; the Apple TV uses the numeric keypad. Not offered upstream yet.
- `linapple-keypad-enter.patch`: the numeric keypad's Enter works as Return.
  linapple ignored it. Merged upstream as linappleii/linapple#378
  (2026-12-25), so it goes when `LINAPPLE_REF` moves past that.
- `linapple-page-flip.patch`: while the machine runs, a switch of the screen
  page or mode no longer redraws the whole picture at once, only marks it for
  the frame's end, which draws it anyway. A program that flips pages many times
  within a frame (Lazer Silk's title screen) took the Apple TV from 60 frames a
  second to 5. Not offered upstream yet.

To add one: edit `out/src/linapple`, try it with `env/devroot build` and
`env/devroot install`, then save it before `./build.sh` resets the source:

```
git -C out/src/linapple diff > patches/linapple-NAME.patch
```

Patches must build as C++11. The release file (`/etc/applereplay-release`)
names each one with the start of its SHA-256, so `tools/update-box status`
and the tests notice a box whose linapple doesn't match.
