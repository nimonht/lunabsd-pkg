#!/bin/sh
#
# tools/prepare.sh WORK - fetch what sources.conf and apps.conf name and put
# the LunaBSD tree together (runs anywhere with git and sh: the CI runner, Linux).
#
#   WORK/src/<repository>   each source at its ref
#   WORK/tree               the tree, as lunabsd-setup's tools/compose.sh makes it
#   WORK/versions           one line per package: NAME VERSION EPOCH COMMIT PLACE
#
# PLACE: "." the root of the tree, a folder of the tree (a part), "files"
# (files of the tree installed elsewhere: packages/NAME.files) or "cargo" (a
# compiled app from apps.conf, built by tools/build-app.sh).
#
# SOURCES_FROM=DIR clones from the checkouts in DIR (DIR/lunabsd-setup, ...)
# instead of GitHub: a local build of what is committed there.
# SOURCES_BRANCH=NAME takes each source's branch NAME where it has one,
# instead of the ref the .conf names: CI on a branch of this repository
# builds the same branch of the sources (never for publishing).
# APPS=no leaves the compiled apps out (a quick local build).
set -eu

HERE=$(cd "$(dirname "$0")/.." && pwd)
WORK=${1:?usage: prepare.sh WORK}
die() { printf 'prepare.sh: %s\n' "$*" >&2; exit 1; }
info() { printf 'prepare.sh: %s\n' "$*" >&2; }

[ ! -e "$WORK/tree" ] || die "$WORK/tree is already there (use a new folder)"
mkdir -p "$WORK/src"
WORK=$(cd "$WORK" && pwd)
: > "$WORK/versions.part"

# fetch NAME REPOSITORY REF PLACE: clone at REF (or SOURCES_BRANCH), note NAME COUNT EPOCH COMMIT PLACE
fetch() {
	_dir="$WORK/src/${2#*/}"
	if [ -n "${SOURCES_FROM:-}" ]; then _url="$SOURCES_FROM/${2#*/}"
	else _url="https://github.com/$2.git"; fi
	_ref=$3
	if [ -n "${SOURCES_BRANCH:-}" ] && [ "$SOURCES_BRANCH" != "$_ref" ] &&
		git ls-remote --exit-code --heads "$_url" "refs/heads/$SOURCES_BRANCH" > /dev/null 2>&1; then
		info "$1: branch $SOURCES_BRANCH (instead of $_ref)"
		_ref=$SOURCES_BRANCH
	fi
	# the whole history (the version counts commits), file contents only for the ref
	[ -d "$_dir" ] || git clone -q --filter=blob:none --no-checkout "$_url" "$_dir"
	git -C "$_dir" -c advice.detachedHead=false checkout -q "$_ref"
	printf '%s %s %s %s %s\n' "$1" "$(git -C "$_dir" rev-list --count HEAD)" \
		"$(git -C "$_dir" log -1 --format=%ct)" "$(git -C "$_dir" rev-parse HEAD)" "$4" >> "$WORK/versions.part"
}

grep -Ev '^[[:space:]]*(#|$)' "$HERE/sources.conf" | while read -r _name _repo _ref _place; do
	[ -n "$_place" ] || die "sources.conf: '$_name' needs a repository, a ref and a place"
	fetch "$_name" "$_repo" "$_ref" "$_place"
done
if [ "${APPS:-yes}" != no ]; then
	grep -Ev '^[[:space:]]*(#|$)' "$HERE/apps.conf" | while read -r _name _repo _ref _x; do
		[ -n "$_ref" ] && [ -z "$_x" ] || die "apps.conf: '$_name' needs a repository and a ref"
		fetch "$_name" "$_repo" "$_ref" cargo
	done
fi

_dv=$(sed -n 's/^DISTRO_VERSION="\([^"]*\)".*/\1/p' "$WORK/src/lunabsd-setup/distro.conf")
[ -n "$_dv" ] || die "no DISTRO_VERSION in lunabsd-setup's distro.conf"
# NAME COUNT ... -> NAME BASE.COUNT[_REVISION] ...: BASE is DISTRO_VERSION
# for the tree's packages and the app's own version (Cargo.toml) for an app.
# packages/REVISION goes up when the packaging changes but the sources do
# not (pkg upgrades only to a higher version; 0.1.95_1 is higher than 0.1.95)
_rev=$(tr -cd '0-9' < "$HERE/packages/REVISION" 2> /dev/null)
: > "$WORK/versions"
while read -r _n _count _e _c _p; do
	_base=$_dv
	if [ "$_p" = cargo ]; then
		_base=$(sed -n '/^\[package\]/,/^\[/s/^version *= *"\([0-9.]*\)".*/\1/p' "$WORK/src/$(awk -v n="$_n" '$1 == n { sub(".*/", "", $2); print $2 }' "$HERE/apps.conf")/Cargo.toml" | head -1)
		[ -n "$_base" ] || die "$_n: no version in its Cargo.toml"
	fi
	printf '%s %s.%s%s %s %s %s\n' "$_n" "$_base" "$_count" "$([ "${_rev:-0}" -gt 0 ] && echo "_$_rev")" "$_e" "$_c" "$_p" >> "$WORK/versions"
done < "$WORK/versions.part"
rm -f "$WORK/versions.part"

# The parts that are packages of their own; never installer/ (the live image's)
_parts=$(awk '$5 != "." && $5 != "files" && $5 != "cargo" { printf "%s ", $5 }' "$WORK/versions")
COMPONENTS="$_parts" LUNABSD_SRC="$WORK/src" sh "$WORK/src/lunabsd-setup/tools/compose.sh" "$WORK/tree"

# Files of the tree installed elsewhere (packages/NAME.files: FROM TO MODE),
# at lunabsd-setup's version: only when the tree has every one of them
for _f in "$HERE"/packages/*.files; do
	[ -f "$_f" ] || continue
	_n=$(basename "$_f" .files)
	_miss=$(grep -Ev '^[[:space:]]*(#|$)' "$_f" | while read -r _from _to _mode; do
		[ -f "$WORK/tree/$_from" ] || printf '%s ' "$_from"; done)
	if [ -n "$_miss" ]; then
		info "$_n left out: the tree has no $_miss(lunabsd-setup at this ref)"
		continue
	fi
	awk -v n="$_n" '$1 == "lunabsd-setup" { $1 = n; $5 = "files"; print }' "$WORK/versions" >> "$WORK/versions"
done

# A package that needs one of ours that is left out is left out too
_pass=0
while [ "$_pass" -lt 3 ]; do
	_pass=$((_pass + 1))
	while read -r _n _x; do
		[ -f "$HERE/packages/$_n.deps" ] || continue
		for _d in $(grep -E '^lunabsd-' "$HERE/packages/$_n.deps"); do
			if ! awk -v n="$_d" '$1 == n { f = 1 } END { exit !f }' "$WORK/versions"; then
				info "$_n left out: it needs $_d, which is left out"
				awk -v n="$_n" '$1 != n' "$WORK/versions" > "$WORK/versions.tmp" && mv "$WORK/versions.tmp" "$WORK/versions"
				break
			fi
		done
	done < "$WORK/versions"
done
cat "$WORK/versions"
