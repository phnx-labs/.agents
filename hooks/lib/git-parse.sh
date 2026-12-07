#!/bin/sh
# hooks/lib/git-parse.sh — the shared git-command parser used by every guard
# that inspects a shell command string for a git invocation.
#
# Sourced, never executed. Consumers source it by path (see hooks/AGENTS.md
# §hooks/lib) with a fail-closed check that the parser is defined after the
# source — a guard that cannot parse its input must refuse, not wave the command
# through. This is the same source-then-verify contract the guards already use
# for json-field.sh (#385) and git-facts.sh.
#
# History: this machinery was copy-pasted, near-verbatim, into three guards —
# git-guard.sh (WHAT operation), large-file-add-guard.sh (git add of a blob),
# and main-branch-guard.sh (WHERE: the primary worktree). Each re-implemented
# `sh|bash -c` unwrapping, chain splitting, first-token/`-C` unquoting, env-prefix
# stripping, `git` detection, and global-flag peeling. A parse fix therefore had
# to land in three places; they drifted (large-file grew a redundant sh/bash arm,
# main-branch grew `-C` capture the others lacked). One definition, one fix site.
#
# The parser is policy-free: it identifies git invocations and shell write
# destinations, then hands them to consumer callbacks. WHAT/WHERE policy lives
# in the guard, not here — this file only finds commands and destinations.

# gp_* set $_gp without a fork: each guard runs them per command segment, where a
# `$(printf | sed)` costs a process. Only printable ASCII takes the fast path:
# sed works per line and its [[:space:]] follows the locale (NBSP in UTF-8), so a
# value with any other byte takes the sed expression each replaces.
# The set is spelled out: a range like [ -~] follows the locale's collation.
_gp_ascii=$(printf ' !"#$%%&'"'"'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~')
gp_ltrim() { # sed 's/^[[:space:]]*//'
  case $1 in *[!"$_gp_ascii"]*) _gp=$(printf '%s' "$1" | sed 's/^[[:space:]]*//'); return ;; esac
  _gp=${1#"${1%%[![:space:]]*}"}
}
gp_trim() { # sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
  case $1 in *[!"$_gp_ascii"]*) _gp=$(printf '%s' "$1" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'); return ;; esac
  _gp=${1#"${1%%[![:space:]]*}"}
  _gp=${_gp%"${_gp##*[![:space:]]}"}
}
# Sets _gp_a to a leading `NAME=value` followed by whitespace, and _gp_r to the
# text after that whitespace; returns 1 when $1 does not start with one.
_gp_split_assign() {
  case $1 in [_abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ]*=*) ;; *) return 1 ;; esac
  case ${1%%=*} in *[!_0-9abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ]*) return 1 ;; esac
  _gp_r=${1#*=}
  _gp_v=${_gp_r%%[[:space:]]*}
  [ "$_gp_v" = "$_gp_r" ] && return 1
  _gp_a=${1%%=*}=$_gp_v
  _gp_r=${_gp_r#"$_gp_v"}
  _gp_r=${_gp_r#"${_gp_r%%[![:space:]]*}"}
}
gp_strip_assign() { # sed 's/^[A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*[[:space:]][[:space:]]*//'
  case $1 in *[!"$_gp_ascii"]*) _gp=$(printf '%s' "$1" | sed 's/^[A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*[[:space:]][[:space:]]*//'); return ;; esac
  if _gp_split_assign "$1"; then _gp=$_gp_r; else _gp=$1; fi
}
gp_lead_assign() { # sed -n 's/^\([A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*\)[[:space:]].*/\1/p'
  case $1 in *[!"$_gp_ascii"]*) _gp=$(printf '%s' "$1" | sed -n 's/^\([A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*\)[[:space:]].*/\1/p'); return ;; esac
  if _gp_split_assign "$1"; then _gp=$_gp_a; else _gp=""; fi
}
gp_unquote() { # $1 = quote char, $2 = value: sed 's/^"\(.*\)"$/\1/' (or the ' form)
  case $2 in *[!"$_gp_ascii"]*) _gp=$(printf '%s' "$2" | sed "s/^$1\\(.*\\)$1\$/\\1/"); return ;; esac
  _gp=$2
  case $2 in "$1"*"$1") _gp=${2#"$1"}; _gp=${_gp%"$1"} ;; esac
}

