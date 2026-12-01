# lunabsd-pkg: LunaBSD's package repository

Part of LunaBSD; the project's rules and facts are in lunabsd-setup's
CLAUDE.md (../lunabsd-setup/CLAUDE.md next to this checkout). POSIX sh with
tabs, user-facing text for non-experts, never claim something works unless it
ran (say where: CI's FreeBSD VM, the dev VM, real hardware).

- Packages are named `lunabsd-*`, never replace a FreeBSD package, and are
  architecture-independent (`abi: FreeBSD:15:*`), except the compiled apps
  (apps.conf: lunabsd-hello, lunabsd-packageinstaller), built on FreeBSD 15.1 (LunaBSD's release) per
  package branch, against that branch's Qt, by tools/build-app.sh in a VM
  of their own: cargo never runs where the signing key is. Their version
  carries the Qt they are built against (private API: a new Qt must bring a
  new build), so it differs per branch: `NAME@BRANCH` in versions.txt.
- Only regular files and folders cross from the apps job (CI checks before
  the signing key is read, build.sh again); build.sh reads the apps' names
  and versions from the packages' own manifests (`pkg query -F`), never from
  apps/BRANCH/versions. `packages/REMOVED` (one name a line, may be absent)
  lists packages deliberately dropped, which check-site.sh otherwise refuses.
- `lunabsd-helper` (from lunabsd-setup's tree) must never depend on
  `lunabsd-setup`: installing the apps would then put that package over a
  plain copy of the tree that is newer than it.
- Nothing under `/etc`, `/usr/local/etc` or a home folder in any package: pkg
  would replace files users edit. Those stay marker files written by stages.
- `build.sh` and `tests/repo-test.sh` need FreeBSD (pkg); `tools/prepare.sh`
  runs anywhere. `tests/repo-test.sh` changes the system it runs on: CI's VM
  or a throwaway VM only.
- The signing key's private half is only the Actions secret
  `PKG_SIGNING_KEY`: never in this repository, a log, a plan or a memory.
  Only `main` (push, schedule, dispatch) is signed and deployed.

```sh
sh tools/prepare.sh work                         # SOURCES_FROM=.. : from the checkouts next to this one; APPS=no: without the apps
sh build.sh work site                            # FreeBSD
sh tests/repo-test.sh work site                  # FreeBSD, as root, throwaway machine
sh tools/build-app.sh work apps/latest           # FreeBSD (that branch's packages), as root, throwaway machine
sh tests/app-test.sh work site latest            # FreeBSD, as root, a fresh throwaway machine
shellcheck -s sh -S warning build.sh tools/*.sh tests/*.sh
```
