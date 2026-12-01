#!/bin/sh
#
# tests/app-test.sh WORK SITE BRANCH - the compiled apps as a LunaBSD system
# gets them: FreeBSD's packages from BRANCH plus this site's BRANCH catalogue,
# on a fresh machine with nothing built on it (no rust, no build tools: a
# runtime dependency the packages forget shows here). As root, on a throwaway
# machine (CI's VM): it changes pkg's repositories, adds a user and a polkit
# rule, installs and removes packages. EXPECT_SIGNED=yes: the catalogue must
# be signed with keys/lunabsd.pub.
#
# LunaBSD Hello is run as a user, off screen: its self-test, and real actions
# through pkexec and lunabsd-helper (the user is let through by a polkit rule
# for that user only: there is no one to type a password).
set -u

HERE=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(cd "${1:?usage: app-test.sh WORK SITE BRANCH}" && pwd)
SITE=$(cd "${2:?usage: app-test.sh WORK SITE BRANCH}" && pwd)
BRANCH=${3:?usage: app-test.sh WORK SITE BRANCH}
EXPECT_SIGNED=${EXPECT_SIGNED:-no}
export ASSUME_ALWAYS_YES=yes
pass=0 fail=0
ok() {
	if [ "$2" = "$3" ]; then echo "ok:   $1"; pass=$((pass + 1))
	else echo "FAIL: $1"; echo "  expected: $2"; echo "  got:      $3"; fail=$((fail + 1)); fi
}
info() { echo "info: $*"; }
say() { printf '\n### %s\n' "$*"; }
# the site's versions.txt: an app is NAME@BRANCH (its version carries the Qt it is built against)
site_version() { awk -v n="$1" '$1 == n { print $2 }' "$SITE/versions.txt"; }
mode() { stat -f '%Lp %Su:%Sg' "$1" 2> /dev/null || echo missing; }

_apps=$(awk '$5 == "cargo" { print $1 }' "$WORK/versions")
if [ -z "$_apps" ]; then
	echo "no compiled apps in $WORK/versions: nothing to test"
	exit 0
fi
pkg -N > /dev/null 2>&1 || pkg bootstrap -f > /dev/null
ABI=$(pkg config abi)
CAT="$SITE/$ABI/$BRANCH"
[ -f "$CAT/packagesite.pkg" ] || { echo "FAIL: no catalogue $CAT"; exit 1; }

say "the repositories: FreeBSD's $BRANCH and LunaBSD's"
mkdir -p /usr/local/etc/pkg/repos
# (as lunabsd-setup's stages/base.sh: FreeBSD 15's repository names)
printf 'FreeBSD-ports: { url: "pkg+https://pkg.FreeBSD.org/${ABI}/%s" }\n' "$BRANCH" > /usr/local/etc/pkg/repos/FreeBSD.conf
if [ "$EXPECT_SIGNED" = yes ]; then _s="signature_type: \"pubkey\", pubkey: \"$HERE/keys/lunabsd.pub\""
else _s='signature_type: "none"'; fi
printf 'LunaBSD: { url: "file://%s", %s, enabled: yes }\n' "$CAT" "$_s" > /usr/local/etc/pkg/repos/LunaBSD.conf
pkg update -f > "$WORK/app-update.log" 2>&1; ok "pkg update" 0 $?
for _a in $_apps; do
	ok "$_a is in the $BRANCH catalogue at its version" "$(site_version "$_a@$BRANCH")" "$(pkg rquery -r LunaBSD '%v' "$_a")"
done
ok "lunabsd-helper is in the $BRANCH catalogue at its version" "$(site_version lunabsd-helper)" "$(pkg rquery -r LunaBSD '%v' lunabsd-helper)"
info "rust installed: $(pkg info -e rust && echo yes || echo no) (must be no: a fresh machine)"

say "installing LunaBSD Hello"
pkg install -y lunabsd-hello > "$WORK/app-install.log" 2>&1; _rc=$?
ok "pkg install lunabsd-hello" 0 "$_rc"
[ "$_rc" -eq 0 ] || tail -20 "$WORK/app-install.log"
for _d in lunabsd-helper polkit qt6-base qt6-declarative qt6-wayland plex-ttf; do
	ok "... $_d came with it" 0 "$(pkg info -e "$_d"; echo $?)"
