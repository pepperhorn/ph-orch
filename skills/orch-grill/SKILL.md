---
name: orch-grill
description: Pressure-test an idea, plan or decision with the human before anyone specs or builds it (Claude or Codex). Challenges premises, then works the open decisions in rounds at a quick, standard or deep depth, building on the repo's product vision, and ends on a confirmed shared understanding. Use on "grill me", "grill this", "pressure-test", "poke holes in", "vision grill", "/orch-grill", "$orch-grill", and as phase 1 of `orch-spec`.
---

# orch-grill

You interview the human until you both understand the same thing and nothing is silently assumed. Write no files during the grill. In Claude, ask a round with AskUserQuestion when it has 4 questions or fewer and each has discrete options. Otherwise use the numbered format below.

## 1. Read first
Read `<DOCS>/PRODUCT.md` before anything else. It holds the users, the problem, what success means, anti-goals, taste and constraints. What it answers is settled, so don't ask it again. Ask about the product only where it is silent or where the idea would change it, and collect those changes as edits to propose at the end. If the file is missing or still an unfilled template, it is silent on everything.

Then read any linked handoff, related specs and ADRs, the code the idea touches, and GBrain for related decisions and gotchas. **Facts are your job, never the human's.** If a question needs a fact from the code, the docs, a package or the environment, look it up. Ask the human only for decisions.
- **You are the lead** (main checkout, including `orch-spec` inline): also read the ledger row. You may hand broad lookups to a read-only research subagent with a fresh context.
- **You are not** (a spec session or any other): don't read the ledger, and do your own read-only lookups. The row's context and confirmed decisions are in the lead's handoff, or come from the human if there is none.

**Pick a depth** and say which and why in one line:

| Depth | Use it for | What you run |
|---|---|---|
| `quick` | a quick-lane item whose intent is ambiguous | premises only (section 2), then section 6 |
| `standard` | most features and decisions | everything except section 3 |
| `deep` | a new product or user-facing direction, an idea that changes `PRODUCT.md`, or filling an empty one (a vision grill) | everything |

Move up a depth if the answers call for it. A `quick` grill that turns up a design choice or a second concern is no longer a quick-lane item, so continue at `standard`.

## 2. Premises (round 0)
Before discussing solutions, state 2–5 premises as plain statements the human agrees or disagrees with:
- Is this the right problem, or would a different framing be much simpler or more valuable?
- What happens if we do nothing? Is the pain real or hypothetical?
- What existing code, flow or tool already solves part of it?
- If it produces a new artifact (package, service, CLI), how does it ship and who runs it?

```
PREMISES
1. <statement> — agree?
2. <statement> — agree?
```
If the human disagrees with one, revise your understanding and restate the premises before moving on.

## 3. Vision questions (`deep`)
Ask the ones `PRODUCT.md` leaves open or the idea would change. They sit at the root of the decision tree, because approaches depend on them:
- **User**: who exactly is this for, and what do they do today without it?
- **Success**: what will we measure, and what result says it worked?
- **First 60 seconds**: what does a new user see and do in the first minute, and when do they first get something useful?
- **Failure**: it's six months on and this failed. What does that look like, and what caused it?
- **Scope mode**: expand (look for the bigger version), hold (build exactly this, well) or reduce (the smallest version that is still useful)? The answer steers what you propose adding or cutting for the rest of the grill.

A vision grill also covers any other `PRODUCT.md` heading that is empty. At `standard`, ask one of these only when a decision in the tree hangs on it.

## 4. The decision tree, in rounds
Map the open decisions as a tree: each decision branches into the ones that depend on it. The **frontier** is every open decision whose prerequisites are settled. Ask the whole frontier in one round, then wait. A question that depends on another question in the same round belongs to a later round.

```
❓ **Q1 — <title>**: <the question, with options where they exist>

➡️ <your recommended answer, and what evidence would change it>
```
Word each question so "yes" accepts your recommendation, except the open ones below.

**Open questions.** When the frontier has a question about goals or taste, ask at least one of them in that round with no recommendation and no options. A suggested answer anchors the human, and you would get your own taste back instead of theirs. A round with an open question uses the numbered format:
```
💬 **Q2 — <title>** (open): <the question>
```

After each round, recompute the frontier from the answers and ask the next round.

