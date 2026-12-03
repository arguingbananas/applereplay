# patches/

Changes to linapple that the image applies on top of the commit `build.sh`
pins (`LINAPPLE_REF`), in name order, as `linapple-*.patch` files. There are
none at the moment: everything the Apple TV needed is in linapple upstream
(the last two, the changed-rows drawing and the d-pad, as linappleii/linapple
#374 and #376, merged 2026-12-03).

To add one: edit `out/src/linapple`, try it with `env/devroot build` and
`env/devroot install`, then save it before `./build.sh` resets the source:

```
git -C out/src/linapple diff > patches/linapple-NAME.patch
```

Patches must build as C++11. The release file (`/etc/applereplay-release`)
names each one with the start of its SHA-256, so `tools/update-box status`
and the tests notice a box whose linapple doesn't match.
