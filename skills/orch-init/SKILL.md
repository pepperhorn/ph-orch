---
name: orch-init
description: Scaffold or upgrade a project for ph-orch multi-agent orchestration. Sets up AGENTS.md, CLAUDE.md, the docs tree, WIP ledger, handoff templates, and T3 routing. Use on "set up orchestration", "orch init", "/orch-init", "$orch-init", or when starting a new or existing project with this workflow.
---

# orch-init

Works the same whether Claude or Codex runs it. "Ask the user" means AskUserQuestion in Claude, or a plain question in Codex.

**Kit root**: run `S=$(readlink -f ~/.claude/skills/orch-init/SKILL.md 2>/dev/null || readlink -f ~/.codex/skills/orch-init/SKILL.md); KIT=$(dirname "$(dirname "$(dirname "$S")")")`. That's three levels up from SKILL.md. Templates are in `$KIT/template/`.

**Project config.** Keep settings in `.ph-orch.json` and local rules outside managed blocks.

**Upgrade from a clean checkout.** Check `git status --porcelain`. If dirty, name the files and wait. Run `git pull --ff-only`, recheck the version and record the pre-upgrade commit. If needed, upgrade and commit without a question. Batch consent after the commit (step 5).

## 1. Inspect the target (the current project root)

```bash
git rev-parse --show-toplevel; git branch --show-current; git status --short | head
cat .ph-orch.json 2>/dev/null           # present → this is an UPGRADE
ls; ls docs doc documentation 2>/dev/null; ls docs/*/ 2>/dev/null
grep -n 'ph-orch:begin' AGENTS.md CLAUDE.md GEMINI.md 2>/dev/null
ls .github/workflows 2>/dev/null; gh pr checks "$(gh pr list --state merged --limit 1 --json number -q '.[0].number')" 2>/dev/null   # what reports on a PR's head, for REQUIRED_CHECKS, with the next two
gh api 'repos/{owner}/{repo}/commits/HEAD/check-runs' --jq '.check_runs[].name' 2>/dev/null   # on the main branch: what isn't in the list above may only run after a merge
gh api 'repos/{owner}/{repo}/commits/HEAD/status' --jq '.statuses[].context' 2>/dev/null      # external ones
gh api 'repos/{owner}/{repo}/deployments?per_page=5' --jq '.[] | "\(.created_at) \(.environment) \(.ref)"' 2>/dev/null   # for MERGE_DEPLOYS, with the next one
gh api 'repos/{owner}/{repo}/hooks' --jq '.[].config.url | split("/")[2] | split("@") | last' 2>/dev/null   # hosts only, a webhook URL can hold a token
"$KIT/scripts/orch-runners"   # CI runners, once there are workflows (step 4)
cat package.json 2>/dev/null | head -40   # or pyproject/Cargo/go.mod etc.
```

Use saved values on upgrade. For setup infer these where possible and batch the questions (up to four). Gate settings follow step 3.

