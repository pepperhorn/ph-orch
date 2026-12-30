---
name: handoff
description: Write a handoff doc for shared understanding between agents or sessions. Works for Claude and Codex. Trigger whenever the user or an agent says "hand over", "handover", "hand off", "handoff", "handoff to <X>", "hand this to <X>", or "park this". Produces a committed, self-contained markdown doc in the project's handoffs folder and refers to it by path.
---

# handoff

"Hand over" or "handoff to" **always** means: write a handoff doc. A chat summary is not a handoff.

1. **Locate the paths.** Read `AGENTS.md` §1 for the docs dir, the handoffs dir, and the ledger. If there's no ph-orch block, use `docs/handoffs/` and `docs/wip/LEDGER.md`, create them if they're missing, and suggest running `/orch-init`.
2. **Identify the parts**:
   - **from**: you, e.g. `opus-lead`, `codex`, or `sonnet-impl`
   - **to**: the named receiver, or `future` for "park"
   - **type**: dispatch | quick | return | review | park | human
   - **NNNN**: the ledger ID from your brief or handoff. If there isn't one, the lead takes the ledger's "Next ID" and increments it; anyone else uses `adhoc` (the ledger has one writer). For a single task of a multi-task plan, the key `K` is `NNNN-tN`.
3. **Fill in** `<handoffs dir>/_TEMPLATE.md` → `YYYY-MM-DD-K-<slug>--<from>-to-<to>.md` (K = NNNN or NNNN-tN). Rules:
   - Assume the reader has **zero chat context**.
   - Link to specs, plans, and ADRs; don't paste them. Inline only what removes ambiguity.
   - Always include (type `quick` needs only the goal, owned files, acceptance criteria and verify commands): the goal; scope in and out; owned files; acceptance criteria; the exact verify commands; the current state (branch, last commit, what's done and not done, what was tried and failed); open questions.
   - Write down any decision made in conversation that isn't in a doc yet. Losing those is the main way handoffs fail.
   - Lead or spec author: search GBrain for the topic and put what matters, with page names, under "Known gotchas". Only the lead writes to it. Implementers and reviewers don't call it (AGENTS.md §8): put lessons under "For GBrain (lead to promote)".
4. **Commit it** (on your own branch if you're an implementer in a worktree, or on main and pushed if you're the lead). Worktree agents can only see committed files. If there's an open PR for this work, add the handoff path to the PR (`gh pr comment`).
5. **Ledger**: if you're the lead, update the row and log line. Otherwise don't read or edit it: the lead updates it from your return handoff.
6. **Reply** with the path and a 2–3 line summary. A return handoff also ends your final message with the template's `RESULT` line. If the receiver is a T3 agent, the dispatch brief should be just "Read AGENTS.md, then <path>.", except that a lead briefs implementers and reviewers with `orch-dispatch` §C and §E.

When *receiving* a handoff: before doing anything else, fill in its "Receiver ack" section with your restatement of the goal and any questions, and commit it on your branch. Three exceptions: in a swarm the ack goes at the top of your return handoff, a reviewer acknowledges in the opening of its review, and the lead through the ledger.
