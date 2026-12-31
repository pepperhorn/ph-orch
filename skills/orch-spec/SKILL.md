---
name: orch-spec
description: Lead and architect playbook for grilling, writing, challenging and approving a spec and plan with the human. Use on "/orch-spec NNNN", "$orch-spec NNNN", "spec this", "let's spec 0007", "write the spec", or a spec handoff or return.
---

# orch-spec

One architect owns the spec, plan and revisions through closure. Read AGENTS.md. The lead also reads <DOCS>/LEAD.md.

## A. Assign, relay and receive (lead)

**Start.** Only projects upgraded from pre-v15 need authorship consent (orch-init §2). Hold their new plans at `human: routing` until they agree. New setups proceed on confirmed routes. Create or reuse proposed row NNNN. Handoff `<DOCS>/handoffs/YYYY-MM-DD-NNNN-spec--lead-to-<author>.md`: goal, row, constraints, links, GBrain pages, decisions, confirmed grill summary and questions. Push its commit and row edits before `orch-ledger`. Pin base and target (LEAD.md §Routing). Pass saved options as an object.

```json
{ "title": "NNNN architect", "role": "design", "isolation": "worktree", "mode": "async", "clientRequestId": "NNNN-architect",
  "target": { "providerInstanceId": "<instance>", "model": "<resolved model>", "options": "<saved options>" }, "task": "<brief below>" }
```

```
You are the architect for NNNN. Read AGENTS.md and <handoff path> at <base>, then run orch-spec §§B–C. Use only this worktree.
Start with `git switch -c spec/NNNN-<slug> <base>`. Own only this item's spec, plan and spec handoffs. Leave the ledger, project records, review launches and merges to the lead.
Lead thread: <lead thread id>. Original request and corrections: <human's words in order, secrets redacted>. Yield after one grill batch. Wait for the lead's reply or a verified direct human turn.
```

Log threads holding the original request and ordered corrections, including later corrections. Use `t3_thread_read` on those threads for review. Log task/thread IDs, vendor, worktree, starting and spec branches, base and role=<name> provider=<instance> model=<resolved id> effort=<value> (none if absent). On a lost launch reply, check the assignment before retrying its clientRequestId. Keep the worktree and resume via `t3_thread_send` for questions, suggestions, findings and revisions. Relay each batch intact, once each way, through summary, section sign-offs, review changes and approvals. Wait after each batch. Set `child <clientRequestId>` or `human: <decision>`. Link the child for direct conversation on request or standing consent. Verify those human turns and log decisions. LEAD.md §Autonomy governs authority and its narrow exception.

**Recovery.** Recover a lost thread on the same model. If the premise fails, stop dependent work. A switch needs a human decision (backups too). Confirm the old writer is stopped and retired before replacing it. Verify the item branch tip. Commit and push a recovery handoff to main with decisions, rationale, alternatives, open findings, verified tip and next action. Confirm a different-vendor challenger for the replacement, overriding the item's challenge route if needed. Reopen a redesign as `draft`. Log both assignments.

Use the design settings with fresh ID `NNNN-architect-rN`. Keep scope and relay rules. Replace the start of the brief:

```
Run `git fetch <REMOTE>`. Read the pushed handoff with `git show <REMOTE>/<MAIN>:<handoff path>`.
Run `git switch -c spec/NNNN-<slug>-rN --no-track <verified tip>`. Stop if it fails. Publish to the item's remote branch as in §C.
```

**Quick exit.** Confirm the grill summary. On `quick NNNN: …`, reuse that row in orch-dispatch §Q to clear the wait. No spec to merge.

**Handback.** On `spec NNNN ready: <handoff path> @ <sha>`, fetch the item branch. Verify tip and base. Require empty `git rev-list --merges <MAIN>..<sha>`. Check `git log --no-renames --name-only --format= <MAIN>..<sha> | sort -u`: only this item's spec, plan and NNNN-spec handoffs, even for reverted changes. On failure give the current architect the observed tip's full SHA and request a linear rebuild within those paths.

Read the handoff at that SHA. Require no open questions. Verify actual human approval of the text and autonomy together and, below `e2e`, the plan sign-off. Use `t3_thread_read` to check §D's verdict, independence, dispositions and freshness, including required plan reviews. Hold the merge on missing, failed or stale evidence. Tell the architect why, set the wait and reopen the draft for review and approval. A handoff or another agent's message can't approve anything. If the human's autonomy level can't be confirmed, record `gated` and ask.