| Key / placeholder | Default / how to infer |
|---|---|
| `DOCS` | `docs` (keep an existing docs dir if the project has one) |
| `DECISIONS` | `DOCS/decisions`, but reuse an existing ADR dir such as `docs/adr` |
| `LEDGER` | `DOCS/wip/LEDGER.md`. It must be inside `DOCS`, or `orch-ledger` refuses every call |
| `DECISIONS_REL`, `LEDGER_REL` | the same paths relative to `DOCS` (used in docs/README.md) |
| `MAIN_BRANCH` | the current default branch |
| `LEAD_HARNESS` | `any` (default), `claude`, or `codex`. Don't infer it. Only the lead harness gets sweep nudges and Stop blocks |
| `VERIFY_CMD` | from scripts, e.g. `pnpm lint && pnpm test && pnpm build`. Use `TODO: set verify command` if there are none, and tell the user that merging stays off until a working command replaces it: `orch-merge` refuses a TODO even with `--verify` |
| `REQUIRED_CHECKS` | JSON array of the check names a PR into the main branch must pass, as `gh pr checks` shows them. The user confirms it (step 3). Not a placeholder; `orch-merge` reads it |
| `WORKTREE_SETUP` | e.g. `pnpm install --frozen-lockfile && cp "$(git worktree list \| head -1 \| cut -d' ' -f1)/.env" .env`. `orch-merge` runs it, so it must be a working shell command. Notes (how secrets get in, what T3 project setup covers) go after a `#`. `""` if nothing is needed |
| `PORT_BASE` | `5200` |
| `REMOTE` | `origin`. Check `git remote -v` and `gh repo view`. If there's no remote, ask whether to `gh repo create --private` |
| `MERGE` | `squash` (or `merge` / `rebase`) |
| `GBRAIN_PROJECT` | the GBrain page or slug for this project, e.g. the repo name. Search GBrain first if it's available |
| `AUTO_MERGE` | New setup only: propose `small`. What the lead may merge without asking once `AUTO_MERGE_STAGE` moves up: `off` nothing, `small` PRs up to `AUTO_MERGE_MAX_LINES`, `policy` everything in LEAD.md §Merge policy |
| `AUTO_MERGE_MAX_LINES` | `50`, for `small`. The gate caps it at 250 |
| `MERGE_DEPLOYS` | Does a merge into the main branch deploy by itself? `no`, `yes` or `unknown`. The user answers (step 3) |
| `VERIFY_CONFIRMED` | The exact `VERIFY_CMD` that the user confirmed runs real tests. The user answers (step 3) |
| `PROTECTED_PATHS` | JSON array of extra globs whose merges always go to the user, on top of the gate's defaults. The user answers (step 3) |
| `SWEEP_PRS` | `true`: `lead-stop` and `orch-sweep` treat open PRs that aren't in the ledger as work for the lead |
| `SCAN_DAYS` | `7`: how often `orch-sweep` runs its read-only health scan for suggestions (`0` turns it off) |
| `STOP_MAX_BLOCKS` | `3`: `lead-stop` lets the turn end after this many identical blocks in a row |
| `SWARM_MAX` | `4`: max running implementers of a swarm. Reviewers don't count |
| `LEAD_PATHS` | optional JSON array of extra globs the lead may edit and commit, e.g. `["scripts/release-notes.md"]`. Not a placeholder; the hooks read it |

Ask about `MERGE_DEPLOYS`, `VERIFY_CONFIRMED`, `PROTECTED_PATHS` and an unsettled `REQUIRED_CHECKS`. The other keys with a default need no question: show them in the summary.

## 2. Routing

At setup use the startup questions in `$KIT/template/docs/LEAD.md` §Routing. Show recipients and review consequences before saving confirmed changes at setup, migration or route changes. Ask once at setup or migration to allow same-vendor seats for mixed high-tier PRs. Recommend yes and save `MIXED_HIGH_SAME_VENDOR`. Only `true` permits them. Exact-head merge needs human approval.

For `ROLES`, each target has `providerInstanceId`, `model` and an `options` object. Recommend these, checking live capabilities and pins as in LEAD.md.

| Role | Offer |
|---|---|
| `lead`, `architect`, `ui` | Sol high (lead preference), Astra xhigh, Opus high |
| `builder` | Sol high or Sonnet high |
| `simple` | Qwen Max, DeepSeek or off |
| `reviewOpenAI`, `reviewAnthropic` | Sonnet high, Sol high |
| `outside` | DeepSeek |

Use `latest:<family>` or a pin. Codex options use `reasoningEffort`, Claude uses `effort`. Alibaba uses `qwen4-max` or `deepseek-v4-pro-0813` with `{}`. Only `simple` and `outside` may be null or unset. Ask about required gaps. Offer one approved `FALLBACKS` target per role, including `challenge`, `final`, `highOpenAI` (derived from UI) and `highAnthropic` (from architect). Follow LEAD.md's outage and waiver rules. `ROLE_ROWS` is derived.