# gp_may_run <name> <segment> — false when no command in the segment, nested `sh -c`
# ones included, can be <name> or */<name>. A guard skips such a segment without the
# forks that reading it costs: most lines of a long heredoc. The guards take a command
# word as typed, less one pair of outer quotes, so it must stand in the text between
# blanks, quotes, a slash or chain operators. A wildcard could expand to it, and a
# non-ASCII byte could be a space in this locale: those segments are always read.
gp_may_run() {
  case $2 in *[*?[]*) return 0 ;; *"$1"*) ;; *) return 1 ;; esac
  case $2 in *[!"$_gp_ascii"]*) return 0 ;; esac
  case " $2 " in *[\ /\"\'\;\|\&]"$1"[\ \"\'\;\|\&]*) return 0 ;; esac
  return 1
}

# git_extract_sh_c_inner <raw> — detect a `sh|bash -c <inner>` wrapper at the
# raw-string level (BEFORE any token split, so a quoted inner command like
# `sh -c "git reset --hard"` is not shredded). Strips a leading run of
# `VAR=value ` env assignments first. On a match, sets the global _dash_c_inner
# to the (one-layer-unquoted) inner command and returns 0; returns 1 otherwise.
git_extract_sh_c_inner() {
  _raw=$1
  gp_ltrim "$_raw"; _raw=$_gp
  # Strip leading VAR=value assignments (POSIX env-var prefix).
  while :; do
    _pre=$_raw
    gp_strip_assign "$_raw"; _raw=$_gp
    [ "$_raw" = "$_pre" ] && break
  done
  # First word must be sh / bash / absolute path to one.
  case "$_raw" in
    sh\ *|bash\ *|/bin/sh\ *|/bin/bash\ *|/usr/bin/sh\ *|/usr/bin/bash\ *) ;;
    *) return 1 ;;
  esac
  # Find first occurrence of " -c " anywhere after the shell name.
  case "$_raw" in
    *" -c "*) ;;
    *) return 1 ;;
  esac
  _inner=${_raw#* -c }
  gp_ltrim "$_inner"; _inner=$_gp
  # Strip a single layer of wrapping quotes.
  case "$_inner" in
    \"*\") _inner=${_inner#\"}; _inner=${_inner%\"} ;;
    \'*\') _inner=${_inner#\'}; _inner=${_inner%\'} ;;
  esac
  _dash_c_inner=$_inner
  return 0
}