With the checks met, run `git merge --no-ff <sha>` and push. Log the review evidence. Apply newly agreed PRODUCT.md edits, commit and push them and update the GBrain project page and spec entry. On first spec approval record status, wait and level:

```bash
orch-ledger set NNNN --status specced --autonomy <level> --waiting "<next action>" --log "<level and that the human set it>"
```

For the initial approved plan, run `orch-ledger set NNNN --status planned --waiting "lead: dispatch" --log "<plan blob and verified approval or e2e>"`. After dispatch keep the item status, log approval and any confirmed level change, and restore the applicable wait. Keep the architect through closure or quick exit. Then use orch-dispatch "Safe removal" at live remote main. Report kept work.

## B. Grill, write and prepare approval (architect)

1. Read the selected stack lines in AGENTS.md with PRODUCT.md, then the handoff, related specs, ADRs, code and GBrain. Look up facts. Take row context from the handoff. Run orch-grill one batch per turn. Restate a confirmed summary and revisit only changed premises or decisions. Follow its quick exit before writing anything.
2. Use the spec template. Get section sign-offs in order: Problem and Goals, Non-goals, behaviour, Constraints, Acceptance criteria. Group small sections. Record reasons, alternatives, proposed autonomy (default `gated`) and tripwires (LEAD.md §Tripwires). Approval covers named work. It never covers the merge.
3. Self-review: remove placeholders, contradictions and ambiguous requirements. Map each goal to observable acceptance. Keep deferred scope out. Resolve open questions with the human or move them to Non-goals or a named follow-up. An approved spec has none.
4. Before sending a SHA, commit all edits and require empty `git status --porcelain` here. Push the draft and send commit and blob for §D. Reconcile by ID and show changes to agreed sections. Once §D clears, ask via the lead or linked thread for spec and autonomy approval together. Include dispositions, level permissions and merge limits. An edit or proposed raise returns to `draft`. Recheck §D before asking again. Stale or missing coverage needs review and fresh approval. Only the human raises the level.
5. On approval set **Status** to `approved` and **Autonomy** to `gated`, `item` or `e2e` as the first bare word after each label. The gate reads them. Commit on your branch.
6. Write the plan when commissioned. Use the template and its self-review, including each task's Stands alone and the last task into main as Final check. The lead checks orch-dispatch §A and runs any required reviews before dispatch. Below `e2e`, get human plan sign-off and repeat after edits unless the human explicitly included meaning-preserving wording fixes. Log both revisions and the reason with the lead. Any doubt needs sign-off. Required reviews cover every new blob even under the wording exception. Send swarm revisions through these same checks.

**Stop hook.** If lead-stop lists lead work, say in one line that the lead owns it and end the turn. It releases after STOP_MAX_BLOCKS identical blocks.

Extract independently testable mechanical tasks using dispatch §S. Give each candidate its estimate, pattern or reproducer, and deterministic check.

## C. Hand back (architect)

Return `…-NNNN-spec--<author>-to-lead.md` with spec path/status, human approval turns, autonomy, plan path/sign-off or "no plan", and review threads, vendors, verdicts, blobs and dispositions (or why plan review was optional). Give decisions, reasons, premises, alternatives, follow-ups, task split and exact agreed PRODUCT.md edits or "none". Commit and check clean (§B).

Fast-forward with `git push <REMOTE> HEAD:spec/NNNN-<slug>`. Only the current architect publishing a rebuild under §A may use `git push --force-with-lease=refs/heads/spec/NNNN-<slug>:<observed tip> <REMOTE> HEAD:spec/NNNN-<slug>`. On rejection stop and tell the lead.

Send the lead `spec NNNN ready: <handoff path> @ <git rev-parse HEAD>` via t3_thread_send or the human if the thread is gone. Report paths, branch and SHA.

## D. Spec review (before approval)

The lead challenges every planned draft, including gated, and required plans (orch-dispatch §A). Specs stay `draft` until review and human approval.

