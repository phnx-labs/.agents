#!/usr/bin/env bash
# The gp_* helpers in git-parse.sh replace `$(printf | sed)` forks on the guards'
# hot path, and gp_unwrap / gp_peel_timeout replace $() forks of git_unwrap_quotes
# and git_peel_timeout_wrapper. A guard's verdict depends on their exact output, so each helper must
# equal the sed expression it replaced on every input, run under the same /bin/sh
# the guards use, in the C and a UTF-8 locale (sed's [[:space:]] follows the locale).
set -u
DIR=$(cd "$(dirname "$0")" && pwd)
LIB="$DIR/../git-parse.sh"

utf8=$(locale -a 2>/dev/null | grep -i -m1 -E '^(en_US|C)\.utf-?8$')
rc=0
for loc in C ${utf8:-}; do
LC_ALL=$loc /bin/sh -s "$LIB" 2>/dev/null <<'SH' || { echo "  (LC_ALL=$loc)"; rc=1; }
. "$1"
fail=0
nl='
'
nbsp=$(printf '\302\240'); em=$(printf '\342\200\203'); bad=$(printf '\377'); cr=$(printf '\r'); vt=$(printf '\013\014')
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
  "\"multi${nl}line\"" "x${nl}" "${nl}  lead" "ünï=1 cmd" "FOO=1	tabbed" \
  "${nbsp}rm -rf ~/.agents" "${em}rm x" "rm x${nbsp}" "FOO=a${nbsp}b cmd" "\"${bad}\"" "${bad}=1 x" \
  "git x${cr}" "${cr}git" "${vt}git" "*" "  [a-z]* x" "?=1 x" "FOO=* x" "-rf /" "\"-n\"" "'*'" "x${nl}${nl}" "\"q\"${nl}" "notimeout x" "\"timeout\" 3 git push" "timeout${nl}git"; do
  gp_ltrim "$in"; check ltrim "$_gp" "$(printf '%s' "$in" | sed 's/^[[:space:]]*//')" "$in"
  gp_trim "$in"; check trim "$_gp" "$(printf '%s' "$in" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')" "$in"
  gp_strip_assign "$in"; check strip_assign "$_gp" "$(printf '%s' "$in" | sed 's/^[A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*[[:space:]][[:space:]]*//')" "$in"
  gp_lead_assign "$in"; check lead_assign "$_gp" "$(printf '%s' "$in" | sed -n 's/^\([A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*\)[[:space:]].*/\1/p')" "$in"
  gp_unquote '"' "$in"; check unquote_dq "$_gp" "$(printf '%s' "$in" | sed 's/^"\(.*\)"$/\1/')" "$in"
  gp_unquote "'" "$in"; check unquote_sq "$_gp" "$(printf '%s' "$in" | sed "s/^'\(.*\)'$/\1/")" "$in"
  gp_unwrap "$in"; check unwrap "$_gp" "$(git_unwrap_quotes "$in")" "$in"
  gp_peel_timeout "$in"; check peel "$_gp" "$(git_peel_timeout_wrapper "$in")" "$in"
  gp_peel_timeout "timeout 5 $in"; check peel_t "$_gp" "$(git_peel_timeout_wrapper "timeout 5 $in")" "$in"
  gp_peel_timeout "FOO=1 gtimeout -k 2 9 $in"; check peel_gt "$_gp" "$(git_peel_timeout_wrapper "FOO=1 gtimeout -k 2 9 $in")" "$in"
done
exit $fail
SH
done
[ "$rc" -eq 0 ] && echo "PASS git-parse helpers match sed" || echo "FAIL git-parse helpers differ from sed"
exit "$rc"
