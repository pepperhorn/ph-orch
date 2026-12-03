def valid_id: type == "string" and length > 0 and (test("[[:cntrl:]]")|not);
def mcp_prefix: gsub("[^A-Za-z0-9_-]"; "_");
def protected($kind;$id;$repo):
  if $kind == "mcp" then
    ($repo|index($id)) != null or ($id|ascii_downcase|test("^(t3[-_]code|gbrain|tokeneconomizer)([-_:].*)?$|^plugin:(gbrain[^:]*|tokeneconomizer):"))
  elif $kind == "plugins" then
    $id|ascii_downcase|test("^(gbrain[^@]*|t3[-_]code|tokeneconomizer)(@|$)")
  else $id|test("^orch-|^handoff$|^(gbrain[^:]*|tokeneconomizer):")
  end;
