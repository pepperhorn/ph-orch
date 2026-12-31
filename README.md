<img src="assets/icon.svg" width="64" height="64" alt="">

# ph-orch

A kit for running software projects with several coding agents in [T3 Code](https://github.com/pingdotgg/t3code): Claude Code and Codex, with Gemini CLI as an optional extra. It gives them roles, shared files and a few strict scripts, so that work moves from an idea to a merged PR without one long, overloaded chat.

- **You** set direction, approve specs and autonomy, and decide merges that need your approval.
- The **lead** (Sol high recommended) routes questions, relays decisions, keeps the ledger and runs dispatch, review and merge.
- The **architect** (Astra xhigh by default) stays with a planned item through the grill, the spec, the plan and their revisions.
- The **builder** owns implementation. The **UI** role (Opus high) owns separate UI tasks and gives read-only advice on pure UI questions or inseparable mixed work. The optional **simple** role builds qualifying mechanical jobs. Each task has its own worktree and draft PR.
- **Challengers** independently compare the draft with your request. **PR reviewers** work in fresh sessions and use independent vendors where available. **Final Opus** checks the whole planned item against your request at the last PR's exact head. A separate assessment is private and fills no review seat.

Everything agents need to agree on is a committed file: specs, plans, handoffs, decisions and the ledger. Hooks keep the lead from editing code directly, and a [merge gate](#merge-gate) decides which PRs need you.

**Status:** kit v15. In the default `shadow` stage, every merge waits for you and the gate records what it would decide.

**Contents:** [Requirements](#requirements) · [Install](#install) · [First project](#first-project) · [Updates](#updates) · [Upgrade](#upgrade-a-v14-project) · [Undo](#undo-a-project-upgrade) · [Skills](#skills) · [Lead scripts](#lead-scripts) · [Flow](#flow) · [Hooks](#hooks) · [Autonomy](#quick-lane-and-autonomy) · [Merge gate](#merge-gate) · [Tests](#tests)

## Requirements
- Linux or WSL. macOS isn't tested.
- T3 Code, with Claude Code, Codex or both signed in. Independent reviews need access to different model vendors.
- `git`, `bash`, `jq`, Python 3.11 or later, and the GitHub CLI `gh`, signed in. Projects need a GitHub remote.

Optional:
- Qwen Max and DeepSeek need an Alibaba provider configured in T3 Code. Without one, disable `simple` and `outside`, use the normal task owner and the remaining independent reviewers, and wait if a required seat stays empty.
- **GBrain**, a shared memory server. Without it the kit works, but lessons aren't kept across projects. See [Shared GBrain](#shared-gbrain).
- **[Mybuddy](https://github.com/pepperhorn/mybuddy)**, which sends you Telegram alerts when a project waits on you.
- **Blacksmith** CI runners. `orch-runners` expects them in private repos. It only reports, so you can ignore it.

## Install
**Before you install:** the kit [updates itself](#updates) from the `main` branch of the repo you cloned, and those updates run on your machine. Fork it and clone your fork if you want to decide when that happens.

```bash
git clone https://github.com/pepperhorn/ph-orch.git && cd ph-orch
./install.sh   # skills into ~/.claude/skills, ~/.codex/skills and, if ~/.gemini exists, ~/.gemini/skills
```
It links the lead's scripts (`orch-ledger`, `orch-gate`, `orch-merge`, `orch-cleanup`, `orch-runners`) into `~/.local/bin` (change it with `PH_ORCH_BIN_DIR`), which has to be on PATH. It also registers four hooks (SessionStart, PreToolUse, PostToolUse, and Stop) in `~/.claude/settings.json` and `~/.codex/hooks.json`. It's idempotent, so re-run it after pulling kit updates. Codex asks you to trust each new hook the first time it runs. See [Hooks](#hooks). Gemini CLI gets the skills and a `GEMINI.md` pointer, and no hooks.

It also installs the third-party [TokenEconomizer](#tokeneconomizer) plugin.

## First project
1. Open the project in T3 Code. Start a Sol high Codex lead if available, then accept setup or run `$orch-init` (Claude uses `/orch-init`).
2. Confirm the actual lead model and effort, the lead harness, and Sol high or Sonnet high as builder. Sol lets Opus review the final PR independently. Sonnet needs outside seats alongside a separate Opus assessment. A PR written by both OpenAI and Anthropic needs human approval at its exact head.
3. Confirm the routing offer, including Qwen Max (recommended), DeepSeek or off for simple jobs, any outage backups, and whether mixed high-tier PRs may use a shared-vendor seat. Confirm the project paths, worktree setup, verify command, CI checks, protected paths and whether merging deploys. The kit starts the gate in `shadow`. Keep it there until the project’s first planned item closes.
4. Choose any applicable stack defaults. `js` uses pnpm, TypeScript and Zod. `web` uses Astro for websites and PWAs and React for components. `db` starts with SQLite. Propose PostgreSQL for writes from multiple hosts or repeatable misses of agreed concurrent-write latency or error targets. Use Directus when both a database admin UI and authentication are needed. Existing stacks change only through separate work. Record approved exceptions and reasons in PRODUCT.md.
5. Describe a feature and follow the [flow](#flow), or say “quick fix” for a small, single-concern fix. The lead confirms routing on the first direct request in each new lead thread.

## Updates
Every machine keeps itself current. At session start (Claude or Codex) the SessionStart hook runs `update.sh --auto` in the background, at most once an hour. It fast-forwards the kit checkout from `origin` and re-runs `install.sh` unless it already succeeded at that commit, so a merge to `main` reaches every machine on its next session. Skills are symlinks into the checkout, so a pull changes them immediately; open sessions pick up new skill text after a restart.

```bash
./update.sh            # update now
```
- Only fast-forwards, and only when the checkout is on the default branch with no tracked local changes. A checkout on another branch or with edits is left alone. Unpushed commits on the default branch are never overwritten, but if `origin` has nothing newer, `install.sh` still runs on the checkout as it is, those commits included.
- Each machine needs read access to the repo it was cloned from. For a private fork, run `gh auth login`, then `gh auth setup-git`.
- New hooks need trusting again in Codex on each machine.
- Opt out on one machine with `.git/ph-orch-noupdate`; turn off the automatic run with `PH_ORCH_AUTOUPDATE=0`; change the interval with `PH_ORCH_UPDATE_INTERVAL` (seconds). Log: `~/.cache/ph-orch/update.log`.

### Upgrade a v14 project

1. Set `KIT` to the absolute path of the full kit clone. Before updating, record the v14 kit’s full SHA. If it already updated, find the previous commit in `git -C "$KIT" reflog` and verify its `VERSION` is `v14`. After updating, check `cat "$KIT/VERSION"` says `v15`. Use an updated lead machine. A v14 machine warns on a v15 project and refuses a downgrade. After release, run `./update.sh` in that machine's kit, verify VERSION and the installed links, and restart. If it stays behind, use an updated machine or wait.
2. In the project's main checkout on its configured main branch, run `git status --porcelain` and stop if dirty. Run `git pull --ff-only`, recheck `kitVersion` in `.ph-orch.json`, and record the base before the upgrade.

   ```bash
   git rev-parse HEAD
   bash "$KIT/skills/orch-init/upgrade.sh"
   ```

   A fresh lead's startup can also prompt it to run `orch-init`, which uses this renderer. Review the report. Keep local rules verbatim outside managed blocks. If history is incomplete, confirm what was local before restoring lines. For customised files use `--render` to preview in a new folder outside the project and review changes with the human. Require `outcome: done` and `gateSettings: same`. If a run fails after writing files, follow the interrupted-upgrade steps in [orch-init](skills/orch-init/SKILL.md).

3. Stage the reported `written` paths by name and any agreed local rule restorations. Read `git diff --cached`, commit with `git commit -m "chore: upgrade ph-orch to v15"` and push to the configured remote and main branch. Save the upgrade commit SHA.
4. Ask about architect authorship, role migration and stack after that commit. A decline or silence keeps saved settings. The lead keeps pins, active assignments and approved plans. If you confirm changes, edit `.ph-orch.json`, rerun the renderer above, and inspect and commit the config with its generated files in a separate commit. Save its SHA. Gate answers take a separate config-only commit with your exact words (see [the merge gate](#merge-gate)). Run the renderer again and expect `written: []`.

### Undo a project upgrade

1. Pause work, save the evidence and reconcile active v15 assignments. With human approval, revert every routing and stack commit, newest first, then the upgrade commit. From a clean, fast-forwarded main checkout, run `git revert <commit SHA>` for each in that order. Expect a possible `.ph-orch.json` conflict if gate answers came later. Drop the v15 keys and keep the gate answers. Resolve other conflicts so later product commits, local rules, ledger history and gate settings survive. Compare the resulting v14 config and managed blocks with the recorded project base. Verify and push the undo commits.
2. In each project checkout, add a local skip for v15 using Git's common directory.

   ```bash
   printf '%s\n' v15 >> "$(git rev-parse --git-common-dir)/ph-orch-upgrade-skip"
   ```

3. Use a separate full kit clone. Set `V14_KIT` to its absolute path and `OLD_KIT_SHA` to the recorded v14 kit SHA.

   ```bash
   cd "$V14_KIT"
   touch .git/ph-orch-noupdate
   git switch --detach "$OLD_KIT_SHA"
   PH_ORCH_AUTOUPDATE=0 PH_ORCH_TOKENECONOMIZER=0 ./install.sh
   cat VERSION
   readlink -f "$(command -v orch-gate)"
   ```

   Expect `v14` and a link into that clone. Restart the harness, check its installed hooks and run the project checks. For a pilot, preserve evidence before restoring the machine snapshot. Remote commits need the project undo above. A released kit bug gets a reviewed follow-up version.

### Undo a kit release

Ship the v14 content as a reviewed release with a higher `VERSION`, such as `v15.1`, and matching managed markers. A plain revert strands upgraded projects because the v14 renderer refuses them. Carry the rollback guidance into the release’s upgrade instructions. Expect generated v15 lines in `droppedRules`. Restore only genuine local rules. Bump `VERSION` for any later fix that changes rendered text. This triggers upgrades in existing projects.

### What's new

**Kit v15**
- **One architect per item.** Every planned spec gets an independent challenge. The lead keeps the dispatch, records and merge authority.
- **Review by actual writer vendor.** Mixed PRs need human approval, and the final planned PR gets an exact-head check against the original request (see the legacy exception in LEAD.md).
- **Simple jobs and stack defaults.** Eligible work of up to 250 changed lines can use a cheaper first attempt. A failed attempt stops and the builder starts a clean PR. Setup saves selected stack guidance in AGENTS.md.

**Kit v14**
- **The [merge gate](#merge-gate).** `orch-gate` decides from size, risk, reviews and tests whether the lead may merge a PR without asking, and records why on the PR. **After the upgrade every merge waits for you, small PRs included, until you move the stage up.**
- **Reviews rate the risk.** Each one says whether the change can be undone (`Door:`) and how likely and how bad a mistake is (`Risk:`).
- **Less chasing of edge cases.** Only a `blocker` stops a merge. A `cleanup` finding goes to the ledger's Cleanup table, and `orch-sweep` proposes a run when enough have piled up. Later review rounds only look at what is still broken.
- **CI runners.** `orch-runners` reports private repos that don't use Blacksmith and public ones that do.

**Kit v13**
- **Less context.** Lead-only rules moved from `AGENTS.md` to `docs/LEAD.md`. Only the lead reads the ledger, and `orch-ledger archive` moves old rows out of it.
- **Scripts** for the steps that have to be exact: `orch-ledger` (one call per status change), `orch-merge` (verify, check CI, merge the reviewed SHA, verify main, clean up) and `orch-cleanup` (remove a finished worktree and its branches only when that is proven safe).
- **Review tiers** (`light`, `standard`, `high`) and later rounds scoped to what changed.
- **Autonomy levels** per item, with fixed tripwires.
- **`docs/PRODUCT.md`**, the product vision that grills read first.
- **Swarms** merge into an integration branch, and one PR takes it to main.
- **GBrain** has one client on every box and is used by the lead only.
- Implementers settle reversible ambiguity themselves and flag it as `Assumed:`, or ask without stopping.

**Kit v12** added `orch-grill`, `orch-spec`, root-cause fix rounds and the plan self-review. **Kit v11** added swarms, routing by kind and plan review.

## TokenEconomizer
`install.sh` also installs [TokenEconomizer](https://github.com/microsoft/TokenEconomizer) (Microsoft Research: per-repo micro-skills, tool pruning, failure-loop guard) as a user-scope Claude Code and Codex plugin, so it runs in every repo on the machine. It clones to `~/TokenEconomizer` (override with `PH_ORCH_TE_DIR`) and pulls it on each install. Needs Python 3.10+. Problems only warn, they never fail the kit install. Skip it with `PH_ORCH_TOKENECONOMIZER=0`.
- Codex asks you to trust its hooks once. In Claude, run `/tokeneconomizer:toolprune refresh-catalog` once per machine.

## Project context profiles

Run `/orch-context` in Claude or `$orch-context` in Codex. `orch-init` offers it if `.ph-orch.json` has no `context` key, and once more on an upgrade from before v13. It inventories MCP servers, Claude connectors, plugins, and skills, estimates startup cost, and asks which to keep. Commit the approved profile and settings so new worktrees inherit them.

In ph-orch repos it recommends turning off the superpowers plugin, whose brainstorming, subagent and review skills overlap `orch-grill`, `delegate_task` and `orch-review`, and the gbrain plugins, which duplicate the `gbrain` MCP server. You choose.

Claude can prune plugins, skills, MCP servers, and signed-in claude.ai connectors (project `deniedMcpServers` removes them). In a trusted Codex project, MCP and plugin overrides work. Standalone Codex skills are inventory-only: Codex 0.166.0 loaded project skill overrides but still included the disabled fixture skill in its model prompt. The helper uses Bash, jq, and Python 3.11+ for TOML. See [the verification notes](tests/context-verification.md).

## Shared GBrain
Optional. [GBrain](https://github.com/garrytan/gbrain) is a knowledge server you host yourself. One brain serves every machine, over one client: the HTTP MCP server named `gbrain`, registered for Claude (user scope), Codex (`[mcp_servers.gbrain]`) and Gemini. Keep it on a private network, not on the public internet.

Run this once per box, on a machine whose `gbrain` CLI uses the server's database:
```bash
export GBRAIN_SHARED_URL=https://<gbrain server>/mcp   # set this: the default is the author's private server
./share-gbrain.sh user@host      # mints a read+write token, writes ~/.config/ph-orch/gbrain.env there, runs install.sh
./share-gbrain.sh --local        # the same for this machine
```
`install.sh` registers the server from that file (`GBRAIN_URL`, a plain address without a user name or query, and `GBRAIN_TOKEN`) and leaves a box without it alone. It follows `CLAUDE_CONFIG_DIR`, `CODEX_HOME` and `GEMINI_CLI_HOME`, and a `gbrain` entry you disabled in Codex stays disabled. To move the brain, change the file on each box and re-run `install.sh`: it replaces a `gbrain` entry that differs, a local stdio one included. The old settings go to a private backup beside the file. If an entry can't be replaced, the old one stays and `install.sh` fails with the reason. This needs Python, 3.11 or later if Codex already has a config. Tokens are never printed. Revoke a box with `gbrain auth revoke ph-orch-<host>`.

Claude and Codex share one copy of the skills (same `SKILL.md` format). Model-specific notes stay small: `CLAUDE.md` covers Claude, `GEMINI.md` points Gemini at the rest, and everything shared lives in `AGENTS.md`.

## Skills
| Skill | Who | What |
|---|---|---|
| `orch-init` | lead | Scaffold or upgrade a new or existing project: AGENTS.md, CLAUDE.md, GEMINI.md, LEAD.md, docs tree, ledger, routing, `.ph-orch.json` |
| `orch-context` | lead | Inventory and choose a committed per-project context profile |
| `orch-grill` | architect, lead for read-only advice | Pressure-tests an idea in rounds before anyone specs it, at `quick`, `standard` or `deep`: reads `PRODUCT.md`, then works premises, the open decisions with recommended answers, required alternatives, and a complexity check. Its last question sets the autonomy level. Ends on a confirmed shared understanding |
| `orch-spec NNNN` | lead and architect | One design child owns grill, spec and plan revisions. The lead relays human decisions and runs independent challenges before approval |
| `orch-dispatch NNNN` | lead | Plan review when required, handoffs, dispatch, draft PRs, review, merge, GBrain write-back |
| `orch-swarm NNNN` | lead | Opt-in dispatch in waves on an integration branch, after a shared interfaces task merges. Requires plan approval |
| `orch-sweep` | lead | Finds and acts on outstanding work: ledger rows waiting on the lead, open PRs not in the ledger (adopt → review → merge), small issues or follow-ups (quick lane), cleanup runs that are due, CI runners that don't suit the repo, owed GBrain write-backs, and leftover worktrees |
| `handoff` | anyone | Auto-triggers on "hand over" / "handoff to" / "park this" and writes a handoff doc |
| `orch-review` | reviewer | The review rubric, by tier: correctness, breakage, security, devex and feature leaks, then maintainability. Audits before reading the PR discussion, classes each finding as `blocker`, `cleanup` or `note`, rates door and risk, and posts one `--comment` review per PR seat with a `Verdict:` line. Assessments and blind checkpoints go privately to the lead |
| `orch-deslop` | implementer | Before pushing: strips AI slop from the code diff and from the PR body, handoff and commit messages, then re-runs verify |
| `orch-fix` | implementer | Fix rounds: failing PR checks and bugs (root cause first, failing test, one hypothesis at a time, stop after 3 failed fixes), review findings (verify, then fix or push back with evidence) and merge conflicts (merge the PR's base, regenerate lockfiles, verify) |

`orch-review`, `orch-deslop` and `orch-fix` are adapted from [pstack-claude](https://github.com/michael-denyer/pstack-claude) (MIT). Upstream licenses are in [`licenses/`](licenses/).

`orch-grill` draws on [Matt Pocock's skills](https://github.com/mattpocock/skills) and [gstack](https://github.com/garrytan/gstack). `orch-spec` and parts of `orch-fix` draw on [superpowers](https://github.com/obra/superpowers). All MIT.

Plan review, blind opinions, and tie-breaks draw on [Council](https://github.com/chaseai-yt/council) (MIT).

## Lead scripts
Each runs in the lead's main checkout and prints one JSON object. Read its `outcome` (`orch-runners` has none, only an `error` when it fails): the exit code only groups them. `0` is done, `1` an error, after which part of the work may be done (with `orch-merge`, the PR may be merged already), and `2` a refusal, or for `orch-merge` any other outcome that didn't merge, such as a moved head, a conflict, or checks or verify that don't pass.

| Script | What it does |
|---|---|
| `orch-ledger set <K> …` | Updates a row and the Log, commits and pushes, in one call. Closing needs a GBrain note. A `human: …` wait also notifies through Mybuddy where it is installed |
| `orch-ledger archive` | Moves Done rows and Log lines older than 30 days to `LEDGER-archive.md` |
| `orch-gate check <PR> --input <file>` | Decides whether the PR may merge without asking you, and writes the record on it. `orch-gate size` tells the lead beforehand how many reviews a PR needs |
| `orch-merge <PR> --sha <sha>` | Runs the gate again, then merges exactly the reviewed SHA after verifying it on the current base and checking `REQUIRED_CHECKS`, verifies the main branch, then removes the task's worktrees and branches. Never changes readiness or labels |
| `orch-cleanup --safe <sha> …` | Removes one finished worktree and its branches. Keeps and reports anything it can't prove safe |
| `orch-runners` | Compares the repo's CI runners with its visibility: Blacksmith for private repos, GitHub's own for public ones. Only reads |

## What a project gets
```
AGENTS.md                  # shared rules for all agents: paths, roles, handoff, worktrees/PRs, definition of done
CLAUDE.md, GEMINI.md       # @AGENTS.md + notes for that harness
.ph-orch.json              # your values, routing and optional context profile
.claude/agents/orch-implementer.md, orch-reviewer.md
docs/README.md             # doc index
docs/LEAD.md               # the lead's manual: routing, review tiers, ledger rules, autonomy, merge policy, tripwires, GBrain
docs/PRODUCT.md            # product vision: users, success, anti-goals, quality bar, open bets
docs/specs/ plans/ handoffs/ decisions/   # each with _TEMPLATE.md
docs/wip/LEDGER.md         # the WIP ledger (lead is the only writer; Waiting on says who moves next)
```

## Flow
1. Describe a feature. The lead briefs one architect, who grills with you in batches and writes the draft. The lead relays the questions and answers and commissions an independent challenge against your request and corrections. You approve the spec and autonomy together after reconciliation.
2. The same architect writes the plan and names the last task into main. Required high-risk and swarm plan reviews use two different vendors when available and approve the current plan blob. Below `e2e`, you approve the plan.
3. `orch-dispatch NNNN` commits the handoffs and sends ready tasks to separate worktrees. New tasks use `impl` or `ui`, with no route override. Eligible simple tasks have one specified outcome, a deterministic check and at most 250 estimated additions plus deletions. The lead records its decision.
4. Each implementer checks its diff and opens a draft PR with a committed handoff, verification evidence and any `Assumed:` lines. The lead routes review by actual writer vendor. Paired reviewers start blind. Reviewers rate and post their verdict at the pinned head.
5. The last planned PR waits for the earlier tasks and final clearance at its current head. Opus checks original requirements across landed work and the last PR. When Opus must assess separately, outside seats answer its findings after their blind pass, and rejected blockers go to you. Legacy routes without an Opus final target keep v14 review and log the skip.
6. The lead runs `orch-gate`, asks you when required and merges through `orch-merge`. It verifies main, records the outcome and closes the ledger row.

For a consequential fix, name what must not break and show the focused check failing for the expected reason before it passes on the candidate. For an important boundary between tasks, assign one owner for the integrated check. If one unknown could invalidate the plan, test a small slice before wider dispatch. Use the project's existing tools. The fail-then-pass practice draws on [100x's prove-it skill](https://github.com/DeadInternetStudios/100x-engineer-skill/blob/db57003588b2dd3804b77534eeb21252738b9e93/standalone/prove-it/SKILL.md).

## Hooks
The checkout guards and lead reminders run only in a configured repo's main checkout on its main branch.

| Hook | Event | What it does |
|---|---|---|
| `session-start.sh` | SessionStart | Starts the throttled background kit update (see [Updates](#updates)). In a repo without `.ph-orch.json`: asks once whether to run `orch-init` (opt out with `.git/ph-orch-skip` or a committed `.ph-orch.skip`). In the main checkout, on a new thread: if `kitVersion` is older than the kit's `VERSION`, has the agent run the `orch-init` upgrade without asking (opt out for that version via `.git/ph-orch-upgrade-skip`). If the repo is newer than this machine's kit, says to update the kit instead. Tells the lead harness only to read `LEAD.md`, and to run `orch-sweep` for ledger rows waiting on the lead, open PRs not in the ledger, or closed rows that still owe a GBrain write-back |
| `lead-guard.sh` | PreToolUse | Denies file edits (edit tools and `apply_patch`) outside the docs, ADRs, ledger, `.ph-orch.json`, `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.claude/settings.json`, `.codex/config.toml`, `.claude/agents/orch-{implementer,reviewer}.md`, `.gitignore`, and any `LEAD_PATHS` globs, and denies `git push` while local commits on main touch code, or loosen a merge gate setting without a `Human: "<quote>"` line. Code changes have to be dispatched |
| `lead-post.sh` | PostToolUse (+ PostToolUseFailure in Claude) | After each shell or `apply_patch` call, checks git's actual state rather than parsing the command: blocks with undo steps if a local commit on main touches code, or if the call changed tracked code files (renames count both paths). After a failed call it reports the same as added context |
| `lead-stop.sh` | Stop | Blocks the lead harness from ending its turn while a ledger row waits on the lead or an open PR is untracked. Tracks PRs by number in the PR column of Active or Done rows, or by head branch matching an Active task key. Lets the turn end after `STOP_MAX_BLOCKS` (default 3) identical blocks |

Set `LEAD_HARNESS` in `.ph-orch.json` to `claude` or `codex` to limit sweep nudges and Stop blocks to that harness. The default `any` and unknown sessions keep the old behaviour. Kit updates, repo upgrades, and both checkout guards ignore this setting.

Turn the guard hooks off for one repo with `.git/ph-orch-noguard`, or for one session with `PH_ORCH_GUARD=0`.

## Quick lane and autonomy
- **Quick lane**: small, single-concern fixes skip the spec and plan. They get a `[quick]` ledger row and a short handoff, then go through the usual draft PR, review, and merge. The lead never fixes things in the main checkout.
- **Proactive sweep**: `orch-sweep` runs at session start (prompted by the hook) and whenever nothing is in flight.
- **Suggestions**: the lead keeps a Suggestions table in the ledger (next steps, improvements, code efficiencies, stack, risks), each with evidence. Reviewers add non-blocking suggestions, `orch-sweep` runs a read-only health scan every `SCAN_DAYS` (default 7), and reports end with up to 3 next steps. Nothing beyond a quick-lane fix gets built without your OK.
- **Autonomy levels**: you set one per item when approving its spec. The default is `gated`.

  | Level | The lead may, without asking |
  |---|---|
  | `gated` | merge what the [merge gate](#merge-gate) allows. Quick-lane items always work this way |
  | `item` | also merge low-risk PRs of the item over 1,000 lines, if the gate allows it, and dispatch quick follow-ups from its reviews |
  | `e2e` | also have the architect plan and dispatch without your plan sign-off, and start a swarm when its criteria hold |

- **Tripwires** stop the lead at every level, unless the approved spec names them as expected work: production data or schema, auth and secrets, CI and infra, new or major-version dependencies, public APIs with outside consumers, and scope growth. So do a third review round without approval and a main branch that fails verify after a merge.

## Merge gate
`orch-gate` decides on every merge into the main branch. `orch-merge` runs it again and refuses without its permission. The full policy is in each project's `docs/LEAD.md`, "Merge policy".

- **Always needed**, whatever you say: an approval of the exact head, no open `blocker` or review thread, and passing checks. Above 500 lines, two reviews.
- **Without asking you**, the lead may merge low-risk PRs up to 1,000 lines (more for an item you set to `item` or `e2e`) and medium-risk ones up to 250, with more proof the bigger they are. Docs, lockfiles, generated files and added tests don't count.
- **A repo that deploys on merge** (`MERGE_DEPLOYS: yes`): at stage `full` the lead may still merge low-risk PRs up to 250 lines without asking, and each one deploys. If you don't want that, stay on `shadow` or `first`, or set `AUTO_MERGE` to `off`.
- **A repo without checks on PRs**: the lead may merge without asking, from stage `first` on, once you set `REQUIRED_CHECKS` to `[]` and confirmed that `VERIFY_CMD` runs real tests. That command is then the only test.
- **You decide** everything else, such as high risk, changes that can't be undone, protected paths, work outside the scope, a reviewer from the implementer's vendor, no relevant tests, or a repo where nobody said whether a merge deploys. Your approval covers one PR at one SHA.
- **It stops itself** when verify on the main branch fails or doesn't finish after a merge you didn't approve, or when three such merges are reverted in 30 days, until you clear it.

You control it in `.ph-orch.json`. Loosening a setting needs your words in the commit message, as `Human: "<quote>"`.

| Setting | Values |
|---|---|
| `AUTO_MERGE` | `off`: you decide every merge. `small`: up to `AUTO_MERGE_MAX_LINES` (default 50, at most 250). `policy`: the limits above in full |
| `AUTO_MERGE_STAGE` | `shadow` (default): the gate only records what it would decide, and you decide every merge. `first`: of what `AUTO_MERGE` allows, only low-risk PRs up to 250 lines, and only with `MERGE_DEPLOYS: no`. `full`: everything `AUTO_MERGE` allows, deploys as above included. Only you move it up |
| `MERGE_DEPLOYS`, `VERIFY_CONFIRMED`, `PROTECTED_PATHS` | Whether a merge deploys, the verify command you confirmed runs real tests, and paths that always go to you. `orch-init` asks for them |

### Turning it off
- **Every repo:** a one-line kit PR that sets `MAX_STAGE=shadow` near the top of `scripts/orch-gate`. It caps every repo's `AUTO_MERGE_STAGE`, so every merge goes to you. **It takes effect on a machine only after its kit has [updated](#updates)**, so check each one:
  ```bash
  grep '^MAX_STAGE' "$(readlink -f "$(command -v orch-gate)")"   # MAX_STAGE=shadow
  ```
  The update at session start runs in the background. It is skipped if the last one was less than an hour ago, or if the kit checkout has `.git/ph-orch-noupdate`. `./update.sh` in that checkout doesn't wait for the hour, but `.git/ph-orch-noupdate` stops it too. It then prints `skip` with the reason: remove the file, run it again and repeat the check.
- **One repo:** set `AUTO_MERGE_STAGE` to `shadow` in its `.ph-orch.json` on the main branch.
- **A bug in the kit** gets a reviewed follow-up version. For a rollback, see [Undo a kit release](#undo-a-kit-release).

## Rules worth knowing
- The sweep reports PRs from forks or with unknown head repositories. Review one only if you ask for that PR, using GitHub's diff unless you explicitly ask to run its code.
- Uncommitted files never reach worktrees, so the lead commits the spec, plan, and handoffs before dispatching.
- Only the lead edits the ledger, and only on main. Code reaches main only through PRs.
- All agents share one GitHub account, which can't approve its own PR, so verdicts are posted as review comments.
- GBrain: only the lead reads and writes it (the architect may search it), and secrets never go in. The lead puts what a child needs in its handoff. Closing a row records what was written back, or that it's still owed.
- Routing lives in `.ph-orch.json` and renders into LEAD.md. The lead resolves families against `orchestrator_capabilities` and logs the actual model and vendor. Saved pins and route aliases still apply to earlier plans.
- `REQUIRED_CHECKS` in `.ph-orch.json` lists the CI checks a merge needs. `[]` means you decided that no checks are required on the PR's head, so `VERIFY_CMD` is the only test before a merge. Unset or `null` means at least one check must report and all must pass.
- Swarms run on request or with your OK. The one exception is an item you set to `e2e`, where the lead may start one unasked if the criteria hold. `SWARM_MAX` caps running implementers at 4 by default; reviewers don't count.
- Turn on GitHub's "Automatically delete head branches": the kit never deletes a remote branch it can't prove is merged.

## Tests
The suites are plain bash and run from the repo root. They use temporary folders and a fake `gh`, so they don't touch your GitHub account.
```bash
for t in hooks context scripts template gate runners playbooks install; do bash "tests/$t-test.sh"; done
```
Some take several minutes. They can run at the same time.

## License
[MIT](LICENSE). Parts adapted from other projects keep their own licenses, in [`licenses/`](licenses/).
