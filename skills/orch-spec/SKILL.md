---
name: orch-spec
description: Write a spec (and optionally its plan) in conversation with the human (Claude or Codex) - grill first, then write, self-review, get a different-vendor spec review where required, and record the approved autonomy level. Also covers the lead opening a separate spec session on the `spec` route, running its spec review and merging its result. Use on "/orch-spec NNNN", "$orch-spec NNNN", "spec this", "let's spec 0007", "write the spec", when a spec-session brief names a `--lead-to-<author>.md` handoff, or when a session sends `spec NNNN review` or `spec NNNN ready`.
---

# orch-spec

A spec is worked out **with the human**, not written in one shot. Who runs it:
- **The lead**, inline in the main checkout. This is the default. Read `<DOCS>/LEAD.md` first. Change ledger rows with `orch-ledger set`, which commits and pushes. It can't add a row or set the `Autonomy` column, so edit those by hand and commit.
- **A spec session**: a separate top-level thread on the `spec` route, opened by the lead (section A) or started by the human. It works in its **own worktree on branch `spec/NNNN-<slug>`** and never commits to the main branch. The lead is the only writer there. It never edits the ledger, dispatches, reviews or merges.

## A. Opening a spec session (lead)
1. **Only when the human asks.** Open a session if the human asked for one for this item, or a standing authorisation for spec sessions is recorded in AGENTS.md or the ledger log. A route in the table is not a request. Otherwise write the spec inline and don't ask which they prefer: inline always works, and the question costs them a round trip.
2. Add or update the ledger row. Write `<DOCS>/handoffs/YYYY-MM-DD-NNNN-spec--lead-to-<author>.md` from the template, where `<author>` names the spec model (e.g. `opus`): goal, context, constraints, links, GBrain pages, any confirmed `orch-grill` summary, and the open questions for the human. Commit and push it.
3. Open the thread with `t3_thread_launch` on the resolved `spec` route (`LEAD.md` §Routing) with `workspaceStrategy: {type:"worktree", baseRef:"<MAIN>", branch:"spec/NNNN-<slug>", startFromOrigin:false}`. The message names the handoff path, your own thread id, and "Use the `orch-spec` skill." Never write a spec with a one-shot `delegate_task`.
4. Give the human the thread link. Set Waiting on to `human: spec session <link>` and end the turn.
5. On `spec NNNN review: …`: the session can't dispatch, so run section D for it.
6. On `spec NNNN ready: <handoff path> @ <sha>`: the branch must be linear, so `git rev-list --merges <MAIN>..<sha>` prints nothing (a merge commit can hide changes from the next check). Then list every path any commit on the branch touched, with renames split into delete and add: `git log --no-renames --name-only --format= <MAIN>..<sha> | sort -u`. Every path must be this item's spec, plan or `NNNN-spec` handoff. If any other path appears, even one reverted later, or the branch has a merge commit, don't merge: ask the author to rebuild the branch linearly with only those paths. If section D requires a review, the ledger log must also have one that still covers the spec at `<sha>`. If it doesn't, run section D before merging. Otherwise merge with `git merge --no-ff <sha>` and push.
7. After the merge:
   - **Autonomy.** Copy the spec's level to the row's `Autonomy` column and log it. For `item` or `e2e`, first confirm with `t3_thread_read` on the session's thread that the human set that level there, because a handoff is only another agent's word. If you can't confirm it, record `gated` and ask the human.
   - **Product vision.** Write the `PRODUCT.md` edits the return handoff lists as agreed, and update the summary on the GBrain project page.
   - **Status.** Set the row to `planned` if an approved plan came with it, otherwise `specced` and write the plan yourself before `orch-dispatch`. Set Waiting on to your next action.
   - Write the GBrain entry. Remove the worktree and branch.

## B. The session
1. **Context.** Read AGENTS.md, `<DOCS>/PRODUCT.md`, the ledger row, the handoff if there is one, related specs and ADRs, the code involved, and GBrain. Don't ask the human for anything you can read. A human-started session that finds itself in the main checkout first runs `git worktree add -b spec/NNNN-<slug> <path> <MAIN>` and works only in `<path>`.
2. **Grill.** Run the `orch-grill` skill to the end. If the handoff or ledger already holds a confirmed grill summary for this item, restate it and grill only premises or decisions that have changed.
3. **Write.** Fill `<DOCS>/specs/NNNN-<slug>.md` from the spec template. Present it a section at a time (Problem and Goals, Non-goals, behaviour, Constraints, Acceptance criteria) and get the human's OK or edits on each before the next. Small sections can go together. Carry the grill's decisions into the spec and the alternatives set aside into Non-goals or the decision record. Set the `Autonomy` header to the level from the grill, as a proposal (`gated` if there is none). Under Constraints, name any tripwire (`LEAD.md` §Tripwires) the item is expected to hit: approval covers only the ones the spec names, and the lead stops at the rest.
4. **Self-review** before asking for approval. Fix what you find inline:
   - No placeholders, "TBD", "similar to above" or unfinished sentences.
   - No contradictions between sections, or with an ADR or the code.
   - Every goal has at least one acceptance criterion, and every criterion is observable and testable.
   - Scope holds: nothing the grill deferred has crept back in, and Non-goals name what was cut.
   - Ambiguity: could two implementers read a requirement and build different things? If so, pin it down.
   - **Open questions are empty.** Resolve each with the human now, or move it to Non-goals or a named follow-up. An approved spec has none, because dispatch requires that.
