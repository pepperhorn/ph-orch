---
name: orch-spec
description: Write a spec (and optionally its plan) in conversation with the human (Claude or Codex) - grill first, then write and self-review. Also covers the lead opening a separate spec session on the `spec` route and taking its result back. Use on "/orch-spec NNNN", "$orch-spec NNNN", "spec this", "let's spec 0007", "write the spec", or when a spec-session brief names a `--lead-to-<x>.md` handoff.
---

# orch-spec

A spec is worked out **with the human**, not written in one shot. Who runs it:
- **The lead**, inline, when the lead already runs on the `spec` route's model (AGENTS.md §2) or the human asks the lead to spec.
- **A spec session**: a separate top-level thread on the `spec` route, opened by the lead (section A) or started by the human. It writes docs only. It never edits the ledger, dispatches, reviews or merges. If `lead-stop` blocks the end of its turn over ledger rows, reply that the lead owns them and end the turn.

## A. Opening a spec session (lead)
1. Add or update the ledger row. Write `<DOCS>/handoffs/YYYY-MM-DD-NNNN-spec--lead-to-<author>.md` from the template, where `<author>` names the spec model (e.g. `opus`): goal, context, constraints, links, GBrain pages, and the open questions for the human. Commit and push it.
2. Open a new top-level thread with `t3_thread_launch` on the resolved `spec` route, in the main checkout, with no worktree. The message names the handoff path, your own thread id, and "Use the `orch-spec` skill." Opening it this way is the human's standing request for the route. Don't use a one-shot `delegate_task` for a spec.
3. Give the human the thread link. Set Waiting on to `human: spec session <link>`, commit the ledger and end the turn.
4. When `spec NNNN ready: <path>` arrives, read the return handoff and the spec at the commit it names. Set the row to `specced` (or `planned`), write the GBrain entry, and continue with `orch-dispatch`.

## B. The session
1. **Context.** Read AGENTS.md, the ledger row, the handoff if there is one, related specs and ADRs, the code involved, and GBrain. Don't ask the human for anything you can read.
2. **Grill.** Run the `orch-grill` skill to the end, including the human's confirmation of shared understanding.
3. **Write.** Fill `<DOCS>/specs/NNNN-<slug>.md` from the spec template. Present it a section at a time (Problem and Goals, Non-goals, behaviour, Constraints, Acceptance criteria) and get the human's OK or edits on each before the next. Small sections can go together. Carry the grill's decisions into the spec and its set-aside alternatives into Non-goals or the decision record. Leave nothing to "TBD". An open question either goes back to the human now or is listed under Open questions with who decides it.
4. **Self-review** before asking for approval. Fix what you find inline:
   - No placeholders, "TBD", "similar to above" or unfinished sentences.
   - No contradictions between sections, or with an ADR or the code.
   - Every goal has at least one acceptance criterion, and every criterion is observable and testable.
   - Scope holds: nothing the grill deferred has crept back in, and Non-goals name what was cut.
   - Ambiguity: could two implementers read a requirement and build different things? If so, pin it down.
5. **Approve.** When the human approves, set **Status** to `approved`. Commit and push only your own paths (`git add <spec> [<plan>] <handoff>`, never `git add -A`), pulling with `--rebase` first. The lead may be committing in the same checkout.
6. **Plan, if asked.** Write `<DOCS>/plans/NNNN-<slug>.md` from the plan template and run its self-review checklist before handing back.

## C. Hand back (spec session only)
Write `…-NNNN-spec--<author>-to-lead.md`: the decisions made and their reasons, the agreed premises, the alternatives set aside, open items, and a suggested task split. Commit and push it. Then send the lead's thread one line with `t3_thread_send`: `spec NNNN ready: <handoff path>`. If the lead's thread is gone, tell the human to pass that line on.

Final message: the spec path, its status, the plan path if written, and the return handoff path.

---
The section-by-section writing and self-review draw on `brainstorming` and `writing-plans` from [superpowers](https://github.com/obra/superpowers) (c) 2025 Jesse Vincent, MIT. See `licenses/` in the kit.
