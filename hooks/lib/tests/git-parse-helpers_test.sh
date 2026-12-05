#!/usr/bin/env bash
# The gp_* helpers in git-parse.sh replace `$(printf | sed)` forks on the guards'
# hot path. A guard's verdict depends on their exact output, so each helper must
# equal the sed expression it replaced on every input, run under the same /bin/sh
# the guards use. sed runs in the C locale: a shell name is ASCII, and GNU sed in
# a UTF-8 locale would read `ünï=1 cmd` as an assignment where BSD sed and sh do not.
set -u
export LC_ALL=C
DIR=$(cd "$(dirname "$0")" && pwd)
LIB="$DIR/../git-parse.sh"

/bin/sh -s "$LIB" <<'SH'
. "$1"
fail=0
nl='
'
check() { # $1 label, $2 helper result, $3 sed result, $4 input
  if [ "$2" != "$3" ]; then
    printf 'FAIL %s on [%s]: helper [%s] sed [%s]\n' "$1" "$4" "$2" "$3"
    fail=1
  fi
}
for in in "" " " "   " "	tab first" "  git status" "git status  " "  both  " \
  "FOO=1 git push" "FOO=1   BAR=2 git push" "FOO= git push" "_X9=a=b cmd" \
  "9X=1 cmd" "FOO=1" "FOO=1 " "FOO-BAR=1 cmd" "  FOO=1 cmd" "FOO=\"a b\" cmd" \
  "a=b=c d" "=x y" "\"quoted\"" "'single'" "\"" "'" "\"\"" "''" "\"a\"b\"" \
  "\"open" "close\"" "'mixed\"" "line1${nl}  line2" "  A=1 x${nl}B=2 y" \
  "\"multi${nl}line\"" "x${nl}" "${nl}  lead" "ünï=1 cmd" "FOO=1	tabbed"; do
  gp_ltrim "$in"; check ltrim "$_gp" "$(printf '%s' "$in" | sed 's/^[[:space:]]*//')" "$in"
  gp_trim "$in"; check trim "$_gp" "$(printf '%s' "$in" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" "$in"
  gp_strip_assign "$in"; check strip_assign "$_gp" "$(printf '%s' "$in" | sed 's/^[A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*[[:space:]][[:space:]]*//')" "$in"
  gp_lead_assign "$in"; check lead_assign "$_gp" "$(printf '%s' "$in" | sed -n 's/^\([A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*\)[[:space:]].*/\1/p')" "$in"
  gp_unquote '"' "$in"; check unquote_dq "$_gp" "$(printf '%s' "$in" | sed 's/^"\(.*\)"$/\1/')" "$in"
  gp_unquote "'" "$in"; check unquote_sq "$_gp" "$(printf '%s' "$in" | sed "s/^'\(.*\)'$/\1/")" "$in"
done
exit $fail
SH
rc=$?
[ "$rc" -eq 0 ] && echo "PASS git-parse helpers match sed" || echo "FAIL git-parse helpers differ from sed"
exit "$rc"
