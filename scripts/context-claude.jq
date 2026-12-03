include "context-rules";

def remove_owned($values;$old):
  reduce $old[] as $value ($values;
    index($value) as $i | if $i != null then del(.[$i]) else . end);
def drop_map($values;$old):
  reduce ($old | to_entries[]) as $kv ($values;
    if .[$kv.key] == $kv.value then del(.[$kv.key]) else . end);
def install_map($values;$new;$label):
  reduce ($new | to_entries[]) as $kv ({value:$values,owned:{}};
    if .value[$kv.key] == $kv.value then .
    elif .value | has($kv.key) then error("Existing " + $label + "." + $kv.key + " conflicts; edit it directly")
    else .value[$kv.key] = $kv.value | .owned[$kv.key] = $kv.value end);

($project[0].context.managedClaude // {}) as $old
| $profile[0].claude as $new
| . as $settings
| remove_owned(.deniedMcpServers // []; $old.deniedMcpServers // []) as $server_denies
| remove_owned(.permissions.deny // []; $old.deny // []) as $tool_denies
| ([$new.mcp[] | {serverName:.}] - $server_denies) as $added_servers
| ([$new.mcp[] | select(startswith("claude.ai ")) | mcp_prefix | . as $prefix
    | select(all($repo[0][]; mcp_prefix != $prefix))
    | "mcp__" + . + "__*"] | unique | . - $tool_denies) as $added_tools
| install_map(drop_map(.enabledPlugins // {}; $old.plugins // {});
    ($new.plugins | map({key:.,value:false}) | from_entries); "enabledPlugins") as $plugins
| install_map(drop_map(.skillOverrides // {}; $old.skills // {});
    $new.skills; "skillOverrides") as $skills
| {deniedMcpServers:$added_servers,deny:$added_tools,plugins:$plugins.owned,skills:$skills.owned} as $owned
| [
    (if $owned.deniedMcpServers != [] then ["deniedMcpServers"] else empty end),
    (if $owned.deny != [] then ["permissions","deny"], ["permissions"] else empty end),
    (if $owned.plugins != {} then ["enabledPlugins"] else empty end),
    (if $owned.skills != {} then ["skillOverrides"] else empty end)
  ] as $paths
| (($old.created // []) + [$paths[] as $path | select($settings|getpath($path) == null) | $path]
    | unique | sort_by(length) | reverse) as $created
| ($settings
    | if ($added_servers + ($old.deniedMcpServers // [])) != [] then
        .deniedMcpServers = ($server_denies + $added_servers) else . end
    | if ($added_tools + ($old.deny // [])) != [] then
        .permissions.deny = ($tool_denies + $added_tools) else . end
    | if ($plugins.owned + ($old.plugins // {})) != {} then .enabledPlugins = $plugins.value else . end
    | if ($skills.owned + ($old.skills // {})) != {} then .skillOverrides = $skills.value else . end
    | reduce $created[] as $path (.;
        if getpath($path) | IN({},[],null) then delpaths([$path]) else . end)) as $result
| {settings:$result,owned:($owned + {created:[$created[] as $path |
    select($result | getpath($path) != null) | $path]})}
