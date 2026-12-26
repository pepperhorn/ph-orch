---
name: orch-init
description: Scaffold or upgrade a project for ph-orch multi-agent orchestration. Sets up AGENTS.md, CLAUDE.md, the docs tree, WIP ledger, handoff templates, and T3 routing. Use on "set up orchestration", "orch init", "/orch-init", "$orch-init", or when starting a new or existing project with this workflow.
---

# orch-init

Works the same whether Claude or Codex runs it. "Ask the user" means AskUserQuestion in Claude, or a plain question in Codex.

**Kit root**: run `S=$(readlink -f ~/.claude/skills/orch-init/SKILL.md 2>/dev/null || readlink -f ~/.codex/skills/orch-init/SKILL.md); KIT=$(dirname "$(dirname "$(dirname "$S")")")`. That's three levels up from SKILL.md. Templates are in `$KIT/template/`.

**Project config**: `.ph-orch.json` at the repo root holds every placeholder value. It's the source of truth on upgrade, so local customisation lives there and never inside the managed blocks.

**Upgrades run without a question.** If `.ph-orch.json` exists and its `kitVersion` is older than `$KIT/VERSION`, don't ask whether to upgrade: check that `git status --porcelain` is empty, run `git pull --ff-only` (another machine may have done it already), do it, commit, and say so in one line. With uncommitted changes, don't start: tell the user which files, because the upgrade is committed without asking and must not pick them up. Ask only about a setting you can't work out, and for the steps marked **with the user's OK**. Batch those questions at the end, after the commit. If one is declined, skip it and carry on.

## 1. Inspect the target (the current project root)

```bash
git rev-parse --show-toplevel; git branch --show-current; git status --short | head
cat .ph-orch.json 2>/dev/null           # present → this is an UPGRADE
ls; ls docs doc documentation 2>/dev/null; ls docs/*/ 2>/dev/null
grep -n 'ph-orch:begin' AGENTS.md CLAUDE.md GEMINI.md 2>/dev/null
ls .github/workflows 2>/dev/null; gh pr checks "$(gh pr list --state merged --limit 1 --json number -q '.[0].number')" 2>/dev/null   # for REQUIRED_CHECKS, with the next two
gh api 'repos/{owner}/{repo}/commits/HEAD/check-runs' --jq '.check_runs[].name' 2>/dev/null   # push-only checks report on the main branch
gh api 'repos/{owner}/{repo}/commits/HEAD/status' --jq '.statuses[].context' 2>/dev/null      # external ones
cat package.json 2>/dev/null | head -40   # or pyproject/Cargo/go.mod etc.
```

If `.ph-orch.json` exists, load the values from it and only ask about keys that are new in the kit. Otherwise work the values out below, inferring each from the repo and asking only for the ones you can't infer (one batch of at most 4 questions):

| Key / placeholder | Default / how to infer |
|---|---|
| `DOCS` | `docs` (keep an existing docs dir if the project has one) |
| `DECISIONS` | `DOCS/decisions`, but reuse an existing ADR dir such as `docs/adr` |
| `LEDGER` | `DOCS/wip/LEDGER.md`. It must be inside `DOCS`, or `orch-ledger` refuses every call |
| `DECISIONS_REL`, `LEDGER_REL` | the same paths relative to `DOCS` (used in docs/README.md) |
| `MAIN_BRANCH` | the current default branch |
| `LEAD_HARNESS` | `any` (default), `claude`, or `codex`. Don't infer it. Only the lead harness gets sweep nudges and Stop blocks |
| `VERIFY_CMD` | from scripts, e.g. `npm run lint && npm test && npm run build`. Use `TODO: set verify command` if there are none, and tell the user that merging stays off until a working command replaces it: `orch-merge` refuses a TODO even with `--verify` |
| `REQUIRED_CHECKS` | JSON array of the check names a PR into the main branch must pass, as `gh pr checks` shows them. The user confirms it (step 3). Not a placeholder; `orch-merge` reads it |
| `WORKTREE_SETUP` | e.g. `npm ci && cp "$(git worktree list \| head -1 \| cut -d' ' -f1)/.env" .env`. `orch-merge` runs it, so it must be a working shell command. Notes (how secrets get in, what T3 project setup covers) go after a `#`. `""` if nothing is needed |
| `PORT_BASE` | `5200` |
| `REMOTE` | `origin`. Check `git remote -v` and `gh repo view`. If there's no remote, ask whether to `gh repo create --private` |
| `MERGE` | `squash` (or `merge` / `rebase`) |
| `GBRAIN_PROJECT` | the GBrain page or slug for this project, e.g. the repo name. Search GBrain first if it's available |
| `AUTO_MERGE` | `small`: the lead merges approved, green, small PRs without asking (LEAD.md §Autonomy). `off`: always ask |
| `AUTO_MERGE_MAX_LINES` | `50` (changed lines, additions + deletions) |
| `SWEEP_PRS` | `true`: `lead-stop` and `orch-sweep` treat open PRs that aren't in the ledger as work for the lead |
| `SCAN_DAYS` | `7`: how often `orch-sweep` runs its read-only health scan for suggestions (`0` turns it off) |
| `STOP_MAX_BLOCKS` | `3`: `lead-stop` lets the turn end after this many identical blocks in a row |
| `SWARM_MAX` | `4`: max running implementers of a swarm. Reviewers don't count |
| `LEAD_PATHS` | optional JSON array of extra globs the lead may edit and commit, e.g. `["scripts/release-notes.md"]`. Not a placeholder; the hooks read it |

