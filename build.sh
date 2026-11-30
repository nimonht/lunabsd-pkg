#!/bin/sh
#
# build.sh WORK SITE - the LunaBSD packages and their catalogues (FreeBSD:
# needs pkg). WORK comes from tools/prepare.sh. SITE is what gets published:
#
#   SITE/<ABI>/<branch>/All/*.pkg   the packages
#   SITE/<ABI>/<branch>/            the catalogue (pkg repo): meta.conf, packagesite.pkg, data.pkg
#   SITE/index.html, SITE/lunabsd.pub, SITE/versions.txt
#
# The compiled apps (apps.conf) are built before, per package branch, by
# tools/build-app.sh in VMs of their own (never where the signing key is):
# WORK/apps/<branch>/<package>-<version>.pkg and WORK/apps/<branch>/versions
# (their version there carries the Qt they were built against), which this
# puts in that branch's catalogues. In versions.txt an app is NAME@BRANCH.
#
# PKG_SIGNING_KEY_FILE=FILE signs the catalogues with that RSA key (the CI's
# secret; never in this repository). Without it they are unsigned: for pull
# requests and tries, never published.
#
# Every catalogue has the same architecture-independent packages (abi
# FreeBSD:15:*): one per ABI, because a catalogue serves one ABI, and per
# package branch, because LunaBSD.conf names the branch the system uses: the
# compiled apps are built against that branch's Qt.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
ABIS=${ABIS:-FreeBSD:15:amd64}
BRANCHES=${BRANCHES:-latest quarterly}
SHARE=usr/local/share/freebsd-setup
die() { printf 'build.sh: %s\n' "$*" >&2; exit 1; }