5. **Spec review.** Run section D if it applies. Show the human anything it changed in a section they had already agreed.
6. **Approve.** Ask the human to approve the spec and its `Autonomy` level together. Say what the level lets the lead do without asking, and give the review verdict with how you handled its findings. If they choose `item` or `e2e` and no spec review has run, run section D first. On approval, set **Autonomy** to the level they chose and **Status** to `approved`, and commit on your branch (the main branch for the lead). This is the explicit instruction `LEAD.md` §Autonomy requires, for this item only, and only the human can raise it later. An inline lead then copies the level to the row's `Autonomy` column, logs it, and sets the row to `specced` with Waiting on its next action.
7. **Plan, if asked.** Write `<DOCS>/plans/NNNN-<slug>.md` from the plan template, run its self-review checklist, get the human's OK (not needed at `e2e`) and commit it on your branch.

**Stop hook.** If `lead-stop` blocks a spec session's turn (ledger rows, untracked PRs, anything else), reply in one line that the lead owns them and end the turn. Don't act on them. The hook releases after `STOP_MAX_BLOCKS` identical blocks.

## C. Hand back (spec session only)
Write `…-NNNN-spec--<author>-to-lead.md`: the spec path and status, the autonomy level the human set and your thread id (the lead checks it there), the spec review verdict and how you handled each finding, the plan path or "no plan", the decisions made and their reasons, the agreed edits to `PRODUCT.md` as exact text or "none", the agreed premises, the alternatives set aside, follow-ups, and a suggested task split. Commit it, then push your branch (`git push -u <REMOTE> spec/NNNN-<slug>`). Send the lead's thread one line with `t3_thread_send`: `spec NNNN ready: <handoff path> @ <git rev-parse HEAD>`. If the lead's thread is gone, tell the human to pass that line on.

Final message: the spec path and status, the plan path if written, the return handoff path, the branch and its head SHA.

## D. Spec review (before approval)
One read-only reviewer from a **different vendor than the author** reads the spec before the human approves it. An outside model sees gaps the author reads past, and they are cheapest to fix before a plan exists.

**Required** when either holds, optional otherwise:
- the item touches schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion
- its proposed autonomy is `item` or `e2e`, because the human then won't see each PR before it merges

**A spec session can't dispatch, so it asks the lead.** Commit the draft and send the lead's thread one line with `t3_thread_send`: `spec NNNN review: <spec path> @ <commit sha> author <vendor>/<model>`. End the turn. The lead runs the steps below and sends the report back. If the lead's thread is gone, tell the human to pass the line on.

**The lead runs it:**
1. Work from the commit that holds the draft (inline, commit it first with Status `draft`). Record the commit and the spec's blob SHA: `git rev-parse <commit>:<spec path>`.
2. Start a fresh `delegate_task` with `role:"review"`, `isolation:"worktree"` and `clientRequestId: "NNNN-specreview-rN"`. Pick the route from `LEAD.md` §Review routing and tiers. If no other vendor resolves, a required review is blocked. Tell the human, and don't substitute a same-vendor one. Brief:
   ```
   You are a reviewer. Do not edit files. Run `git switch --detach <commit>` and check that `git rev-parse HEAD:<spec path>` is <blob sha>.
   Review the spec at <spec path> before the human approves it. Read AGENTS.md, <DOCS>/PRODUCT.md, and the ADRs, docs and code the spec relies on.
   Look for contradictions (inside the spec, or with an ADR or the code), acceptance criteria that can't be tested, missing edge cases, and requirements two implementers could read differently.
   Give each finding a severity, evidence (spec section or file:line) and a fix, and say whether it is factual or needs the human's decision.
   Earlier rounds: <findings and how each was handled, or none>. Don't raise again anything already resolved.
   State what you covered, what you couldn't check, the blob SHA you reviewed, and `Verdict: APPROVED | REVISE`.
   End your final message with this line: REVIEW NNNN verdict=<APPROVED|REVISE> sha=<commit> url=none
   ```
3. Set Waiting on to `review <clientRequestId>`, log the full `taskId` and `childThreadId`, and end the turn.
4. When it returns, log `Spec review: <verdict>, reviewer <vendor>, spec blob <sha>` and remove the review worktree. A failed run, or one with no verdict, doesn't count as a review. For a spec session, send it the full report with `t3_thread_send` and set Waiting on back to `human: spec session <link>`. Inline, set it to `human: spec approval`.

**The author handles the findings.** Fix factual ones inline. Turn any that need a decision into a question for the human, with your recommendation, and don't settle it yourself. Reject a wrong one with a reason. A `REVISE` is settled when every finding is fixed, answered or rejected.

**When to review again.** Any edit after the reviewed blob that changes acceptance criteria, scope or a contract needs a fresh review, including an edit that fixes a finding. Compare with `git diff <reviewed blob> <commit>:<spec path>`. Other edits, such as wording or the Status and Autonomy fields, keep the verdict. After 3 rounds without `APPROVED`, take what is left to the human.

---
The section-by-section writing and self-review draw on `brainstorming` and `writing-plans` from [superpowers](https://github.com/obra/superpowers) (c) 2025 Jesse Vincent, MIT. See `licenses/` in the kit.