The new keys have defaults, so don't ask about them unless the user wants to change them. Show them in the summary.

## 2. Routing

On upgrade, validate and add the missing routes. Keep saved routes unless the user asks to change them or accepts the offer in "Older projects". Call `orchestrator_capabilities` (T3 MCP) and offer only instances with `canRunChildTask: true`. The table is rendered into **LEAD.md**:

| Keys | `_PROVIDER` | `_MODEL` | `_OPTIONS` |
|---|---|---|---|
| `SPEC_*` | the user's Claude instance | `latest:opus` | `{"effort":"high"}` |
| `IMPL_*` | `codex` | `latest:sol` | `{"reasoningEffort":"high"}` |
| `ALT_*` | the user's Claude instance (the authenticated `claudeAgent*` one the user works in) | `latest:sonnet` | `{"effort":"high"}` |
| `UI_*` | the user's Claude instance | `latest:opus` | `{"effort":"high"}` |
| `UI_ALT_*` | `codex` | `latest:astra` | `{"reasoningEffort":"high"}` |
| `ARCH_*` | `codex` | `latest:astra` | `{"reasoningEffort":"xhigh"}` |
| `ARCH_ALT_*` | the user's Claude instance | `latest:opus` | `{"effort":"high"}` |
| `PERF_*` | `codex` | `latest:astra` | `{"reasoningEffort":"high"}` |
| `REVIEW_*` (default for OpenAI work) | the user's Claude instance | `latest:sonnet` | `{"effort":"high"}` |
| `ALT_REVIEW_*` (default for Anthropic work) | `codex` | `latest:sol` | `{"reasoningEffort":"high"}` |
| `EXTRA_REVIEW_*` (optional) | `""` | `""` | `{}` |

Each row has `_PROVIDER`, `_MODEL`, and `_OPTIONS` (inline JSON). Before writing, verify each proposed non-empty row in `orchestrator_capabilities`. Check pinned IDs. For `latest:<family>`, search that instance for the family and pick its highest numeric version, e.g. `gpt-6.3-astra` over `gpt-6.2-astra`. Check that the model accepts every option value. If a required default fails to resolve, ask the user to choose a matching available route. Show the proposed table and let the user change it.

Offer `latest:fable` for UI where it resolves. For long perf runs, offer `persistent` on `gpt-6.3-astra` if available. Keep `high` as the default. A Google instance running Neon can take `PERF_*` once subscribed. An authenticated DeepSeek instance (e.g. `claudeAgent_deepseek` with DeepSeek Flash) can take `EXTRA_REVIEW_*` once it resolves in the catalog. Skip the extra route when unavailable. It is the second plan-review seat, the cheap route for `light` reviews, and the outside opinion on a deadlock.

**Costly review routes.** If `REVIEW_*`, `ALT_REVIEW_*` or `EXTRA_REVIEW_*` resolves to a tier above the kit default (Opus or Fable instead of Sonnet, Astra instead of Sol), say so once: every PR pays for it in each round, and `high` tier reviews already go to `arch`. Keep the user's choice, and record it as `"REVIEW_COST_NOTED": {"<route key>": "<model>"}` so the same choice isn't raised again.

## 3. Write files

