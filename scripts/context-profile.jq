include "context-rules";

def only($allowed): type == "object" and (keys - $allowed | length == 0);
def default($key;$value): if has($key) then .[$key] else $value end;
def ids: type == "array" and all(.[]; valid_id);
def skill_map: type == "object" and all(to_entries[];
  (.key|valid_id) and (.value|IN("off","name-only","user-invocable-only","on")));
def harness($claude):
  only(if $claude then ["mcp","plugins","skills"] else ["mcp","plugins"] end)
  and (default("mcp";[]) | ids)
  and (default("plugins";[]) | ids)
  and (default("skills";{}) | skill_map);

(if length == 1 then .[0] else error("Expected one profile object") end)
| if only(["claude","codex"]) and
   (default("claude";{}) | harness(true)) and (default("codex";{}) | harness(false))
then {
  claude:{mcp:((.claude.mcp // [])|unique),plugins:((.claude.plugins // [])|unique),skills:(.claude.skills // {})},
  codex:{mcp:((.codex.mcp // [])|unique),plugins:((.codex.plugins // [])|unique)}
} else error("Invalid profile. See orch-context/SKILL.md for the supported keys and modes.") end
| . as $profile
| [ ["claude","codex"][] as $h |
    ("mcp","plugins","skills") as $k |
    ($profile[$h][$k] // []) |
    (if type == "array" then .[] else to_entries[] | select(.value != "on") | .key end) |
    select(protected($k;.;$repo[0])) ] as $blocked
| if $blocked != [] then error("Cannot prune protected items: " + ($blocked|join(", "))) else . end
