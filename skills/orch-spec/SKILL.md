---
name: orch-spec
description: Write a spec (and optionally its plan) in conversation with the human (Claude or Codex) - grill first, then write, self-review, get a different-vendor spec review where required, and record the approved autonomy level. Also covers the lead opening a separate spec session on the `spec` route and merging its result. Use on "/orch-spec NNNN", "$orch-spec NNNN", "spec this", "let's spec 0007", "write the spec", when a spec-session brief names a `--lead-to-<author>.md` handoff, or when a session sends `spec NNNN ready`.
---

# orch-spec

A spec is worked out **with the human**, not written in one shot. Who runs it:
- **The lead**, inline in the main checkout. This is the default. Read `<DOCS>/LEAD.md` first. If the item has no ledger row, add one by hand first (`proposed`, Waiting on `human: spec`). Change rows with `orch-ledger set`, which commits and pushes, and refuses while the local main branch has unpushed commits. So **push every commit you make on the main branch right away**, before the next `orch-ledger` call.
- **A spec session**: a separate top-level thread on the `spec` route, opened by the lead (section A) or started by the human. It works in its **own worktree on branch `spec/NNNN-<slug>`** and never commits to the main branch. The lead is the only writer there. It never reads or edits the ledger, reviews or merges. The one thing it may dispatch is the spec review in section D.

