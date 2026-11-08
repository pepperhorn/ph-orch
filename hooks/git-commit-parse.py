"""Parse a shell command (string or argv array, as JSON) and describe every `git commit` in it.

Usage: python3 -I git-commit-parse.py '<tool_input.command as JSON>' <base dir>
Prints one JSON object per commit:
  {"dir": abs dir, "all": bool, "only": bool, "include": bool, "pfile": bool,
   "pathspecs": [...], "adds": [{"dir": abs, "all": bool, "update": bool, "paths": [...]}]}
`adds` are the `git add` invocations that run earlier in the same command.
A commit whose only effect is a real `--dry-run` option is omitted. Exit 3 on a parse failure.
"""
import json
import os
import shlex
import sys

SEPARATORS = set(";|&()")
SHELLS = {"bash", "sh", "zsh", "dash", "ksh"}
WRAPPERS = {"env", "command", "exec", "nohup", "time", "sudo", "builtin"}
GIT_GLOBAL_VALUE = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env", "--super-prefix", "--exec-path"}
COMMIT_LONG_VALUE = {
    "--message", "--file", "--reuse-message", "--reedit-message", "--fixup", "--squash",
    "--author", "--date", "--template", "--cleanup", "--trailer", "--pathspec-from-file",
}
COMMIT_SHORT_VALUE = set("mFCct")
ADD_LONG_VALUE = {"--chmod", "--pathspec-from-file"}


def tokenize(text):
    """shlex with operators split out; fall back line by line when quoting is unbalanced."""
    def lex(s):
        lx = shlex.shlex(s, posix=True, punctuation_chars=True)
        lx.whitespace_split = True
        lx.commenters = ""
        return list(lx)
    # Newlines end commands, but only outside quotes; shlex treats them as whitespace,
    # so try the whole text first (keeps quoted multi-line messages intact).
    try:
        toks = lex(text)
        # Re-split on raw newlines that sit between tokens: approximate by lexing per line
        # when the per-line lex agrees on quoting.
        lines = text.split("\n")
        if len(lines) > 1:
            per = []
            ok = True
            for ln in lines:
                try:
                    per.extend(lex(ln) + [";"])
                except ValueError:
                    ok = False
                    break
            if ok:
                return per
        return toks
    except ValueError:
        out = []
        for ln in text.split("\n"):
            try:
                out.extend(lex(ln) + [";"])
            except ValueError:
                out.append(";")
        return out


def simple_commands(tokens):
    cmd = []
    skip_next = False
    for t in tokens:
        if skip_next:
            skip_next = False
            continue
        if t and t[0] in "<>" and set(t) <= set("<>&|"):
            skip_next = True  # redirect operator and its target
            continue
        if t and set(t) <= SEPARATORS | set("<>"):
            if cmd:
                yield cmd
            cmd = []
            continue
        cmd.append(t)
    if cmd:
        yield cmd


def strip_prefix(argv):
    i = 0
    while i < len(argv):
        a = argv[i]
        if "=" in a and not a.startswith("-") and a.split("=", 1)[0].replace("_", "a").isalnum():
            i += 1
            continue
        if os.path.basename(a) in WRAPPERS:
            i += 1
            while i < len(argv) and argv[i].startswith("-"):
                i += 1
            continue
        break
    return argv[i:]


def parse_git(argv, cwd):
    """Return (subcommand, args, dir) for a git argv, or None."""
    i = 1
    d = cwd
    while i < len(argv):
        a = argv[i]
        if a in GIT_GLOBAL_VALUE:
            if a == "-C" and i + 1 < len(argv):
                d = os.path.join(d, argv[i + 1])
            i += 2
            continue
        if a.startswith("--") and "=" in a:
            i += 1
            continue
        if a.startswith("-"):
            i += 1
            continue
        return a, argv[i + 1:], os.path.normpath(d)
    return None


def parse_commit(args):
    r = {"all": False, "only": False, "include": False, "pfile": False, "dry": False, "pathspecs": []}
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--":
            r["pathspecs"].extend(args[i + 1:])
            break
        if a.startswith("--"):
            name = a.split("=", 1)[0]
            if name == "--dry-run":
                r["dry"] = True
            elif name == "--all":
                r["all"] = True
            elif name == "--only":
                r["only"] = True
            elif name == "--include":
                r["include"] = True
            elif name == "--pathspec-from-file":
                r["pfile"] = True
            if name in COMMIT_LONG_VALUE and "=" not in a:
                i += 1
            i += 1
            continue
        if a.startswith("-") and len(a) > 1:
            j = 1
            while j < len(a):
                ch = a[j]
                if ch == "a":
                    r["all"] = True
                elif ch == "o":
                    r["only"] = True
                elif ch == "i":
                    r["include"] = True
                elif ch in COMMIT_SHORT_VALUE:
                    if j == len(a) - 1:
                        i += 1  # value is the next token
                    break  # value attached (or next token); rest of this token is the value
                elif ch in "Su":
                    break  # optional attached value
                j += 1
            i += 1
            continue
        r["pathspecs"].append(a)
        i += 1
    return r


def parse_add(args, d):
    r = {"dir": d, "all": False, "update": False, "paths": []}
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--":
            r["paths"].extend(args[i + 1:])
            break
        if a.startswith("--"):
            name = a.split("=", 1)[0]
            if name in ("--all", "--no-ignore-removal"):
                r["all"] = True
            elif name == "--update":
                r["update"] = True
            elif name == "--pathspec-from-file":
                r["all"] = True
            if name in ADD_LONG_VALUE and "=" not in a:
                i += 1
        elif a.startswith("-") and len(a) > 1:
            if "A" in a[1:]:
                r["all"] = True
            if "u" in a[1:]:
                r["update"] = True
        else:
            r["paths"].append(a)
        i += 1
    return r


def walk(text, cwd, adds, out, depth=0):
    for argv in simple_commands(tokenize(text)):
        argv = strip_prefix(argv)
        if not argv:
            continue
        prog = os.path.basename(argv[0])
        if prog == "cd" and len(argv) > 1:
            cwd = os.path.normpath(os.path.join(cwd, os.path.expanduser(argv[1])))
            continue
        if prog in SHELLS and depth < 3:
            for k, a in enumerate(argv[1:], 1):
                if a.startswith("-") and not a.startswith("--") and "c" in a[1:] and k + 1 < len(argv):
                    walk(argv[k + 1], cwd, adds, out, depth + 1)
                    break
            continue
        if prog != "git":
            continue
        g = parse_git(argv, cwd)
        if not g:
            continue
        sub, args, d = g
        if sub == "add":
            adds.append(parse_add(args, d))
        elif sub == "commit":
            c = parse_commit(args)
            if c.pop("dry"):
                continue
            c["dir"] = d
            c["adds"] = list(adds)
            out.append(c)


def main():
    raw = json.loads(sys.argv[1])
    base = sys.argv[2]
    if isinstance(raw, list):
        argv = [str(x) for x in raw]
        text = " ".join(shlex.quote(a) for a in argv)
    elif isinstance(raw, str):
        text = raw
    else:
        return
    out = []
    walk(text, base, [], out)
    for c in out:
        print(json.dumps(c))


if __name__ == "__main__":
    try:
        main()
    except Exception:
        sys.exit(3)
