# Plan NNNN — <Title>

- **Spec:** ../specs/NNNN-<slug>.md
- **Base:** <main branch> @ <commit>
- **Verification (whole item):** `<cmd>`
- **Final check:** T2
<!-- Name the task whose PR enters main last (the integration task for a swarm). -->

## Approach
<!-- A short architecture sketch. Link any ADRs. -->

## Verification risks
<!-- Omit if none. If one unknown could invalidate the plan, name the smallest check to run before wider dispatch and what result would change the plan. For each important boundary between tasks, name the contract, the task that owns the integrated check, and when it can run. Include a failure or recovery case. -->

## Tasks
<!-- Each task goes to one worktree and one implementer. Owned files must not overlap between tasks that run in parallel.
     Stands alone: yes if main works with only this task merged, on top of what it depends on. Otherwise name the tasks it only works with, and name this one in theirs. The merge gate sizes those together. -->

### T1 — <name>
- **Depends on:** —
- **Stands alone:** yes | no, with <tasks>
- **Kind:** impl
- **Risk:** low
- **Simple:** yes — 250 — add cases following the existing table — pnpm test
- **Owns:** `src/foo/**`, `tests/foo/**`
- **May read:** anything
- **Acceptance:** AC1, AC2 (from the spec) + task-specific checks
- **Verify:** `<cmd>`
- **Notes / gotchas:**

### T2 — <name>
- **Depends on:** T1
- **Stands alone:** yes | no, with <tasks>
- **Kind:** impl | ui
- **Risk:** low | high (required for swarm shards)
- **Simple:** no
- **Wave verify:** <integration task of a swarm only; the lead runs a wave's list once all its shards have merged>
  - Wave 1: `<cmd>`, `<cmd>`
  - Last wave: `<the full item Verify, minus the checks this task still has to write>`

<!-- Per task use Simple: no or Simple: yes — <estimate> — <pattern or reproducer> — <local check>. The T1 example assumes Stands alone: yes. 251 is too large. Check dispatch §S. -->

## Self-review (author, before plan review or dispatch)
<!-- Check each item, then delete this section if you like.
- [ ] Every spec acceptance criterion maps to at least one task's Acceptance.
- [ ] No "TBD", "similar to T2" or "add error handling" placeholders: each task says what to build.
- [ ] Each task names its exact Owns paths, and parallel tasks don't overlap.
- [ ] A swarm's integration task has a **Wave verify** list for every wave, and no list needs work from a later wave.
- [ ] Every task has a **Stands alone** line, and tasks that only work together name each other.
- [ ] Names (types, functions, env vars, collections) are the same in every task that uses them.
- [ ] Nothing outside the spec's scope crept in. Existing code is reused where it already does the job. -->

## Merge order
T1 → T2

## Risks