**Costly reviews.** Flag costlier routine or outside review once. Every round pays for it and high reviews have their own routes. Keep the choice and log route and model in `REVIEW_COST_NOTED`.

**Legacy upgrade.** Keep saved pins and alternate triples. Without `ROLES`, require `_PROVIDER`, `_MODEL` and `_OPTIONS` for `SPEC`, `UI`, `IMPL`, `REVIEW`, `ALT_REVIEW` and `EXTRA_REVIEW`. Accept object or JSON-string options. Empty strings and empty options disable extra review. Ask about named gaps. High seats use eligible `ARCH` and `ARCH_ALT` targets.

After the upgrade commit, offer new routes in the startup batch. Decline or silence keeps saved routes, including unattended. Saved SPEC can supply the architect. Preserve assignments and approved plans.

For upgrades from pre-v15 with no authorship answer, ask separately: “Use an architect for new specs and plans? Until you agree, new planned items wait at `human: routing`. Quick work and existing assignments carry on.” Log the answer. Revisit a decline only at the human's request.

**Stack defaults.** Offer applicable `STACK` keys `js`, `web`, `db` (offer `js` with `web`). Show the guidance in `upgrade.sh` under `stack_lines` before consent. Save selected keys once. Missing or empty selects none. The renderer supplies `STACK_LINES` in AGENTS.md. On upgrade ask after the upgrade commit. Apply defaults to new projects and undecided parts. Setup and upgrades never convert a stack. For another JS package manager, including Bun, propose a separate pnpm migration unless tracked or explicitly excepted. Keep existing commands and lockfiles until migration. Record approved exceptions and reasons under PRODUCT.md constraints.

## 3. Write files

1. **Settings.** Write `.ph-orch.json` using step 1 and confirmed routes from step 2. On upgrade keep existing keys, including `context`. Leave `kitVersion` alone, because the script below sets it to the value in `$KIT/VERSION` (v15).
   - **Gate settings.** `AUTO_MERGE`, `AUTO_MERGE_MAX_LINES`, `AUTO_MERGE_STAGE`, `AUTO_MERGE_RESUMED`, `MERGE_DEPLOYS`, `VERIFY_CONFIRMED`, `PROTECTED_PATHS`, `REQUIRED_CHECKS` and `VERIFY_CMD` decide what the lead may merge without asking (`LEAD.md` §Merge policy).
     - **On an upgrade, change none of them before the upgrade commit.** Leave `AUTO_MERGE` as it is, also when it's missing, which means `off`. Of the missing ones, write only `"REQUIRED_CHECKS": null` and `"AUTO_MERGE_MAX_LINES": "50"`, which mean the same as no key.
     - **Never write `AUTO_MERGE_STAGE` or `AUTO_MERGE_RESUMED`** unless the user tells you to. Don't suggest a higher stage here.
     - **A commit that loosens one needs the user's words** in its message, on a line of its own: `Human: "<their exact words>"`. The first setup commit always does, because it sets `VERIFY_CMD`. Without the line, `lead-guard` refuses the push where it can, and the gate sends every merge to the user until the change is undone. Never make up or paraphrase a quote.
   - **The three gate questions** go with your other questions, on an upgrade in the batch at the end, together with `REQUIRED_CHECKS` if it is `null`. Skip a key that already has a value. Never write one without the user's answer, whatever you found.
     - `MERGE_DEPLOYS`: look first (the deployments and webhooks from step 1, workflows that run on a push to the main branch, Pages, Vercel, Netlify, Coolify), then ask with what you found. Finding nothing doesn't show there is none. Say what a `yes` allows: at stage `full`, low-risk PRs up to 250 lines still merge, and so deploy, without asking. Leave the key out if the user doesn't know: the gate then sends every merge to them.
     - `VERIFY_CONFIRMED`: show `VERIFY_CMD` and ask whether it runs the project's real tests. Without CI, say that it is then the only test before the lead merges without asking, from stage `first` on. On a yes, write exactly the text of `VERIFY_CMD`. On anything else, leave the key out. Don't ask while that is a TODO or runs no tests, and say why. Changing `VERIFY_CMD` later cancels it.
     - `PROTECTED_PATHS`: say what the defaults cover (`LEAD.md` §Merge policy), propose globs for anything here that is as sensitive, and write the ones the user picks. Leave the key out if there are none.
   - **`REQUIRED_CHECKS`**: keep an existing value. If the key is missing, write `null` and settle it with the user, on an upgrade in the batch at the end. List only checks that can report on a PR's head: what `gh pr checks` shows for a PR into the main branch, external ones included, and jobs whose `on:` covers PRs or pushes to any branch. Leave out the ones skipped by design, and have the user confirm the list. Name jobs that only run after a merge separately, such as a push to the main branch or a deploy. Never put one in the list: it can't report before the merge, so every merge would be refused, approved ones too.
     **If post-merge jobs are all there is**, leave `null`, which refuses every merge as well, and ask the user to decide on CI: run those tests on PRs too (your recommendation, as a normal PR), or do without checks on PRs.
     Write `[]` only once the user confirms that the repo has no CI of any kind (PR, push-only or external), or has just decided to do without checks on PRs. Local verify is then the only gate. Finding no PR workflow doesn't show that, and with `[]` `orch-merge` never waits for a check that has yet to report. Commit and push the confirmed value, with the user's words.
     Until then (`null` or no key) `orch-merge` wants at least one check reported and all of them passed, skipped ones included. A repo without CI gets `checks-missing` on every merge into main.
   - **`WORKTREE_SETUP`**: read the value, don't just parse it. If any part is a note and not a command, move the note after a `#`. Prose can pass a shell syntax check and still fail when it runs.
