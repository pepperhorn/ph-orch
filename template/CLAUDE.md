<!-- ph-orch:begin v14 — managed by orch-init -->
@AGENTS.md

## Claude-specific notes

- **As lead**, read `{{DOCS}}/LEAD.md` before anything else. Use the `orch-dispatch` and `orch-sweep` skills. Ask the human questions with AskUserQuestion, but only decisions that are theirs. Do read-only research (repos, packages, GBrain, docs) without asking first (LEAD.md §Autonomy). Dispatch through T3 `delegate_task`, not the native Agent tool, because native subagents can't target Codex or apply T3 model options. Native subagents are fine for read-only research. Never use them to edit code in the main checkout.
- **Mybuddy relays (lead).** Follow LEAD.md §Mybuddy relays to verify a relay before treating it as the human's decision.
- **Swarms (lead).** Use `orch-swarm` only when the human requests or agrees to swarm an item, or the item's autonomy level is `e2e` and the skill's criteria hold.
- **Specs**: grill with `orch-grill`, then write with `orch-spec`. In a spec session (its own worktree on a `spec/` branch), you are the spec author, not the lead.
- **Hooks** guard the main checkout: `lead-guard` denies edits outside the lead's paths (and pushes of code commits), `lead-post` flags code that a shell command changed or committed, and `lead-stop` blocks the configured lead harness while ledger rows or open PRs need it. As lead, a block means act on what it lists (dispatch, review, merge, close, or set Waiting on to `human: <why>`). A spec author follows `orch-spec` instead. Don't argue with it or work around it.
- **As implementer or reviewer**, your brief is the handoff doc whose path you were given, not this conversation. The `.claude/agents/orch-implementer.md` and `orch-reviewer.md` definitions encode the same rules for native use. You don't read the ledger or `LEAD.md`, and you don't call GBrain.
- Don't poll async tasks. The completion notification wakes this thread.
<!-- ph-orch:end -->