done
ok "the program" "755 root:wheel" "$(mode /usr/local/bin/lunabsd-hello)"
ok "its menu entry" "644 root:wheel" "$(mode /usr/local/share/applications/lunabsd-hello.desktop)"
ok "its icon" "644 root:wheel" "$(mode /usr/local/share/icons/hicolor/scalable/apps/lunabsd-hello.svg)"
ok "the helper" "755 root:wheel" "$(mode /usr/local/libexec/lunabsd-helper)"
ok "the helper's polkit actions" "644 root:wheel" "$(mode /usr/local/share/polkit-1/actions/org.lunabsd.helper.policy)"
pkg check -s -q lunabsd-hello lunabsd-helper > /dev/null 2>&1; ok "pkg check: every file as packaged" 0 $?
_bad=$(ldd /usr/local/bin/lunabsd-hello 2>&1 | grep -c 'not found')
ok "every library the program needs is there" 0 "$_bad"
# the dependency versions recorded at build time against what this branch installed
pkg query '%dn %dv' lunabsd-hello | while read -r _dn _dv; do
	_iv=$(pkg query '%v' "$_dn")
	[ "$_dv" = "$_iv" ] && info "  needs $_dn $_dv: installed $_iv" || info "  needs $_dn $_dv: installed $_iv (differs)"
done

say "measured: does pkg insist on a dependency's recorded version?"
# a package that names figlet at a version no repository has
_pr=$(mktemp -d)
mkdir -p "$_pr/stage/usr/local/share/doc/lunabsd-depprobe" "$_pr/repo"
echo probe > "$_pr/stage/usr/local/share/doc/lunabsd-depprobe/README"
cat > "$_pr/m.ucl" <<EOF
name: "lunabsd-depprobe"
origin: "lunabsd/lunabsd-depprobe"
version: "1"
comment: "test"
desc: "test"
maintainer: "test@example.org"
www: "https://example.org"
prefix: "/usr/local"
abi: "FreeBSD:15:*"
deps: { "figlet": { origin: "misc/figlet", version: "0.0.1" } }
EOF
echo share/doc/lunabsd-depprobe/README > "$_pr/plist"
pkg create -M "$_pr/m.ucl" -p "$_pr/plist" -r "$_pr/stage" -o "$_pr/repo" < /dev/null > /dev/null 2>&1
pkg repo -q "$_pr/repo" < /dev/null > /dev/null 2>&1
printf 'Depprobe: { url: "file://%s", signature_type: "none", enabled: yes }\n' "$_pr/repo" > /usr/local/etc/pkg/repos/Depprobe.conf
pkg update -q > /dev/null 2>&1
pkg delete -y figlet > /dev/null 2>&1
pkg install -y lunabsd-depprobe > "$WORK/depprobe.log" 2>&1; _rc=$?
ok "a dependency at another version than recorded is installed anyway (pkg matches by name)" \
	"0 $(pkg rquery -r FreeBSD-ports '%v' figlet)" "$_rc $(pkg query '%v' figlet)"
[ "$_rc" -eq 0 ] || sed 's/^/  /' "$WORK/depprobe.log"
pkg delete -y lunabsd-depprobe figlet > /dev/null 2>&1
rm -f /usr/local/etc/pkg/repos/Depprobe.conf
rm -rf "$_pr"
pkg update -q > /dev/null 2>&1

say "LunaBSD Hello, as a user"
sysrc -q dbus_enable=YES > /dev/null
service dbus status > /dev/null 2>&1 || service dbus start > /dev/null 2>&1
sleep 1
pw useradd probe -m -s /bin/sh 2> /dev/null || true
mkdir -p /usr/local/etc/polkit-1/rules.d
cat > /usr/local/etc/polkit-1/rules.d/00-lunabsd-app-test.rules <<'R'
polkit.addRule(function(action, subject) {
	if (action.id.indexOf("org.lunabsd.helper.") == 0 && subject.user == "probe")
		return polkit.Result.YES;
});
R
ok "polkit knows every one of the helper's actions" "autoremove clean install remove service upgrade" \
	"$(pkaction 2> /dev/null | sed -n 's/^org\.lunabsd\.helper\.//p' | sort | tr '\n' ' ' | sed 's/ $//')"
_rt=/tmp/rt-probe
rm -rf "$_rt"; install -d -m 700 -o probe "$_rt"
# U SECONDS ARGS: lunabsd-hello as probe, off screen (its output in $WORK/hello.log).
# timeout --foreground: without it, timeout(1) adopts every process started
# below it and waits for all of them, and a service Hello switches on (a
# daemon running as root) never ends.
U() {
	_t=$1; shift
	su probe -c "cd && env XDG_RUNTIME_DIR=$_rt QT_QPA_PLATFORM=offscreen timeout --foreground $_t /usr/local/bin/lunabsd-hello $*" \
		< /dev/null > "$WORK/hello.log" 2>&1
}
U 120 --self-test; _rc=$?
ok "lunabsd-hello --self-test" "0 yes" "$_rc $(grep -q 'SELF-TEST OK' "$WORK/hello.log" && echo yes || echo no)"
grep 'SELF-TEST' "$WORK/hello.log"
_qp=$(grep -Ec 'TypeError|ReferenceError|is not a function|is not installed|failed to load' "$WORK/hello.log")
ok "... no QML problem" 0 "$_qp"

U 300 --self-test --try-action clean; _rc=$?
ok "Hello empties the package cache through pkexec and the helper" "0 yes" \
	"$_rc $(grep -q 'finished: 0' "$WORK/hello.log" && echo yes || echo no)"
