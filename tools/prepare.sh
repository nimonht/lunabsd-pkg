#!/bin/sh
#
# tools/prepare.sh WORK - fetch what sources.conf names and put the LunaBSD
# tree together (runs anywhere with git and sh: the CI runner, Linux).
#
#   WORK/src/<repository>   each source at its ref
#   WORK/tree               the tree, as lunabsd-setup's tools/compose.sh makes it
#   WORK/versions           one line per package: NAME VERSION EPOCH COMMIT PLACE
#
# SOURCES_FROM=DIR clones from the checkouts in DIR (DIR/lunabsd-setup, ...)
# instead of GitHub: a local build of what is committed there.
set -eu

HERE=$(cd "$(dirname "$0")/.." && pwd)
WORK=${1:?usage: prepare.sh WORK}
die() { printf 'prepare.sh: %s\n' "$*" >&2; exit 1; }

[ ! -e "$WORK/tree" ] || die "$WORK/tree is already there (use a new folder)"
mkdir -p "$WORK/src"
WORK=$(cd "$WORK" && pwd)
: > "$WORK/versions.part"

grep -Ev '^[[:space:]]*(#|$)' "$HERE/sources.conf" | while read -r _name _repo _ref _place; do
	[ -n "$_place" ] || die "sources.conf: '$_name' needs a repository, a ref and a place"
	_dir="$WORK/src/${_repo#*/}"
	if [ -n "${SOURCES_FROM:-}" ]; then _url="$SOURCES_FROM/${_repo#*/}"
	else _url="https://github.com/$_repo.git"; fi
	# the whole history (the version counts commits), file contents only for the ref
	git clone -q --filter=blob:none --no-checkout "$_url" "$_dir"
	git -C "$_dir" -c advice.detachedHead=false checkout -q "$_ref"
	printf '%s %s %s %s %s\n' "$_name" "$(git -C "$_dir" rev-list --count HEAD)" \
		"$(git -C "$_dir" log -1 --format=%ct)" "$(git -C "$_dir" rev-parse HEAD)" "$_place" >> "$WORK/versions.part"
done

_dv=$(sed -n 's/^DISTRO_VERSION="\([^"]*\)".*/\1/p' "$WORK/src/lunabsd-setup/distro.conf")
[ -n "$_dv" ] || die "no DISTRO_VERSION in lunabsd-setup's distro.conf"
# NAME COUNT ... -> NAME DISTRO_VERSION.COUNT[_REVISION] ...: packages/REVISION
# goes up when the packaging changes but the sources do not (pkg upgrades only
# to a higher version; 0.1.95_1 is higher than 0.1.95)
_rev=$(tr -cd '0-9' < "$HERE/packages/REVISION" 2> /dev/null)
awk -v dv="$_dv" -v rev="${_rev:-0}" '{ $2 = dv "." $2 (rev > 0 ? "_" rev : ""); print }' "$WORK/versions.part" > "$WORK/versions"
rm -f "$WORK/versions.part"

# The parts that are packages of their own; never installer/ (the live image's)
_parts=$(awk '$5 != "." { printf "%s ", $5 }' "$WORK/versions")
COMPONENTS="$_parts" LUNABSD_SRC="$WORK/src" sh "$WORK/src/lunabsd-setup/tools/compose.sh" "$WORK/tree"
cat "$WORK/versions"