# git_peel_timeout_wrapper <raw> — detect a leading `timeout` or `gtimeout`
# wrapper (and its options / duration) at the raw-string level. On a match,
# returns the real inner command on stdout. If the first word is not
# timeout/gtimeout, returns the original string unchanged. Preserves leading
# VAR=value assignments and any quoting around the wrapper token.
git_peel_timeout_wrapper() {
  _pt_raw=$1

  # Trim leading whitespace.
  gp_ltrim "$_pt_raw"; _pt_raw=$_gp

  # Capture leading VAR=value assignments (no spaces inside the assignment).
  # They belong to the inner command; the guard's existing env-prefix handler
  # will strip them itself.
  _pt_env=""
  while :; do
    gp_lead_assign "$_pt_raw"; _pt_assign=$_gp
    if [ -z "$_pt_assign" ]; then break; fi
    case "$_pt_raw" in
      "$_pt_assign"*) ;;
      *) break ;;
    esac
    _pt_env="$_pt_env $_pt_assign"
    gp_strip_assign "$_pt_raw"; _pt_raw=$_gp
    gp_ltrim "$_pt_raw"; _pt_raw=$_gp
  done

  # First word must be timeout/gtimeout (possibly absolute path, possibly quoted).
  _pt_first=${_pt_raw%%[[:space:]]*}
  _pt_first_raw=$_pt_first
  case "$_pt_first" in
    \"*) gp_unquote '"' "$_pt_first"; _pt_first=$_gp ;;
    \'*) gp_unquote "'" "$_pt_first"; _pt_first=$_gp ;;
  esac
  case "$_pt_first" in
    timeout|gtimeout|*/timeout|*/gtimeout) ;;
    *) printf '%s' "$1"; return ;;
  esac

  # Remove the ORIGINAL (possibly quoted) first token.
  _pt_raw=${_pt_raw#"$_pt_first_raw"}
  gp_ltrim "$_pt_raw"; _pt_raw=$_gp

  # Skip timeout options. Stop when we consume the required duration argument.
  _pt_done=0
  while [ -n "$_pt_raw" ] && [ "$_pt_done" = 0 ]; do
    _pt_tok=${_pt_raw%%[[:space:]]*}
    _pt_tok_raw=$_pt_tok
    case "$_pt_tok" in
      \"*) gp_unquote '"' "$_pt_tok"; _pt_tok=$_gp ;;
      \'*) gp_unquote "'" "$_pt_tok"; _pt_tok=$_gp ;;
    esac

    case "$_pt_tok" in
      --)
        # End-of-options marker: consume it and continue so the next token is
        # treated as the required duration, then the rest is the command.
        _pt_raw=${_pt_raw#"$_pt_tok_raw"}
        gp_ltrim "$_pt_raw"; _pt_raw=$_gp
        ;;
      -k|--kill-after|-s|--signal)
        _pt_raw=${_pt_raw#"$_pt_tok_raw"}
        gp_ltrim "$_pt_raw"; _pt_raw=$_gp
        # Skip the option's argument if present.
        if [ -n "$_pt_raw" ]; then
          _pt_arg=${_pt_raw%%[[:space:]]*}
          _pt_raw=${_pt_raw#"$_pt_arg"}
          gp_ltrim "$_pt_raw"; _pt_raw=$_gp
        fi
        ;;
      --kill-after=*|--signal=*)
        _pt_raw=${_pt_raw#"$_pt_tok_raw"}
        gp_ltrim "$_pt_raw"; _pt_raw=$_gp
        ;;
      --preserve-status|--foreground)
        _pt_raw=${_pt_raw#"$_pt_tok_raw"}
        gp_ltrim "$_pt_raw"; _pt_raw=$_gp
        ;;
      -*)
        _pt_raw=${_pt_raw#"$_pt_tok_raw"}
        gp_ltrim "$_pt_raw"; _pt_raw=$_gp
        ;;
      *)
        # Required duration argument. Consume it; everything after is the command.
        _pt_raw=${_pt_raw#"$_pt_tok_raw"}
        gp_ltrim "$_pt_raw"; _pt_raw=$_gp
        _pt_done=1
        ;;
    esac
  done

  # If the inner command is still wrapped, recurse to peel nested wrappers.
  # This must happen BEFORE re-prefixing env assignments: otherwise
  # `FOO=bar timeout 5 timeout 3 git reset --hard` would re-prefix FOO=bar and
  # leave a leading `timeout` token for the caller. Also skip env assignments
  # that may prefix the inner wrapper (`timeout 5 BAZ=qux gtimeout 3 rm ...`).
  _pt_check=$_pt_raw
  while :; do
    gp_lead_assign "$_pt_check"; _pt_assign=$_gp
    if [ -z "$_pt_assign" ]; then break; fi
    case "$_pt_check" in
      "$_pt_assign"*) ;;
      *) break ;;
    esac
    gp_strip_assign "$_pt_check"; _pt_check=$_gp
    gp_ltrim "$_pt_check"; _pt_check=$_gp
  done
  _pt_first=${_pt_check%%[[:space:]]*}
  case "$_pt_first" in
    \"*) gp_unquote '"' "$_pt_first"; _pt_first=$_gp ;;
    \'*) gp_unquote "'" "$_pt_first"; _pt_first=$_gp ;;
  esac
  case "$_pt_first" in
    timeout|gtimeout|*/timeout|*/gtimeout)
      gp_peel_timeout "$_pt_raw"; _pt_raw=$_gp ;;
  esac

  # Re-prefix env assignments so the inner command still looks like a normal
  # shell invocation to the guard's existing env-prefix handler.
  if [ -n "$_pt_env" ]; then
    gp_trim "$_pt_env $_pt_raw"; _pt_raw=$_gp
  fi

  printf '%s' "$_pt_raw"
}