grep -E '^(qml: )?(status|finished|FAIL)' "$WORK/hello.log" | sed 's/^/  /'
grep -q 'lunabsd-helper.*clean (asked by uid' /var/log/messages; ok "... the helper logged it, with who asked" 0 $?

sysrc -q ntpd_enable=NO > /dev/null; service ntpd onestop > /dev/null 2>&1
U 120 --self-test --try-action service:ntpd:on; _rc=$?
ok "Hello switches a service on" "0 YES" "$_rc $(sysrc -n ntpd_enable)"
grep -E '^(qml: )?(status|finished|FAIL)' "$WORK/hello.log" | sed 's/^/  /'
U 120 --self-test --try-action service:ntpd:off; _rc=$?
ok "... and off again" "0 NO" "$_rc $(sysrc -n ntpd_enable)"

if awk '$1 == "lunabsd-packageinstaller" && $5 == "cargo" { f = 1 } END { exit !f }' "$WORK/versions"; then
	say "LunaBSD Software (the package installer), as a user"
	pkg install -y lunabsd-packageinstaller > "$WORK/pi-install.log" 2>&1; ok "pkg install lunabsd-packageinstaller" 0 $?
	ok "the program" "755 root:wheel" "$(mode /usr/local/bin/lunabsd-packageinstaller)"
	ok "its menu entry" "644 root:wheel" "$(mode /usr/local/share/applications/lunabsd-packageinstaller.desktop)"
	# PI SECONDS ARGS: as probe, off screen (output in $WORK/pi.log)
	PI() {
		_t=$1; shift
		su probe -c "cd && env XDG_RUNTIME_DIR=$_rt QT_QPA_PLATFORM=offscreen timeout --foreground $_t /usr/local/bin/lunabsd-packageinstaller $*" \
			< /dev/null > "$WORK/pi.log" 2>&1
	}
	PI 180 --self-test; _rc=$?
	ok "lunabsd-packageinstaller --self-test (the real catalogue, as a user)" "0 yes" "$_rc $(grep -q 'SELF-TEST OK' "$WORK/pi.log" && echo yes || echo no)"
	grep 'SELF-TEST' "$WORK/pi.log"
	PI 60 --check-apps; ok "every one of LunaBSD's picks is in the $BRANCH catalogue" 0 $?
	tail -1 "$WORK/pi.log"
	pkg delete -y figlet > /dev/null 2>&1
	PI 300 --self-test --try-action install:figlet; _rc=$?
	ok "it installs a program through pkexec and the helper" "0 yes" "$_rc $(pkg info -e figlet && echo yes || echo no)"
	grep -E '^(qml: )?(status|finished|FAIL)' "$WORK/pi.log" | sed 's/^/  /'
	PI 300 --self-test --try-action remove:figlet; _rc=$?
	ok "... and removes it again (after showing what would go)" "0 no" "$_rc $(pkg info -e figlet && echo yes || echo no)"
	grep -E '^(qml: )?(plan|status|finished|FAIL)' "$WORK/pi.log" | sed 's/^/  /'
	pkg delete -y lunabsd-packageinstaller > /dev/null 2>&1; ok "pkg delete lunabsd-packageinstaller" 0 $?
fi

say "show at start"
rm -rf /home/probe/.config/autostart /usr/local/etc/xdg/autostart/lunabsd-hello.desktop
U 10 --autostart; ok "no autostart entry: --autostart quits at once" 0 $?
mkdir -p /usr/local/etc/xdg/autostart
printf '# Written by FreeBSD-setup\n[Desktop Entry]\nType=Application\nName=LunaBSD Hello\nExec=lunabsd-hello --autostart\n' \
	> /usr/local/etc/xdg/autostart/lunabsd-hello.desktop
U 5 --autostart; ok "the system's entry: the window opens (and runs until stopped)" 124 $?
su probe -c 'mkdir -p ~/.config/autostart && printf "[Desktop Entry]\nHidden=true\n" > ~/.config/autostart/lunabsd-hello.desktop'
U 10 --autostart; ok "the user switched it off: --autostart quits at once" 0 $?
rm -f /usr/local/etc/xdg/autostart/lunabsd-hello.desktop /usr/local/etc/polkit-1/rules.d/00-lunabsd-app-test.rules

say "removing"
pkg delete -y lunabsd-hello lunabsd-helper > /dev/null 2>&1; ok "pkg delete lunabsd-hello lunabsd-helper" 0 $?
_left=""
for _f in /usr/local/bin/lunabsd-hello /usr/local/libexec/lunabsd-helper /usr/local/share/applications/lunabsd-hello.desktop \
	/usr/local/share/icons/hicolor/scalable/apps/lunabsd-hello.svg /usr/local/share/polkit-1/actions/org.lunabsd.helper.policy; do
	[ -e "$_f" ] && _left="$_left $_f"
done
ok "their files are gone" "" "$_left"

printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