## A. Opening a spec session (lead)
1. **Only when the human asks.** Open a session if the human asked for one for this item, or a standing authorisation for spec sessions is recorded in AGENTS.md or the ledger log. A route in the table is not a request. Otherwise write the spec inline and don't ask which they prefer: inline always works, and the question costs them a round trip.
2. Add or update the ledger row. Write `<DOCS>/handoffs/YYYY-MM-DD-NNNN-spec--lead-to-<author>.md` from the template, where `<author>` names the spec model (e.g. `opus`): goal, context and confirmed decisions (include what the ledger row holds, because the session doesn't read the ledger), constraints, links, GBrain pages, any confirmed `orch-grill` summary, and the open questions for the human. Commit and push it.
3. Open the thread with `t3_thread_launch` on the resolved `spec` route (`LEAD.md` §Routing) with `workspaceStrategy: {type:"worktree", baseRef:"<MAIN>", branch:"spec/NNNN-<slug>", startFromOrigin:false}`. The message names the handoff path, your own thread id, and "Use the `orch-spec` skill." Never write a spec with a one-shot `delegate_task`.
4. Give the human the thread link. Set Waiting on to `human: spec session <link>` and end the turn.
5. On `spec NNNN ready: <handoff path> @ <sha>`: the branch must be linear, so `git rev-list --merges <MAIN>..<sha>` prints nothing (a merge commit can hide changes from the next check). Then list every path any commit on the branch touched, with renames split into delete and add: `git log --no-renames --name-only --format= <MAIN>..<sha> | sort -u`. Every path must be this item's spec, plan or `NNNN-spec` handoff. If any other path appears, even one reverted later, or the branch has a merge commit, don't merge: ask the author to rebuild the branch linearly with only those paths.
6. **Check the spec review before merging.** Decide for yourself whether section D requires one. If it does, confirm the review the handoff names by reading that review's thread with `t3_thread_read`: it must meet the gate in section D for the spec at `<sha>`. If it is missing, failed or stale, don't merge, and don't run the review yourself, because the human would have approved a spec nobody had reviewed. Send the session's thread the reason and ask it to set **Status** back to `draft`, run section D, get the human's approval again and hand back again. Set Waiting on to `human: spec session <link>`.
7. Merge with `git merge --no-ff <sha>` and push. Then:
   - **Spec review.** Log it in the form given in section D.
   - **Autonomy.** The handoff reports the level the human chose. For `item` or `e2e`, confirm with `t3_thread_read` on the session's thread that the human set it there, because a handoff is only another agent's word. Then record it with `orch-ledger set NNNN --autonomy <level> --log "<level and where the human set it>"`. If you can't confirm it, record `gated` and ask the human.
   - **Product vision.** Write the `PRODUCT.md` edits the return handoff lists as agreed, commit and push them, and update the summary on the GBrain project page.
   - **Status.** Set the row to `planned` if an approved plan came with it, otherwise `specced` and write the plan yourself before `orch-dispatch`. Set Waiting on to your next action.
   - Write the GBrain entry. Remove the session's worktree and branch with `orch-cleanup` (`orch-dispatch` "Safe removal"; `--safe` is `<REMOTE>/<MAIN>`). Do the same for each review worktree the handoff names, with its reviewed SHA as `--safe`.
8. **Quick exit.** If the session sends `quick NNNN: …` instead, the grill found a quick-lane item and there is no spec to merge. Take row NNNN itself through `orch-dispatch` §Q, which also clears the spec-session wait, and don't allocate a new number. A second row would leave this one waiting on the human for good.

## B. The session
1. **Context.** Read AGENTS.md, `<DOCS>/PRODUCT.md`, the handoff if there is one, related specs and ADRs, the code involved, and GBrain. Don't ask the human for anything you can read. The lead, inline, also reads the ledger row and may delegate lookups. A spec session does neither: it takes the row's context and confirmed decisions from the lead's handoff, or from the human if there is none, and does its own read-only lookups. A human-started session that finds itself in the main checkout first runs `git worktree add -b spec/NNNN-<slug> <path> <MAIN>` and works only in `<path>`.
2. **Grill.** Run the `orch-grill` skill to the end. If the handoff (or, for the lead, the ledger) already holds a confirmed grill summary for this item, restate it and grill only premises or decisions that have changed. A grill that ends at `quick` leaves this skill: take its quick-lane exit and write no spec.
3. **Write.** Fill `<DOCS>/specs/NNNN-<slug>.md` from the spec template. Present it a section at a time (Problem and Goals, Non-goals, behaviour, Constraints, Acceptance criteria) and get the human's OK or edits on each before the next. Small sections can go together. Carry the grill's decisions into the spec and the alternatives set aside into Non-goals or the decision record. Set the `Autonomy` header to the level from the grill, as a proposal (`gated` if there is none). Under Constraints, name any tripwire (`LEAD.md` §Tripwires) the item is expected to hit. Approval covers doing the work the spec names, and the lead stops at the rest. It never covers the merge: the human still decides that one.
4. **Self-review** before asking for approval. Fix what you find inline:
   - No placeholders, "TBD", "similar to above" or unfinished sentences.
   - No contradictions between sections, or with an ADR or the code.
   - Every goal has at least one acceptance criterion, and every criterion is observable and testable.
   - Scope holds: nothing the grill deferred has crept back in, and Non-goals name what was cut.
   - Ambiguity: could two implementers read a requirement and build different things? If so, pin it down.
   - **Open questions are empty.** Resolve each with the human now, or move it to Non-goals or a named follow-up. An approved spec has none, because dispatch requires that.
5. **Spec review.** Run section D if it applies, and stay here until its gate is met. Show the human anything the review changed in a section they had already agreed.
6. **Approve.** Ask the human to approve the spec and its `Autonomy` level together. Say what the level lets the lead do without asking, that the repo's merge policy still decides each merge (`LEAD.md` §Merge policy), and give the review verdict with how you handled each finding.
   - If the human raises the level or asks for an edit, the spec is still a `draft`. Commit any edit (an inline lead pushes it), apply section D to the new level and text, and if that needs a review, go back to step 5 and ask for approval again afterwards.
   - On approval, set **Autonomy** to the level they chose and **Status** to `approved`, both as the first bare word after the label (the merge gate reads them), and commit on your branch. An inline lead commits on the main branch and pushes. This is the explicit instruction `LEAD.md` §Autonomy requires, for this item only, and only the human can raise it later.
   - An inline lead then runs `orch-ledger set NNNN --status specced --autonomy <level> --waiting "<next action>" --log "<level and that the human set it>"`.
7. **Plan, if asked.** Write `<DOCS>/plans/NNNN-<slug>.md` from the plan template, with a **Stands alone** line for every task (the merge gate sizes PRs by it), run its self-review checklist, get the human's OK (not needed at `e2e`) and commit it on your branch. An inline lead pushes it, then runs `orch-ledger set NNNN --status planned --waiting "lead: dispatch"`.

**Stop hook.** If `lead-stop` blocks a spec session's turn (ledger rows, untracked PRs, anything else), reply in one line that the lead owns them and end the turn. Don't act on them. The hook releases after `STOP_MAX_BLOCKS` identical blocks.

## C. Hand back (spec session only)
Write `…-NNNN-spec--<author>-to-lead.md`: the spec path and status, the autonomy level the human set and your thread id (the lead checks it there), the spec review (verdict, reviewer vendor, spec blob SHA, the review's `childThreadId`, and how you handled each finding) or why none was required, the plan path or "no plan", the decisions made and their reasons, the agreed edits to `PRODUCT.md` as exact text or "none", the agreed premises, the alternatives set aside, follow-ups, and a suggested task split. Commit it, then push your branch (`git push -u <REMOTE> spec/NNNN-<slug>`). Send the lead's thread one line with `t3_thread_send`: `spec NNNN ready: <handoff path> @ <git rev-parse HEAD>`. If the lead's thread is gone, tell the human to pass that line on.

Final message: the spec path and status, the plan path if written, the return handoff path, the branch and its head SHA.

## D. Spec review (before approval)
One read-only reviewer from a **different vendor than the author** reads the spec before the human approves it. An outside model sees gaps the author reads past, and they are cheapest to fix before a plan exists.

**Required** when either holds, optional otherwise:
- the item touches schema or migrations, auth or secrets, payments, public APIs, concurrency, or data deletion
- its autonomy, proposed or chosen at approval, is `item` or `e2e`, because the human then sees less of the work before it merges

**The gate.** Don't ask the human for final approval until a required review meets all of these. Until then the spec stays `draft` and pending review:
- the run finished, and a reviewer from a different vendor returned `APPROVED` or `REVISE`. `BLOCKED` never meets the gate
- it covers the current draft. Commit the draft first, so `git status --porcelain -- <spec path>` prints nothing, then compare that commit with the reviewed revision: `git diff <reviewed blob> <commit>:<spec path>`. The diff doesn't show uncommitted edits, staged or not. The review is stale if the diff changes acceptance criteria, scope or a contract, including an edit that fixes a finding. Only the Status and Autonomy fields and wording edits that preserve the meaning are exempt. Any doubt about criteria, scope or a contract means another review
- every finding has a disposition: fixed, answered by the human, or rejected with a reason

**The author runs it**, whether that is the lead inline or a spec session. For a spec session this is the only `delegate_task` it may make.
1. Commit the draft with Status `draft` (an inline lead pushes it). Record the commit and the spec's blob SHA: `git rev-parse <commit>:<spec path>`.
2. Start a fresh `delegate_task` with `role:"review"`, `isolation:"worktree"` and `clientRequestId: "NNNN-specreview-rN"`. Pick the route from `LEAD.md` §Review routing and tiers. If no other vendor resolves, a required review is blocked and the spec stays pending. Tell the human, and don't substitute a same-vendor one. Brief:
   ```
   You are a reviewer. Do not edit files. Run `git switch --detach <commit>` and check that `git rev-parse HEAD:<spec path>` is <blob sha>.
   Review the spec at <spec path> before the human approves it. Read AGENTS.md, <DOCS>/PRODUCT.md, and the ADRs, docs and code the spec relies on.
   Look for contradictions (inside the spec, or with an ADR or the code), acceptance criteria that can't be tested, missing edge cases, and requirements two implementers could read differently.
   Give each finding a severity, evidence (spec section or file:line) and a fix, and say whether it is factual or needs the human's decision.
   Earlier rounds: <findings and how each was handled, or none>. Don't raise again anything already resolved.
   Bulletin: `git fetch <REMOTE>`, then `git show <REMOTE>/<MAIN>:<DOCS>/handoffs/NNNN-notes.md`. Missing means no notes.
   Lead thread: <lead thread id, or none>. Don't wait for answers: settle what is unclear yourself and note it under what you couldn't check.
   State what you covered, what you couldn't check, the blob SHA you reviewed, and `Verdict: APPROVED | REVISE`.
   `BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
   End your final message with exactly this line: REVIEW NNNN verdict=<APPROVED|REVISE|BLOCKED> sha=<commit> url=none
   ```
3. End the turn. An inline lead first runs `orch-ledger set NNNN --waiting "review <clientRequestId>" --log "…"`, which logs the full `taskId` and `childThreadId`.
4. When it returns, record the verdict (step 6), then have the review worktree and its local branch removed with `orch-cleanup`, run in the main checkout (`orch-dispatch` "Safe removal"; `--safe` is the reviewed commit). An inline lead does it directly and reports anything it keeps. A spec session works only in its own worktree, so it gives the lead the reviewer's worktree path, branch and reviewed SHA in the return handoff, and the lead does it. If the run failed, gave no verdict, returned `BLOCKED` or reviewed another blob, fix the cause and start a new round.
5. Handle the findings. Fix factual ones inline. Turn any that need a decision into a question for the human, with your recommendation, and don't settle it yourself. Reject a wrong one with a reason. Then commit the revised draft (an inline lead pushes it) and check the gate against that commit. If the review is stale, start the next round from it.
6. The ledger log records `Spec review: <verdict>, reviewer <vendor>, spec blob <sha>`. An inline lead logs it when the review returns, and sets Waiting on to `human: spec approval` only once the gate is met, or `lead: spec review` until then. A spec session puts the same facts in its return handoff and the lead logs them.

After 3 rounds without `APPROVED`, stop and take the open findings to the human. Their answers settle the findings but don't replace a required review: if the edits make it stale, it needs another round before approval.

After approval, an edit that would make the review stale, or a raise to `item` or `e2e` with no review that covers the spec, puts the spec back to `draft` for review and fresh approval.

---
The section-by-section writing and self-review draw on `brainstorming` and `writing-plans` from [superpowers](https://github.com/obra/superpowers) (c) 2025 Jesse Vincent, MIT. See `licenses/` in the kit.
