"""Connect Claude, Codex and Gemini to the one GBrain client: the HTTP MCP server named `gbrain`. install.sh runs this.

    gbrain-client.py <env file>     # the file holds GBRAIN_URL=… and GBRAIN_TOKEN=…

An entry named gbrain that differs is replaced. Claude's goes through its own command. Codex's command can't write a
header and Gemini may not be installed, so their files are edited, and only inside that entry. Nothing here prints the
token. Files are created private, written beside the original and renamed over it, and the old settings are kept in a new
backup each time. A harness that can't be connected keeps the settings it had, and the exit status is 1.

Not covered: a harness that rewrites its settings between the last comparison and the rename.
"""
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

try:
    import tomllib
except ImportError:
    tomllib = None

# What describes the connection in an entry. Everything else in it, such as `enabled`, stays.
CODEX_KEYS = {"url", "http_headers", "env_http_headers", "bearer_token_env_var", "command", "args", "env", "env_vars", "cwd"}
GEMINI_KEYS = {"type", "url", "httpUrl", "headers", "command", "args", "env", "cwd", "tcp"}
HOME = Path.home()


class Problem(Exception):
    """Why a harness, or the env file, was left as it was."""


# --- files -------------------------------------------------------------------------------------

def snapshot(path):
    """The file's bytes, or None if there is no such file."""
    try:
        return path.read_bytes()
    except FileNotFoundError:
        return None
    except OSError as error:
        raise Problem(f"can't read {path} ({error.strerror})")


def private(path):
    """Take a file that holds the token away from other users."""
    if path.exists() and path.stat().st_mode & 0o077:
        path.chmod(0o600)


def write_new(fd, data):
    with os.fdopen(fd, "wb") as out:
        out.write(data)
        out.flush()
        os.fsync(out.fileno())


def backup(path, data):
    """Keep data in a private file of its own beside path."""
    stamp = time.strftime("%Y%m%d%H%M%S")
    fd, name = tempfile.mkstemp(dir=path.parent, prefix=f"{path.name}.bak.{stamp}.")
    write_new(fd, data)
    return name


def replace(path, old, new):
    """Swap the file's contents, through a link and not over it, if it still holds what was read."""
    real = Path(os.path.realpath(path))
    fd, name = tempfile.mkstemp(dir=real.parent, prefix=".gbrain.")
    try:
        write_new(fd, new)
        if snapshot(real) != old:
            raise Problem(f"{path} changed while this ran; run install.sh again")
        os.replace(name, real)
    except BaseException:
        os.unlink(name)
        raise


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("a key appears twice")
    return result


def not_a_number(name):
    raise ValueError(name)


def load_json(path, data):
    try:
        config = json.loads(data.decode() or "{}", object_pairs_hook=unique, parse_constant=not_a_number)
    except ValueError:
        raise Problem(f"{path} isn't plain JSON (comments in it?)")
    if not isinstance(config, dict) or not isinstance(config.get("mcpServers") or {}, dict):
        raise Problem(f"{path} doesn't have the expected shape")
    return config


def dump_json(config):
    return (json.dumps(config, indent=2, ensure_ascii=False, allow_nan=False) + "\n").encode()


