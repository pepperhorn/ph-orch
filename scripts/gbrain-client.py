"""Connect Claude, Codex and Gemini to the one GBrain client: the HTTP MCP server named `gbrain`. install.sh runs this.

    gbrain-client.py <env file>     # the file holds GBRAIN_URL=… and GBRAIN_TOKEN=…

An entry named gbrain that differs is replaced. Claude's goes through its own command. Codex's command can't write a
header and Gemini may not be installed, so their files are edited, and only inside that entry. Nothing here prints the
token, or the address, which could hold a secret too. Files are created private, written beside the original and renamed over it, and the old settings are kept in a new
backup each time. A harness that can't be connected keeps the settings it had, and the exit status is 1.
CLAUDE_CONFIG_DIR, CODEX_HOME and GEMINI_CLI_HOME are followed as the harnesses follow them.

Not covered: a harness that rewrites its settings between the last comparison and the rename.
"""
import json
import os
from pathlib import Path
import re
import shutil
import signal
import stat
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


def said(name, path, changed):
    """What main prints for a harness that is connected. The path shows which profile it was."""
    return f"connected {name} to GBrain ({path})" if changed else f"GBrain already configured for {name} ({path})"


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
    """Only the owner may read and write a file that holds the token: exactly mode 600."""
    if path.exists() and stat.S_IMODE(path.stat().st_mode) != 0o600:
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
    """The config, its MCP servers and their gbrain entry. Only an absent or zero-byte file counts as empty."""
    try:
        config = json.loads(data.decode(), object_pairs_hook=unique, parse_constant=not_a_number) if data else {}
    except (ValueError, RecursionError):
        raise Problem(f"{path} isn't plain JSON (comments in it?)")
    servers = config.get("mcpServers", {}) if isinstance(config, dict) else None
    entry = servers.get("gbrain", {}) if isinstance(servers, dict) else None
    if not isinstance(entry, dict):
        raise Problem(f"{path} doesn't have the expected shape")
    return config, servers, entry


def dump_json(config):
    return (json.dumps(config, indent=2, ensure_ascii=False, allow_nan=False) + "\n").encode()


def read_env(path):
    """URL and token. The file is parsed and never run, and a message about it names a line and no contents."""
    data = snapshot(path)
    private(path)   # first, because a file that is refused below may hold a token too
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
    if len(values) != 2 or not re.fullmatch(r"https?://[^/@?&=]+(/[^@?&=]*)?", values["GBRAIN_URL"]):
        raise Problem(f"{path} needs GBRAIN_TOKEN and GBRAIN_URL, an http(s) address without a user name, password or query")
    return values["GBRAIN_URL"], values["GBRAIN_TOKEN"]


# --- Claude ------------------------------------------------------------------------------------

def claude(url, token):
    program = shutil.which("claude")
    if not program:
        return None
    path = Path(os.environ.get("CLAUDE_CONFIG_DIR") or HOME) / ".claude.json"
    bearer = f"Bearer {token}"
    want = {"type": "http", "url": url, "headers": {"Authorization": bearer}}

    def run(*args):
        """Whether the command worked. What it prints may hold the token, so it goes nowhere."""
        try:
            return subprocess.run([program, "mcp", *args], cwd=HOME, stdin=subprocess.DEVNULL, capture_output=True, timeout=120).returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            return False

    def connected():
        """Does the settings file show this server in the user scope, which is its top-level list?"""
        entry = load_json(path, snapshot(path))[2]
        return {key: entry.get(key) for key in want} == want

    old = snapshot(path)
    if connected():
        private(path)
        return said("Claude", path, False)
    private(path)   # before the token goes in
    saved = None if old is None else backup(path, old)
    settled = False
    try:
        if old == b"":
            replace(path, old, b"{}\n")   # Claude takes a zero-byte file for a damaged one
        if not load_json(path, old)[2] or run("remove", "-s", "user", "gbrain"):
            settled = run("add", "-s", "user", "-t", "http", "gbrain", url, "-H", f"Authorization: {bearer}") and connected()
    except Problem:
        pass   # unreadable now, so not connected
    finally:   # also when interrupted between the two commands
        if not settled:
            try:
                now = snapshot(path)
                if now != old:
                    if now is not None:
                        backup(path, now)   # another session may have saved something in it meanwhile
                    if old is None:
                        Path(os.path.realpath(path)).unlink()
                    else:
                        replace(path, now, old)
            except (OSError, Problem):
                raise Problem(f"the gbrain entry couldn't be replaced, and {path} couldn't be put back" + (f"; its contents are in {saved}" if saved else ""))
    if not settled:
        raise Problem("the gbrain entry couldn't be set, so its settings are as they were")
    private(path)
    return said("Claude", path, True)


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
    servers = config.get("mcp_servers", {})
    entry = servers.get("gbrain", {}) if isinstance(servers, dict) else None
    if not isinstance(entry, dict):
        raise Problem("its config.toml doesn't have the expected shape")
    servers = {key: value for key, value in servers.items() if key != "gbrain"}
    entry = dict(entry)
    connection = {key: entry.pop(key) for key in CODEX_KEYS & set(entry)}
    rest = {key: value for key, value in config.items() if key != "mcp_servers"}
    return connection, (rest, servers, entry)


