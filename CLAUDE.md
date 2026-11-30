# lunabsd-pkg: LunaBSD's package repository

Part of LunaBSD; the project's rules and facts are in lunabsd-setup's
CLAUDE.md (../lunabsd-setup/CLAUDE.md next to this checkout). POSIX sh with
tabs, user-facing text for non-experts, never claim something works unless it
ran (say where: CI's FreeBSD VM, the dev VM, real hardware).

- Packages are named `lunabsd-*`, never replace a FreeBSD package, and are
  architecture-independent (`abi: FreeBSD:15:*`) until a compiled one comes
  (lunabsd-hello): that one is built for the oldest 15.x in use, per package
  branch, against that branch's Qt.
- Nothing under `/etc`, `/usr/local/etc` or a home folder in any package: pkg
  would replace files users edit. Those stay marker files written by stages.
- `build.sh` and `tests/repo-test.sh` need FreeBSD (pkg); `tools/prepare.sh`
  runs anywhere. `tests/repo-test.sh` changes the system it runs on: CI's VM
  or a throwaway VM only.
- The signing key's private half is only the Actions secret
  `PKG_SIGNING_KEY`: never in this repository, a log, a plan or a memory.
  Only `main` (push, schedule, dispatch) is signed and deployed.

```sh
sh tools/prepare.sh work                         # SOURCES_FROM=.. : from the checkouts next to this one
sh build.sh work site                            # FreeBSD
sh tests/repo-test.sh work site                  # FreeBSD, as root, throwaway machine
shellcheck -s sh -S warning build.sh tools/*.sh tests/*.sh
```