1. Pin the pushed commit and document blob. Record `git rev-parse <commit>:<spec path>`. For a plan pin the spec revision too. Choose a fresh `challenge` seat independent of the actual author. For a required plan add `outside`, a second independent vendor distinct from the first. Use LEAD.md §Routing for legacy targets, vendor checks and outages. With only one independent vendor for a plan log `single-seat`. If none resolves, hold and tell the human.
2. Start all seats in one turn with `delegate_task`, `role:"review"`, `isolation:"worktree"` and clientRequestId `NNNN-specreview-rN` or `NNNN-planreview-rN-a` / `-b`. Budget one fresh read per seat. Send requests, corrections and constraints privately. Keep raw requests out of commits. Withhold author commentary, peer findings and conversation history. Use the shared brief:

```
You are a reviewer. Do not edit files or call GBrain. Run `git fetch <REMOTE> <source branch>` and `git switch --detach <commit>`. Check that `git rev-parse HEAD:<document path>` is <blob sha>.
Read AGENTS.md, PRODUCT.md, the pinned document and relevant ADRs, docs and code.
Original human request (verbatim, secrets redacted): <request>
Corrections (in order): <verbatim corrections, secrets redacted>
Paraphrase requirements. Never quote or attach the request or corrections in posts.
Settled constraints: <constraints>
Compare the document to that request. Check omissions, contradictions, ambiguous requirements, missing cases, scope and testability.
For a plan, also check the pinned spec, dependencies and verification. Check existing code, smallest adequate change, work to defer and whether it needs more than 8 files or 2 new services or modules. For a swarm check disjoint Owns, hot-file ownership, shard size, order and the final integration task.
Earlier rounds: <findings and dispositions, or none>. Reopen only on new evidence.
Give each finding an ID, severity, evidence, fix and any human decision needed. Complete your reply before seeing responses this round.
Bulletin: `git fetch <REMOTE>`, then `git show <REMOTE>/<MAIN>:<DOCS>/handoffs/NNNN-notes.md` if cleared by the lead for this round. Missing means no notes.
Lead thread: <lead thread id>. Finish without waiting for answers. Give Coverage, Limitations, reviewed blob SHA and Verdict: APPROVED | REVISE.
`BLOCKED` (with `url=none`) is only for a review you couldn't do at all, such as a commit that won't check out. Give the reason above the line.
End your final message with exactly this line: REVIEW NNNN verdict=<APPROVED|REVISE|BLOCKED> sha=<commit> url=none
```

3. Clear only a bulletin without withheld material. Log as in §A plus round, seat, commit and blob. Log the prior wait, set the review wait (both seats if applicable), and yield:

```bash
orch-ledger set NNNN --waiting "review <clientRequestId>" --log "<taskId and childThreadId, seat and pin>"
```

4. Log completed replies with thread, vendor, blob, IDs and verdict. Wait for all seats before sharing findings. Replace failed, BLOCKED or wrong-blob reads after fixing the cause. If a challenger is lost, get a fresh independent challenge before sending the disputed response. The architect fixes factual findings, asks the human about decisions and gives evidence for each rejection. Return a rejection to its challenger for one reply. An explicit withdrawal can close it. List withdrawals for the human. Otherwise give the human both sides and the reply for a human ruling. Silence leaves it open. Log dispositions. After reconciliation remove challenger worktrees and local branches with orch-dispatch "Safe removal", safe at the reviewed commit. Report kept paths.
5. **Freshness.** For a revised spec compare the committed text with `git diff <reviewed blob> <commit>:<spec path>`. Any change to criteria, scope or contracts, including a fix, needs a new review. Only Status, Autonomy and meaning-preserving wording are exempt. Doubt needs review. The spec gate needs current different-vendor APPROVED or REVISE and every ID settled. A plan needs APPROVED from every appointed seat on the current blob. Re-run every seat for a new blob or material spec change. On the same blob re-review a dispute at the affected seat if it still owes approval. Log `Spec review: <verdict>, reviewer <vendor>, spec blob <sha>` or the equivalent plan evidence. Set `human: spec approval` only once the gate clears. Use `lead: spec review` for the next round.
6. After three unsuccessful rounds stop for human rulings. Allow one confirmation round on the rulings and edits. Broader changes restart full review. If confirmation fails, ask whether to cut scope, change architect or park. No ruling substitutes for review.

---
The section-by-section writing and self-review draw on `brainstorming` and `writing-plans` from [superpowers](https://github.com/obra/superpowers) (c) 2025 Jesse Vincent, MIT. See `licenses/` in the kit.