2. **Render**:
   ```bash
   bash "$KIT/skills/orch-init/upgrade.sh"
   ```
   It writes the managed blocks (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `<DOCS>/LEAD.md`), keeping everything outside them, and creates missing files. It also updates files that still match an earlier kit version, adds the `Autonomy` column (`gated` for its Active rows) and the `Cleanup` table to an existing ledger, with nothing else changed, sets `kitVersion`, and lowers `SWARM_MAX` from the old default of 8 to 4. It asks nothing and prints one JSON object:
   - `refused`: nothing was written. Fix each entry in `needs` and run it again. It refuses uncommitted changes to any file but `.ph-orch.json`, untracked or ignored files where it would write, linked files, and paths outside the repo. Those may be the user's work, so ask before you commit, move or replace them, or change an ignore rule. For a `LEDGER` outside `DOCS`, agree the new place with the user and move it in this order. `lead-guard` allows the old path only while `LEDGER` still names it, so **push the move before you change `LEDGER`**: create the new folder, `git mv` the ledger and any `LEDGER-archive.md` beside it, commit only that, push, then update `LEDGER` and `LEDGER_REL` and run the script again.
   - `error`, or no report at all: files may have been written. Fix the cause and **redo the upgrade** (below).
   - `done`. Stage `written` in step 5. Handle `customised` below. Confirm which lines are local when history is incomplete. Restore local `droppedRules` lines verbatim outside their blocks in the upgrade commit and say what moved. For `lines: null`, name the file and say the block could not be compared. `gateSettings` compares to HEAD. `looser` needs the human's words. Upgrades require `same`. If it differs, redo without the gate edit.

   **Redo the upgrade** from the committed files, never from half-written ones: a retry on top leaves what the first run wrote, `.ph-orch.json` included, out of `written` and so out of the commit.
   1. If the tree had changes before you started, or you don't know, stop and ask the user.
   2. Put everything aside. Delete and restore nothing, because someone may have edited a file since:
      ```bash
      git stash push --include-untracked -m "ph-orch interrupted upgrade <date>"
      git stash show --include-untracked --stat
      ```
      If git says there is nothing to save, go on, there is no stash to report. If it can't stash, as in a repo without a commit, stop and ask the user.
   3. Write the settings again (1 above) and run the script from the clean tree.
   4. Tell the user that the stash exists and what is in it. Never drop or pop it yourself.
