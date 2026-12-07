#!/usr/bin/env python3
"""Prove main-branch-guard-diff.py can see a wrong allow: break the binary one rule at
a time and require the comparison to fail every time. Usage: main-branch-guard-mutants.py [count]
The default count is 0: the fixed MUST_DEFER cases alone must catch every mutant, without luck.
"""
import os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = open(os.path.join(HERE, "main-branch-guard.c")).read()
MUTANTS = {
    "a cd into a primary is forgotten": ("if (cd_primary || ", "if ("),
    "a relative -C ignores an earlier cd": ('if (cd_seen) defer("git-relative-after-cd");', ""),
    "a cd to $HOME is not resolved": ("else if (a[0] == '$' && resolvable(a)) { cd_primary = cd_write = 1; return; }", ""),
    "a relative cd does not move writes": ('else if (dest_cwd) dest_cwd = join(dest_cwd, "/", d);', ""),
    "an absolute cd does not move writes": ("else if (d[0] == '/' || d[0] == '~') dest_cwd = join(d, \"\", \"\");", "else if (d[0] == '/' || d[0] == '~') ;"),
    "a tab after cd is missed": ('int cd = starts(s, "cd") && blank(s[2]);', 'int cd = starts(s, "cd ");'),
    "unicode spaces are not spaces": ('defer("unicode-space");', "{}"),
    "a quoted newline does not end a segment": ("int cut = !c || c == '\\n', plain", "int cut = !c || (c == '\\n' && !sq && !dq), plain"),
    "heredoc openers inside quotes count": ("if (opens > closes || (dq % 2 == 0 && sq % 2 == 0))", "if (1)"),
    "an unterminated heredoc is dropped": ("if (held) {", "if (0) {"),
    "here-strings open heredocs": ("if (i + 2 < n && l[i] == '<'", "if (0 && l[i] == '<'"),
    "a variable -C is never resolved": ("if (c[0] == '$' && resolvable(c)) defer(\"git-variable\");", ""),
    "a variable write is never resolved": ('|| resolvable(p)) defer("write-variable");', ') defer("write-variable");'),
    "sh -c is not opened": ("check_command(q, depth + 1);", ";"),
    "env prefixes hide git": ("size_t i = skip_assigns(&t);\n  if (i == t.n) return;\n  char *g", "size_t i = 0;\n  if (i == t.n) return;\n  char *g"),
    "a glob can pose as an assignment": ('if (globby(t->v[i])) defer("glob-assignment");', ";"),
    "a grouped cd is ignored": ("if (grouped || strpbrk(arg,", "if (strpbrk(arg,"),
    "commands behind ( and keywords are not judged": ("s = ungroup(s, &grouped);", ";"),
    "the guards' own files are ordinary": ('defer("guard-own-file");', ";"),
    "--work-tree is ignored": ('defer("work-tree");', ";"),
    "a glob can name the cd target": ('if (globby(arg)) defer("cd-glob");', ""),
    "a glob can expand to -t": ('if (globby(a)) defer("write-glob");', ""),
    "repeated JSON keys": ('defer("json-duplicate");', ";"),
    "malformed JSON numbers": ("static void digits(void) {\n  size_t n = strspn(js, \"0123456789\");\n  if (!n) defer(\"json\");", "static void digits(void) {\n  size_t n = strspn(js, \"0123456789\");"),
    "an empty snake_case field hides its twin": ('defer("json-empty");', ";"),
    "symlinks are not followed": ('if (!realpath(dir, p)) defer("realpath");', "strcpy(p, dir);"),
    ".. is kept in write paths": ('if (!strcmp(c, "..")) { if (st.n) st.n--; }\n    else if', "if"),
    "|| does not split": ("(c == '|' && pv != '>')", "0"),
    "redirects are not scanned": ("scan_redirects(seg);\n  List", "List"),
}
count = sys.argv[1] if len(sys.argv) > 1 else "0"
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
