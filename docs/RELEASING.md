# Making a release

For whoever maintains this. A release is a tag and its text: there is no image
to download (it would hold files we can't redistribute, and its builder's SSH
keys). What the tag promises is that an image built from exactly that commit was
tried on a real Apple TV.

Debian's security fixes alone need no release (SECURITY.md): a new build and
`tools/update-box packages` get them without one.

Findings at any step are fixed in their own pull requests, and the steps after
that start over. From step 4 on nothing is merged into `main` until the tag is
there: the tag goes on the commit the image was built from.

## 1. What goes in

- Write down what is in, what is out and why, and what has to be tried at the TV.
- Look at everything the image is built from: Debian (kernel included), linapple,
  the boot loader, cctools-port, Total Replay, and GitHub's alerts.

## 2. Read it again

- A code review of everything since the last tag: `git diff vX.Y.Z..main`.
- The license, security and documentation checks, if it has been a while.

## 3. Everything merged

- `main` has every change, its checks pass, and `docs/image-packages.status` is
  the list of an image built from it (`env/vuln-check --record`).

## 4. The image

```
git status --short                     # nothing: an image says so if it was built from changes
REQUIRE_WIFI=1 ./build.sh && ./mkimage.sh && env/devroot init
tests/run
env/vuln-check                         # nothing to fix
tar -xOf out/rootfs.tar ./etc/applereplay-release | grep TREE
git rev-parse --short=12 'HEAD^{tree}' # the same
```

## 5. The update, as users will do it

With an Apple TV on the release before: follow the new release's own "moving
over" text word for word, each `tools/update-box` step in its order. Afterwards
every `--check` says up to date, the saves are there, and `TEST_BOX=1 tests/run`
passes. Try the kernel's rollback too when `tools/update-box-kernel` changed.
QEMU can rehearse it first (docs/NOTES.md, Trying boot changes in QEMU).

## 6. A fresh stick

- Copy the saves off first: `/var/games/apple2/total-replay.hdv`, with the
  kiosk stopped. `tools/update-box totalreplay` puts them back
  (`TOTALREPLAY_HDV`). The Wi-Fi network has to be set again.
- Write the stick, start it with Ethernet connected, `TEST_BOX=1 tests/run`.
- At the TV: picture, sound, the remote, controllers, the Caps Lock light, a
  game for a few minutes, and whatever is new. Run nothing on the box while
  someone is playing: it has one processor core, and it shows.

## 7. The text

- What it is, what is new, known limits, security (the fixes by CVE, or their
  number and where to look), moving the previous release over, what was tested
  and on what, and that the project isn't affiliated with Apple.
- The clone command, and the commit it should print
  (`git rev-parse 'vX.Y.Z^{commit}'`).
- Nothing about one particular machine or network, and no weakness that is
  still open.

## 8. Just before the tag

- Step 1's look at Debian and the others once more, and `env/vuln-check`.
- `git rev-parse HEAD` is the commit in the text, and the image's tree is its tree.
- `gh api repos/OWNER/NAME/immutable-releases` says enabled. Tags can't be moved
  or deleted either, so a mistake needs a new version.

## 9. Publish

```
git tag -a vX.Y.Z -m "AppleReplay X.Y.Z" COMMIT
git push origin vX.Y.Z
gh release create vX.Y.Z --verify-tag --title "AppleReplay X.Y.Z" --notes-file TEXT
```

Then read it as a stranger would: the page, the clone command, the commit it prints.

## 10. Afterwards

- A backup of what git doesn't hold: the SSH key, the host keys, `assets/` and
  the saves, encrypted, on another disk.
- Delete merged branches, and move what was put off into docs/NOTES.md's Next.
