---
name: orch-init
description: Scaffold or upgrade a project for ph-orch multi-agent orchestration. Sets up AGENTS.md, CLAUDE.md, the docs tree, WIP ledger, handoff templates, and T3 routing. Use on "set up orchestration", "orch init", "/orch-init", "$orch-init", or when starting a new or existing project with this workflow.
---

# orch-init

Works the same whether Claude or Codex runs it. "Ask the user" means AskUserQuestion in Claude, or a plain question in Codex.

**Kit root**: run `S=$(readlink -f ~/.claude/skills/orch-init/SKILL.md 2>/dev/null || readlink -f ~/.codex/skills/orch-init/SKILL.md); KIT=$(dirname "$(dirname "$(dirname "$S")")")`. That's three levels up from SKILL.md. Templates are in `$KIT/template/`.

**Project config**: `.ph-orch.json` at the repo root holds every placeholder value. It's the source of truth on upgrade, so local customisation lives there and never inside the managed blocks.

## 1. Inspect the target (the current project root)

```bash
git rev-parse --show-toplevel; git branch --show-current; git status --short | head
cat .ph-orch.json 2>/dev/null           # present → this is an UPGRADE
ls; ls docs doc documentation 2>/dev/null; ls docs/*/ 2>/dev/null
grep -n 'ph-orch:begin' AGENTS.md CLAUDE.md 2>/dev/null
cat package.json 2>/dev/null | head -40   # or pyproject/Cargo/go.mod etc.
```

If `.ph-orch.json` exists, load the values from it and only ask about keys that are new in the kit. Otherwise work the values out below, inferring each from the repo and asking only for the ones you can't infer (one batch of at most 4 questions):

| Key / placeholder | Default / how to infer |
|---|---|
| `DOCS` | `docs` (keep an existing docs dir if the project has one) |
| `DECISIONS` | `DOCS/decisions`, but reuse an existing ADR dir such as `docs/adr` |
| `LEDGER` | `DOCS/wip/LEDGER.md` |
| `DECISIONS_REL`, `LEDGER_REL` | the same paths relative to `DOCS` (used in docs/README.md) |
| `MAIN_BRANCH` | the current default branch |
| `LEAD_HARNESS` | `any` (default), `claude`, or `codex`. Don't infer it. Only the lead harness gets sweep nudges and Stop blocks |
| `VERIFY_CMD` | from scripts, e.g. `npm run lint && npm test && npm run build`. Use `TODO: set verify command` if there are none |
| `WORKTREE_SETUP` | e.g. `npm ci && cp "$(git worktree list \| head -1 \| cut -d' ' -f1)/.env" .env`. Say how secrets get in, and whether T3 project setup already covers it |
| `PORT_BASE` | `5200` |
| `REMOTE` | `origin`. Check `git remote -v` and `gh repo view`. If there's no remote, ask whether to `gh repo create --private` |
| `MERGE` | `squash` (or `merge` / `rebase`) |
| `GBRAIN_PROJECT` | the GBrain page or slug for this project, e.g. the repo name. Search GBrain first if it's available |
| `AUTO_MERGE` | `small`: the lead merges approved, green, small PRs without asking (AGENTS.md §5a). `off`: always ask |
| `AUTO_MERGE_MAX_LINES` | `50` (changed lines, additions + deletions) |
| `SWEEP_PRS` | `true`: `lead-stop` and `orch-sweep` treat open PRs that aren't in the ledger as work for the lead |
| `SCAN_DAYS` | `7`: how often `orch-sweep` runs its read-only health scan for suggestions (`0` turns it off) |
| `STOP_MAX_BLOCKS` | `3`: `lead-stop` lets the turn end after this many identical blocks in a row |
| `SWARM_MAX` | `8`: max running children for `orch-swarm` |
| `LEAD_PATHS` | optional JSON array of extra globs the lead may edit and commit, e.g. `["scripts/release-notes.md"]`. Not a placeholder; the hooks read it |

The new keys have defaults, so don't ask about them unless the user wants to change them. Show them in the summary.

## 2. Routing

On upgrade, validate and add the missing routes. Keep saved routes unless the user asks to change them or accepts the offer in step 3, 4b. Call `orchestrator_capabilities` (T3 MCP) and offer only instances with `canRunChildTask: true`. Render the table into **AGENTS.md**:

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

Offer `latest:fable` for UI where it resolves. For long perf runs, offer `persistent` on `gpt-6.3-astra` if available. Keep `high` as the default. A Google instance running Neon can take `PERF_*` once subscribed. An authenticated DeepSeek instance (e.g. `claudeAgent_deepseek` with DeepSeek Flash) can take `EXTRA_REVIEW_*` once it resolves in the catalog. Skip the extra route when unavailable.

## 3. Write files

1. Remember the previous `kitVersion`, then write or update `.ph-orch.json`. Set `kitVersion` to the value in `$KIT/VERSION` (v12) and keep existing keys, including `context`. On upgrade, add missing settings with their defaults and missing routes from step 2.
2. **New files**: render them from `$KIT/template/` by replacing every `{{KEY}}` with its value. Rendered paths follow the config: decision templates go to `DECISIONS/`, the ledger to `LEDGER`. Never overwrite an existing `_TEMPLATE.md`, `LEDGER.md`, or ADR without asking.
3. **`AGENTS.md` / `CLAUDE.md`**: render the template block, then:
   - If the file has no `ph-orch:begin` marker, insert the block at the **top** and keep the existing content below it.
   - If it has a marker, replace the managed block, including its markers. Keep the content outside the block.
   - If `CLAUDE.md` already imports `@AGENTS.md` outside the block, remove the import from the block so it appears exactly once.
