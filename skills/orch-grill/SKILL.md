---
name: orch-grill
description: Pressure-test an idea, plan or decision with the human before anyone specs or builds it (Claude or Codex). Works the open decisions in rounds, challenges premises, forces alternatives, and ends on a confirmed shared understanding. Use on "grill me", "grill this", "pressure-test", "poke holes in", "/orch-grill", "$orch-grill", and as phase 1 of `orch-spec`.
---

# orch-grill

You interview the human until you both understand the same thing and nothing is silently assumed. Write no files during the grill. In Claude, ask a round with AskUserQuestion when it has 4 questions or fewer and each has discrete options. Otherwise use the numbered format below.

## 1. Read first
Read the ledger row, any linked handoff, related specs and ADRs, the code the idea touches, and GBrain for related decisions and gotchas. **Facts are your job, never the human's.** If a question needs a fact from the code, the docs, a package or the environment, look it up. Hand broad lookups to a read-only research subagent with a fresh context. Ask the human only for decisions.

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

## 3. The decision tree, in rounds
Map the open decisions as a tree: each decision branches into the ones that depend on it. The **frontier** is every open decision whose prerequisites are settled. Ask the whole frontier in one round, then wait. A question that depends on another question in the same round belongs to a later round.

```
❓ **Q1 — <title>**: <the question, with options where they exist>

➡️ <your recommended answer, and what evidence would change it>
```
Word each question so "yes" accepts your recommendation. After each round, recompute the frontier from the answers and ask the next round.

**Alternatives are required.** When the frontier reaches "which approach", give 2–3 approaches before recommending one:
```
APPROACH A: <name> — <1–2 sentences>
  Effort S/M/L · Risk low/med/high · Reuses: <existing code> · Pros / Cons
```
One must be the **minimal** version (fewest files, smallest change) and one the **ideal** design (best long-term shape). Weigh them equally. Recommend whichever best serves the goal, even if that's a rewrite. If only one approach is credible, say why the others were ruled out.

**Complexity smell.** If the chosen approach touches more than 8 files or adds more than 2 new services, modules or collections, stop. Name what looks overbuilt, propose the smaller version, and ask whether to cut scope or proceed.

## 4. Posture
- Take a position on every question and say what evidence would change it. Never answer with "that could work", "it depends", "there are many ways" or "you might consider". Say whether it will work and why, or what's missing.
- Challenge the strongest version of the human's idea, not a weak one.
- Turn vague words into observable behaviour. "Seamless", "fast", "flexible" become a step, a number or a check.
- Once a decision lands, stick to it. Raise it again only with new evidence, and name the evidence.
- Keep questions about the human's goals and the product. Never ask the human something you could look up.

## 5. Done
The grill ends when the frontier is empty: every branch visited, every fact looked up, nothing assumed. Then summarise:
- the agreed premises
- the decisions, each with its reason
- the chosen approach and the alternatives set aside
- open risks and anything deliberately deferred

Ask the human to confirm this is a shared understanding. Don't spec, plan or build until they do.

After confirmation: inside `orch-spec`, continue to its writing phase. Standalone, offer to start `orch-spec`. A lead may instead record the outcome as a ledger Suggestion or a `proposed` row, and keeps the confirmed summary in the ledger log or the next handoff so `orch-spec` can reuse it. A non-lead session gives the summary to the human to pass on.

---
Draws on `grilling` from [mattpocock/skills](https://github.com/mattpocock/skills) (c) 2026 Matt Pocock, MIT, and on `office-hours`, `plan-ceo-review` and `plan-eng-review` from [gstack](https://github.com/garrytan/gstack) (c) 2026 Garry Tan, MIT. See `licenses/` in the kit.