1. **Settings.** Write or update `.ph-orch.json`: every key from step 1 and every route from step 2. On upgrade keep existing keys, `context` included, and add what's missing. Leave `kitVersion` alone, because the script below sets it to the value in `$KIT/VERSION` (v13).
   - **`REQUIRED_CHECKS`**: keep an existing value. If the key is missing, write `null` and settle it with the user, on an upgrade in the batch at the end. List every check you found, whether it runs on PRs, only on pushes, or outside GitHub Actions, and have the user confirm the list, without the ones skipped by design. Write `[]` only once the user confirms that the repo has no CI of any kind (PR, push-only or external). Local verify is then the only gate. Finding no PR workflow doesn't show that, and with `[]` `orch-merge` never waits for a check that has yet to report. Commit and push the confirmed value.
     Until then (`null` or no key) `orch-merge` wants at least one check reported and all of them passed, skipped ones included. A repo without CI gets `checks-missing` on every merge into main.
   - **`WORKTREE_SETUP`**: read the value, don't just parse it. If any part is a note and not a command, move the note after a `#`. Prose can pass a shell syntax check and still fail when it runs.
2. **Render**:
   ```bash
   bash "$KIT/skills/orch-init/upgrade.sh"
   ```
   It writes the managed blocks (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `<DOCS>/LEAD.md`), keeping everything outside them, and creates missing files. It also updates files that still match an earlier kit version, adds the `Autonomy` column to an existing ledger (`gated` for its Active rows, nothing else changed), sets `kitVersion`, and lowers `SWARM_MAX` from the old default of 8 to 4. It asks nothing and prints one JSON object:
   - `refused`: nothing was written. Fix each entry in `needs` and run it again. It refuses uncommitted changes to any file but `.ph-orch.json`, untracked or ignored files where it would write, linked files, and paths outside the repo. Those may be the user's work, so ask before you commit, move or replace them, or change an ignore rule. For a `LEDGER` outside `DOCS`, agree the new place with the user and move it in this order. `lead-guard` allows the old path only while `LEDGER` still names it, so **push the move before you change `LEDGER`**: create the new folder, `git mv` the ledger and any `LEDGER-archive.md` beside it, commit only that, push, then update `LEDGER` and `LEDGER_REL` and run the script again.
   - `error`: files may have been written, so inspect `git status` and `git diff` before you retry. Everything it replaces was committed before. Restore each file whose diff is only the kit's with `git restore -- <file>`, and delete the kit files that are new. Ask about any other change. Restore `.ph-orch.json` only if you then redo the settings. Fix the cause and run it again.
   - `done`: `written` is what to commit. The script stages nothing, so step 5 does that. Handle `customised` in step 3.
3. **With the user's OK**, after the commit in step 5:
   - **`customised`** files differ from every kit version. Render the current templates with `bash "$KIT/skills/orch-init/upgrade.sh" --render <new folder outside the project>`, show the user the `diff` for each, and merge the kit's changes into their version. Skip a file whose diff shows only their own edits. Implementers and reviewers need the `Assumed:`, `Self-check:`, `RESULT` and `REVIEW` parts, so recommend those.
   - **Archive**: offer `orch-ledger archive`, which moves Done rows and Log lines older than 30 days to `LEDGER-archive.md` and pushes its own commit. Everything else must be committed and pushed first.
4. `.gitignore`: make sure worktree folders the project might create (e.g. `.worktrees/`) are ignored, without duplicating lines.
5. **Remote**: `gh auth status` must pass. If `REMOTE` uses SSH and `git ls-remote` fails, offer to run `gh auth setup-git` and switch the remote to HTTPS. Recommend GitHub's "Automatically delete head branches" setting (Settings → General): the kit can't delete the remote branch of a squash-merged PR it didn't merge.

**What v13 changes for a project**, for your one line to the user:
- Lead-only rules moved from `AGENTS.md` to `<DOCS>/LEAD.md`.
- Items have an autonomy level, in a new ledger column. An existing spec without an `Autonomy` field is `gated`.
- `<DOCS>/PRODUCT.md` is new and empty. Offer a vision grill (`orch-grill`, `deep`) to fill it. The lead writes the result.