[ $# -eq 2 ] || die "usage: build.sh WORK SITE"
WORK=$(cd "$1" && pwd)
SITE=$2
[ -f "$WORK/versions" ] && [ -d "$WORK/tree" ] || die "$WORK: run tools/prepare.sh first"
command -v pkg > /dev/null || die "needs FreeBSD's pkg"
pkg -N > /dev/null 2>&1 || env ASSUME_ALWAYS_YES=yes pkg bootstrap -f > /dev/null
KEY=${PKG_SIGNING_KEY_FILE:-}
[ -z "$KEY" ] || [ -s "$KEY" ] || die "PKG_SIGNING_KEY_FILE: no key in '$KEY'"

version_of() { awk -v n="$1" '$1 == n { print $2 }' "$WORK/versions"; }

# deps NAME: the manifest's deps block (packages/NAME.deps: one name a line)
deps() {
	[ -f "$HERE/packages/$1.deps" ] || return 0
	echo "deps: {"
	while read -r _d; do
		[ -n "$_d" ] || continue
		_dv=$(version_of "$_d")
		[ -n "$_dv" ] || die "$1 needs $_d, which sources.conf does not name"
		printf '  "%s": { origin: "lunabsd/%s", version: "%s" }\n' "$_d" "$_d" "$_dv"
	done < "$HERE/packages/$1.deps"
	echo "}"
}

rm -rf "$WORK/stage" "$WORK/pkgs"
mkdir -p "$WORK/stage" "$WORK/pkgs"
# the parts of the tree that are packages of their own
_others=$(awk '$5 != "." && $5 != "files" && $5 != "cargo" { print $5 }' "$WORK/versions")

while read -r _name _version _epoch _commit _place; do
	[ "$_place" = cargo ] && continue
	[ -f "$HERE/packages/$_name.ucl" ] || die "no packages/$_name.ucl"
	_st="$WORK/stage/$_name"
	mkdir -p "$_st/$SHARE"
	if [ "$_place" = files ]; then
		# files of the tree, installed elsewhere (packages/NAME.files)
		rm -rf "${_st:?}/usr"
		grep -Ev '^[[:space:]]*(#|$)' "$HERE/packages/$_name.files" | while read -r _from _to _mode; do
			[ -f "$WORK/tree/$_from" ] || die "$_name: the tree has no $_from"
			mkdir -p "$(dirname "$_st/usr/local/$_to")"
			cp "$WORK/tree/$_from" "$_st/usr/local/$_to"
			chmod "$_mode" "$_st/usr/local/$_to"
		done
	elif [ "$_place" = . ]; then
		# the root of the tree: not the parts that are packages of their own,
		# nor installer/ (the live image's graphical installer). Removed by
		# path after the copy: tar's --exclude also drops folders of the same
		# name deeper down (files/caelestia/ is lunabsd-setup's own).
		(cd "$WORK/tree" && tar -cf - .) | tar -xf - -C "$_st/$SHARE"
		for _p in $_others installer; do rm -rf "${_st:?}/$SHARE/$_p"; done
		mkdir -p "$_st/usr/local/sbin"
		ln -s "/$SHARE/setup.sh" "$_st/usr/local/sbin/freebsd-setup"
	else
		[ -d "$WORK/tree/$_place" ] || die "the tree has no $_place/ (for $_name)"
		mkdir -p "$_st/$SHARE/$_place"
		(cd "$WORK/tree/$_place" && tar -cf - .) | tar -xf - -C "$_st/$SHARE/$_place"
	fi
	# every file and link, relative to the prefix; owned by root
	{
		echo "@owner root"
		echo "@group wheel"
		(cd "$_st/usr/local" && find . \( -type f -o -type l \) | sed 's|^\./||' | LC_ALL=C sort)
	} > "$WORK/stage/$_name.plist"
	{
		cat "$HERE/packages/$_name.ucl"
		printf 'version: "%s"\n' "$_version"
		deps "$_name"
	} > "$WORK/stage/$_name.ucl"
	# the commit's time for every file: the same commit gives the same package
	pkg create -t "$_epoch" -M "$WORK/stage/$_name.ucl" -p "$WORK/stage/$_name.plist" \
		-r "$_st" -o "$WORK/pkgs" < /dev/null
	[ -f "$WORK/pkgs/$_name-$_version.pkg" ] || die "pkg create made no $_name-$_version.pkg"
	echo "built $_name $_version ($(wc -l < "$WORK/stage/$_name.plist" | tr -d ' ') plist lines, $(printf %.12s "$_commit"))"
done < "$WORK/versions"

_apps=$(awk '$5 == "cargo" { print $1 }' "$WORK/versions")
rm -rf "$SITE"
for _abi in $ABIS; do
	for _br in $BRANCHES; do
		_d="$SITE/$_abi/$_br"
		mkdir -p "$_d/All"
		cp "$WORK/pkgs/"*.pkg "$_d/All/"
		# the apps built against this branch's Qt, for this ABI: every one, or no catalogue
		for _a in $_apps; do
			_av=$(awk -v n="$_a" '$1 == n { print $2 }' "$WORK/apps/$_br/versions" 2> /dev/null)
			_f="$WORK/apps/$_br/$_a-$_av.pkg"
			[ -n "$_av" ] && [ -f "$_f" ] || die "no $_a package for $_br in $WORK/apps/$_br (tools/build-app.sh makes it)"
			_fa=$(pkg query -F "$_f" '%q')
			[ "$_fa" = "$_abi" ] || die "$_a-$_av.pkg ($_br) is for $_fa, not $_abi"
			cp "$_f" "$_d/All/"
		done
		if [ -n "$KEY" ]; then pkg repo -q "$_d" "rsa:$KEY" < /dev/null
		else pkg repo -q "$_d" < /dev/null; fi
		[ -f "$_d/meta.conf" ] && [ -f "$_d/packagesite.pkg" ] || die "pkg repo made no catalogue in $_d"
	done
done

cp "$HERE/keys/lunabsd.pub" "$SITE/lunabsd.pub"
{
	awk '$5 != "cargo" { print $1, $2, $4 }' "$WORK/versions"
	for _br in $BRANCHES; do
		[ -z "$_apps" ] || awk -v b="$_br" '{ print $1 "@" b, $2, $4 }' "$WORK/apps/$_br/versions"
	done
} > "$SITE/versions.txt"
sh "$HERE/tools/index.sh" "$SITE/versions.txt" "$WORK/versions" "$ABIS" "$BRANCHES" > "$SITE/index.html"
if [ -n "$KEY" ]; then echo "signed catalogues in $SITE"; else echo "UNSIGNED catalogues in $SITE (not for publishing)"; fi