# git_extract_remote_inner <raw> — detect `ssh <host> <inner>` and
# `agents|ag ssh <host> <inner>` at the raw-string level, before token splitting
# can shred a quoted inner command. On a match, sets _remote_host and
# _remote_inner (one-layer-unquoted) and returns 0. SSH transport flags before
# the host are skipped; flags whose next token is an argument consume it too.
git_extract_remote_inner() {
  _rr=$1
  gp_ltrim "$_rr"; _rr=$_gp
  while :; do
    _pre=$_rr
    gp_strip_assign "$_rr"; _rr=$_gp
    [ "$_rr" = "$_pre" ] && break
  done
  case "$_rr" in
    agents\ ssh\ *) _rr=${_rr#agents ssh } ;;
    ag\ ssh\ *)     _rr=${_rr#ag ssh } ;;
    ssh\ *)         _rr=${_rr#ssh } ;;
    */ssh\ *)       _rr=${_rr#*/ssh } ;;
    *) return 1 ;;
  esac
  gp_ltrim "$_rr"; _rr=$_gp
  while [ -n "$_rr" ]; do
    _rw=${_rr%%[[:space:]]*}
    if [ "$_rw" = "$_rr" ]; then _rr=''; else _rr=${_rr#"$_rw"}; fi
    gp_ltrim "$_rr"; _rr=$_gp
    case "$_rw" in
      -b|-c|-D|-E|-e|-F|-I|-i|-J|-L|-l|-m|-O|-o|-p|-Q|-R|-S|-W|-w)
        [ -n "$_rr" ] || return 1
        _ra=${_rr%%[[:space:]]*}
        if [ "$_ra" = "$_rr" ]; then _rr=''; else _rr=${_rr#"$_ra"}; fi
        gp_ltrim "$_rr"; _rr=$_gp ;;
      --) ;;
      -*) ;;
      *)
        gp_unwrap "$_rw"; _remote_host=$_gp
        [ -n "$_rr" ] || return 1
        # Split at the MATCHING close quote. `${_rr%\'}` only strips a trailing
        # quote when the string ENDS with one, so anything after the remote
        # command — notably a redirection belonging to the OUTER, local shell —
        # was swallowed into _remote_inner and judged against the remote host.
        # Real case, 2026-08-27:
        #   agents ssh win-mini 'type ...' > /local/scratch/out.yaml
        # was denied as a write to 'win-mini:~/...'. That redirect captures the
        # ssh command's stdout on THIS machine; it is not a remote write at all.
        # _remote_outer_rest carries the remainder back for local scanning.
        _remote_outer_rest=''
        case "$_rr" in
          \"*) _rt=${_rr#\"}; _remote_inner=${_rt%%\"*}
                 case "$_rt" in *\"*) _remote_outer_rest=${_rt#*\"} ;; esac ;;
          \'*) _rt=${_rr#\'}; _remote_inner=${_rt%%\'*}
                 case "$_rt" in *\'*) _remote_outer_rest=${_rt#*\'} ;; esac ;;
          *)     _remote_inner=$_rr ;;
        esac
        return 0 ;;
    esac
  done
  return 1
}

# git_unwrap_quotes <token> — strip ONE layer of matching single or double
# quotes from a token (`"git"` -> git, `'/tmp/x'` -> /tmp/x); prints the token
# unchanged when it is not wholly quote-wrapped. Used for the first token and
# for a quoted `-C <path>` argument.
git_unwrap_quotes() { gp_unwrap "$1"; printf '%s' "$_gp"; }

# gp_unwrap and gp_peel_timeout set $_gp to what $(git_unwrap_quotes) and
# $(git_peel_timeout_wrapper) print, trailing newlines dropped as $() drops them.
gp_unwrap() {
  case $1 in
    \"*\") gp_unquote '"' "$1" ;;
    \'*\') gp_unquote "'" "$1" ;;
    *) _gp=$1; _gp_chomp ;;
  esac
}
gp_peel_timeout() {
  case $1 in *timeout*) _gp=$(git_peel_timeout_wrapper "$1"); return ;; esac
  _gp=$1; _gp_chomp
}
_gp_chomp() { while :; do case $_gp in *"$_gp_nl") _gp=${_gp%"$_gp_nl"} ;; *) return ;; esac; done; }
_gp_nl='
'

# git_split_chains <cmd> — split a command string on chain operators (`;`, `|`,
# `||`, `&&`, a background `&`) and real newlines OUTSIDE quotes. A `&` in a
# redirect (`2>&1`, `<&3`, `&>file`) is not an operator. Quoted remote/shell inner commands must stay whole so
# their raw-level extractor sees the complete string before recursion.
# These awks compare ASCII only, and run on bytes: in a UTF-8 locale macOS awk can
# fail on non-ASCII text ("towc: multibyte conversion failure") and lose a word.
git_split_chains() {
  printf '%s\n' "$1" | LC_ALL=C awk '
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      out = ""; sq = 0; dq = 0; esc = 0
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1); n = substr(s, i + 1, 1)
        if (esc) { out = out c; esc = 0; continue }
        if (c == "\\" && !sq) { out = out c; esc = 1; continue }
        if (c == sprintf("%c", 39) && !dq) { sq = !sq; out = out c; continue }
        if (c == "\"" && !sq) { dq = !dq; out = out c; continue }
        if (!sq && !dq && (c == "\n" || c == ";" || (c == "|" && substr(s, i - 1, 1) != ">") || (c == "&" && n == "&") || (c == "&" && n != ">" && substr(s, i - 1, 1) !~ /[<>]/))) {
          print out; out = ""
          if ((c == "|" && n == "|") || (c == "&" && n == "&")) i++
          continue
        }
        out = out c
      }
      print out
    }
  '
}

