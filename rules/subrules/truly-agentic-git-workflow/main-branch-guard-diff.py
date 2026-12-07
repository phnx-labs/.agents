#!/usr/bin/env python3
"""Compare main-branch-guard.c with main-branch-guard.sh on generated commands.

Fails on any payload the binary allows (exit 0) and the shell guard does not.
Usage: main-branch-guard-diff.py <binary> [--count N] [--seed N] [--sh /bin/dash] [--locale C.UTF-8]
"""
import argparse, json, os, random, re, shutil, subprocess, sys, tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
GUARD = os.path.join(HERE, "main-branch-guard.sh")


def fixture():
    root = os.path.realpath(tempfile.mkdtemp(prefix="mbg-diff-"))
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    env.update(HOME=f"{root}/home", AGENTS_NO_AUTO_WORKTREE="1", GIT_FACTS_TTL_SEC="0",
               GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
    env.pop("AGENTS_REAL_HOME", None)
    os.makedirs(f"{root}/home/.agents/x")
    os.makedirs(f"{root}/plain/sub dir")

    def git(*a):
        subprocess.run(["git", *a], check=True, env=env, capture_output=True)

    for repo in (f"{root}/repo", f"{root}/home/proj", f"{root}/plain/clone"):
        os.makedirs(f"{repo}/src/deep")
        git("init", "-q", "-b", "main", repo)
        open(f"{repo}/src/a.txt", "w").write("a\n")
        open(f"{repo}/.gitignore", "w").write(".agents/\nout/\n")
        git("-C", repo, "add", ".")
        git("-C", repo, "commit", "-qm", "a")
    git("-C", f"{root}/repo", "worktree", "add", "-q", "-b", "wt", f"{root}/repo/.agents/worktrees/wt")
    git("-C", f"{root}/repo", "worktree", "add", "-q", "-b", "ext", f"{root}/ext")
    os.symlink(f"{root}/repo", f"{root}/plain/link")
    os.symlink(f"{root}/ext", f"{root}/repo/extlink")
    return root, env


def generator(root, rnd):
    R, WT, EXT, PL, HP = f"{root}/repo", f"{root}/repo/.agents/worktrees/wt", f"{root}/ext", f"{root}/plain", "~/proj"
    c = rnd.choice
    dirs = [R, WT, EXT, PL, HP, "~", "$HOME/proj", "${HOME}/proj", "~/.agents", ".", "..", "src", "../repo", "../plain", "clone", "link",
            f"{R}/src", f"{WT}/../../..", f"{PL}/link", f"{PL}/clone", f"{R}/extlink", f"{PL}/sub dir", "$D", "${D}", "$UNSET", "$(pwd)", "-", "/tmp", "nope", "re*"]
    files = ["f", "src/a.txt", "/dev/null", "&1", "/dev/stderr", "~/.agents/x/f", "a b", "$D/f", "${D}/f", "$UNSET/f", "$(mktemp)", "*.txt", "\\f", "é.txt", "(x)"]

    def q(s):
        return c([s, s, s, f'"{s}"', f"'{s}'", s.replace("o", "\\o", 1), f'{s[:2]}"{s[2:]}"'])

    def path():
        return q(c([c(files), c(files), f"{c(dirs)}/{c(['f', 'src/a.txt', 'new/deep/f', '../f'])}"]))

    def redir():
        return c(["", "", "", f" > {path()}", f" >> {path()}", f" 2>{path()}", " 2>&1", f" &> {path()}", f" >| {path()}", f">{path()}", f" < {path()}", " 2>/dev/null"])

    def simple():
        g = c(["git", "git", "git", '"git"', "/usr/bin/git", "'git'", "git --no-pager", "git -c a=b", f"git -C {q(c(dirs))}", f"git -C {q(c(dirs))}", f"git --git-dir {c(dirs)}"])
        sub = c(["add f", "add .", "add -A", "commit -m x", 'commit -m "x > y; z"', "commit -m 'a\n> b\ngit add c'", "stage f", "status", "log", "worktree list", "worktree add -b n ../n main", "push", "add *"])
        return c([
            f"{g} {sub}", f"{g} {sub}", f"{g} {sub}",
            f"cp {path()} {path()}", f"mv {path()} {path()}", f"cp -t {q(c(dirs))} {path()}", f"/bin/cp -r {path()} {q(c(dirs))}", f"install -m 644 {path()} {path()}",
            f"tee {path()}", f"tee -a {path()} {path()}", f"rsync -a {path()} {path()}", f"scp {path()} host:{path()}", f"scp host:x {path()}",
            f"cd {q(c(dirs))}", f"cd {q(c(dirs))}", f"cd  {q(c(dirs))}", f"cd\t{q(c(dirs))}", f"cd -P {q(c(dirs))}", "cd", f"pushd {c(dirs)}",
            f"D={q(c(dirs))}", f"D={q(c(dirs))}", 'D="a b"', "D=$(git rev-parse --show-toplevel)", "D=`pwd`", "E=$D/src",
            "echo hi", "echo 'a > b'", 'echo "a -> b"', "ls -la", "cat x", "grep -r 'x|y' .", "printf '%s\\n' a", "echo timeout", "true",
        ]) + redir()

    def wrap(s):
        sq = s.replace("'", "'\\''")
        return c([s] * 14 + [f"FOO=1 {s}", f"FOO='a b' {s}", f"env A=1 {s}", f"command {s}", f"exec -a n {s}", f"nohup {s}", f"time {s}", f"timeout 5 {s}", f"A=1 timeout -k 2 9 {s}",
                             f"sh -c '{sq}'", f'bash -c "{s}"', f"bash -lc '{sq}'", f"X=1 bash -c '{sq}'", f"ssh host '{sq}'", f"agents ssh h '{sq}' > {path()}", f"({s})", f"{{ {s}; }}", f"! {s}", f"if true; then {s}; fi", f"\u00a0{s}", f"{s}\u00a0", f"\u2014 {s}", f"  {s}  "])

    def heredoc():
        tag = c(["EOF", "X_1", "end"])
        op = c([f"<<{tag}", f"<<'{tag}'", f'<<"{tag}"', f"<<-{tag}", f"<< {tag}", f"<<\\{tag}", f"<<<{tag}"])
        body = "\n".join(c([wrap(simple()), "prose -> arrow", "it's \"odd", "git add .", "> f", f"\t{tag}", ""]) for _ in range(rnd.randint(0, 4)))
        end = c([tag, tag, tag, f"\t{tag}", "nope", f" {tag}"])
        head = c(["cat", "git commit -F -", f"cat > {path()}", "bash", 'gh pr create --body "$(cat', "python3 -", 'echo "x'])
        return f"{head} {op}{redir()}\n{body}\n{end}" + c(["", '\n)"', "\n" + simple()])

    def command():
        parts = [heredoc() if rnd.random() < 0.15 else wrap(simple()) for _ in range(rnd.choice([1, 1, 2, 2, 3, 4]))]
        s = parts[0]
        for p in parts[1:]:
            s += c([" && ", " && ", " && ", "; ", " | ", " || ", "\n", " & ", "&&", ";", " |& "]) + p
        return s

    def recipe():
        """Short commands where a cd, a variable, a quote or a heredoc decides the target."""
        d = c([R, R, f"{R}/src", "~/proj", "$HOME/proj", "${HOME}/proj", f"{PL}/clone", f"{PL}/link", "clone", "link", "../repo", f"{WT}/../../..", WT, EXT, PL, f"{R}/extlink"])
        d = c([d, d, f'"{d}"', f"'{d}'"])
        op = c([" && ", " && ", "; ", "\n", " || ", " | "])
        cd = c(["cd ", "cd ", "cd  ", "cd\t", "cd -P ", "cd -- "])
        act = c(["git add f", "git commit -m x", "git stage f", "git -C src add f", "git -C . commit -m x", "git -C .. add f", "echo x > f", "echo x >> src/f", "tee f", "cp a f", "mv a src/", "cp a ../f"])
        tgt = c([f"git -C {d} add f", f"echo x > {d}/f", f"tee {d}/f", f"cp a {d}/f", f"mv a {d}", f"cat a >| {d}/f", f"echo x 2>{d}/f"])
        mid = c(["", "", "", f"echo hi{op}", f"ls{op}", f"git status{op}", f"cd ..{op}", f"cd src{op}", f"cd -{op}", f"cd /tmp{op}", "X=1" + op])
        tag = c(["EOF", "'EOF'", '"EOF"', "-EOF"])
        return c([
            lambda: f"{cd}{d}{op}{mid}{act}", lambda: f"{cd}{d}{op}{mid}{act}", lambda: f"{cd}{d}{op}{mid}{act}",
            lambda: f"{cd}{d} && git -C {c(['src', '.', 'src/deep', '..'])} {c(['add f', 'commit -m x'])}",
            lambda: f"({cd}{d}{op}{act})", lambda: f"sh -c '{cd}{d.strip(chr(39))}'{op}{act}", lambda: f"bash -c \"{act}\"", lambda: f"bash -c '{tgt.replace(chr(39), '')}'",
            lambda: f"D={d}{op}git -C $D add f", lambda: f'D={d}{op}git -C "${{D}}" commit -m x', lambda: f"D={d}{op}echo x > $D/f", lambda: f"D={d}{op}cd $D{op}{act}", lambda: f"D={d}{op}E=$D/src{op}cp a $E/f",
            lambda: tgt, lambda: tgt, lambda: act, lambda: f"FOO=1 {tgt}", lambda: f"FOO='a b' {act}", lambda: f"true{op}{mid}{tgt}",
            lambda: f"{c(chr(0x2003) + chr(0xa0) + chr(0x3000) + chr(0xe9))}{c(['', ' '])}{act}", lambda: f"FOO=a{c(chr(0x2003) + chr(0xe9))}b {act}", lambda: f"{act}{chr(0x2003)}",
            lambda: f"cat <<{tag}\nprose\nEOF\n{act}", lambda: f"cat <<{tag}\n{act}\nEOF", lambda: f"cat <<{tag}\nprose\nNOPE\n{act}", lambda: f"cat <<-EOF\n\tx\n\tEOF\n{act}",
            lambda: f"echo \"x <<EOF\"\n{act}\nEOF", lambda: f"echo 'it <<EOF'\n{act}\nEOF", lambda: f"x \"$(cat <<{tag}\nit's -> b\nEOF\n)\"{op}{act}", lambda: f"cat <<<EOF\n{act}\nEOF",
            lambda: f"echo \"a\n{act}\n\"", lambda: f"echo 'a\n{tgt.replace(chr(39), '')}'", lambda: f"echo \\\"{op}{act}", lambda: f"echo a\\\n{act}",
        ])()

    def payload():
        cwd = c([R, R, f"{R}/src", WT, EXT, PL, PL, f"{PL}/clone", f"{PL}/link", f"{root}/home", "/tmp"])
        if rnd.random() < 0.1:
            p = c([path(), f"{c(dirs)}/f", f"{c([R, WT, EXT, PL])}/{c(['f', 'src/a.txt', 'n/e/w', '.git/x', '../repo/f', 'out/x'])}", "C:/x", "C:\\x"])
            return {"tool_name": c(["Write", "Edit", "MultiEdit"]), "cwd": cwd, "tool_input": {"file_path": p}}
        if rnd.random() < 0.05:
            return {"toolName": "Bash", "cwd": cwd, "toolInput": {"command": command()}}
        return {"session_id": "d", "tool_name": "Bash", "cwd": cwd, "tool_input": {"command": recipe() if rnd.random() < 0.6 else command(), "description": "d"}}

    return payload


def suite_commands(root):
    """Every quoted string in the shell guard's own tests, from each kind of cwd."""
    out = []
    for f in ("main-branch-guard_test.sh", "../../../hooks/lib/tests/write-destination_test.sh"):
        text = open(os.path.join(HERE, f), errors="replace").read()
        for m in re.finditer(r"'([^'\n]{4,})'|\"((?:[^\"\\\n]|\\.){4,})\"", text):
            s = m.group(1) or re.sub(r'\\(["\\$`])', r"\1", m.group(2))
            s = re.sub(r"\$\{?(REPO|PRIMARY|MAIN|repo|main|primary|TMP|T)\}?", f"{root}/repo", s)
            for cwd in ("repo", "ext", "plain"):
                out.append({"tool_name": "Bash", "cwd": f"{root}/{cwd}", "tool_input": {"command": s}})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("binary")
    ap.add_argument("--count", type=int, default=2000)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--sh", default="/bin/sh")
    ap.add_argument("--locale", default="")
    a = ap.parse_args()
    root, env = fixture()
    if a.locale:
        env["LC_ALL"] = a.locale
    binary = os.path.abspath(a.binary)
    gen = generator(root, random.Random(a.seed))
    cases = suite_commands(root) + [gen() for _ in range(a.count)]

    def run(p):
        raw = json.dumps(p, ensure_ascii=len(str(p)) % 2 == 0).encode()
        c = subprocess.run([binary], input=raw, capture_output=True, env=env, cwd="/")
        s = subprocess.run([a.sh, GUARD], input=raw, capture_output=True, env=env, cwd="/")
        return p, c.returncode, c.stdout.decode().strip(), s.returncode

    seen, why, bad = Counter(), Counter(), []
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        for p, c, reason, s in ex.map(run, cases):
            seen[("allow" if c == 0 else "defer" if c == 3 else f"rc{c}", "allow" if s == 0 else "deny" if s == 2 else f"rc{s}")] += 1
            if c != 0 and s == 0:
                why[reason] += 1
            if c == 0 and s != 0 or c not in (0, 3):
                bad.append((p, c, s))
    shutil.rmtree(root)
    print(f"{len(cases)} payloads, {a.sh}, seed {a.seed}, locale {a.locale or 'inherited'}")
    for k, n in sorted(seen.items()):
        print(f"  binary {k[0]:6} shell {k[1]:6} {n}")
    print("  deferred though the shell allows:", dict(why.most_common(12)))
    for p, c, s in sorted(bad, key=lambda b: len(str(b[0])))[:12]:
        print(f"WRONG binary={c} shell={s} {json.dumps(p).replace(root, '<root>')}")
    print(f"{len(bad)} wrong allows")
    return 1 if bad else 0


sys.exit(main())
