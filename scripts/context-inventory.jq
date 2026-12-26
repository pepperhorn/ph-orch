include "context-rules";

($project[0].context.profile // {}) as $saved
| group_by([.harness,.kind,.id])
# The harnesses whose gbrain server is usable once every later setting has overridden the earlier ones
| ([.[] | add | select(.kind == "mcp" and .id == "gbrain" and .enabled != false
    and ((.status // "listed") | IN("listed","connected"))) | .harness]) as $gbrain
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
    | del(.paths,.chars,.plugin_chars,.enabled)
  )
| {profile:$saved,items:.}
