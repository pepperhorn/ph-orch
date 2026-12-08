---
name: orch-init
description: Scaffold or upgrade a project for ph-orch multi-agent orchestration. A lead (Claude Opus or Codex) owns spec and planning, then Codex or Claude implementers work in isolated T3 worktrees and open PRs, which are reviewed by the other model family and then merged. Sets up AGENTS.md, CLAUDE.md, the docs tree, the WIP ledger, handoff templates, and the model routing. Use on "set up orchestration", "orch init", "/orch-init", "$orch-init", or when starting a new or existing project with this workflow.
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
| `LEAD_PATHS` | optional JSON array of extra globs the lead may edit and commit, e.g. `["scripts/release-notes.md"]`. Not a placeholder; the hooks read it |

The new keys have defaults, so don't ask about them unless the user wants to change them. Show them in the summary.

## 2. Routing

Skip this step on upgrade unless the user asks for it (the v5 → v6 sentinel offer is in step 3, 4b). Otherwise call `orchestrator_capabilities` (T3 MCP, which may be prefixed as `mcp__t3_code__…`) and use only instances where `canRunChildTask: true`. The routing table is rendered into **AGENTS.md** so that either lead can read it:

| Keys | `_PROVIDER` | `_MODEL` | `_OPTIONS` |
|---|---|---|---|
| `IMPL_*` | `codex` | `latest:sol` | `{"reasoningEffort":"high"}` |
| `ALT_*` | the user's Claude instance (the authenticated `claudeAgent*` one the user works in) | `latest:sonnet` | `{"effort":"high"}` |
| `REVIEW_*` (reviews Codex work) | the same Claude instance | `latest:sonnet` | `{"effort":"high"}` |
| `ALT_REVIEW_*` (reviews Claude work) | `codex` | `gpt-6.1-sol` (pinned: 6.2 reviews were unreliable) | `{"reasoningEffort":"high"}` |

Each row has `_PROVIDER`, `_MODEL`, and `_OPTIONS` (inline JSON). `_MODEL` is either a pinned model id (e.g. `gpt-6.1-sol`) or a `latest:<family>` sentinel, which the lead resolves at dispatch time to the newest model in that family (AGENTS.md §2). Before writing, check each sentinel resolves on its instance (`orchestrator_capabilities` with `search: "<family>"`) and that the resolved model accepts the `_OPTIONS` values. Show the proposed table and let the user change it.

## 3. Write files

1. Remember the previous `kitVersion`, then write or update `.ph-orch.json`. Set `kitVersion` to the value in `$KIT/VERSION` (v10) and keep existing keys, including `context`. On upgrade, add any missing new keys with their defaults so the rendered `AGENTS.md` and the hooks see them.
2. **New files**: render them from `$KIT/template/` by replacing every `{{KEY}}` with its value. Rendered paths follow the config: decision templates go to `DECISIONS/`, the ledger to `LEDGER`. Never overwrite an existing `_TEMPLATE.md`, `LEDGER.md`, or ADR without asking.
3. **`AGENTS.md` / `CLAUDE.md`**: render the template block, then:
   - If the file has no `ph-orch:begin` marker, insert the block at the **top** and keep the existing content below it.
   - If it has a marker, replace only the content between the markers. Your values come from `.ph-orch.json`, so nothing is lost.
   - If `CLAUDE.md` already imports `@AGENTS.md` outside the block, remove the import from the block so it appears exactly once.
4. `.claude/agents/orch-*.md`: copy any that don't exist. On upgrade, compare each existing file with the kit's current template:
   - If it matches any earlier kit version of that template (`git -C "$KIT" log --format=%H -- template/.claude/agents/<file>`, then `git -C "$KIT" show <sha>:template/.claude/agents/<file>`), replace it with the current one.
   - If it was customised, show the user `diff` against the current template and ask. Merge the kit's changes into their version only with their OK.
4a. **Ledger upgrade** (from v2): if the existing ledger's Active table has no `Waiting on` column, show the user the change and, with their OK, add it right after `Status` (header, separator, and an extra cell in every row). Fill it for each Active row: `child <taskId>` or `review <taskId>` if a task is in flight, `ci` if you're watching checks, `human: <why>` if it waits on them, otherwise `lead: <next action>`. Add the `Waiting on` and `Type` legend lines from the template under the Status line. If there's no `## Suggestions` section, add it (with `Last health scan: never`) above `## Log`.
4b. **Routing upgrade** (from v5): for each `_MODEL` in `.ph-orch.json` that is a pinned id, propose the matching sentinel (`gpt-*-sol` → `latest:sol`, `claude-sonnet-*` → `latest:sonnet`, `claude-opus-*` → `latest:opus`). Show the user the diff of `.ph-orch.json` and, with their OK, apply it. Keep any pin the user wants to keep, leave ids with no obvious family alone, and don't propose a sentinel for an `ALT_REVIEW_MODEL` of `gpt-6.1-sol` (deliberate pin).
4c. **Verification guidance** (new in v10): for older projects, show the relevant additions to `$DOCS/plans/_TEMPLATE.md` and `$DOCS/handoffs/_TEMPLATE.md`. With the user's OK, add the guidance without replacing project-specific sections. Existing work items do not need rewriting.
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
- The flow: PR → cross-model review → merge, and GBrain is read by everyone and written by the lead
- How to start: describe a feature → the lead (Opus or Codex) specs and plans it → `orch-dispatch NNNN`
- The lead keeps a Suggestions table (next steps, improvements, efficiencies, stack) with evidence, runs a health scan every `SCAN_DAYS`, and ends reports with up to 3 next steps. Suggestions wait for your OK unless they're quick-lane fixes
- Small fixes go through the quick lane, and `orch-sweep` picks up outstanding ledger rows, untracked PRs, and small issues
- The hooks: run `$KIT/install.sh` once per machine (it's idempotent) to get `lead-guard`, `lead-post`, `lead-stop`, and the SessionStart summary in Claude and Codex. Codex asks you to trust new hooks. Opt out per repo with `.git/ph-orch-noguard`, or per session with `PH_ORCH_GUARD=0`
- The autonomy rules (`AUTO_MERGE`, `AUTO_MERGE_MAX_LINES`)