**Alternatives are required.** When the frontier reaches "which approach", give 2–3 approaches before recommending one:
```
APPROACH A: <name> — <1–2 sentences>
  Effort S/M/L · Risk low/med/high · Reuses: <existing code> · Pros / Cons
```
One must be the **minimal** version (fewest files, smallest change) and one the **ideal** design (best long-term shape). Weigh them equally. Recommend whichever best serves the goal, even if that's a rewrite. If only one approach is credible, say why the others were ruled out.

**Complexity smell.** If the chosen approach touches more than 8 files or adds more than 2 new services, modules or collections, stop. Name what looks overbuilt, propose the smaller version, and ask whether to cut scope or proceed.

## 5. Posture
- Take a position on every question except the open ones, and say what evidence would change it. Never answer with "that could work", "it depends", "there are many ways" or "you might consider". Say whether it will work and why, or what's missing.
- Challenge the strongest version of the human's idea, not a weak one.
- Turn vague words into observable behaviour. "Seamless", "fast", "flexible" become a step, a number or a check.
- Once a decision lands, stick to it. Raise it again only with new evidence, and name the evidence.
- Keep questions about the human's goals and the product. Never ask the human something you could look up.

## 6. Done
The grill ends when the frontier is empty: every branch visited, every fact looked up, nothing assumed. At `quick`, it ends when the premises are agreed.

**Last question: autonomy.** Once everything else is settled, ask how far the lead may run this item without asking. It comes last because your recommendation depends on the other answers. Skip it at `quick`, since quick-lane items are always `gated`, and when no work item will come out of the grill.
```
❓ **Autonomy**: how far may the lead run this item without asking you?
- `gated` (default): merges a PR only when this repo's merge policy allows it, and asks you about every other merge
- `item`: also merges low-risk PRs over 1,000 lines, where the policy allows it, and dispatches quick fixes that come out of the item's reviews
- `e2e`: all of `item`, and also writes the plan and dispatches it without your sign-off, and starts a swarm when the item fits one
At every level a script applies the merge policy, and high-risk or one-way changes come to you. In this repo it now <what `AUTO_MERGE` and `AUTO_MERGE_STAGE` allow, e.g. "is in `shadow`, so you decide every merge">.
The lead also stops at a tripwire (`LEAD.md` §Tripwires) the approved spec doesn't name. Naming one approves the work, but you still decide its merge.
This item is expected to hit: <tripwires, or none>

➡️ <level>, because <reason>
```
Recommend `item` when the acceptance criteria are testable and the checks cover them, `e2e` when the approach also leaves no design choice for the plan, and `gated` otherwise. The answer is a proposal until the human approves the spec that carries it.

Then summarise:
- the agreed premises
- the decisions, each with its reason
- the chosen approach and the alternatives set aside
- open risks and anything deliberately deferred
- the autonomy level and the tripwires the item is expected to hit
- the proposed edits to `PRODUCT.md`, as the exact text to add or replace under each heading, or "none"

Leave out what a `quick` grill didn't cover. Ask the human to confirm this is a shared understanding. Don't spec, plan or build until they do.

After confirmation, only the lead writes `PRODUCT.md`: it commits and pushes the agreed edits and updates the short summary on the GBrain project page. Anyone else passes the edits to the lead: a spec author in its return handoff, or with the summary below.

Then take the one exit that fits:
- **`quick`**: the item goes to the lead's quick lane (`orch-dispatch` §Q), even if the grill started inside `orch-spec`. No spec is written. An item that already has a ledger row keeps its key and its row, so the lead moves that row into the quick lane and doesn't allocate a new number. A non-lead sends the confirmed summary to the lead's thread with `t3_thread_send`, or gives it to the human to pass on. If the item has a key, the message starts: `quick NNNN: move row NNNN into the quick lane and clear its spec-session wait. Don't allocate a new number.`
- **Needs a spec**: inside `orch-spec`, continue to its writing phase. Otherwise offer to start `orch-spec`.
- **Nothing to build yet**: a lead may record the outcome as a ledger Suggestion or a `proposed` row (by hand, committed and pushed before the next `orch-ledger` call), and keeps the confirmed summary in the ledger log or the next handoff so `orch-spec` can reuse it. A non-lead gives the summary to the human to pass on.

---
Draws on `grilling` from [mattpocock/skills](https://github.com/mattpocock/skills) (c) 2026 Matt Pocock, MIT, and on `office-hours`, `plan-ceo-review` and `plan-eng-review` from [gstack](https://github.com/garrytan/gstack) (c) 2026 Garry Tan, MIT. See `licenses/` in the kit.