# gp_split_chains <cmd> — set $_gp to what $(git_split_chains) prints. A command with no
# operator and no newline is its own only segment.
gp_split_chains() {
  case $1 in
    *[\;\|\&]*|*"$_gp_nl"*) _gp=$(git_split_chains "$1") ;;
    *) _gp=$1 ;;
  esac
}

# git_scan_segment <segment> — reduce ONE already-split segment to the git
# invocation it runs, then dispatch to the consumer's `git_on_command` callback.
#
# Steps (the machinery every guard shared): skip leading `VAR=value` env
# assignments; unwrap the first token; require it to be `git` or `*/git`
# (non-git segment -> return 0, allow); peel git's global flags, capturing any
# `-C <path>` argument (one-layer-unquoted) into the global GIT_C_PATH; then call
#   git_on_command <subcommand> <remaining-args...>
# and return that callback's rc. Returns 0 (allow) for a non-git or bare-git
# segment. GIT_C_PATH is reset to '' on entry and set before the callback fires,
# so a consumer that resolves a `-C` target reads it; guards that ignore the
# target simply never look at it.
#
# The `sh|bash -c` wrapper is intentionally NOT handled here: the inner-string
# policy (recurse vs. its own recursion path) differs per guard, so the caller
# runs git_extract_sh_c_inner itself BEFORE calling this.
git_scan_segment() {
  GIT_C_PATH=''
  GIT_WORK_TREE_PATH=''   # --work-tree: where git writes besides GIT_C_PATH
  # Restore default IFS so `set -- $1` splits on space/tab/newline. The caller
  # flipped IFS to newline-only to iterate chain segments.
  unset IFS
  _gs_raw=$1
  # shellcheck disable=SC2086
  set -- $1

  # Skip leading VAR=value assignments.
  while [ $# -gt 0 ]; do
    case "$1" in
      *=*) shift ;;
      *) break ;;
    esac
  done
  [ $# -eq 0 ] && return 0

  # First token may be: git | /path/to/git | "git" | 'git'.
  gp_unwrap "$1"; _first=$_gp
  case "$_first" in
    git|*/git) ;;
    *) return 0 ;;
  esac
  shift

  # Peel git's global flags before the subcommand; capture -C <path>.
  while [ $# -gt 0 ]; do
    case "$1" in
      -C)            shift
                     if [ $# -gt 0 ]; then
                       _gc=$1; shift
                       # A path with a quoted space arrived as several words. Walk its
                       # quotes, pulling in words while one is open and closes later,
                       # and drop each pair: `"$A"/x/"b c"` reads as $A/x/b c. An
                       # unclosed quote or a backslash keeps the word as it is, so the
                       # subcommand is never swallowed.
                       # An escaped space: `my\ repo`. The raw text must show exactly one
                       # space there; after `a\` and two, the next word is the subcommand.
                       _ge=$_gc
                       while [ $# -gt 0 ]; do
                         case "$_ge" in *\\\\) break ;; *\\) ;; *) break ;; esac
                         case "$_gs_raw" in *"$_ge $1"*) ;; *) break ;; esac
                         _ge="$_ge $1"; _gc="${_gc%?} $1"; shift
                       done
                       case "$_gc" in
                         *\\*) gp_unwrap "$_gc"; GIT_C_PATH=$_gp ;;
                         *)
                           GIT_C_PATH=''
                           while :; do
                             _gl=${_gc%%[\"\']*}
                             GIT_C_PATH=$GIT_C_PATH$_gl
                             [ "$_gl" = "$_gc" ] && break
                             _gc=${_gc#"$_gl"}
                             _gq=${_gc%"${_gc#?}"}
                             _gc=${_gc#?}
                             case "$_gc $*" in
                               *"$_gq"*) ;;
                               *) GIT_C_PATH=$GIT_C_PATH$_gq$_gc; break ;;
                             esac
                             while :; do
                               case "$_gc" in *"$_gq"*) break ;; esac
                               _gc="$_gc $1"; shift
                             done
                             GIT_C_PATH=$GIT_C_PATH${_gc%%"$_gq"*}
                             _gc=${_gc#*"$_gq"}
                           done ;;
                       esac
                     fi ;;
      --work-tree=*) gp_unwrap "${1#*=}"; GIT_WORK_TREE_PATH=$_gp; shift ;;
      --work-tree)   shift; if [ $# -gt 0 ]; then gp_unwrap "$1"; GIT_WORK_TREE_PATH=$_gp; shift; fi ;;
      --git-dir=*|--namespace=*) shift ;;
      --git-dir|--namespace)                  shift; [ $# -gt 0 ] && shift ;;
      -c)            shift; [ $# -gt 0 ] && shift ;;
      --no-pager|--paginate|--no-replace-objects|--bare|--exec-path=*|--literal-pathspecs|--no-optional-locks)
                     shift ;;
      -*)            shift ;;
      *)             break ;;
    esac
  done
  [ $# -eq 0 ] && return 0

  _sub=$1
  shift
  git_on_command "$_sub" "$@"
}