3. **With the user's OK**, after the commit in step 5:
   - **`customised`** files differ from every kit version. Render the current templates with `bash "$KIT/skills/orch-init/upgrade.sh" --render <new folder outside the project>`, show the user the `diff` for each, and merge the kit's changes into their version. Skip a file whose diff shows only their own edits. Implementers and reviewers need the `Assumed:`, `Self-check:`, `RESULT` and `REVIEW` parts, so recommend those.
   - **Archive**: offer `orch-ledger archive`, which moves Done rows and Log lines older than 30 days to `LEDGER-archive.md` and pushes its own commit. Everything else must be committed and pushed first.
4. `.gitignore`: make sure worktree folders the project might create (e.g. `.worktrees/`) are ignored, without duplicating lines.
5. **Remote**: `gh auth status` must pass. If `REMOTE` uses SSH and `git ls-remote` fails, offer to run `gh auth setup-git` and switch the remote to HTTPS. Recommend GitHub's "Automatically delete head branches" setting (Settings → General): the kit can't delete the remote branch of a squash-merged PR it didn't merge.

**Release notes for the upgrade report.** v15 adds one architect per item, challenges, simple jobs and stack choices. Apply earlier changes when crossing those releases. v14 adds `orch-gate` records, door and risk ratings and the Cleanup table. In `shadow` **every merge now waits for the user, small PRs included, until they move `AUTO_MERGE_STAGE` up**. Add missing `Stands alone` lines to pre-v14 plans so the gate can size them. v13 moves lead rules to LEAD.md, adds ledger Autonomy (missing spec level means `gated`) and creates empty PRODUCT.md. Offer a deep vision grill and write the result.

### Older projects
Only when the project still has the old shape, and with the user's OK:
- **No `Waiting on` column (v2 ledger).** The script refuses until it exists, so ask before you run it. If the user declines, the project stays on its old kit version. Add it right after `Status` (header, separator, and a cell in every row). Fill each Active row: `child <clientRequestId>` or `review <clientRequestId>` if a task is in flight, `ci` if you're watching checks, `human: <why>` if it waits on them, otherwise `lead: <next action>`. Add the `Waiting on` and `Type` legend lines from the template under the Status line. If there's no `## Suggestions` section, add it (with `Last health scan: never`) above `## Log`. Commit it, then run the script.
- **Pinned models (before v6).** For each `_MODEL` that is a pinned id, propose the matching sentinel (`gpt-*-sol` → `latest:sol`, `claude-sonnet-*` → `latest:sonnet`, `claude-opus-*` → `latest:opus`). Keep any pin the user wants, and leave ids with no obvious family alone.
- **A spec author named in a repo-local rule (before v12).** Carry that pin into the architect offer. Preserve saved `SPEC_*` triples and offer to remove duplicate text.

## 4. CI runners and context pruning

**CI runners.** Private repos run CI on Blacksmith, public ones on GitHub's own runners. Report what `orch-runners` printed in step 1, and don't change CI yourself:
- **`mismatches` with an `expected` value**: name each file, line and runner, and propose the fix as a normal PR through the quick lane (`orch-sweep`, "CI runners"), once the setup or upgrade is pushed.
- **`expected` is `null`**: the repo needs Blacksmith, but its app isn't installed for `owner`, or that can't be told. Say so and propose no change, because the jobs would wait forever.
- **`unresolved`, or an `error`**: report it. An error is normal before the repo has a remote.

