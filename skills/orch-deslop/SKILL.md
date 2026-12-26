---
name: orch-deslop
description: Implementer pre-push cleanup (Claude or Codex). Removes AI-generated slop from your branch's code diff and from the prose you wrote (PR body, return handoff, commit messages), then re-runs verify. Use before pushing or opening a PR in a ph-orch worktree, on "deslop", or when your handoff or brief says to.
---

# orch-deslop

Run this after the candidate **Verify with** checks pass and before you push. Before you first open the PR, do the self-check (`orch-review` §2, "Correctness and breakage") first, so the re-verify in step 2 covers its fixes too.

## 1. Code
Get the PR's real base with `gh pr view <n> --json baseRefName,headRefName`. Before there is a PR, it is the **PR base** in your handoff. Don't assume main: a swarm shard's base is its integration branch. Run `git fetch <REMOTE> <base>`, then read `git diff <REMOTE>/<base>...HEAD` plus uncommitted changes. Remove slop the branch introduced:
- comments that restate the code, or that don't match the file's style
- defensive checks or try/catch around trusted internal calls
- casts to `any` (or the language's equivalent) used only to silence the type checker
- deep nesting that early returns would flatten
- anything else that doesn't match the surrounding code

Keep behavior the same unless you're fixing a clear bug. Make small, focused edits, not rewrites. Touch only files you own.

## 2. Re-verify
Run all candidate **Verify with** checks again. If anything fails, revert the edit that broke it and rerun them. Commit the cleanup only once every candidate check passes.

## 3. Prose
Apply these to the PR body, the return handoff, and commit messages:
- Lead with the fact. No praise openers, no "I hope this helps", no generic conclusion.
- Plain words: "use", not "leverage" or "utilize". Skip: additionally, crucial, delve, enhance, robust, seamless, showcase.
- Say what it does and give the number. Cut "in order to", "it is important to note", and adverbs.
- No "not just X, but Y". No trailing "-ing" phrases that add nothing ("ensuring…", "highlighting…").
- One name per thing, and keep using it. One idea per sentence. Active voice.
- No decorative emoji, no bold on every term, sentence-case headings.

Report in one or two sentences: what you removed, and the verify result.

---
Adapted from `deslop` (c) 2026 Cursor, MIT, and `unslop` (c) 2026 Lauren Tan and Michael Denyer, MIT, via [pstack-claude](https://github.com/michael-denyer/pstack-claude). See `licenses/` in the kit.
