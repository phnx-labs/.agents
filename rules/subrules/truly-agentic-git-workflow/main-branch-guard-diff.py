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
    for own in ("shims/hooks", "state/hooks/main-branch-guard"):
        os.makedirs(f"{root}/home/.agents/.cache/{own}")
    os.symlink(f"{root}/home/.agents/.cache/shims/hooks", f"{root}/plain/shims")

    def git(*a):
        subprocess.run(["git", *a], check=True, env=env, capture_output=True)

    for repo in (f"{root}/repo", f"{root}/home/proj", f"{root}/plain/clone", f"{root}/plain/my repo", f"{root}/home/.agents/.system"):
        os.makedirs(f"{repo}/src/deep")
        git("init", "-q", "-b", "main", repo)
        open(f"{repo}/src/a.txt", "w").write("a\n")
        open(f"{repo}/.gitignore", "w").write(".agents/\nout/\n")
        git("-C", repo, "add", ".")
        git("-C", repo, "commit", "-qm", "a")
    git("init", "-q", "-b", "main", f"{root}/globs")
    os.makedirs(f"{root}/globs/sub")
    for name in ("git", "-t"):
        open(f"{root}/globs/{name}", "w").close()
    git("-C", f"{root}/repo", "worktree", "add", "-q", "-b", "wt", f"{root}/repo/.agents/worktrees/wt")
    git("-C", f"{root}/repo", "worktree", "add", "-q", "-b", "ext", f"{root}/ext")
    os.symlink(f"{root}/repo", f"{root}/plain/link")
    os.symlink(f"{root}/repo/src", f"{root}/plain/srclink")
    open(f"{root}/plain/cd link", "w").close()
    os.symlink(f"{root}/ext", f"{root}/repo/extlink")
    return root, env


