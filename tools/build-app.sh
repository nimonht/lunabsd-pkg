#!/bin/sh
#
# tools/build-app.sh WORK OUT - the compiled apps of WORK/versions (place
# "cargo": apps.conf), each one a package OUT/<name>-<version>.pkg built
# against the Qt of the package branch this system uses. FreeBSD, as root, on
# a throwaway machine (CI's VM for that branch): it installs what the build
# needs. Never where the signing key is: cargo runs the build scripts of the
# crates it downloads.
#
#   bin/<name>                                      the program
#   share/applications/<name>.desktop               its menu entry (data/ of its source)
#   share/icons/hicolor/scalable/apps/<name>.svg    its icon
#
# The manifest is packages/<name>.ucl with abi, version and deps added
# (packages/<name>.deps: ours at the version WORK/versions gives them,
# FreeBSD's at the version this branch has). Before packaging, the program's
# --self-test must pass off screen.
#
# The version is WORK/versions' with the Qt it is built against added
# (0.1.0.13_1 against Qt 6.11.3: 0.1.0.13.61103_1), written to OUT/versions.
# The QML compiled into the program (qmlcachegen) uses Qt's private API
# (symbol version Qt_6_PRIVATE_API), which is only promised to work with the
# Qt release it was built against: as FreeBSD's ports do with the programs
# that use it, a new Qt gives a new version, so pkg upgrade replaces the app
# together with Qt.
set -eu

HERE=$(cd "$(dirname "$0")/.." && pwd)
die() { printf 'build-app.sh: %s\n' "$*" >&2; exit 1; }
[ $# -eq 2 ] || die "usage: build-app.sh WORK OUT"
WORK=$(cd "$1" && pwd)
mkdir -p "$2"
OUT=$(cd "$2" && pwd)
[ -f "$WORK/versions" ] || die "$WORK: run tools/prepare.sh first"
if ! awk '$5 == "cargo" { f = 1 } END { exit !f }' "$WORK/versions"; then
	echo "no compiled apps in $WORK/versions"
	exit 0
fi
command -v pkg > /dev/null || die "needs FreeBSD's pkg"
export ASSUME_ALWAYS_YES=yes
pkg -N > /dev/null 2>&1 || pkg bootstrap -f > /dev/null
pkg update -q || die "pkg update failed"
ABI=$(pkg config abi)

src_of() { awk -v n="$1" '$1 == n { sub(".*/", "", $2); print $2 }' "$HERE/apps.conf"; }
version_of() { awk -v n="$1" '$1 == n { print $2 }' "$WORK/versions"; }

# what the builds need, and each app's dependencies from FreeBSD (also at
# build time: the self-test runs the program)
_need="rust pkgconf"
for _n in $(awk '$5 == "cargo" { print $1 }' "$WORK/versions"); do
	[ -f "$HERE/packages/$_n.ucl" ] || die "no packages/$_n.ucl"
	if [ -f "$HERE/packages/$_n.deps" ]; then
		_need="$_need $(grep -Ev '^(lunabsd-|[[:space:]]*$)' "$HERE/packages/$_n.deps" | tr '\n' ' ')"
	fi
done
for _d in $_need; do
	[ -n "$(pkg rquery '%n' "$_d" 2> /dev/null)" ] || die "this branch has no package $_d"
done
# shellcheck disable=SC2086 # (a list of names)
pkg install -y $_need > /dev/null || die "pkg install $_need failed"
QMAKE=$(ls /usr/local/lib/qt6/bin/qmake /usr/local/bin/qmake6 2> /dev/null | head -1)
[ -n "$QMAKE" ] || die "no qmake for Qt 6"
export QMAKE
_qt=$(pkg query '%v' qt6-declarative)
[ -n "$_qt" ] || die "qt6-declarative is not installed"
# 6.11.3_1 -> 61103 (major, minor and patch; port revision and epoch dropped)
_qc=$(echo "${_qt%%[_,]*}" | awk -F. '{ printf "%d", $1 * 10000 + $2 * 100 + $3 }')
echo "building against Qt $_qt (qt6-declarative; in the versions: $_qc), $(rustc --version), $ABI"
: > "$OUT/versions"

# deps NAME: the manifest's deps block
deps() {
	[ -f "$HERE/packages/$1.deps" ] || return 0
	echo "deps: {"
	while read -r _d; do
		[ -n "$_d" ] || continue
		case "$_d" in
		lunabsd-*)
			_dv=$(version_of "$_d")
			[ -n "$_dv" ] || die "$1 needs $_d, which is not built"
			_do="lunabsd/$_d" ;;
		*)
			_dv=$(pkg query '%v' "$_d")
			_do=$(pkg query '%o' "$_d") ;;
		esac
		printf '  "%s": { origin: "%s", version: "%s" }\n' "$_d" "$_do" "$_dv"
	done < "$HERE/packages/$1.deps"
	echo "}"
}

