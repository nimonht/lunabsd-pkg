# lunabsd-pkg

LunaBSD's package repository: LunaBSD's own software as FreeBSD packages,
so `pkg upgrade` (and `sysup`) keeps it up to date on installed systems
([lunabsd-setup's docs/RESTRUCTURE.md](https://github.com/nimonht/lunabsd-setup/blob/main/docs/RESTRUCTURE.md)).

It is published at **https://nimonht.github.io/lunabsd-pkg/**, one signed
catalogue per ABI and package branch (`FreeBSD:15:amd64/latest`,
`FreeBSD:15:amd64/quarterly`). A system uses it with
`/usr/local/etc/pkg/repos/LunaBSD.conf`:

```
LunaBSD: {
  url: "https://nimonht.github.io/lunabsd-pkg/${ABI}/latest",
  signature_type: "pubkey",
  pubkey: "/usr/local/etc/pkg/keys/lunabsd.pub",
  enabled: yes
}
```

and the public key [`keys/lunabsd.pub`](keys/lunabsd.pub) at that path.

| Package | From | Installs |
|---|---|---|
| `lunabsd-setup` | [lunabsd-setup](https://github.com/nimonht/lunabsd-setup) | `/usr/local/share/freebsd-setup` (the tree, without the parts below and the live image's `installer/`), `/usr/local/sbin/freebsd-setup` |
| `lunabsd-branding` | [lunabsd-branding](https://github.com/nimonht/lunabsd-branding) | `/usr/local/share/freebsd-setup/branding` |
| `lunabsd-caelestia` | [lunabsd-caelestia](https://github.com/nimonht/lunabsd-caelestia) | `/usr/local/share/freebsd-setup/caelestia` |
| `lunabsd-helper` | [lunabsd-setup](https://github.com/nimonht/lunabsd-setup)'s `files/helper/` | `/usr/local/libexec/lunabsd-helper`, its polkit actions in `/usr/local/share/polkit-1/actions` |
| `lunabsd-hello` | [lunabsd-hello](https://github.com/nimonht/lunabsd-hello) (compiled) | `/usr/local/bin/lunabsd-hello`, its menu entry and icon |
| `lunabsd-packageinstaller` | [lunabsd-packageinstaller](https://github.com/nimonht/lunabsd-packageinstaller) (compiled) | `/usr/local/bin/lunabsd-packageinstaller` (LunaBSD Software), its menu entry and icon |

`lunabsd-setup` depends on `lunabsd-branding` and `lunabsd-caelestia`;
`lunabsd-hello` on `lunabsd-helper` and FreeBSD's Qt 6, polkit and IBM Plex
fonts. `lunabsd-helper` (and with it `lunabsd-hello`) is built only once
lunabsd-setup's `main` has `files/helper/`. The packages hold the scripts and
artwork; what they set up (services, configuration, the desktop) changes when
the stages run again (`doas freebsd-setup`).

## How it is built

- `sources.conf` names each package's repository and ref (`main`);
  `apps.conf` the compiled apps'; `packages/*.files` the files of the tree
  that a package installs elsewhere (`lunabsd-helper`).
- `tools/prepare.sh WORK` clones them and composes the tree with
  lunabsd-setup's `tools/compose.sh` (any system with git).
- `build.sh WORK SITE` (FreeBSD) makes the packages with `pkg create` from a
  manifest (`packages/*.ucl`, no ports tree) and the catalogues with
  `pkg repo`, signed when `PKG_SIGNING_KEY_FILE` names the key.
- `tools/build-app.sh WORK OUT` (FreeBSD, as root, on a throwaway machine)
  builds each app with `cargo build --release --locked` against the Qt of the
  package branch the machine uses, runs its `--self-test` and packages it
  (`abi: FreeBSD:15:amd64`, dependencies at that branch's versions). Never
  where the signing key is: cargo runs the build scripts of the crates.
- `tests/repo-test.sh WORK SITE` (FreeBSD, as root, on a throwaway machine)
  installs, upgrades and removes them, and checks that a catalogue without
  LunaBSD's signature is refused.
- `tests/app-test.sh WORK SITE BRANCH` (FreeBSD, as root, on a fresh
  throwaway machine) installs the apps from a branch's catalogue with
  FreeBSD's packages of that branch, runs LunaBSD Hello as a user off screen
  (its self-test, emptying the package cache and switching a service through
  pkexec and the helper, show at start) and removes them.

CI (`.github/workflows/packages.yml`) runs on every push, pull request and
every six hours (new commits of the sources): the apps are built in a FreeBSD
15.1 VM per package branch, the catalogues in another (signed on `main`),
then each branch's catalogue is installed on a fresh VM; only on `main`, and
only after all of that passed, it deploys to GitHub Pages. Other branches and
pull requests are never signed or published; they build each source from the
branch of the same name where it has one, so a change across repositories is
tested before it is merged.

Versions are `DISTRO_VERSION.COUNT_REVISION` (an app: its `Cargo.toml`
version instead of `DISTRO_VERSION`): lunabsd-setup's `distro.conf`
version, the number of commits of the package's source at its ref (every
commit is a new version, the same commit the same one) and
`packages/REVISION`, raised when the packaging changes but the sources do not.
Before publishing, `tools/check-site.sh` refuses a catalogue that is not
signed and a version that goes back (or repeats from another commit).
Only regular files and folders are accepted from the apps job, and build.sh
reads each app's name and version from the package's own manifest, not from
the apps' `versions` text. A package that was published and is missing from
the new `versions.txt` is refused too, unless `packages/REMOVED` (one name a
line) lists it (`tests/check-site-test.sh` tests this).
An app's version also carries the Qt it was built against
(`0.1.0.13.61103_1`: Qt 6.11.3), so the two branches' builds differ and
`versions.txt` names them `lunabsd-hello@latest` and `@quarterly`. The QML
compiled into the program uses Qt's private API (`Qt_6_PRIVATE_API`, seen
with `readelf -V`), which Qt promises only for the release it was built
against; as FreeBSD's ports do for such programs, a new Qt in a branch makes
a new version, and `pkg upgrade` replaces the app along with Qt.

## The signing key

The private half exists only as the `PKG_SIGNING_KEY` secret of this
repository's Actions. It was made on 2026-11-30 in a memory-only temporary
folder (tmpfs), uploaded as the secret and shredded a minute later; it is
never in the repository or a log.

A new key, without losing systems that have the old one (pkg drops a
catalogue whose signature does not match and still exits 0, so a system
that missed the change would silently stop getting updates):

1. In lunabsd-setup: the new public key becomes `files/pkg/lunabsd.pub`,
   the old one moves to `files/pkg/retired/`. Merge; this repository
   publishes it, still signed with the old key.
2. Wait. Every `sysup` runs `lunapkg_configure`, which replaces a retired
   LunaBSD key with the current one (never a key it does not know).
3. Then `keys/lunabsd.pub` here and the `PKG_SIGNING_KEY` secret change to
   the new key. A system that ran no `sysup` in between says so at its
   next `sysup` ("could not be used ... not signed with ..."); running the
   bootstrap one-liner's `finish` stage brings it back.
