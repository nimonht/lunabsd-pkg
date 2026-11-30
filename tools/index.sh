#!/bin/sh
# tools/index.sh VERSIONS_TXT WORK_VERSIONS "ABIS" "BRANCHES" - the site's
# index.html (stdout): VERSIONS_TXT is the site's versions.txt (NAME[@BRANCH]
# VERSION COMMIT), WORK_VERSIONS prepare.sh's (where each package comes from).
# what this is, how a system uses it, which packages it has.
set -eu
VERSIONS=$1 WORKV=$2 ABIS=$3 BRANCHES=$4
esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

cat <<'EOF'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>LunaBSD packages</title>
<style>
  body { font: 16px/1.55 system-ui, sans-serif; max-width: 46rem; margin: 2.5rem auto; padding: 0 1.25rem; color: #1d2230; background: #fbfbfd; }
  h1 { font-size: 1.6rem; margin-bottom: .2rem; }
  code, pre { font: 14px/1.5 ui-monospace, monospace; background: #eef0f5; border-radius: 4px; }
  code { padding: .1rem .3rem; }
  pre { padding: .8rem 1rem; overflow-x: auto; }
  table { border-collapse: collapse; width: 100%; }
  th, td { text-align: left; padding: .35rem .6rem; border-bottom: 1px solid #dde1ea; }
  @media (prefers-color-scheme: dark) {
    body { color: #e3e6ee; background: #141821; }
    code, pre { background: #222838; }
    th, td { border-color: #2d3446; }
    a { color: #8fb4ff; }
  }
</style>
</head>
<body>
<h1>LunaBSD packages</h1>
<p>The package repository of <a href="https://nimonht.github.io/LunaBSD/">LunaBSD</a>:
LunaBSD's own software as FreeBSD packages, so that <code>pkg upgrade</code>
(or <code>doas sysup</code>) keeps it up to date like everything else.
Its catalogue is signed; <code>pkg</code> checks every download against
<a href="lunabsd.pub">this public key</a>.</p>
<p>LunaBSD installations are set up to use it. Nothing here replaces a
FreeBSD package: every package is called <code>lunabsd-…</code>.</p>
<h2>Using it on another FreeBSD 15 system</h2>
<p>As root, save the key as <code>/usr/local/etc/pkg/keys/lunabsd.pub</code>, then
write <code>/usr/local/etc/pkg/repos/LunaBSD.conf</code>
(<code>latest</code> or <code>quarterly</code>: the branch your FreeBSD packages come from):</p>
<pre>LunaBSD: {
  url: "https://nimonht.github.io/lunabsd-pkg/${ABI}/latest",
  signature_type: "pubkey",
  pubkey: "/usr/local/etc/pkg/keys/lunabsd.pub",
  enabled: yes
}</pre>
<p>Then <code>pkg update</code>.</p>
<h2>Packages</h2>
<table>
<tr><th>Package</th><th>Version</th><th>Source</th></tr>
EOF
while read -r _nb _v _c; do
	# an app is NAME@BRANCH (built against that branch's Qt); files of the tree come from lunabsd-setup
	_n=${_nb%@*}
	_br=""
	[ "$_n" = "$_nb" ] || _br=" (${_nb#*@})"
	_rn=$_n
	[ "$(awk -v n="$_n" '$1 == n { print $5 }' "$WORKV")" = files ] && _rn=lunabsd-setup
	_repo=$(cat "$(dirname "$0")/../sources.conf" "$(dirname "$0")/../apps.conf" | awk -v n="$_rn" '$1 == n { print $2; exit }')
	printf '<tr><td>%s%s</td><td>%s</td><td><a href="https://github.com/%s/commit/%s">%s</a></td></tr>\n' \
		"$(printf %s "$_n" | esc)" "$_br" "$(printf %s "$_v" | esc)" "$_repo" "$_c" "$(printf %.12s "$_c")"
done < "$VERSIONS"
printf '</table>\n<p>Catalogues: '
for _a in $ABIS; do for _b in $BRANCHES; do printf '<code>%s/%s</code> ' "$(printf %s "$_a" | esc)" "$_b"; done; done
printf '</p>\n<p>Built %s from <a href="https://github.com/nimonht/lunabsd-pkg">nimonht/lunabsd-pkg</a>.</p>\n</body>\n</html>\n' \
	"$(date -u +%Y-%m-%d)"
