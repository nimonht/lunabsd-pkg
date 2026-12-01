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
# WORK/apps/<branch>/<package>-<version>.pkg (their version carries the Qt
# they were built against), which this puts in that branch's catalogues. That
# job is not trusted: only regular files and folders are accepted from it, and
# each app's name and version are read from the package itself (its version
# must be WORK/versions' one with the Qt code added), never from the
# apps/<branch>/versions text, which is for people. In versions.txt an app is
# NAME@BRANCH.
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
# nothing but regular files and folders may come from the apps job
if [ -d "$WORK/apps" ]; then
	_odd=$(find "$WORK/apps" ! -type f ! -type d)
	[ -z "$_odd" ] || die "$WORK/apps holds more than files and folders: $_odd"
fi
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
rm -f "$WORK/apps.txt"
: > "$WORK/apps.txt"
for _abi in $ABIS; do
	for _br in $BRANCHES; do
		_d="$SITE/$_abi/$_br"
		mkdir -p "$_d/All"
		cp "$WORK/pkgs/"*.pkg "$_d/All/"
		# the apps built against this branch's Qt, for this ABI: every one, or no catalogue
		for _a in $_apps; do
			_base=$(version_of "$_a")
			_base=${_base%%_*}
			set -- "$WORK/apps/$_br/$_a"-*.pkg
			[ $# -eq 1 ] && [ -f "$1" ] && [ ! -L "$1" ] || die "$_br: need exactly one $_a-VERSION.pkg in $WORK/apps/$_br (tools/build-app.sh makes it)"
			_f=$1
			_q=$(pkg query -F "$_f" '%n %v' < /dev/null) || die "$_f is not a package"
			_pn=${_q% *}
			_av=${_q#* }
			[ "$_pn" = "$_a" ] || die "$_f is the package $_pn, not $_a"
			_rest=${_av#"$_base".}
			_qt=${_rest%%_*}
			_rev=${_rest#"$_qt"}
			case $_rest in
			"$_av" | '' | *[!0-9_]*) die "$_f: version $_av is not $_base.QTCODE[_REVISION]" ;;
			esac
			case $_qt in '' | *[!0-9]*) die "$_f: version $_av is not $_base.QTCODE[_REVISION]" ;; esac
			case $_rev in '' | _[0-9]*) ;; *) die "$_f: version $_av is not $_base.QTCODE[_REVISION]" ;; esac
			case ${_rev#_} in *[!0-9]*) die "$_f: version $_av is not $_base.QTCODE[_REVISION]" ;; esac
			[ "$(basename "$_f")" = "$_pn-$_av.pkg" ] || die "$_f should be called $_pn-$_av.pkg"
			_fa=$(pkg query -F "$_f" '%q')
			[ "$_fa" = "$_abi" ] || die "$_a-$_av.pkg ($_br) is for $_fa, not $_abi"
			cp "$_f" "$_d/All/"
			echo "$_a@$_br $_av $(awk -v n="$_a" '$1 == n { print $4 }' "$WORK/versions")" >> "$WORK/apps.txt"
		done
		if [ -n "$KEY" ]; then pkg repo -q "$_d" "rsa:$KEY" < /dev/null
		else pkg repo -q "$_d" < /dev/null; fi
		[ -f "$_d/meta.conf" ] && [ -f "$_d/packagesite.pkg" ] || die "pkg repo made no catalogue in $_d"
	done
done

cp "$HERE/keys/lunabsd.pub" "$SITE/lunabsd.pub"
{
	awk '$5 != "cargo" { print $1, $2, $4 }' "$WORK/versions"
	sort -u "$WORK/apps.txt"
} > "$SITE/versions.txt"
sh "$HERE/tools/index.sh" "$SITE/versions.txt" "$WORK/versions" "$ABIS" "$BRANCHES" > "$SITE/index.html"
if [ -n "$KEY" ]; then echo "signed catalogues in $SITE"; else echo "UNSIGNED catalogues in $SITE (not for publishing)"; fi
