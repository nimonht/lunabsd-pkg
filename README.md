# lunabsd-pkg

LunaBSD's package repository: LunaBSD's own software as FreeBSD packages,
so `pkg upgrade` (and `sysup`) keeps it up to date on installed systems,
like an extra repository in Linux's `pkgtool.conf`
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

`lunabsd-setup` depends on the other two. The packages hold the scripts and
artwork; what they set up (services, configuration, the desktop) changes when
the stages run again (`doas freebsd-setup`).

## How it is built

- `sources.conf` names each package's repository and ref (`main`).
- `tools/prepare.sh WORK` clones them and composes the tree with
  lunabsd-setup's `tools/compose.sh` (any system with git).
- `build.sh WORK SITE` (FreeBSD) makes the packages with `pkg create` from a
  manifest (`packages/*.ucl`, no ports tree) and the catalogues with
  `pkg repo`, signed when `PKG_SIGNING_KEY_FILE` names the key.
- `tests/repo-test.sh WORK SITE` (FreeBSD, as root, on a throwaway machine)
  installs, upgrades and removes them, and checks that a catalogue without
  LunaBSD's signature is refused.

CI (`.github/workflows/packages.yml`) does all of it in a FreeBSD 15.1 VM on
every push, pull request and every six hours (new commits of the sources);
on `main` it signs and deploys to GitHub Pages. Pull requests are never
signed or published.

Versions are `DISTRO_VERSION.COUNT`: lunabsd-setup's `distro.conf` version
and the number of commits of the package's source at its ref, so every
commit is a new version and the same commit the same one.

## The signing key

The private half exists only as the `PKG_SIGNING_KEY` secret of this
repository's Actions; it is never written to the repository, a log or a
local disk. A new key means a new `keys/lunabsd.pub` here and in
lunabsd-setup, published (signed with the old key) before the switch.
