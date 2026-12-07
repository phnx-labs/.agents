#!/usr/bin/env python3
"""Prove main-branch-guard-diff.py can see a wrong allow: break the binary one rule at
a time and require the comparison to fail every time. Usage: main-branch-guard-mutants.py [count]
"""
import os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = open(os.path.join(HERE, "main-branch-guard.c")).read()
MUTANTS = {
    "a cd into a primary is forgotten": ("if (cd_primary || ", "if ("),
    "a relative -C ignores an earlier cd": ('if (cd_seen) defer("git-relative-after-cd");', ""),
    "a cd to $HOME keeps the old write base": ("dest_cwd = NULL;", ";"),
    "a relative cd does not move writes": ('else if (dest_cwd) dest_cwd = join(dest_cwd, "/", d);', ""),
    "an absolute cd does not move writes": ("else if (d[0] == '/' || d[0] == '~') dest_cwd = join(d, \"\", \"\");", "else if (d[0] == '/' || d[0] == '~') ;"),
    "a tab after cd is missed": ('if (starts(s, "cd") && blank(s[2]))', "if (starts(s, \"cd \"))"),
    "unicode spaces are not spaces": ('defer("unicode-space");', "{}"),
    "a quoted newline does not end a segment": ("int cut = !c || c == '\\n', plain", "int cut = !c || (c == '\\n' && !sq && !dq), plain"),
    "heredoc openers inside quotes count": ("if (opens > closes || (dq % 2 == 0 && sq % 2 == 0))", "if (1)"),
    "an unterminated heredoc is dropped": ("if (held) {", "if (0) {"),
    "here-strings open heredocs": ("if (i + 2 < n && l[i] == '<'", "if (0 && l[i] == '<'"),
    "a variable -C is never resolved": ("if (c[0] == '$' && resolvable(c)) defer(\"git-variable\");", ""),
    "a variable write is never resolved": ('|| resolvable(p)) defer("write-variable");', ') defer("write-variable");'),
    "sh -c is not opened": ("check_command(q, depth + 1);", ";"),
    "env prefixes hide git": ("while (i < t.n && strchr(t.v[i], '=')) i++;\n  if (i == t.n) return;\n  char *g", "if (i == t.n) return;\n  char *g"),
    "symlinks are not followed": ('if (!realpath(dir, p)) defer("realpath");', "strcpy(p, dir);"),
    ".. is kept in write paths": ('if (!strcmp(c, "..")) { if (st.n) st.n--; }\n    else if', "if"),
    "|| does not split": ("(c == '|' && pv != '>')", "0"),
    "redirects are not scanned": ("scan_redirects(seg);\n  List", "List"),
}
count = sys.argv[1] if len(sys.argv) > 1 else "6000"
missed = 0
with tempfile.TemporaryDirectory() as tmp:
    for name, (old, new) in MUTANTS.items():
        assert SRC.count(old) == 1, f"{name}: the source changed, update this mutant"
        c, b = os.path.join(tmp, "m.c"), os.path.join(tmp, "m")
        open(c, "w").write(SRC.replace(old, new))
        subprocess.run(["cc", "-std=c11", "-D_DEFAULT_SOURCE", "-D_DARWIN_C_SOURCE", "-O1", "-w", "-o", b, c], check=True)
        r = subprocess.run([sys.executable, os.path.join(HERE, "main-branch-guard-diff.py"), b, "--count", count, "--locale", "en_US.UTF-8" if sys.platform == "darwin" else "C.UTF-8"],
                           capture_output=True, text=True)
        last = r.stdout.strip().splitlines()[-1] if r.stdout.strip() else r.stderr[-200:]
        missed += r.returncode != 1 or not last.endswith("wrong allows")
        print(f"{'MISSED' if r.returncode == 0 else 'caught'}  {name}: {last}", flush=True)
print(f"{len(MUTANTS) - missed} of {len(MUTANTS)} caught")
sys.exit(bool(missed))
