#!/bin/sh
#
# tools/check-site.sh SITE [PUBLISHED_VERSIONS] - before publishing (any
# system with tar that reads zstd): every catalogue is signed, and no
# package goes back. A version lower than the published one, or the same
# version from another commit (a source's history rewritten), would never
# reach systems that have the published one: pkg upgrades only to higher
# versions. A name (NAME or NAME@BRANCH) of the published versions.txt that
# the new one lacks would silently vanish from systems' updates: refused,
# unless packages/REMOVED (next to tools/, one name a line, may be absent)
# lists it. PUBLISHED_VERSIONS is the live site's versions.txt (missing: the
# first publication).
set -eu
SITE=${1:?usage: check-site.sh SITE [PUBLISHED_VERSIONS]}
PUB=${2:-}
REMOVED=${REMOVED_FILE:-$(dirname "$0")/../packages/REMOVED}
bad=0
n=0
for _c in "$SITE"/*/*/packagesite.pkg; do
	[ -f "$_c" ] || continue
	n=$((n + 1))
	if ! tar -tf "$_c" 2> /dev/null | grep -qx signature; then
		echo "not signed: $_c"
		bad=1
	fi
done
[ "$n" -gt 0 ] || { echo "no catalogue in $SITE"; exit 1; }
if [ -n "$PUB" ] && [ -s "$PUB" ]; then
	while read -r _n _v _c; do
		_pv=$(awk -v n="$_n" '$1 == n { print $2 }' "$PUB")
		_pc=$(awk -v n="$_n" '$1 == n { print $3 }' "$PUB")
		[ -n "$_pv" ] || continue
		if [ "$_v" = "$_pv" ]; then
			[ "$_c" = "$_pc" ] || { echo "$_n: version $_v again, from another commit ($_pc before, $_c now)"; bad=1; }
		elif [ "$(printf '%s\n%s\n' "$_v" "$_pv" | sort -V | head -1)" = "$_v" ]; then
			echo "$_n: version $_v is lower than the published $_pv"
			bad=1
		fi
	done < "$SITE/versions.txt"
	while read -r _n _rest; do
		[ -n "$_n" ] || continue
		awk -v n="$_n" '$1 == n { f = 1 } END { exit !f }' "$SITE/versions.txt" && continue
		if [ -f "$REMOVED" ] && grep -qx -- "$_n" "$REMOVED"; then continue; fi
		echo "$_n: published before, missing now (list it in packages/REMOVED if that is meant)"
		bad=1
	done < "$PUB"
fi
[ "$bad" -eq 0 ] && echo "$n catalogues signed; no package goes back"
exit "$bad"