def read_env(path):
    """URL and token. The file is parsed and never run, and a message about it names a line and no contents."""
    data = snapshot(path)
    values = {}
    try:
        lines = (data or b"").decode().splitlines()
    except UnicodeDecodeError:
        raise Problem(f"{path} isn't text")
    for number, line in enumerate(lines, 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        match = re.fullmatch(r"""(?:export )?(GBRAIN_URL|GBRAIN_TOKEN)=(["']?)([A-Za-z0-9._~:/?&=%+,@-]+)\2\s*""", line)
        if not match or match[1] in values:
            raise Problem(f"line {number} of {path} isn't one plain GBRAIN_URL=… or GBRAIN_TOKEN=…")
        values[match[1]] = match[3]
    if len(values) != 2 or not re.match("https?://.", values["GBRAIN_URL"]):
        raise Problem(f"{path} needs GBRAIN_URL, an http(s) address, and GBRAIN_TOKEN")
    private(path)
    return values["GBRAIN_URL"], values["GBRAIN_TOKEN"]


# --- Claude ------------------------------------------------------------------------------------

def claude(url, token):
    program = shutil.which("claude")
    if not program:
        return None
    path = Path(os.environ.get("CLAUDE_CONFIG_DIR") or HOME) / ".claude.json"
    bearer = f"Bearer {token}"

    def run(*args):
        """Whether the command worked. What it prints may hold the token, so it goes nowhere."""
        try:
            done = subprocess.run([program, "mcp", *args], cwd=HOME, stdin=subprocess.DEVNULL, capture_output=True, timeout=120)
        except (OSError, subprocess.TimeoutExpired):
            return None
        return done.stdout.decode(errors="replace") if done.returncode == 0 else None

    def entry():
        """The user-scope entry, which only the settings file shows for certain."""
        data = snapshot(path)
        return None if data is None else (load_json(path, data).get("mcpServers") or {}).get("gbrain")

    def connected():
        if path.exists():
            have = entry()
            return isinstance(have, dict) and have.get("type") == "http" and have.get("url") == url \
                and have.get("headers") == {"Authorization": bearer}
        shown = run("get", "gbrain") or ""   # no settings file to look in: every value must be there, in the user scope
        scope = re.search(r"Scope:\s*(\w+)", shown)
        return {url, token} <= set(shown.split()) and (not scope or scope[1] == "User")

    def restore():
        data = snapshot(path)
        config = load_json(path, data or b"{}")
        config["mcpServers"] = {**(config.get("mcpServers") or {}), "gbrain": old}
        replace(path, data, dump_json(config))

    if connected():
        private(path)
        return False
    old, settled, saved = entry(), False, ""
    private(path)   # before the token goes in
    if old is not None:
        saved = backup(path, dump_json({"mcpServers": {"gbrain": old}}))
    try:
        if old is None or run("remove", "-s", "user", "gbrain") is not None:
            run("add", "-s", "user", "-t", "http", "gbrain", url, "-H", f"Authorization: {bearer}")
        settled = connected()
    finally:   # also when interrupted between the two commands
        if not settled and old is not None:
            try:
                if entry() != old:
                    restore()
            except (OSError, Problem):
                raise Problem(f"Claude's gbrain entry couldn't be replaced or put back; the old one is in {saved}")
    if not settled:
        raise Problem("Claude's gbrain entry couldn't be replaced, so the old one is still in place" if old is not None
                      else "claude mcp add failed, so Claude has no user-scope gbrain server")
    private(path)
    return True


# --- Codex -------------------------------------------------------------------------------------

def toml(text):
    try:
        return tomllib.loads(text)
    except (tomllib.TOMLDecodeError, RecursionError):
        return None


def chunks(lines, starts):
    """Group lines into pieces that are complete TOML. A line starts a piece only if everything before it is complete, so
    a line inside a multi-line string or array never does."""
    piece = []
    for line in lines:
        if piece and starts(line) and toml("".join(piece)) is not None:
            yield piece
            piece = []
        piece.append(line)
    if piece:
        yield piece


def header(line):
    """The table a header line opens, as a list of keys, or [] for any other line."""
    table = toml(line) if line.lstrip().startswith("[") else None
    names = []
    while table:
        (name, table), = table.items()
        names.append(name)
        if isinstance(table, list):
            return []
    return names


def edit_codex(text, url, token):
    """The config with the entry's connection keys replaced and every other byte kept."""
    ours = ["mcp_servers", "gbrain"]
    want = f'url = {json.dumps(url)}\nhttp_headers = {{ Authorization = {json.dumps("Bearer " + token)} }}\n'
    out, found = [], False
    for table in chunks(re.findall(r"[^\n]*\n|[^\n]+", text), lambda line: line.lstrip().startswith("[")):
        name = header(table[0])
        if name[:2] != ours or (len(name) > 2 and name[2] not in CODEX_KEYS):
            out += table
        elif len(name) > 2:   # a table for a connection key, such as env: only its comments stay
            out += [line for piece in chunks(table[1:], lambda line: True) if not toml("".join(piece)) for line in piece if line.strip()]
        else:
            found = True
            out += [table[0].rstrip("\r\n") + "\n", want]
            for piece in chunks(table[1:], lambda line: True):
                if not CODEX_KEYS & set(toml("".join(piece)) or {}):
                    out += piece
    if not found:
        body = "".join(out)
        out = [body, "" if not body or body.endswith("\n") else "\n", "\n" if body else "", "[mcp_servers.gbrain]\n", want]
    return "".join(out)


def split_codex(config):
    """The entry's connection, and all the rest of the config."""
    servers = dict(config.get("mcp_servers", {}))
    entry = dict(servers.pop("gbrain", {}))
    connection = {key: entry.pop(key) for key in CODEX_KEYS & set(entry)}
    rest = {key: value for key, value in config.items() if key != "mcp_servers"}
    return connection, (rest, servers, entry)


def codex(url, token):
    folder = HOME / ".codex"
    if not shutil.which("codex") and not folder.is_dir():
        return None
    path = folder / "config.toml"
    folder.mkdir(exist_ok=True)
    old = snapshot(path)
    want = {"url": url, "http_headers": {"Authorization": f"Bearer {token}"}}
    try:
        text = (old or b"").decode()
    except UnicodeDecodeError:
        raise Problem(f"{path} isn't text")
    if text.strip():
        if tomllib is None:
            raise Problem(f"checking {path} needs Python 3.11 or later, so it was left alone")
        before = toml(text)
        if before is None:
            raise Problem(f"{path} isn't valid TOML")
        try:
            connection, rest = split_codex(before)
        except (TypeError, ValueError):
            raise Problem(f"{path} defines gbrain in a form this script can't replace; remove that entry and run install.sh again")
        if connection == want:
            private(path)
            return False
        new = edit_codex(text, url, token)
        after = toml(new)
        if after is None or split_codex(after) != (want, rest):
            raise Problem(f"{path} defines gbrain in a form this script can't replace; remove that entry and run install.sh again")
        private(path)
        backup(path, old)
    else:
        new = f'[mcp_servers.gbrain]\nurl = {json.dumps(url)}\nhttp_headers = {{ Authorization = {json.dumps("Bearer " + token)} }}\n'
    replace(path, old, new.encode())
    return True


# --- Gemini ------------------------------------------------------------------------------------

def gemini(url, token):
    path = HOME / ".gemini" / "settings.json"
    if not path.parent.is_dir():
        return None
    old = snapshot(path)
    config = load_json(path, (old or b"").strip())
    servers = config.get("mcpServers") or {}
    entry = servers.get("gbrain") or {}
    if not isinstance(entry, dict):
        raise Problem(f"{path} doesn't have the expected shape")
    want = {"type": "http", "url": url, "headers": {"Authorization": f"Bearer {token}"}}
    if {key: value for key, value in entry.items() if key in GEMINI_KEYS} == want:
        private(path)
        return False
    kept = {key: value for key, value in entry.items() if key not in GEMINI_KEYS}
    try:
        new = dump_json({**config, "mcpServers": {**servers, "gbrain": {**kept, **want}}})
    except ValueError:
        raise Problem(f"{path} has a number JSON can't hold")
    if old is not None:
        backup(path, old)
    replace(path, old, new)
    return True


def main():
    os.umask(0o077)
    for name in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(name, lambda *_: sys.exit(1))
    failed = False
    try:
        url, token = read_env(Path(sys.argv[1]))
    except (OSError, Problem) as problem:
        print(f"GBrain: {problem}; skipped", file=sys.stderr)
        return 1
    for name, connect in (("Claude", claude), ("Codex", codex), ("Gemini", gemini)):
        try:
            changed = connect(url, token)
        except (OSError, Problem) as problem:
            print(f"GBrain: {name}: {problem}", file=sys.stderr)
            failed = True
            continue
        if changed is not None:
            print(f"connected {name} to GBrain at {url}" if changed else f"GBrain already configured for {name}")
    return 1 if failed else 0


sys.exit(main())