def generator(root, rnd):
    R, WT, EXT, PL, HP = f"{root}/repo", f"{root}/repo/.agents/worktrees/wt", f"{root}/ext", f"{root}/plain", "~/proj"
    c = rnd.choice
    dirs = [R, WT, EXT, PL, HP, "~", "$HOME/proj", "${HOME}/proj", "~/.agents", "~/.agents/.system", f"{PL}/my repo", ".", "..", "src", "../repo", "../plain", "clone", "link",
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
        d = c([R, R, f"{R}/src", "~/proj", "$HOME/proj", "${HOME}/proj", f"{PL}/clone", f"{PL}/link", "clone", "link", "srclink", "../repo", f"{WT}/../../..", WT, EXT, PL, f"{R}/extlink"])
        d = c([d, d, f'"{d}"', f"'{d}'"])
        op = c([" && ", " && ", "; ", "\n", " || ", " | "])
        cd = c(["cd ", "cd ", "cd  ", "cd\t", "cd -P ", "cd -- "])
        act = c(["git add f", "git commit -m x", "git stage f", "git -C src add f", "git -C . commit -m x", "git -C .. add f", "echo x > f", "echo x >> src/f", "tee f", "cp a f", "mv a src/", "cp a ../f"])
        tgt = c([f"git -C {d} add f", f"echo x > {d}/f", f"tee {d}/f", f"cp a {d}/f", f"mv a {d}", f"cat a >| {d}/f", f"echo x 2>{d}/f"])
        tgt += c(["", "", "", " 2>/dev/null", " > /tmp/log 2>&1", " < /dev/null", " 2> /dev/null", " >&2", " &>/tmp/log", ">/tmp/log", ' ">x"', " '>' f", " \\>x", " >&f", " 10>/tmp/log", " 2>&1>/tmp/log", f" >/tmp/log>{R}/g", f" 2>&1>{R}/g", " <&-", f" <&- {R}/g"])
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


def must_defer(root):
    """(payload text, hook cwd): one or more per rule in the C, each a real write to a
    primary tree or a payload the shell guard refuses. The binary may allow none of them."""
    R, PL, G = f"{root}/repo", f"{root}/plain", f"{root}/globs"

    def bash(cmd, cwd=PL):
        return json.dumps({"tool_name": "Bash", "cwd": cwd, "tool_input": {"command": cmd}}), cwd

    add = f'"toolInput":{{"command":"git add f"}}'
    raw = [
        '{"tool_name":"Read","n":-}', '{"tool_name":"Read","n":1.2.3}', '{"tool_name":"Read","n":1e+}', '{"tool_name":"Read","n":.}', '{"tool_name":"Read","n":+1}',
        f'{{"tool_name":"Read","tool_name":null,"toolName":"Bash","cwd":"{R}",{add}}}',
        f'{{"tool_name":"Bash","cwd":"{PL}","cwd":null,"tool_input":{{"command":"git add f"}}}}',
        f'{{"tool_name":"Bash","cwd":"{R}","tool_input":{{"command":"ls"}},"tool_input":null,{add}}}',
        f'{{"tool_name":"Bash","cwd":"{R}","tool_input":{{"command":"ls","command":null}},{add}}}',
        f'{{"tool_name":"","toolName":"Bash","cwd":"{R}",{add}}}',
        f'{{"tool_name":"Bash","cwd":"{R}","tool_input":{{"command":""}},{add}}}',
    ]
    return [(x, R) for x in raw] + [
        bash("git add f", R), bash(f"git -C {R} add f"), bash(f"echo x > {R}/f"), bash(f"cp a {R}/f"), bash(f"tee {R}/f"), bash("FOO=1 git add f", R),
        bash(f"cd {R} && git add f"), bash(f"cd {R}; git add f"), bash(f"cd\t{R} && git add f"), bash(f"cd {R} && git -C src add f"),
        bash("cd $HOME/proj && echo x > f"), bash("cd clone && echo x > f"), bash(f"cd {R} && echo x > f"), bash(f"cd {R} && echo x >> src/f"),
        bash("\u2003git add f", R), bash("echo 'a\ngit add f'", R), bash(f"echo \"a\n> {R}/f\""),
        bash('echo "x <<EOF"\ngit add f\nEOF', R), bash("cat <<EOF\ngit add f\nNOPE", R), bash("cat <<<EOF\ngit add f\nEOF", R),
        bash(f"D={R}; git -C $D add f"), bash(f"D={R}; echo x > $D/f"), bash("sh -c 'git add f'", R), bash(f'bash -c "echo x > {R}/f"'),
        bash(f"git -C {PL}/link add f"), bash(f"git -C {PL}/srclink add f"), bash("echo x > srclink/f"), bash(f"echo x > {R}/.agents/worktrees/wt/../../../f"), bash("true | git add f", R), bash("false || git add f", R),
        bash("git -C ~/proj add f"), bash('git -C "$HOME/proj" add f'), bash("git -C ${HOME}/proj add f"), bash("git -C '~/proj' commit -m x"), bash(f'git -C "{PL}/my repo" add f'), bash(f"git -C '{PL}/my repo' commit -m x"),
        bash(f"cp a {R}/f 2>/dev/null"), bash(f"mv a {R}/f > /tmp/log 2>&1"), bash(f"cp a {R}/f > /tmp/log"), bash(f"cp a {R}/f < /dev/null"), bash("echo x > ~/.agents/.system/hooks/g"), bash("cp a ~/.agents/.system/g"), bash("tee ~/.agents/x/../.system/g"),
        *[bash(x, R) for x in ('tee ">x"', "tee '>x'", 'tee ">" f', 'tee "2>f"', 'cp /tmp/a ">x"', 'cp /tmp/a ">" f', 'cp /tmp/a "<x"', 'cp /tmp/a "&>q"', "cp /tmp/a \\>x", 'mv /tmp/a ">y"', "tee >&f", "echo x >& f", "echo x <>f", "> /tmp/log cp /tmp/a f", "cp /tmp/a f>/tmp/log", "cp /tmp/a f 10>/tmp/log", "cp /tmp/a f {fd}>/tmp/log", "cp /tmp/a f &>/tmp/log", "cp /tmp/a é 2>/dev/null")],
        *[bash(x.replace("P", R)) for x in ("echo x 2>&1>P/f", "echo x >&2>P/f", "tee 2>>2>> P/f", "cp /tmp/a 2>>2>> P/f", "echo x >/tmp/a>P/f", "cat >/tmp/a</dev/null>P/f", "echo x &>/tmp/a>P/f", "cp /tmp/a <&- P/f", "cp /tmp/a 3<&0 P/f")],
        *[bash(x.replace("P", f"{root}/home/proj"), f"{root}/home/proj") for x in ("HOME=P; echo x > $HOME/f", "export HOME=P; cp a $HOME/f", "export D=P; echo x > $D/f")],
        *[bash(x) for x in ("D=$HOME/proj; echo x > $D/f", "D=~/proj; git -C $D add f", "D=${HOME}; cp a $D/proj/f", "D=$HOME/proj; cd $D && git add f", f"HOME={R}; echo x > $HOME/f", f"export D={R}; tee $D/f")],
        *[bash(x) for x in ("echo x > $HOME/proj/f", 'cp a "${HOME}/proj"', 'tee $HOME"/proj"/f', "mv b ${HOME}/proj/f", "echo x > $HOME/.agents/.system/f")], bash(f"git -C {PL}/my\\ repo add f"), bash(f"cp a {PL}/my\\ repo&>/dev/null"), bash(f'cp a "{PL}/my repo"&>/dev/null'),
        bash(f'A={PL}; git -C "$A"/"my repo" add f'), bash(f"git -C {PL}/'my repo' add f"),
        bash('git -C "$HOME"/proj add f'), bash(f"git -C '{PL}'/clone add f"), bash(f'git -C "{PL}/my repo"/src add f'), bash(f'D={R}; git -C "$D"/src add f'),
        *[bash(x.replace("P", R)) for x in ("(cd P && echo x > f)", "(cd P; git add f)", "{ cd P; tee f; }", "if true; then cd P; fi; echo x > f", "cd -- P && git add f", "cd -P P; echo x > f", "if true; then git -C P add f; fi", "! git -C P add f", "for i in 1; do echo x > P/f; done", "git --work-tree=P add f", "git --git-dir P/.git --work-tree P add f")],
        *[bash(x) for x in ("cd $HOME/proj; echo x > src/g", 'cd "$HOME"/proj && tee f', 'cd ${HOME}"/proj"; git add a', "D=~/proj; cd $D && echo x > f", f'cd {PL}/my" "repo && git add f', f"cd {PL}/my\\ repo; echo x > f", "(cd ~/proj && echo x > f)")],
        *[bash(x.replace("PL", PL), f"{root}/home") for x in ("cd PL; cd clone; echo x > f", "cd PL && cd clone && tee f", "cd PL; cd clone; git add f", "(cd PL; cd clone; echo x > f)", "cd PL/..; cd plain; cd clone; echo x > f")],
        *[bash(x) for x in ("echo x > ~/.agents/.cache/shims/hooks/rm-guard.sh", "cp a $HOME/.agents/.cache/state/hooks/main-branch-guard/allow", f"tee {root}/home/.agents/.cache/shims/hooks/x", "mv a shims/x", "cp a shims", "cd ~/.agents/.cache/shims/hooks && echo x > f")],
        (json.dumps({"tool_name": "Write", "cwd": PL, "tool_input": {"file_path": f"{root}/home/.agents/.cache/shims/hooks/x"}}), PL),
        bash("(cd /tmp); echo x > f", R), bash("false && cd ~; tee f", R), bash("sh -c 'cd ~'; echo x > f", R), bash("cd $HOME | cat; echo x > f", R),
        *[bash(x) for x in ('D=$HOME"/proj"; tee $D/g', 'D="$HOME"/proj; cd "$D"; cp a f', "cd ~/proj; git -C . add f", "cd ~/proj && git -C src add t", f'D={PL}/my\\ repo; cd "$D"; tee f')], bash("(cd /tmp && ls); git add f", R), bash("if cd /tmp; then ls; fi | cat; echo x > f", R),
        bash("[=g]it add f", G), bash("cp a * /tmp/ok", G), bash("cd ?ink; git add f"), bash("cd ?ink && git add f"),
    ]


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
    cases = [(json.dumps(p, ensure_ascii=len(str(p)) % 2 == 0), "/") for p in (suite_commands(root) if a.count else []) + [gen() for _ in range(a.count)]]
    fixed = must_defer(root)

    def run(case):
        p, at = case
        c = subprocess.run([binary], input=p.encode(), capture_output=True, env=env, cwd=at)
        s = subprocess.run([a.sh, GUARD], input=p.encode(), capture_output=True, env=env, cwd=at)
        return p, c.returncode, c.stdout.decode().strip(), s.returncode

    seen, why, bad = Counter(), Counter(), []
    with ThreadPoolExecutor(os.cpu_count()) as ex:
        for p, c, reason, s in ex.map(run, fixed):
            if c != 3:
                bad.append((p, c, s))
            if s == 0:
                print("  fixed case the shell allows here:", p.replace(root, "<root>"))
        for p, c, reason, s in ex.map(run, cases):
            seen[("allow" if c == 0 else "defer" if c == 3 else f"rc{c}", "allow" if s == 0 else "deny" if s == 2 else f"rc{s}")] += 1
            if c != 0 and s == 0:
                why[reason] += 1
            if c == 0 and s != 0 or c not in (0, 3):
                bad.append((p, c, s))
    shutil.rmtree(root)
    print(f"{len(fixed)} fixed + {len(cases)} generated payloads, {a.sh}, seed {a.seed}, locale {a.locale or 'inherited'}")
    for k, n in sorted(seen.items()):
        print(f"  binary {k[0]:6} shell {k[1]:6} {n}")
    print("  deferred though the shell allows:", dict(why.most_common(12)))
    for p, c, s in sorted(bad, key=lambda b: len(str(b[0])))[:12]:
        print(f"WRONG binary={c} shell={s} {p.replace(root, '<root>')}")
    print(f"{len(bad)} wrong allows")
    return 1 if bad else 0


sys.exit(main())
