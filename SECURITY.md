# Security

## Reporting a problem

Please report security problems privately, not in a public issue:
**[report a vulnerability](https://github.com/arguingbananas/applereplay/security/advisories/new)**
(on this repository's GitHub page, the **Security** tab, then **Report a
vulnerability**). Say what you found, how to reproduce it, and which commit you
built from. You'll get a first answer within 14 days: whether the problem is
confirmed, and what happens next. This is a one-person hobby project, so a fix
may take longer than that, but you'll hear how it is going.

What belongs here: the build scripts, the files in `overlay/` and
`buildroot/`, the services, the firewall rules and any linapple patches in
`patches/`. Problems in linapple itself, Total Replay, atv-linux-loader, Debian
or Buildroot are best reported to those projects; if you aren't sure, report it
here.

## Supported versions

| Version | Security fixes |
| --- | --- |
| `main` and the latest release | yes |
| older releases | no: update to the latest |

A fix in this project's own files comes as a commit on `main` and, when it
matters, a new release. Debian's security fixes need no release: a running box
gets them with `tools/update-box packages` (the kernel's with a rebuild and
`tools/update-box kernel`), and a new build gets them from Debian directly.
The experimental Buildroot system gets fixes only on `main`, as new pins
(see the end of this page).

## What the box is, and isn't

applereplay builds a games console for a home network. It is not hardened for
a hostile network or for people you don't trust near the box.

- **SSH** accepts keys only, never passwords, never root, over IPv4 only.
  `build.sh` makes a key for each builder in `out/ssh/`. User `apple` has
  passwordless sudo, so that key is as good as root: keep `out/` private, and
  give the key a passphrase (the README says how), so that a copy of it in a
  backup or snapshot can't be used.
- **Don't share a built image.** It contains the box's private SSH host keys
  and accepts your key.
- **Firewall:** the box answers SSH, mDNS (its name, `applereplay.local`) and
  ping (at most 10 a second), and drops everything else
  (`overlay/etc/nftables.conf`). SSH and mDNS
  are taken only from private and link-local addresses (10.0.0.0/8,
  172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16), so a box that ends up with a
  public address can't be reached from the internet. A network whose own
  addresses are public needs them added to `local_ipv4` in that file.
- **Physical access is full access.** The box logs in by itself to run the
  game, and anyone who can reach the USB stick can read or replace it. That
  includes a Wi-Fi password in `wifi.txt` on its boot partition, which is
  plain text; a network set with `tools/update-box wifi` is stored only as a
  hashed key (which still lets the box, or whoever copies it, join that
  network).
- **Other USB devices aren't used.** A USB stick plugged into the box isn't
  mounted (nothing on the box mounts disks by itself), and a USB network
  adapter isn't brought up (only the built-in Ethernet and Wi-Fi are
  configured). A device posing as a keyboard can type into the game, as a
  keyboard can, and reach nothing else: no account on the box takes a
  password, and the game's session starts over when it ends.
- **Bluetooth is for game controllers, and only with an adapter plugged in**
  (the Apple TV has none of its own; without one, nothing runs). Apple Replay
  can't be found by other devices and doesn't accept pairing (but for the
  seconds it takes to pair the controller it has found): it does the looking, for two minutes, when someone at the box plugs the adapter in
  or holds the remote's button, or over SSH, and takes only devices that
  present themselves as game controllers. A device can lie about that, so pair
  when nobody you distrust is in radio range. Bluetooth's audio, network and
  phone services are left out.
- **Wi-Fi changes nothing else:** the firewall applies to every interface, so
  the box answers the same few things on Wi-Fi as on Ethernet.
- **What Wi-Fi does add is the radio.** It stays off until a network is set.
  Once on, every frame in range goes through Broadcom's closed firmware for
  this 2007 card (from 2010; nobody will fix it) before Linux sees it, and
  through wpa_supplicant, which Debian keeps patched. Prefer Ethernet where
  it reaches the box. Use a network with a password (WPA2, or a router's
  WPA2/WPA3 mixed mode; the box can't use WPA3 alone): an open
  network can be imitated by anyone nearby, who then shares a network with
  the box (SSH still needs the key). Someone in range can also knock the box
  off Wi-Fi (the card has no protected management frames), which stops the
  connection but reveals nothing.
- **Updates don't install themselves.** The image is a snapshot of Debian 12
  from the day you built it. To pick up Debian's security fixes, rebuild and
  rewrite the stick, or update the running box over SSH without losing its
  saves: `tools/update-box packages` for Debian's packages, and, since the box
  boots the kernel built into its `mach_kernel`, a rebuild followed by
  `tools/update-box kernel` for the kernel's. When a release replaces one
  Debian package with another (1.0.2: ISC's retired DHCP client for dhcpcd),
  `tools/update-box packages` makes that swap too, and only with packages
  from Debian's signed archive that the released image itself ships; it
  refuses a box whose apt would accept anything else. `env/vuln-check` lists
  the known vulnerabilities in your built image that Debian has already fixed.
- **The emulator** runs as the unprivileged user `apple`, and is built without
  its FTP client, so it opens no network connections.

## The Buildroot system

The experimental system in `buildroot/` (its [README](buildroot/README.md)) is
built from source instead of from Debian's packages. What is said above about
SSH, the firewall, Wi-Fi, physical access and not sharing an image holds for it
too, since it uses the same settings. What differs:

- **The system is read-only** while it runs. What the box writes is on a
  separate partition: the saves, the Wi-Fi network, the logs. Reading or
  replacing the stick is still full access.
- **There is less in it:** no package manager, no compiler, no logins on any
  console, no IPv6 in the kernel, no driver for the Apple TV's internal disk.
- **X runs as root,** where Debian's kiosk starts it as `apple`. The emulator
  and the session around it still run as `apple`, and can't gain privileges
  there, not even with sudo.
- **No distribution patches it.** Fixes come as newer versions of Buildroot
  and the kernel, which this repository has to move to. `buildroot/vuln-check`
  compares the versions it builds with the published vulnerabilities every
  week, and `tools/update-box packages --check` does that for what a running
  box has. What was looked at and judged not to matter is in
  `buildroot/cve-ignore`, with the reason.
- **Updates replace the whole system:** rebuild, then `tools/update-box system`,
  which writes it to a second system partition, checks it, and can go back.
- **Every source is pinned** by version and SHA-256 or by commit, and the build
  stops on a download that differs.
