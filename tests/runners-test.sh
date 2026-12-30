#!/usr/bin/env bash
# Self-contained tests for scripts/orch-runners, with a fake gh. Usage: bash tests/runners-test.sh
set -u
KIT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '     got: %s\n' "$2"; }

mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'FAKE'
#!/usr/bin/env bash
# Each answer is a file named after the call; no file means the call fails.
echo "$*" >> "$FAKE/calls"
case "$*" in
  "repo view --json "*) f=repo ;;
  "api --paginate orgs/acme/installations?per_page=100") f=installations ;;
  "api --paginate repos/acme/app/actions/variables?per_page=30") f=variables ;;
  "api --paginate repos/acme/app/actions/organization-variables?per_page=30") f=org-variables ;;
  *) echo "unexpected: $*" >> "$FAKE/unexpected"; exit 1 ;;
esac
[ -f "$FAKE/$f" ] || { echo '{"message":"Not Found"}'; exit 1; }
cat "$FAKE/$f"
FAKE
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH" FAKE="$T/fake"
mkdir -p "$FAKE" "$T/repo/.github/workflows"; git init -q "$T/repo"; cd "$T/repo" || exit 1

vis() { printf '{"nameWithOwner":"acme/app","owner":{"login":"acme"},"visibility":"%s"}' "$1" > "$FAKE/repo"; }
app() { printf '{"total_count":2,"installations":[{"app_slug":"other","repository_selection":"all","suspended_at":null},%s]}' "$1" > "$FAKE/installations"; }
BS='{"app_slug":"blacksmith-sh","repository_selection":"all","suspended_at":null}'
NO='{"app_slug":"another","repository_selection":"all","suspended_at":null}'
wf() { rm -f .github/workflows/*; cat > .github/workflows/ci.yml; }
run() { OUT="$("$KIT/scripts/orch-runners")"; RC=$?; }
# is <name> <jq condition>: the last run gave one JSON object that meets it
is() { if [ "$RC" = 0 ] && [ "$(jq -s length <<< "$OUT" 2>/dev/null)" = 1 ] && jq -e "$2" <<< "$OUT" >/dev/null 2>&1; then ok "$1"; else bad "$1" "rc=$RC $OUT"; fi; }
# finds <name> <mismatches as line:runner …> <unresolved as line:runner …>, each separated by ";"
finds() {
  run; local got; got="$(jq -r '[.mismatches, .unresolved | [.[] | "\(.line):\(.runner)"] | join(";")] | join(" / ")' <<< "$OUT" 2>/dev/null)"
  [ "$RC" = 0 ] && [ "$got" = "$2 / $3" ] && ok "$1" || bad "$1" "$got"
}

# --- the rule -------------------------------------------------------------------
simple() { wf <<< $'name: CI\non: push\njobs:\n  test:\n    runs-on: '"$1"$'\n    steps:\n      - run: echo hi'; }
vis PRIVATE; app "$BS"; simple ubuntu-latest; run
is "private on a GitHub runner is flagged" '. == {visibility:"private",owner:"acme",blacksmithInstalled:true,
  mismatches:[{file:".github/workflows/ci.yml",line:5,runner:"ubuntu-latest",expected:"blacksmith"}],unresolved:[]}'
simple blacksmith-2vcpu-ubuntu-2404; run; is "private on Blacksmith is fine" '.mismatches == [] and .unresolved == []'
vis PUBLIC; run; is "public on Blacksmith is flagged" '.visibility == "public" and (.mismatches | map([.runner, .expected])) == [["blacksmith-2vcpu-ubuntu-2404","github-hosted"]]'
simple ubuntu-latest; run; is "public on a GitHub runner is fine" '.mismatches == [] and .unresolved == []'
vis INTERNAL; run; is "internal counts as private" '.visibility == "internal" and .mismatches[0].expected == "blacksmith"'

# --- is the app installed? --------------------------------------------------------
NOTHING='(.mismatches | map([.runner, .expected])) == [["ubuntu-latest",null]]'
vis PRIVATE; app "$NO"; run; is "app not installed: flagged, nothing proposed" ".blacksmithInstalled == false and $NOTHING"
app "${BS/-sh/-helper}"; run; is "another app with a similar name isn't Blacksmith" ".blacksmithInstalled == false and $NOTHING"
rm "$FAKE/installations"; run; is "app state unreadable: unknown, nothing proposed" ".blacksmithInstalled == \"unknown\" and $NOTHING"
app "${BS/all/selected}"; run; is "app limited to selected repos: unknown" ".blacksmithInstalled == \"unknown\" and $NOTHING"
app "${BS/null/\"2026-01-01T00:00:00Z\"}"; run; is "suspended app counts as not installed" ".blacksmithInstalled == false and $NOTHING"
printf '{"total_count":9,"installations":[%s]}' "$NO" > "$FAKE/installations"; run; is "incomplete list: unknown" ".blacksmithInstalled == \"unknown\" and $NOTHING"
printf '{"total_count":2,"installations":[%s]}{"total_count":2,"installations":[%s]}' "$NO" "$BS" > "$FAKE/installations"; run; is "app found on a later page" '.blacksmithInstalled == true'
echo 'oops' > "$FAKE/installations"; run; is "garbage: unknown" ".blacksmithInstalled == \"unknown\" and $NOTHING"
vis PUBLIC; rm "$FAKE/installations"; simple blacksmith; run; is "a public repo can move to GitHub's runners without the app" '.mismatches[0].expected == "github-hosted"'

# --- every way to write runs-on -----------------------------------------------------
vis PRIVATE; app "$BS"
wf <<'Y'
name: "runs-on: not this"   # runs-on: ubuntu-latest
on:
  push: { branches: [main] }
jobs:
  quoted:
    runs-on: "ubuntu-latest"   # comment
  single:
    'runs-on': 'ubuntu-22.04'
  # runs-on: ubuntu-20.04
  list:
    runs-on: [ubuntu-24.04]
  block-list:
    runs-on:
    - macos-14
  labels:
    runs-on:
      labels: windows-latest
  inline: { runs-on: ubuntu-slim, steps: [{ run: "true" }] }
  "odd name": {
    runs-on: Ubuntu-Latest,
    steps: [] }
  script:
    runs-on: blacksmith-4vcpu-ubuntu-2404
    steps:
      - run: |
          cat <<X
          [ never closed
          runs-on: ubuntu-latest

          jobs:
            runs-on: ubuntu-latest
          X
      - name: next
        run: >-
          echo runs-on: ubuntu-latest
      - run: if [ "$a" = "[" ]; then echo '{'; fi
      - run: test [ x
  after:
    runs-on: ubuntu-latest
Y
finds "quotes, comments, lists, labels, inline maps and block text" "6:ubuntu-latest;8:ubuntu-22.04;11:ubuntu-24.04;14:macos-14;17:windows-latest;18:ubuntu-slim;19:Ubuntu-Latest;39:ubuntu-latest" ""
wf <<'Y'
jobs:
  a:
    runs-on: [self-hosted, linux]
  b:
    runs-on: big-runner
  c:
    runs-on:
      group: large
  d:
    runs-on: [self-hosted, blacksmith-2vcpu-ubuntu-2404]
  e:
    runs-on: ${{ inputs.runner }}
  f:
    runs-on: ${{ github.event_name == 'push' && 'blacksmith' || 'ubuntu-latest' }}
  g:
    runs-on: blacksmith-${{ matrix.cpu }}vcpu-ubuntu-2404
  h:
    runs-on:
  i:
    uses: acme/shared/.github/workflows/build.yml@v1
  j:
    uses: ./.github/workflows/other.yml
Y
finds "names of neither kind are unresolved" "" "3:self-hosted, linux;5:big-runner;8:group: large;12:\${{ inputs.runner }};14:\${{ github.event_name == 'push' && 'blacksmith' || 'ubuntu-latest' }};18:runs-on;20:acme/shared/.github/workflows/build.yml@v1"
printf 'jobs:\r\n  a:\r\n    runs-on: &r ubuntu-latest\r\n  b:\r\n    runs-on: *r\r\n  c:\r\n    runs-on: *gone\r\n' | wf
finds "Windows line ends and anchors" "3:ubuntu-latest;5:ubuntu-latest" "7:*gone"
wf <<< $'jobs:\n  a: { runs-on: ubuntu-latest'
finds "a line that can't be read isn't dropped" "" "2:a: { runs-on: ubuntu-latest"
wf <<< $'jobs:\n  a:\n    runs-on: ubuntu-latest'; printf 'jobs:\n  b:\n    runs-on: ubuntu-22.04\n' > .github/workflows/b.yaml
run; is ".yaml files are read too" '(.mismatches | map(.file)) == [".github/workflows/b.yaml",".github/workflows/ci.yml"]'

# --- matrix -------------------------------------------------------------------------
wf <<'Y'
jobs:
  flow:
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest, blacksmith-2vcpu-ubuntu-2404,
             custom]
        include:
          - os: windows-2022
            x: 1
          - x: 2
            os: macos-15
  block:
    strategy:
      matrix:
        target:
          - name: linux
            runner: ubuntu-24.04
          - { name: mac, runner: macos-14 }
        os:
          - ubuntu-20.04
    runs-on: ${{matrix.target.runner}}
  other:
    runs-on: ${{ matrix.os }}
  dynamic:
    strategy:
      matrix: ${{ fromJSON(needs.x.outputs.m) }}
    runs-on: ${{ matrix.os }}
  half:
    strategy:
      matrix:
        os: [ubuntu-22.04]
        include: ${{ fromJSON(needs.x.outputs.m) }}
    runs-on: ${{ matrix.os }}
Y
finds "matrix values, by job, at the line that names them" "6:ubuntu-latest;9:windows-2022;12:macos-15;18:ubuntu-24.04;19:macos-14;32:ubuntu-22.04" \
  "6:custom;24:\${{ matrix.os }};28:\${{ matrix.os }};34:\${{ matrix.os }}"

wf <<'Y'
jobs:
  some-excluded:
    strategy:
      matrix:
        os: [ubuntu-latest, blacksmith-2vcpu-ubuntu-2404]
        node: [18, 20]
        exclude:
          - os: ubuntu-latest
    runs-on: ${{ matrix.os }}
  other-key:
    strategy:
      matrix:
        os: [ubuntu-22.04]
        node: [18, 20]
        exclude: [{ node: 18, x: 1 }]
    runs-on: ${{ matrix.os }}
  computed:
    strategy:
      matrix:
        os: [ubuntu-24.04]
        exclude: ${{ fromJSON(needs.x.outputs.m) }}
    runs-on: ${{ matrix.os }}
Y
finds "a matrix that excludes runners is unresolved" "13:ubuntu-22.04" "9:\${{ matrix.os }};22:\${{ matrix.os }}"

# --- variables ------------------------------------------------------------------------
wf <<'Y'
jobs:
  a:
    runs-on: ${{ vars.RUNNER }}
  b:
    runs-on: ${{ vars.SHARED }}
  c:
    runs-on: ${{ vars.UNSET || 'ubuntu-22.04' }}
  d:
    runs-on: ${{ vars.UNSET }}
  e:
    strategy: { matrix: { os: ["${{ vars.RUNNER }}"] } }
    runs-on: ${{ matrix.os }}
Y
echo '{"total_count":1,"variables":[{"name":"RUNNER","value":"ubuntu-latest"}]}' > "$FAKE/variables"
echo '{"total_count":2,"variables":[{"name":"RUNNER","value":"blacksmith-x"},{"name":"SHARED","value":"macos-14"}]}' > "$FAKE/org-variables"
finds "variables, the repo's own first" "3:ubuntu-latest;5:macos-14;7:ubuntu-22.04;11:ubuntu-latest" "9:\${{ vars.UNSET }}"
rm "$FAKE/org-variables"
finds "organisation variables unreadable: what depends on them is unresolved" "3:ubuntu-latest;11:ubuntu-latest" \
  "5:\${{ vars.SHARED }};7:\${{ vars.UNSET || 'ubuntu-22.04' }};9:\${{ vars.UNSET }}"
rm "$FAKE/variables"
run; is "no variables readable: all unresolved" '.mismatches == [] and (.unresolved | length) == 5'

# --- nothing to read, and errors --------------------------------------------------------
: > "$FAKE/calls"; simple ubuntu-latest; run
! grep -q variables "$FAKE/calls" && ok "variables are only read when a runner uses one" || bad "variables are only read when a runner uses one" "$(cat "$FAKE/calls")"
rm -r .github; run; is "no workflows: nothing to report" '.mismatches == [] and .unresolved == [] and .visibility == "private"'
err() { [ "$RC" = 1 ] && jq -e '.error | length > 0' <<< "$OUT" >/dev/null 2>&1 && ok "$1" || bad "$1" "rc=$RC $OUT"; }
rm "$FAKE/repo"; run; err "visibility unreadable is an error"
vis SECRET; run; err "an unknown visibility is an error"
vis PRIVATE; OUT="$("$KIT/scripts/orch-runners" --fix)"; RC=$?; err "it takes no arguments"
mkdir "$T/plain"; OUT="$(cd "$T/plain" && "$KIT/scripts/orch-runners")"; RC=$?; err "outside a repo is an error"

[ ! -e "$FAKE/unexpected" ] && ok "only the four expected reads reach GitHub" || bad "only the four expected reads reach GitHub" "$(cat "$FAKE/unexpected")"
[ -z "$(git -C "$T/repo" status --porcelain)" ] && ok "the checkout is unchanged" || bad "the checkout is unchanged" "$(git -C "$T/repo" status --porcelain)"

echo "---"; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