### Older projects
Only when the project still has the old shape, and with the user's OK:
- **No `Waiting on` column (v2 ledger).** The script refuses until it exists, so ask before you run it. If the user declines, the project stays on its old kit version. Add it right after `Status` (header, separator, and a cell in every row). Fill each Active row: `child <clientRequestId>` or `review <clientRequestId>` if a task is in flight, `ci` if you're watching checks, `human: <why>` if it waits on them, otherwise `lead: <next action>`. Add the `Waiting on` and `Type` legend lines from the template under the Status line. If there's no `## Suggestions` section, add it (with `Last health scan: never`) above `## Log`. Commit it, then run the script.
- **Pinned models (before v6).** For each `_MODEL` that is a pinned id, propose the matching sentinel (`gpt-*-sol` → `latest:sol`, `claude-sonnet-*` → `latest:sonnet`, `claude-opus-*` → `latest:opus`). Keep any pin the user wants, and leave ids with no obvious family alone.
- **A spec author named in a repo-local rule (before v12).** Propose that route as `SPEC_*` and offer to remove the duplicated rule text.

## 4. Offer project context pruning

If `.ph-orch.json` has no `context` key, offer to run `orch-context`. On an upgrade to v13, offer it even if there is one: it now recommends turning off the superpowers and gbrain plugins in ph-orch repos and says why. The `gbrain` MCP server stays. If accepted, follow [orch-context](../orch-context/SKILL.md) through inventory, user selection and apply. Ask for the selection before writing any profile or settings. On a new setup, commit those files right after the setup commit below. If declined, leave settings alone.

## 5. Verify and commit

```bash
grep -nE '\{\{[A-Z_]+\}\}' AGENTS.md CLAUDE.md GEMINI.md "$DOCS"/*.md "$DOCS"/*/_TEMPLATE.md "$DECISIONS"/_TEMPLATE.md   # must print nothing
grep -c '^<!-- ph-orch:begin' AGENTS.md CLAUDE.md GEMINI.md "$DOCS"/LEAD.md   # each must be 1
```

The script commits nothing, so check before you do:
1. Run `git status --short`.
2. Stage exactly the paths in `written`, new files included, by path.
3. Read `git diff --cached` in full. That is what gets committed, and it shows new files too, which a plain `git diff` doesn't. Stop and ask the user if anything is staged that isn't in `written`, or if there is an edit in it that you can't explain.
4. Commit on the main branch and push.

Anything else you changed yourself (a `.gitignore` line, the files from step 4) goes in a second commit, checked the same way. AGENTS.md §4 allows this project setup commit straight to main.
- **Upgrade**: commit without asking (`chore: upgrade ph-orch to v13`).
- **New setup**: show `git status` and a short summary, and commit once the user agrees (`chore: set up ph-orch agent orchestration`).

Worktrees are created from commits, so implementers won't see any of this until it's committed.

If GBrain is available, create or update the project page (`GBRAIN_PROJECT`) with a link to `AGENTS.md`, the docs, and the ledger.

## 6. Tell the user

After an upgrade: one line on what changed, then the questions you batched. After a new setup:

- Where the docs, ADRs, and ledger are
- That "hand over" or "handoff to" now produces a handoff doc
- The routing table
- The lead harness (`LEAD_HARNESS`)
- The plan review gate for high-risk or swarm plans, followed by PR review and merge. Only the lead reads and writes GBrain; a spec author may search it
- How to start: describe a feature → it is grilled and specced with you (`orch-grill`, `orch-spec`, inline or in a spec session on the `spec` route) → the lead plans it → `orch-dispatch NNNN`. `orch-grill` alone pressure-tests an idea
- `orch-swarm NNNN` for large plans with parallel tasks: at most 4 running implementers, shards merge into an integration branch, and one final PR goes to main. Only with the user's OK, unless they set the item's autonomy to `e2e`
- The lead keeps a Suggestions table (next steps, improvements, efficiencies, stack) with evidence, runs a health scan every `SCAN_DAYS`, and ends reports with up to 3 next steps. Suggestions wait for your OK unless they're quick-lane fixes
- Small fixes go through the quick lane, and `orch-sweep` picks up outstanding ledger rows, untracked PRs, and small issues
- The hooks: run `$KIT/install.sh` once per machine (it's idempotent) to get the scripts (`orch-ledger`, `orch-merge`, `orch-cleanup`), `lead-guard`, `lead-post`, `lead-stop`, and the SessionStart summary in Claude and Codex. Gemini gets the skills and no hooks. Codex asks you to trust new hooks. Opt out per repo with `.git/ph-orch-noguard`, or per session with `PH_ORCH_GUARD=0`
- The autonomy levels (`gated`, `item`, `e2e`), set per item when approving its spec, the tripwires that stop the lead at any level, and the `AUTO_MERGE` limits for `gated` and quick items