# write_scan_segment <segment> — surface direct filesystem write destinations
# in one already-split shell segment through the consumer callback:
#   write_on_destination <kind> <destination> <remote-host>
# WRITE_REMOTE_HOST is supplied by a recursive remote-command consumer; empty
# means the command runs locally. This scanner deliberately contains no repo,
# branch, allowlist, or deny policy.
_write_extract_redirects() {
  # Character scan keeps `>` inside quoted prose/data from becoming a phantom
  # destination. It also returns every real redirection in the segment rather
  # than only the final one. One-layer shell quotes around a target are removed.
  # Quote and escape state PERSIST ACROSS LINES. Resetting them per record was a
  # false-positive factory: the second line of any multi-line quoted argument — a
  # commit message, a PR body, a ticket description — reopened as "unquoted", so
  # an arrow in ordinary prose read as a redirection and the guard blocked a
  # write that never existed. A guard that blocks a non-existent write gets
  # switched off, which is strictly worse than no guard.
  LC_ALL=C awk '
    BEGIN { sq = 0; dq = 0; esc = 0 }
    {
      s = $0
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (esc) { esc = 0; continue }
        if (c == "\\" && !sq) { esc = 1; continue }
        if (c == sprintf("%c", 39) && !dq) { sq = !sq; continue }
        if (c == "\"" && !sq) { dq = !dq; continue }
        if (c != ">" || sq || dq) continue
        # `<<` is a heredoc (stripped upstream) and a lone `<` is a READ; neither
        # yields a write destination. `<>` opens for writing, and so does `>&word`
        # unless the word is a descriptor, which a `)`, `}` or backtick may follow.
        dup = 0
        if (substr(s, i + 1, 1) == ">") i++
        else if (substr(s, i + 1, 1) == "|") i++
        else if (substr(s, i + 1, 1) == "&") { i++; dup = 1 }
        j = i + 1
        while (j <= length(s) && substr(s, j, 1) ~ /[ \t]/) j++
        out = ""; osq = 0; odq = 0; oesc = 0
        for (; j <= length(s); j++) {
          d = substr(s, j, 1)
          if (oesc) { out = out d; oesc = 0; continue }
          if (d == "\\" && !osq) { oesc = 1; continue }
          if (d == sprintf("%c", 39) && !odq) { osq = !osq; continue }
          if (d == "\"" && !osq) { odq = !odq; continue }
          if (!osq && !odq && d ~ /[ \t|;&<>]/) break
          out = out d
        }
        if (out != "" && !(dup && out ~ /^[0-9]*-?([)}`]|$)/)) print out
        i = j - 1   # the next character may start another redirection
      }
    }
  '
}

# _write_tokenize <segment> — emit one shell-like argv token per line, retaining
# spaces inside quotes and removing one syntactic quote/backslash layer. This is
# intentionally expansion-free: command substitutions and variables remain
# literal and cannot execute inside a guard. Redirections are dropped here, operator,
# descriptor and target, because only here is `">x"` still distinct from `>x`;
# _write_extract_redirects judges their targets.
_write_tokenize() {
  printf '%s\n' "$1" | LC_ALL=C awk '
    { s = s (NR > 1 ? "\n" : "") $0 }
    END {
      tok = ""; sq = 0; dq = 0; esc = 0; have = 0; quoted = 0; bare = 0; n = length(s)
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (esc) { tok = tok c; esc = 0; have = 1; bare = 0; continue }
        if (c == "\\" && !sq) { esc = 1; have = 1; quoted = 1; continue }
        if (c == sprintf("%c", 39) && !dq) { sq = !sq; have = 1; quoted = 1; continue }
        if (c == "\"" && !sq) { dq = !dq; have = 1; quoted = 1; continue }
        if (!sq && !dq && (c == "<" || c == ">")) {
          if (!quoted && (tok ~ /^[0-9]+$/ || tok ~ /^[{][A-Za-z_][A-Za-z_0-9]*[}]$/)) tok = ""
          else if (c == ">" && bare) sub(/&$/, "", tok)
          if (tok == "" && !quoted) have = 0
          if (have) print tok
          tok = ""; have = 0; quoted = 0
          while (i <= n && substr(s, i, 1) ~ /[<>|&]/) i++
          while (i <= n && substr(s, i, 1) ~ /[ \t]/) i++
          osq = 0; odq = 0; oesc = 0
          for (; i <= n; i++) {
            d = substr(s, i, 1)
            if (oesc) { oesc = 0; continue }
            if (d == "\\" && !osq) { oesc = 1; continue }
            if (d == sprintf("%c", 39) && !odq) { osq = !osq; continue }
            if (d == "\"" && !osq) { odq = !odq; continue }
            if (!osq && !odq && d ~ /[ \t\n<>]/) break
          }
          i--
          continue
        }
        if (!sq && !dq && c ~ /[ \t\n]/) {
          if (have) print tok
          tok = ""; have = 0; quoted = 0
          continue
        }
        tok = tok c; have = 1; bare = !sq && !dq
      }
      if (have) print tok
    }
  '
}

write_scan_segment() {
  _ws_raw=$1
  _ws_remote=${WRITE_REMOTE_HOST:-}

  # Redirections are syntax, not argv. Heredoc bodies are removed by the
  # consumer before chain splitting.
  # _write_extract_redirects prints only at a '>', so a segment without one
  # skips its fork.
  case $_ws_raw in *'>'*)
  _ws_oldifs=${IFS-}
  IFS='
'
  for _ws_redir in $(printf '%s\n' "$_ws_raw" | _write_extract_redirects); do
    IFS=$_ws_oldifs
    write_on_destination redirect "$_ws_redir" "$_ws_remote" || return $?
    IFS='
'
  done
  IFS=$_ws_oldifs ;;
  esac

  # The rest acts only on these command words. Without a quote, backslash or wildcard
  # every token is a piece of this text, so a segment with none of them is done.
  case $_ws_raw in
    *[\"\'\\*?[]*) ;;
    *command*|*exec*|*nohup*|*unbuffer*|*caffeinate*|*time*|*env*) ;;
    *cd*|*tee*|*cp*|*rsync*|*mv*|*install*) ;;
    *) return 0 ;;
  esac

  _ws_oldifs=${IFS-}
  IFS='
'
  # shellcheck disable=SC2046
  set -- $(_write_tokenize "$_ws_raw")
  IFS=$_ws_oldifs
  while [ $# -gt 0 ]; do case "$1" in *=*) shift ;; *) break ;; esac; done
  [ $# -gt 0 ] || return 0
  gp_unwrap "$1"; _ws_cmd=$_gp
  shift
  # Peel ordinary execution wrappers without evaluating any string. These do
  # not change the filesystem destination of the wrapped command.
  while :; do
    case "$_ws_cmd" in
      command)
        while [ $# -gt 0 ]; do case "$1" in --) shift; break ;; -*) shift ;; *) break ;; esac; done ;;
      exec)
        while [ $# -gt 0 ]; do
          case "$1" in
            --) shift; break ;;
            -?*)
              _ws_exec_cluster=${1#-}; _ws_exec_needs_arg=0
              while [ -n "$_ws_exec_cluster" ]; do
                _ws_exec_ch=${_ws_exec_cluster%"${_ws_exec_cluster#?}"}
                _ws_exec_cluster=${_ws_exec_cluster#?}
                case "$_ws_exec_ch" in
                  a) [ -z "$_ws_exec_cluster" ] && _ws_exec_needs_arg=1
                     _ws_exec_cluster='' ;;
                esac
              done
              shift
              if [ "$_ws_exec_needs_arg" -eq 1 ] && [ $# -gt 0 ]; then shift; fi ;;
            *) break ;;
          esac
        done ;;
      nohup|unbuffer)
        while [ $# -gt 0 ]; do case "$1" in --) shift; break ;; -*) shift ;; *) break ;; esac; done ;;
      caffeinate)
        while [ $# -gt 0 ]; do
          case "$1" in --) shift; break ;; -t|-w) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac
        done ;;
      time)
        while [ $# -gt 0 ]; do
          case "$1" in --) shift; break ;; -o|-f|--output|--format) shift; [ $# -gt 0 ] && shift ;; -*) shift ;; *) break ;; esac
        done ;;
      env)
        while [ $# -gt 0 ]; do
          case "$1" in
            --) shift; break ;;
            -u|-C|-S|-P|--unset|--chdir|--split-string) shift; [ $# -gt 0 ] && shift ;;
            --unset=*|--chdir=*|--split-string=*|-u?*|-C?*|-S?*|-*|*=*) shift ;;
            *) break ;;
          esac
        done ;;
      *) break ;;
    esac
    [ $# -gt 0 ] || return 0
    gp_unwrap "$1"; _ws_cmd=$_gp
    shift
  done
  case "$_ws_cmd" in
    cd)
      while [ $# -gt 0 ]; do
        case "$1" in --) shift; break ;; -*) shift ;; *) break ;; esac
      done
      [ $# -gt 0 ] || return 0
      gp_unwrap "$1"; _ws_dest=$_gp
      case "$_ws_dest" in
        /*|[A-Za-z]:/*|'~/'*) WRITE_DEST_CWD=$_ws_dest ;;
        *) WRITE_DEST_CWD=${WRITE_DEST_CWD:-.}/$_ws_dest ;;
      esac
      return 0 ;;
    tee|*/tee)
      for _ws_arg in "$@"; do
        case "$_ws_arg" in -*) ;; *)
          write_on_destination tee "$_ws_arg" "$_ws_remote" || return $? ;;
        esac
      done
      ;;
    scp|*/scp|rsync|*/rsync|cp|*/cp|mv|*/mv|install|*/install)
      case "$_ws_cmd" in
        install|*/install)
          _ws_install_dirs=0
          _ws_install_expect=0
          _ws_install_options=1
          _ws_install_operands=''
          for _ws_arg in "$@"; do
            if [ "$_ws_install_expect" -eq 1 ]; then _ws_install_expect=0; continue; fi
            if [ "$_ws_install_options" -eq 0 ]; then
              _ws_install_operands="${_ws_install_operands}
$_ws_arg"
              continue
            fi
            case "$_ws_arg" in
              --) _ws_install_options=0; continue ;;
              --directory) _ws_install_dirs=1; continue ;;
              --group|--mode|--owner|--suffix|--target-directory)
                _ws_install_expect=1; continue ;;
              --group=*|--mode=*|--owner=*|--suffix=*|--target-directory=*|--*) continue ;;
              -?*)
                _ws_cluster=${_ws_arg#-}
                while [ -n "$_ws_cluster" ]; do
                  _ws_ch=${_ws_cluster%"${_ws_cluster#?}"}
                  _ws_cluster=${_ws_cluster#?}
                  case "$_ws_ch" in
                    d) _ws_install_dirs=1 ;;
                    B|f|g|m|M|o|S|t)
                      if [ -z "$_ws_cluster" ]; then _ws_install_expect=1; fi
                      _ws_cluster='' ;;
                  esac
                done
                continue ;;
            esac
            _ws_install_operands="${_ws_install_operands}
$_ws_arg"
          done
          if [ "$_ws_install_dirs" -eq 1 ]; then
            _ws_saved_ifs=${IFS-}; IFS='
'
            for _ws_arg in $_ws_install_operands; do
              IFS=$_ws_saved_ifs
              write_on_destination install "$_ws_arg" "$_ws_remote" || return $?
              IFS='
'
            done
            IFS=$_ws_saved_ifs
            return 0
          fi ;;
      esac
      _ws_dest=''
      _ws_need_target=0
      _ws_target_mode=0
      for _ws_arg in "$@"; do
        if [ "$_ws_need_target" -eq 1 ]; then
          _ws_dest=$_ws_arg; _ws_need_target=0; _ws_target_mode=1; continue
        fi
        case "$_ws_arg" in
          -t|--target-directory) _ws_need_target=1 ;;
          -t?*) _ws_dest=${_ws_arg#-t}; _ws_target_mode=1 ;;
          --target-directory=*) _ws_dest=${_ws_arg#*=}; _ws_target_mode=1 ;;
          -*) ;;
          *) [ "$_ws_target_mode" -eq 1 ] || _ws_dest=$_ws_arg ;;
        esac
      done
      [ -n "$_ws_dest" ] || return 0
      gp_unwrap "$_ws_dest"; _ws_dest=$_gp
      write_on_destination "${_ws_cmd##*/}" "$_ws_dest" "$_ws_remote" || return $?
      ;;
  esac
  return 0
}
