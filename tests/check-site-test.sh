#!/bin/sh
#
# tests/check-site-test.sh - tools/check-site.sh on fake sites (any system
# with tar): signed ok, unsigned, a lower version, the same version from
# another commit, a vanished package, a vanished package listed in REMOVED.
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT INT TERM
fail=0

# mksite DIR signed|unsigned: one catalogue and a versions.txt (stdin)
mksite() {
	mkdir -p "$1/FreeBSD:15:amd64/latest"
	_w=$(mktemp -d -p "$T")
	echo '{}' > "$_w/packagesite.yaml"
	if [ "$2" = signed ]; then
		echo sig > "$_w/signature"
		(cd "$_w" && tar -cf "$1/FreeBSD:15:amd64/latest/packagesite.pkg" packagesite.yaml signature)
	else
		(cd "$_w" && tar -cf "$1/FreeBSD:15:amd64/latest/packagesite.pkg" packagesite.yaml)
	fi
	cat > "$1/versions.txt"
}

# expect NAME WANT(0|1) SITE PUBLISHED [REMOVED]
expect() {
	_rf=${5:-$T/none}
	if REMOVED_FILE=$_rf sh "$HERE/tools/check-site.sh" "$3" "$4" > "$T/out" 2>&1; then _got=0; else _got=1; fi
	if [ "$_got" = "$2" ]; then echo "ok: $1"
	else echo "FAIL: $1 (exit $_got, wanted $2)"; cat "$T/out"; fail=1; fi
}

printf 'a 1.1 c1\nb 1.1 c2\nc@latest 1.1 c3\n' > "$T/pub"

printf 'a 1.2 c9\nb 1.1 c2\nc@latest 1.1 c3\n' | mksite "$T/ok" signed
expect "signed, higher version" 0 "$T/ok" "$T/pub"

printf 'a 1.2 c9\nb 1.1 c2\nc@latest 1.1 c3\n' | mksite "$T/unsigned" unsigned
expect "unsigned refused" 1 "$T/unsigned" "$T/pub"

printf 'a 1.0 c9\nb 1.1 c2\nc@latest 1.1 c3\n' | mksite "$T/lower" signed
expect "lower version refused" 1 "$T/lower" "$T/pub"

printf 'a 1.1 cX\nb 1.1 c2\nc@latest 1.1 c3\n' | mksite "$T/other" signed
expect "same version, other commit refused" 1 "$T/other" "$T/pub"

printf 'a 1.1 c1\nb 1.1 c2\n' | mksite "$T/gone" signed
expect "vanished package refused" 1 "$T/gone" "$T/pub"

printf 'c@latest\n' > "$T/removed"
expect "vanished package in REMOVED accepted" 0 "$T/gone" "$T/pub" "$T/removed"

printf 'c@latest\n' > "$T/removed2"
printf 'a 1.1 c1\n' | mksite "$T/gone2" signed
expect "another vanished one still refused" 1 "$T/gone2" "$T/pub" "$T/removed2"

exit "$fail"
