---
name: orch-spec
description: Write a spec (and optionally its plan) in conversation with the human (Claude or Codex) - grill first, then write and self-review. Also covers the lead opening a separate spec session on the `spec` route and merging its result. Use on "/orch-spec NNNN", "$orch-spec NNNN", "spec this", "let's spec 0007", "write the spec", or when a spec-session brief names a `--lead-to-<author>.md` handoff.
---

# orch-spec

A spec is worked out **with the human**, not written in one shot. Who runs it:
- **The lead**, inline in the main checkout. This is the default, and always the fallback.
- **A spec session**: a separate top-level thread on the `spec` route, opened by the lead (section A) or started by the human. It works in its **own worktree on branch `spec/NNNN-<slug>`** and never commits to the main branch. The lead is the only writer there. It never edits the ledger, dispatches, reviews or merges.

## A. Opening a spec session (lead)
1. **Permission first.** Open a session only if the human asked for one for this item, or a standing authorisation for spec sessions is recorded in AGENTS.md or the ledger log. A route in the table is not permission. Otherwise ask once ("spec inline, or open a `<model>` spec session?") and run inline if the human doesn't want a thread.
2. Add or update the ledger row. Write `<DOCS>/handoffs/YYYY-MM-DD-NNNN-spec--lead-to-<author>.md` from the template, where `<author>` names the spec model (e.g. `opus`): goal, context, constraints, links, GBrain pages, any confirmed `orch-grill` summary, and the open questions for the human. Commit and push it.
3. Open the thread with `t3_thread_launch` on the resolved `spec` route with `workspaceStrategy: {type:"worktree", baseRef:"<MAIN>", branch:"spec/NNNN-<slug>", startFromOrigin:false}`. The message names the handoff path, your own thread id, and "Use the `orch-spec` skill." Never write a spec with a one-shot `delegate_task`.
4. Give the human the thread link. Set Waiting on to `human: spec session <link>`, commit the ledger and end the turn.
5. On `spec NNNN ready: <handoff path> @ <sha>`: the branch must be linear, so `git rev-list --merges <MAIN>..<sha>` prints nothing (a merge commit can hide changes from the next check). Then list every path any commit on the branch touched, with renames split into delete and add: `git log --no-renames --name-only --format= <MAIN>..<sha> | sort -u`. Every path must be this item's spec, plan or `NNNN-spec` handoff. If any other path appears, even one reverted later, or the branch has a merge commit, don't merge: ask the author to rebuild the branch linearly with only those paths. Otherwise merge with `git merge --no-ff <sha>` and push. Then set the row to `planned` if an approved plan came with it, otherwise `specced` and write the plan yourself before `orch-dispatch`. Write the GBrain entry. Remove the worktree and branch once merged.

## B. The session
1. **Context.** Read AGENTS.md, the ledger row, the handoff if there is one, related specs and ADRs, the code involved, and GBrain. Don't ask the human for anything you can read. A human-started session that finds itself in the main checkout first runs `git worktree add -b spec/NNNN-<slug> <path> <MAIN>` and works only in `<path>`.
2. **Grill.** Run the `orch-grill` skill to the end. If the handoff or ledger already holds a confirmed grill summary for this item, restate it and grill only premises or decisions that have changed.
3. **Write.** Fill `<DOCS>/specs/NNNN-<slug>.md` from the spec template. Present it a section at a time (Problem and Goals, Non-goals, behaviour, Constraints, Acceptance criteria) and get the human's OK or edits on each before the next. Small sections can go together. Carry the grill's decisions into the spec and the alternatives set aside into Non-goals or the decision record.
4. **Self-review** before asking for approval. Fix what you find inline:
   - No placeholders, "TBD", "similar to above" or unfinished sentences.
   - No contradictions between sections, or with an ADR or the code.
   - Every goal has at least one acceptance criterion, and every criterion is observable and testable.
   - Scope holds: nothing the grill deferred has crept back in, and Non-goals name what was cut.
   - Ambiguity: could two implementers read a requirement and build different things? If so, pin it down.
   - **Open questions are empty.** Resolve each with the human now, or move it to Non-goals or a named follow-up. An approved spec has none, because dispatch requires that.
5. **Approve.** When the human approves, set **Status** to `approved` and commit on your branch.
6. **Plan, if asked.** Write `<DOCS>/plans/NNNN-<slug>.md` from the plan template, run its self-review checklist, get the human's OK and commit it on your branch.

**Stop hook.** If `lead-stop` blocks a spec session's turn (ledger rows, untracked PRs, anything else), reply in one line that the lead owns them and end the turn. Don't act on them. The hook releases after `STOP_MAX_BLOCKS` identical blocks.

## C. Hand back (spec session only)
Write `…-NNNN-spec--<author>-to-lead.md`: the spec path and status, the plan path or "no plan", the decisions made and their reasons, the agreed premises, the alternatives set aside, follow-ups, and a suggested task split. Commit it, then push your branch (`git push -u <REMOTE> spec/NNNN-<slug>`). Send the lead's thread one line with `t3_thread_send`: `spec NNNN ready: <handoff path> @ <git rev-parse HEAD>`. If the lead's thread is gone, tell the human to pass that line on.

Final message: the spec path and status, the plan path if written, the return handoff path, the branch and its head SHA.

---
The section-by-section writing and self-review draw on `brainstorming` and `writing-plans` from [superpowers](https://github.com/obra/superpowers) (c) 2025 Jesse Vincent, MIT. See `licenses/` in the kit.
