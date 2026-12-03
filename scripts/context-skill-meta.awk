NR == 1 { front = /^---[[:space:]]*$/; next }
!front { exit }
/^---[[:space:]]*$/ { exit }
/^[^[:space:]]/ { description = 0 }
/^name:[[:space:]]*/ {
  name = $0
  sub(/^name:[[:space:]]*/, "", name)
  sub(/[[:space:]]+$/, "", name)
  if (name ~ /^".*"$/ || name ~ /^'.*'$/) name = substr(name, 2, length(name)-2)
}
/^description:[[:space:]]*/ {
  description = 1
  line = $0
  sub(/^description:[[:space:]]*/, "", line)
  if (line !~ /^[|>][-+]?$/) chars += length(line)
  next
}
description && /^[[:space:]]+/ {
  line = $0
  sub(/^[[:space:]]+/, "", line)
  chars += 1 + length(line)
}
END { if (name != "") print name "\t" (length(name) + 2 + chars) }
