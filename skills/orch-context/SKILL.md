---
name: orch-context
description: Inventory startup context and choose a per-project profile for MCP servers, Claude connectors, plugins, and skills. Use on /orch-context in Claude, $orch-context in Codex, or when orch-init offers context pruning.
---

# orch-context

Use this from a ph-orch project. The proposal is read-only. Apply only the selection the user has reviewed, then commit the project files so the profile reaches new T3 worktrees.

## 1. Inventory

Resolve the installed `SKILL.md` with `readlink -f` from `~/.claude/skills/orch-context/` or `~/.codex/skills/orch-context/`. The kit root is three directories above it. From the project checkout, run:

```bash
bash "$KIT/scripts/context-inventory.sh" inventory
```

This reads on-disk registrations and skill metadata. It does not run MCP servers. Supply `--claude-init /absolute/path/to/stream.jsonl` if you have a Claude init event from a fresh session with this checkout's settings. Use an existing capture, or offer this probe if the user wants a fresh measurement:

```bash
claude -p hi --output-format stream-json --verbose --max-turns 1 --no-session-persistence
```

Keep the capture outside the repo. If no capture is available, ask for the Claude `/mcp` list or use the visible session catalog to supplement the inventory, especially for claude.ai connectors. Do not infer that an unobserved connector is absent. Pass `--codex-status /absolute/path/to/status.jsonl` if you have Codex app-server `mcpServerStatus/list` results scoped to a thread in this checkout. Supplement registrations with the current harness catalog if it injects servers not found on disk. Do not assume a project setting can remove a tool that the harness injects independently.

Show exact IDs, harness, current state, approximate cost and recommendation. Estimates are characters divided by four. Server and tool names count when visible, but unseen server instructions are not included. Do not sum plugin totals with their children. Treat unmeasured name-only costs as lower bounds.

## 2. Ask the user to edit the selection

- Keep `t3-code`, the `gbrain` MCP server, `orch-*`, `handoff`, and MCP servers declared in the repo's `.mcp.json`.
- **Recommend turning these plugins off in ph-orch repos, and say why** (the inventory gives a `reason`). The user still chooses:
  - **superpowers**: its brainstorming, subagent-driven-development and review skills overlap `orch-grill`, `delegate_task` and `orch-review`, so an agent gets two sets of instructions for the same step.
  - **gbrain plugins** (`gbrain`, `gbrain-coding` and similar): the `gbrain` MCP server that `install.sh` registers is the one client, so tool names match across harnesses, and the plugin's ambient writeback contradicts the lead-only rule (AGENTS.md §8). The profile reaches every machine, so check first that each one has the server: the inventory says `keep` where it is missing here, where a rule denies all its tools, or where the session data you passed shows none of them. To add it, run `share-gbrain.sh` on the brain host.
- Read AGENTS.md, CLAUDE.md and the stack's manifests or CI config. Preselect tools with a concrete job here, such as database tooling for a schema repo or browser tooling for a frontend. Cite the reason for each keep. Propose off for other controllable user items. Review plugin effects on skills, hooks and MCP together.
- On a re-run, start from the saved selection and show new items as proposals. Explain any unmanaged overrides you find. Claude skill options are `off`, `name-only` (a good middle ground), `user-invocable-only`, and `on`. Leave built-ins and Codex standalone skills out of the default disable list.
- Show the proposed items in groups. Ask which to keep or bring back and which Claude skills should be name-only. Skip writes if declined. Keep any probe outputs and profile drafts outside the repo.

## 3. Apply and commit

Requires Bash, jq, and Python 3.11+ for TOML. Give the helper the **full** approved profile, not a patch:

```json
{
  "claude": {
    "mcp": ["claude.ai Gmail"],
    "plugins": ["example@marketplace"],
    "skills": {"example-skill": "name-only"}
  },
  "codex": {
    "mcp": ["example"],
    "plugins": ["example@marketplace"]
  }
}
```

```bash
bash "$KIT/scripts/context-inventory.sh" apply /absolute/path/to/profile.json
```

List disabled MCP/plugin IDs and Claude skill overrides. To restore an item, omit it and reapply. Apply `{}` to remove all kit-owned overrides. Existing settings are left in place, including matching rules that another tool put there. If a pre-existing setting conflicts, resolve it with the user and rerun. The script never writes `.claude/settings.local.json`, `~/.claude.json` or other user settings.

Claude uses `deniedMcpServers`, which removes local MCP servers and signed-in claude.ai connectors alike (verified in a real session: the denied connectors and all their tools leave the init catalog). It also writes a scoped tool deny for hosted connectors as a belt-and-braces fallback. If a hosted connector still appears in a fresh session, suggest **/mcp → connector → Disable** for that checkout. Codex uses project MCP and plugin switches in a **trusted** project. Only select MCP IDs registered in the Codex user config. The helper records the transport type and adds a dormant placeholder so Codex can start even where the server is not installed. Keep the transport for a given ID consistent across machines. Codex project `skills.config` rules did not remove user skills from the measured prompt and replace the user config array, so the helper does not write them. See [verification](../../tests/context-verification.md).

Review the changes and commit only the approved profile in `.ph-orch.json`, `.claude/settings.json` and/or `.codex/config.toml`. Do not stage unrelated settings or credentials. In orch-init, make them a second commit after the setup commit (its section 5). On its own, follow the project's commit rules. If a config path is ignored or mixed with local-only values, surface that before staging.

Start a fresh session to check the new catalog. Compare visible tool, server and skill counts with the same capture method before and after. Report what was measured and what remains a lower bound.