OFF = "gbrain is configured for Codex but disabled ({})"


def codex(url, token):
    folder = Path(os.environ.get("CODEX_HOME") or HOME / ".codex")
    if not shutil.which("codex") and not folder.is_dir():
        return None
    path = folder / "config.toml"
    folder.mkdir(parents=True, exist_ok=True)
    old = snapshot(path)
    want = {"url": url, "http_headers": {"Authorization": f"Bearer {token}"}}
    off = False
    try:
        text = (old or b"").decode()
    except UnicodeDecodeError:
        raise Problem(f"{path} isn't text")
    if old:
        if tomllib is None:
            raise Problem(f"checking {path} needs Python 3.11 or later, so it was left alone")
        before = toml(text)
        if before is None:
            raise Problem(f"{path} isn't valid TOML")
        connection, rest = split_codex(before)
        off = rest[2].get("enabled") is False or rest[2].get("enabled_tools") == []   # the user's choice, which stays
        if connection == want:
            private(path)
            return OFF.format(path) if off else said("Codex", path, False)
        new = edit_codex(text, url, token)
        after = toml(new)
        if after is None or split_codex(after) != (want, rest):
            raise Problem(f"{path} defines gbrain in a form this script can't replace; remove that entry and run install.sh again")
        private(path)
        backup(path, old)
    else:
        new = f'[mcp_servers.gbrain]\nurl = {json.dumps(url)}\nhttp_headers = {{ Authorization = {json.dumps("Bearer " + token)} }}\n'
    replace(path, old, new.encode())
    return OFF.format(path) if off else said("Codex", path, True)


# --- Gemini ------------------------------------------------------------------------------------

def gemini(url, token):
    path = Path(os.environ.get("GEMINI_CLI_HOME") or HOME) / ".gemini" / "settings.json"
    if not path.parent.is_dir():
        return None
    old = snapshot(path)
    config, servers, entry = load_json(path, old)
    want = {"type": "http", "url": url, "headers": {"Authorization": f"Bearer {token}"}}
    if {key: value for key, value in entry.items() if key in GEMINI_KEYS} == want:
        private(path)
        return said("Gemini", path, False)
    kept = {key: value for key, value in entry.items() if key not in GEMINI_KEYS}
    try:
        new = dump_json({**config, "mcpServers": {**servers, "gbrain": {**kept, **want}}})
    except ValueError:
        raise Problem(f"{path} has a number JSON can't hold")
    if old is not None:
        backup(path, old)
    replace(path, old, new)
    return said("Gemini", path, True)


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
            done = connect(url, token)
        except (OSError, Problem) as problem:
            print(f"GBrain: {name}: {problem}", file=sys.stderr)
            failed = True
            continue
        if done:
            print(done)
    return 1 if failed else 0


sys.exit(main())
