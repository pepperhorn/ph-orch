def valid_id: type == "string" and length > 0 and (test("[[:cntrl:]]")|not);
def mcp_prefix: gsub("[^A-Za-z0-9_-]"; "_");
# denies_all: does this permission rule deny every tool of the server?
def denies_all($id):
  ("mcp__" + ($id|mcp_prefix)) as $server
  | . == $server or (endswith("*") and (.[:-1] as $start | $server + "__" | startswith($start)));
def protected($kind;$id;$repo):
  if $kind == "mcp" then
    ($repo|index($id)) != null or ($id|ascii_downcase|test("^(t3[-_]code|gbrain|tokeneconomizer)([-_:].*)?$|^plugin:tokeneconomizer:"))
  elif $kind == "plugins" then
    $id|ascii_downcase|test("^(t3[-_]code|tokeneconomizer)(@|$)")
  else $id|test("^orch-|^handoff$|^tokeneconomizer:")
  end;
# overlaps: why a plugin (or its bundled MCP server) duplicates something the kit already provides, or null
def overlaps($kind;$id;$has_gbrain):
  if $kind == "skills" then null
  elif $id|ascii_downcase|test(if $kind == "mcp" then "^plugin:gbrain[^:]*:" else "^gbrain[^@]*(@|$)" end) then
    if $has_gbrain then "the gbrain MCP server is the one client; with the plugin off, tool names match across harnesses"
    else "keep until the gbrain MCP server works here: install.sh registers it, and it must not be disabled" end
  elif $id|ascii_downcase|test(if $kind == "mcp" then "^plugin:superpowers:" else "^superpowers(@|$)" end) then
    "its brainstorming, subagent-driven-development and review skills overlap orch-grill, delegate_task and orch-review"
  else null end;
