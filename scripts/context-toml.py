"""Read Codex TOML metadata and maintain a trailing, kit-owned override block."""
import json
from pathlib import Path
import sys
import tomllib

MARK = "# ph-orch:begin context\n"
END = "# ph-orch:end context\n"
SECTIONS = {"mcp": "mcp_servers", "plugins": "plugins"}
DORMANT = {"stdio": 'command = "false"\n', "http": 'url = "http://127.0.0.1:1/disabled"\n'}


def read(path):
    return path.read_bytes().decode() if path.exists() else ""


def transport(entry):
    if "command" in entry:
        return "stdio"
    if "url" in entry:
        return "http"
    return None


def catalog(config):
    return [
        {"harness": "codex", "kind": kind, "id": name, "enabled": entry.get("enabled", True),
         **({"no_tools": entry["enabled_tools"] == []} if "enabled_tools" in entry else {}),
         **({"transport": transport(entry)} if kind == "mcp" and transport(entry) else {})}
        for kind, section in SECTIONS.items()
        for name, entry in config.get(section, {}).items()
        if isinstance(entry, dict)
    ]


def block(owned):
    lines = [
        f'[{SECTIONS[kind]}.{json.dumps(name, ensure_ascii=False)}]\nenabled = false\n'
        + (DORMANT[entries[name]] if kind == "mcp" else "")
        for kind, entries in sorted(owned.items())
        for name in sorted(entries)
    ]
    return "\n" + MARK + "\n".join(lines) + END if lines else ""


def render(source, old, new, user):
    old_block = block(old)
    if old_block:
        if source.count(MARK) != 1 or old_block not in source:
            raise ValueError("the existing ph-orch Codex block has changed")
        prefix, tail = source.split(old_block, 1)
        source = prefix + tail
    elif MARK in source:
        raise ValueError("found a ph-orch Codex block without matching profile state")

    config = tomllib.loads(source)
    owned = {}
    for kind, section in SECTIONS.items():
        for name in new.get(kind, []):
            entry = config.get(section, {}).get(name)
            if entry is not None:
                if not isinstance(entry, dict) or entry.get("enabled") is not False:
                    raise ValueError(f"{section}.{name} already has a project definition; edit it directly")
            elif kind == "plugins":
                owned.setdefault(kind, []).append(name)
            else:
                known = old.get(kind, {}).get(name)
                local = transport(user.get(section, {}).get(name, {}))
                if known and local and known != local:
                    raise ValueError(f"{section}.{name} changed transport; remove it from the profile before re-adding")
                if not (known or local):
                    raise ValueError(f"{section}.{name} is not registered in Codex user settings; cannot infer transport")
                owned.setdefault(kind, {})[name] = local or known
    result = source + block(owned)
    # Inline TOML tables are closed and can't accept another child table.
    tomllib.loads(result)
    return {"content": result, "owned": owned}


mode, filename, *extra = sys.argv[1:]
try:
    source = read(Path(filename))
    if mode == "inventory":
        data = catalog(tomllib.loads(source))
    else:
        args = json.load(sys.stdin)
        user = tomllib.loads(read(Path(extra[0]))) if args["new"].get("mcp") else {}
        data = render(source, args["old"], args["new"], user)
    print(json.dumps(data))
except tomllib.TOMLDecodeError:
    sys.exit("Cannot read or merge Codex configuration: invalid or incompatible TOML")
except (OSError, ValueError) as error:
    sys.exit(str(error))