4. `.claude/agents/orch-*.md`: copy any that don't exist. On upgrade, compare each existing file with the kit's current template:
   - If it matches any earlier kit version of that template (`git -C "$KIT" log --format=%H -- template/.claude/agents/<file>`, then `git -C "$KIT" show <sha>:template/.claude/agents/<file>`), replace it with the current one.
   - If it was customised, show the user `diff` against the current template and ask. Merge the kit's changes into their version only with their OK.
4a. **Ledger upgrade** (from v2): if the existing ledger's Active table has no `Waiting on` column, show the user the change and, with their OK, add it right after `Status` (header, separator, and an extra cell in every row). Fill it for each Active row: `child <clientRequestId>` or `review <clientRequestId>` if a task is in flight, `ci` if you're watching checks, `human: <why>` if it waits on them, otherwise `lead: <next action>`. Add the `Waiting on` and `Type` legend lines from the template under the Status line. If there's no `## Suggestions` section, add it (with `Last health scan: never`) above `## Log`.
4b. **Routing upgrade** (from v5): for each `_MODEL` in `.ph-orch.json` that is a pinned id, propose the matching sentinel (`gpt-*-sol` → `latest:sol`, `claude-sonnet-*` → `latest:sonnet`, `claude-opus-*` → `latest:opus`). Show the user the diff of `.ph-orch.json` and, with their OK, apply it. Keep any pin the user wants to keep, and leave ids with no obvious family alone.
4c. **Verification guidance**: if an older project lacks the guidance, show the additions to `$DOCS/plans/_TEMPLATE.md` and `$DOCS/handoffs/_TEMPLATE.md`. With the user's OK, add the guidance in place. Existing work items do not need rewriting.
4d. **v11 upgrade**: add the missing kind and extra-review routing keys from step 2 and `SWARM_MAX` from step 1. Show the `Kind` field from the plan template and, with the user's OK, add it to each task example in `$DOCS/plans/_TEMPLATE.md`. Keep project-specific sections and existing `Route` fields.
4e. **v11 → v11.1 upgrade**: re-render the managed blocks in step 3. The only config edit for this upgrade is the `kitVersion` bump.
4f. **v12 upgrade**: add the `SPEC_*` route from step 2. If the project already names a spec author in a repo-local rule outside the managed blocks, propose that route instead and offer to remove the now-duplicated rule text. Show the plan template's **Self-review** section and, with the user's OK, add it above `## Merge order` in `$DOCS/plans/_TEMPLATE.md`. Re-render the managed blocks in step 3.
5. `.gitignore`: make sure worktree folders the project might create (e.g. `.worktrees/`) are ignored, without duplicating lines.
6. **Remote**: `gh auth status` must pass. If `REMOTE` uses SSH and `git ls-remote` fails, offer to run `gh auth setup-git` and switch the remote to HTTPS.

## 4. Offer project context pruning

If `.ph-orch.json` has no `context` key, offer to run `orch-context`. If accepted, follow [orch-context](../orch-context/SKILL.md) through inventory, user selection and apply. Ask for the selection before writing any profile or settings. Fold those files into the setup commit below. If declined, leave settings alone.

## 5. Verify and commit

```bash
grep -rn '{{' AGENTS.md CLAUDE.md "$DOCS"/README.md "$DOCS"/*/_TEMPLATE.md "$DECISIONS"/_TEMPLATE.md || echo "no placeholders left"
grep -c 'ph-orch:begin' AGENTS.md CLAUDE.md   # each must be 1
```

Show `git status` and a short summary. If the user agrees, commit on the main branch (`chore: set up ph-orch agent orchestration`) and push. AGENTS.md §4 allows this project setup commit straight to main. Worktrees are created from commits, so implementers won't see any of this until it's committed.

If GBrain is available, create or update the project page (`GBRAIN_PROJECT`) with a link to `AGENTS.md`, the docs, and the ledger.

## 6. Tell the user

- Where the docs, ADRs, and ledger are
- That "hand over" or "handoff to" now produces a handoff doc
- The routing table
- The lead harness (`LEAD_HARNESS`)
- The plan review gate for high-risk or swarm plans, followed by PR review and merge. Everyone reads GBrain and the lead writes to it
- How to start: describe a feature → it is grilled and specced with you (`orch-grill`, `orch-spec`, inline or in a spec session on the `spec` route) → the lead plans it → `orch-dispatch NNNN`. `orch-grill` alone pressure-tests an idea
- `orch-swarm NNNN` for large plans with parallel tasks, only with the user's OK
- The lead keeps a Suggestions table (next steps, improvements, efficiencies, stack) with evidence, runs a health scan every `SCAN_DAYS`, and ends reports with up to 3 next steps. Suggestions wait for your OK unless they're quick-lane fixes
- Small fixes go through the quick lane, and `orch-sweep` picks up outstanding ledger rows, untracked PRs, and small issues
- The hooks: run `$KIT/install.sh` once per machine (it's idempotent) to get `lead-guard`, `lead-post`, `lead-stop`, and the SessionStart summary in Claude and Codex. Codex asks you to trust new hooks. Opt out per repo with `.git/ph-orch-noguard`, or per session with `PH_ORCH_GUARD=0`
- The autonomy rules (`AUTO_MERGE`, `AUTO_MERGE_MAX_LINES`)