_rt=$(mktemp -d)
chmod 700 "$_rt"
while read -r _n _wv _e _c _p; do
	[ "$_p" = cargo ] || continue
	# BASE[_REVISION] -> BASE.QT[_REVISION]
	_v="${_wv%%_*}.$_qc"
	[ "$_wv" = "${_wv%%_*}" ] || _v="${_v}_${_wv#*_}"
	_src="$WORK/src/$(src_of "$_n")"
	[ -f "$_src/Cargo.lock" ] || die "$_n: no Cargo.lock (cargo build --locked needs it)"
	for _f in "data/$_n.desktop" "data/$_n.svg"; do
		[ -f "$_src/$_f" ] || die "$_n: its source has no $_f"
	done
	echo "== $_n $_v ($(printf %.12s "$_c"))"
	(cd "$_src" && cargo build --release --locked < /dev/null) || die "$_n: cargo build failed"
	_bin="${CARGO_TARGET_DIR:-$_src/target}/release/$_n"
	[ -x "$_bin" ] || die "$_n: cargo made no $_bin"

	_log="$WORK/$_n-selftest.log"
	if ! (cd "$_rt" && env XDG_RUNTIME_DIR="$_rt" QT_QPA_PLATFORM=offscreen timeout 120 "$_bin" --self-test < /dev/null > "$_log" 2>&1) ||
		! grep -q 'SELF-TEST OK' "$_log"; then
		cat "$_log"
		die "$_n: --self-test failed"
	fi
	grep 'SELF-TEST OK' "$_log"

	_st="$WORK/stage-app/$_n"
	rm -rf "$_st"
	install -d "$_st/usr/local/bin" "$_st/usr/local/share/applications" "$_st/usr/local/share/icons/hicolor/scalable/apps"
	install -m 755 "$_bin" "$_st/usr/local/bin/$_n"
	install -m 644 "$_src/data/$_n.desktop" "$_st/usr/local/share/applications/$_n.desktop"
	install -m 644 "$_src/data/$_n.svg" "$_st/usr/local/share/icons/hicolor/scalable/apps/$_n.svg"
	{
		echo "@owner root"
		echo "@group wheel"
		(cd "$_st/usr/local" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
	} > "$WORK/stage-app/$_n.plist"
	{
		cat "$HERE/packages/$_n.ucl"
		printf 'abi: "%s"\nversion: "%s"\n' "$ABI" "$_v"
		deps "$_n"
	} > "$WORK/stage-app/$_n.ucl"
	pkg create -t "$_e" -M "$WORK/stage-app/$_n.ucl" -p "$WORK/stage-app/$_n.plist" \
		-r "$_st" -o "$OUT" < /dev/null
	[ -f "$OUT/$_n-$_v.pkg" ] || die "pkg create made no $_n-$_v.pkg"
	# Qt's symbol versions the program needs (a Qt_6.N one would not load with an older Qt)
	_qv=$(readelf -V "$_bin" 2> /dev/null | sed -n 's/.*Name: \(Qt_[0-9A-Za-z_.]*\).*/\1/p' | sort -u | tr '\n' ' ')
	printf '%s %s %s %s cargo\n' "$_n" "$_v" "$_e" "$_c" >> "$OUT/versions"
	printf '%s %s %s qt6-declarative-%s rust-%s\n' "$_n" "$_v" "$ABI" "$_qt" "$(rustc --version | awk '{ print $2 }')" >> "$OUT/built.txt"
	echo "built $_n $_v for $ABI against Qt $_qt (Qt symbol versions it needs: ${_qv:-none})"
done < "$WORK/versions"
rm -rf "$_rt"
