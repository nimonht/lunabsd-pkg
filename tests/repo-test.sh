#!/bin/sh
#
# tests/repo-test.sh WORK SITE - the built repository as a FreeBSD system
# sees it: installs, upgrades and removes the packages ON THIS SYSTEM (as
# root, on a throwaway machine: the CI's VM). WORK and SITE as build.sh left
# them. EXPECT_SIGNED=yes: the catalogues must be signed with keys/lunabsd.pub
# (and a catalogue with no signature, or another key's, must be refused).
#
# Only this test's repositories are used (pkg -R), never FreeBSD's.
set -u

HERE=$(cd "$(dirname "$0")/.." && pwd)
WORK=$(cd "${1:?usage: repo-test.sh WORK SITE}" && pwd)
SITE=$(cd "${2:?usage: repo-test.sh WORK SITE}" && pwd)
EXPECT_SIGNED=${EXPECT_SIGNED:-no}
SHARE=/usr/local/share/freebsd-setup
export ASSUME_ALWAYS_YES=yes
ABI=$(pkg config abi)
CAT="$SITE/$ABI/latest"
RC=$(mktemp -d)
pass=0 fail=0
ok() {
	if [ "$2" = "$3" ]; then echo "ok:   $1"; pass=$((pass + 1))
	else echo "FAIL: $1"; echo "  expected: $2"; echo "  got:      $3"; fail=$((fail + 1)); fi
}
info() { echo "info: $*"; }
P() { pkg -R "$RC" "$@"; }
# conf NAME DIR SIGNED: this test's only repository
conf() {
	rm -f "$RC"/*.conf
	if [ "$3" = yes ]; then _s="signature_type: \"pubkey\", pubkey: \"$HERE/keys/lunabsd.pub\""
	else _s='signature_type: "none"'; fi
	printf '%s: { url: "file://%s", %s, enabled: yes }\n' "$1" "$2" "$_s" > "$RC/$1.conf"
}
version_of() { awk -v n="$1" '$1 == n { print $2 }' "$WORK/versions"; }
owner_of() { pkg which -q "$1" 2>/dev/null | sed 's/-[^-]*$//'; }
names() { pkg query -g '%n' 'lunabsd-*' 2>/dev/null | sort | tr '\n' ' '; }

info "pkg $(pkg -v), ABI $ABI"
say() { printf '\n### %s\n' "$*"; }

say "every file of the tree is in exactly one package"
# the tree's files, without installer/ (no package has it), against the plists
(cd "$WORK/tree" && find . \( -type f -o -type l \) ! -path './installer/*' | sed 's|^\./|share/freebsd-setup/|' | LC_ALL=C sort) > "$WORK/tree.files"
# (the tree's packages only: lunabsd-helper installs files of the tree elsewhere)
for _n in $(awk '$5 != "files" && $5 != "cargo" { print $1 }' "$WORK/versions"); do
	cat "$WORK/stage/$_n.plist"
done | grep -v '^@' | grep -v '^sbin/freebsd-setup$' | LC_ALL=C sort > "$WORK/plist.files"
ok "the packages have every file of the tree" "" "$(comm -23 "$WORK/tree.files" "$WORK/plist.files" | head -5 | tr '\n' ' ')"
ok "... and nothing that is not in it" "" "$(comm -13 "$WORK/tree.files" "$WORK/plist.files" | head -5 | tr '\n' ' ')"
ok "... each file in one package only" "" "$(LC_ALL=C sort "$WORK/plist.files" | uniq -d | head -5 | tr '\n' ' ')"
if awk '$1 == "lunabsd-helper" { f = 1 } END { exit !f }' "$WORK/versions"; then
	ok "lunabsd-helper: the helper and its polkit actions, from the tree" \
		"libexec/lunabsd-helper share/polkit-1/actions/org.lunabsd.helper.policy " \
		"$(grep -v '^@' "$WORK/stage/lunabsd-helper.plist" | tr '\n' ' ')"
	cmp -s "$WORK/tree/files/helper/lunabsd-helper" "$WORK/stage/lunabsd-helper/usr/local/libexec/lunabsd-helper"
	ok "... the same helper as the tree's" 0 $?
	ok "... which can be run" 755 "$(stat -f %Lp "$WORK/stage/lunabsd-helper/usr/local/libexec/lunabsd-helper")"
else info "no lunabsd-helper (lunabsd-setup at this ref has no files/helper/)"; fi
ok "files/caelestia/ (lunabsd-setup's own) is in lunabsd-setup" yes \
	"$(grep -q '^share/freebsd-setup/files/caelestia/' "$WORK/stage/lunabsd-setup.plist" && echo yes || echo no)"

# the key systems get (the tree's files/pkg) must be the one the catalogues are signed with
if [ "$EXPECT_SIGNED" = yes ] && [ -f "$WORK/tree/files/pkg/lunabsd.pub" ]; then
	_km=no
	for _k in "$WORK/tree/files/pkg/lunabsd.pub" "$WORK/tree/files/pkg/retired/"*.pub; do
		[ -f "$_k" ] && cmp -s "$_k" "$HERE/keys/lunabsd.pub" && _km=yes
	done
	ok "systems have the signing key (lunabsd-setup's files/pkg)" yes "$_km"
elif [ "$EXPECT_SIGNED" = yes ]; then
	info "lunabsd-setup at this ref has no files/pkg/lunabsd.pub yet: the key systems get is not checked"
fi

[ -d "$CAT" ] || { echo "FAIL: no catalogue for this system's ABI ($ABI) in $SITE"; exit 1; }
_sig=no
tar -tf "$CAT/packagesite.pkg" 2>/dev/null | grep -qx signature && _sig=yes
ok "the catalogue is signed: $EXPECT_SIGNED" "$EXPECT_SIGNED" "$_sig"

say "the catalogue"
conf LunaBSD "$CAT" "$EXPECT_SIGNED"
P update -f > "$WORK/update.log" 2>&1; ok "pkg update reads it" 0 $?
# (versions.txt: an app is NAME@BRANCH, built against that branch's Qt)
ok "it has every package, at its version" \
	"$(awk '$1 !~ /@/ { print $1, $2 } $1 ~ /@latest$/ { sub("@latest$", "", $1); print $1, $2 }' "$SITE/versions.txt" | sort | tr '\n' ';')" \
	"$(P rquery -r LunaBSD '%n %v' | sort | tr '\n' ';')"

say "a LunaBSD system of today: the tree is a plain copy, no package owns it"
mkdir -p "$SHARE" /usr/local/sbin
echo old > "$SHARE/setup.sh"
echo "the user's own" > "$SHARE/stray.txt"
ln -sf "$SHARE/setup.sh" /usr/local/sbin/freebsd-setup
P install -y lunabsd-setup > "$WORK/install.log" 2>&1; ok "pkg install lunabsd-setup over it" 0 $?
ok "its dependencies came too" "lunabsd-branding lunabsd-caelestia lunabsd-setup " "$(names)"
cmp -s "$SHARE/setup.sh" "$WORK/tree/setup.sh"; ok "setup.sh is the packaged one now" 0 $?
ok "a file of the old copy that no package has stays" "the user's own" "$(cat "$SHARE/stray.txt" 2>&1)"
# pkg keeps a file it replaces that no package had as FILE.pkgsave
# (lunabsd-setup's switch to the package moves the old copy away first)
ok "the old copy's setup.sh was kept as setup.sh.pkgsave" old "$(cat "$SHARE/setup.sh.pkgsave" 2>&1)"
ok "the freebsd-setup command" "$SHARE/setup.sh" "$(readlink /usr/local/sbin/freebsd-setup)"
ok "setup.sh can be run (its mode came along)" "$(stat -f %Lp "$WORK/tree/setup.sh")" "$(stat -f %Lp "$SHARE/setup.sh")"
_bf=$(sed -n '3p' "$WORK/stage/lunabsd-branding.plist")
ok "branding/ belongs to lunabsd-branding" lunabsd-branding "$(owner_of "/usr/local/$_bf")"
_cf=$(sed -n '3p' "$WORK/stage/lunabsd-caelestia.plist")
ok "caelestia/ belongs to lunabsd-caelestia" lunabsd-caelestia "$(owner_of "/usr/local/$_cf")"
ok "no package has installer/ (the live image's)" 0 "$(pkg query -g '%Fp' 'lunabsd-*' | grep -c "^$SHARE/installer/")"
ok "files are root's" "root:wheel" "$(stat -f %Su:%Sg "$SHARE/setup.sh")"
pkg check -s -q lunabsd-setup lunabsd-branding lunabsd-caelestia > /dev/null 2>&1; ok "pkg check: every file as packaged" 0 $?
# lunabsd-setup's tools/compose.sh numbers the tree as this repository numbers the package
if [ -f "$SHARE/TREE_VERSION" ]; then
	_tv=$(version_of lunabsd-setup)
	ok "TREE_VERSION is the package's version (without the packaging revision)" "${_tv%%_*}" "$(awk 'NR == 1 { print $1 }' "$SHARE/TREE_VERSION")"
else info "the tree has no TREE_VERSION (a lunabsd-setup from before it)"; fi

say "reproducible: the same commit gives the same package"
_t=$(mktemp -d)
_e=$(awk '$1 == "lunabsd-branding" { print $3 }' "$WORK/versions")
pkg create -t "$_e" -M "$WORK/stage/lunabsd-branding.ucl" -p "$WORK/stage/lunabsd-branding.plist" \
	-r "$WORK/stage/lunabsd-branding" -o "$_t" > /dev/null 2>&1 < /dev/null
if cmp -s "$_t/lunabsd-branding-$(version_of lunabsd-branding).pkg" "$WORK/pkgs/lunabsd-branding-$(version_of lunabsd-branding).pkg"; then
	info "a second pkg create of lunabsd-branding is byte for byte the same"
else info "a second pkg create of lunabsd-branding differs (only the version decides upgrades)"; fi
rm -rf "$_t"

say "measured: a second repository that cannot be reached"
printf 'Broken: { url: "http://127.0.0.1:9/nothing", signature_type: "none", enabled: yes }\n' > "$RC/Broken.conf"
P update -f > /dev/null 2>&1; info "pkg update: exit $?"
P upgrade -y > /dev/null 2>&1; info "pkg upgrade: exit $?"
# (lunabsd-setup: nothing depends on it; pkg delete also removes what depends on a package)
P delete -y lunabsd-setup > /dev/null 2>&1
P install -y lunabsd-setup > /dev/null 2>&1; info "pkg install of a package of the reachable one: exit $?"
P delete -y lunabsd-setup > /dev/null 2>&1
P install -y -r LunaBSD lunabsd-setup > /dev/null 2>&1; info "pkg install -r LunaBSD: exit $?"
P update -f -r LunaBSD > /dev/null 2>&1; info "pkg update -r LunaBSD: exit $?"
rm -f "$RC/Broken.conf"
P install -y lunabsd-setup > /dev/null 2>&1
ok "(all three installed again)" "lunabsd-branding lunabsd-caelestia lunabsd-setup " "$(names)"

say "an upgrade: a changed file arrives, a dropped one goes"
# one more version part, the packaging revision kept: 0.1.95_1 -> 0.1.95.1_1
_v=$(version_of lunabsd-setup)
_vb=${_v%%_*}
_v2="$_vb.1${_v#"$_vb"}"
_st2="$WORK/stage2"
rm -rf "$_st2" "$WORK/pkgs2" "$WORK/site2"
mkdir -p "$WORK/pkgs2" "$WORK/site2/All"
cp -Rp "$WORK/stage/lunabsd-setup" "$_st2"
_drop=$(grep '^share/freebsd-setup/docs/' "$WORK/stage/lunabsd-setup.plist" | tail -1)
[ -n "$_drop" ] || _drop=$(grep '^share/freebsd-setup/' "$WORK/stage/lunabsd-setup.plist" | grep -v 'setup\.sh$' | tail -1)
rm -f "$_st2/usr/local/$_drop"
echo "# changed by repo-test" >> "$_st2$SHARE/setup.sh"
grep -vxF "$_drop" "$WORK/stage/lunabsd-setup.plist" > "$WORK/stage2.plist"
sed "s/^version: \"$_v\"\$/version: \"$_v2\"/" "$WORK/stage/lunabsd-setup.ucl" > "$WORK/stage2.ucl"
pkg create -M "$WORK/stage2.ucl" -p "$WORK/stage2.plist" -r "$_st2" -o "$WORK/pkgs2" < /dev/null > /dev/null
cp "$WORK/pkgs2/"*.pkg "$WORK/site2/All/"
cp "$WORK/pkgs/lunabsd-branding-"*.pkg "$WORK/pkgs/lunabsd-caelestia-"*.pkg "$WORK/site2/All/"
pkg repo -q "$WORK/site2" > /dev/null < /dev/null
conf LunaBSD "$WORK/site2" no
P update -f > /dev/null 2>&1 && P upgrade -y > "$WORK/upgrade.log" 2>&1; ok "pkg upgrade" 0 $?
ok "lunabsd-setup is the new version" "$_v2" "$(pkg query %v lunabsd-setup)"
ok "the changed file arrived" "# changed by repo-test" "$(tail -1 "$SHARE/setup.sh")"
ok "the file the new version dropped is gone ($_drop)" no "$([ -e "/usr/local/$_drop" ] && echo yes || echo no)"
ok "the user's own file is still there" "the user's own" "$(cat "$SHARE/stray.txt" 2>&1)"

if [ "$EXPECT_SIGNED" = yes ]; then
	say "a catalogue that is not signed with LunaBSD's key is refused"
	for _how in none other; do
		_u="$WORK/refused-$_how"
		rm -rf "$_u"; mkdir -p "$_u/All"; cp "$WORK/pkgs/"*.pkg "$_u/All/"
		if [ "$_how" = other ]; then
			openssl genrsa -out "$WORK/other.key" 2048 2> /dev/null
			pkg repo -q "$_u" "rsa:$WORK/other.key" > /dev/null < /dev/null
		else pkg repo -q "$_u" > /dev/null < /dev/null; fi
		conf LunaBSD "$_u" yes
		P update -f > "$WORK/refused-$_how.log" 2>&1; _rc=$?
		# pkg 2.9 says "Invalid signature, removing repository" and exits 0:
		# what counts is that it offers nothing from it afterwards
		_n=$(P rquery -r LunaBSD '%n' 2> /dev/null | wc -l | tr -d ' ')
		ok "signed with $_how key: pkg will not use it" "0 packages" "$_n packages"
		grep -q 'Invalid signature\|No signature' "$WORK/refused-$_how.log"; ok "... and says why" 0 $?
		info "pkg update's exit status after the bad signature: $_rc"
		[ "$_n" = 0 ] || { echo "  pkg update said:"; sed 's/^/    /' "$WORK/refused-$_how.log"; }
	done
fi

say "removing the packages"
pkg delete -y lunabsd-setup lunabsd-branding lunabsd-caelestia > /dev/null 2>&1; ok "pkg delete" 0 $?
ok "only the user's own file and pkg's backup are left" "setup.sh.pkgsave stray.txt" "$(cd "$SHARE" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
ok "the freebsd-setup command went too" no "$([ -L /usr/local/sbin/freebsd-setup ] && echo yes || echo no)"
info "folders left in $SHARE after removing: $(find "$SHARE" -mindepth 1 -type d | wc -l | tr -d ' ')"

rm -rf "$RC"
printf '\n%s passed, %s failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
