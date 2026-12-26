include "context-rules";

($project[0].context.profile // {}) as $saved
# Rows that aren't items: the tool denies in Claude's settings, and which harnesses gave runtime data
| map(select(.kind == "deny").id) as $deny | map(select(.kind == "runtime").harness) as $runtime
| map(select(.kind | IN("deny","runtime") | not))
| group_by([.harness,.kind,.id])
# The harnesses whose gbrain server is usable once every later setting has overridden the earlier ones. With runtime data
# it has to show at least one of its tools there. Without, the settings decide.
| ([.[] | add | select(.kind == "mcp" and .id == "gbrain" and .enabled != false and .no_tools != true
    and ((.status // "listed") | IN("listed","connected"))
    and (.harness != "claude" or (any($deny[]; denies_all("gbrain")) | not)))
    | (.tool_count // 0) as $tools | .harness | select(IN($runtime[]) | not or $tools > 0)]) as $gbrain
| map(
    . as $rows | add | .project = any($rows[]; .project == true)
    | . as $item
    | .protected = protected(.kind;.id;[$rows[]|select(.project == true and .kind == "mcp")|.id])
    | .connector = (.connector // (.kind=="mcp" and (.id|startswith("claude.ai "))))
    | .current = (if .kind == "skills" then
        $saved[.harness].skills[.id] // "unmanaged"
      elif ($saved[.harness][.kind] // [] | index($item.id)) != null then "off"
      elif .enabled == false then "off (unmanaged)"
      else "unmanaged" end)
    | .harness as $h | overlaps(.kind;.id;$gbrain | index($h) != null) as $why
    | (if $why then .reason = $why else . end)
    | .recommendation = (if .protected or .project or .builtin then "keep"
      elif $why then (if $why | startswith("keep") then "keep" else "off" end)
      elif .kind == "skills" and (.harness == "codex" or (.id|contains(":"))) then "advisory"
      elif ($guidance | ascii_downcase | contains($item.id|sub("^claude[.]ai "; "")|split("@")[0]|ascii_downcase)) then "keep"
      else "off" end)
    | .approx_tokens = (((.chars // (.id|length)) + ([$rows[].plugin_chars // 0]|max)) / 4 | ceil)
    | .estimate = (if .kind == "plugins" and any($rows[]; has("plugin_chars")) then "plugin id and local skill metadata"
      elif .kind == "mcp" and has("tool_count") then "server and tool names only"
      elif has("chars") then "skill name and description"
      else "name only (lower bound)" end)
    | del(.paths,.no_tools,.chars,.plugin_chars,.enabled)
  )
| {profile:$saved,items:.}