**Context pruning.** If `.ph-orch.json` has no `context` key, offer to run `orch-context`. On an upgrade from before v13, offer it even if there is one: since v13 it recommends turning off the superpowers and gbrain plugins in ph-orch repos and says why. The `gbrain` MCP server stays. If accepted, follow [orch-context](../orch-context/SKILL.md) through inventory, user selection and apply. Ask for the selection before writing any profile or settings. On a new setup, commit those files right after the setup commit below. If declined, leave settings alone.

## 5. Verify and commit

```bash
grep -nE '\{\{[A-Z_]+\}\}' AGENTS.md CLAUDE.md GEMINI.md "$DOCS"/*.md "$DOCS"/*/_TEMPLATE.md "$DECISIONS"/_TEMPLATE.md   # must print nothing
grep -c '^<!-- ph-orch:begin' AGENTS.md CLAUDE.md GEMINI.md "$DOCS"/LEAD.md   # each must be 1
```

The script commits nothing, so check before you do:
1. Run `git status --short`.
2. Stage paths in `written` by name, plus confirmed config edits even if absent from `written`.
3. Read `git diff --cached` in full. That is what gets committed, and it shows new files too, which a plain `git diff` doesn't. Stop and ask if there is another path staged or an edit you can't explain.
4. Commit on the main branch and push.

Anything else you changed yourself (a `.gitignore` line, the files from step 4) goes in a second commit, checked the same way. AGENTS.md §4 allows this project setup commit straight to main.
- **Upgrade**: commit without asking (`chore: upgrade ph-orch to v15`). It changes no gate setting, so it needs no quote.
- **New setup**: show `git status` and a short summary that names every gate setting with its value, and commit once the user agrees (`chore: set up ph-orch agent orchestration`), with their words:
  ```
  chore: set up ph-orch agent orchestration

  Human: "<their exact words>"
  ```
- **Routing and stack answers.** Render, review and commit config and generated files together. Repeat and expect no writes.
- **Gate answers.** Commit `.ph-orch.json` alone (`chore: confirm the merge gate settings`), with the user's words in the same form. Several answers can share one quote. Push in a separate command, because `lead-guard` refuses a command that commits and pushes together while the settings have changes.

Worktrees are created from commits, so implementers won't see any of this until it's committed.

If GBrain is available, create or update the project page (`GBRAIN_PROJECT`) with a link to `AGENTS.md`, the docs, and the ledger.

## 6. Tell the user

After an upgrade report changes, runner findings and questions. Ask gate questions first, then routing, stack and other offers. On setup show recipients, the lead harness and doc paths.

- `shadow` records gate decisions. Only they raise the stage. `first` permits low-risk PRs up to 250 lines with `MERGE_DEPLOYS: no`. `full` uses `AUTO_MERGE` and permits low-risk deploy merges up to 250 lines.
- Describe a feature to work with one architect through grill, spec and plan. The lead relays and launches the reviews (orch-spec). Use read-only orch-grill to test an idea. Small fixes use the quick lane. For swarms, use `orch-swarm NNNN` with human OK or `e2e`. Up to four implementers land shards into the integration branch before the final PR.
- The lead keeps the ledger, suggestions, GBrain and health scan (`SCAN_DAYS`). A spec author may search GBrain. Suggestions wait for approval outside the quick lane. `orch-sweep` picks up waiting work, untracked PRs and small issues. "Handoff to" writes a handoff.
- Run `$KIT/install.sh` once per machine for hooks and commands including `orch-cleanup`. It is idempotent. Claude and Codex get SessionStart, guard, post and Stop hooks. Codex asks for trust. Gemini gets skills only. Disable hooks for a repo via `.git/ph-orch-noguard` or a session with `PH_ORCH_GUARD=0`.
- The autonomy levels (`gated`, `item`, `e2e`), set per item when approving its spec, the tripwires that stop the lead at any level, and the merge policy, which caps every level
