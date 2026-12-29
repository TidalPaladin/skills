---
name: review-fix-loop
description: Review and fix local changes with one Codex reviewer per round. Use before every pull request and before handoff of complex or risky changes. Also use for a requested local review or review-fix loop.
---

# Review Fix Loop

Use one Codex reviewer per round to inspect the pinned Git scope.
Verify and fix each valid finding in the main task.
Start a fresh review for the next round.

## Decide When to Invoke

This skill is the required review for every pull request. Do not use a GitHub `@codex review` trigger in its place. Request a GitHub Codex review only when the user explicitly asks for it.

- Before you create a pull request, run this loop on the branch changes. Pass `scope=session` and set `base=<ref>` to the pull request target branch, so that the review includes committed and uncommitted changes. Complete at least one round, also for small or documentation-only changes.
- Before you push material changes to an open pull request, run the loop again on judgment. Behavior, interface, security, schema, or substantial patch changes qualify. Target-only merges, formatting, and narrow finding fixes do not.
- Without a pull request, invoke the loop when the user asks for it, or before handoff when the change has sufficient complexity or risk. For example: concurrency, trust boundaries, data integrity, I/O error paths, nontrivial numerics, large refactors, or released or medical device software.

## Enter Goal Mode

Call `get_goal` before inspecting the repository. Track whether this workflow creates the goal.

- When no goal is active, call `create_goal` before initializing the loop. Build the objective from the requested `scope`, optional `base`, and any user-fixed `max-iterations` value. Without a user-fixed cap, state that you select the cap after goal creation and can raise it. Require a clean review, or a justified early stop, with unchanged passing repository gates, preserve unrelated changes, and include the configured stop conditions. For `scope=auto`, describe the runner-selected pinned scope rather than inspecting Git before creating the goal.
- When a goal is already active, retain it and run the loop under that goal. Do not replace an existing goal.
- If goal tools are unavailable, report that Goal Mode is inactive.
  Stop before repository inspection and identify the equivalent Goal Mode control or `/goal` action.
- If `create_goal` reports that an unfinished goal already exists, call `get_goal` again and retain that goal. Stop on other goal configuration failures.

Goal activation does not expand the current sandbox, approval policy, or repository permissions. Do not set a goal token budget unless the user explicitly supplied one.

## Parse Inputs

Accept these user-facing inputs:

- `scope=auto`: Default. Select `uncommitted` when staged, unstaged, or untracked changes exist at loop initialization. Otherwise select `session`.
- `scope=uncommitted`: Review only staged, unstaged, and untracked changes. A clean working tree completes without falling back to session scope.
- `scope=session`: Review the current branch relative to a base. Also review current uncommitted changes when the working tree is dirty.
- `base=<ref>`: Override session base selection. It has no effect on uncommitted scope.
- `max-iterations=<N>`: A user-fixed positive integer cap. Without this input, you select the cap. See [Select the Review Depth](#select-the-review-depth).
- `codex-model=<model>`: Override the Codex model for this loop.

Initialize once. The runner pins the selected scope for the rest of the loop. Do not switch scope after fixes change working-tree state.

For session scope, the runner resolves the first existing ref in this order without fetching: `origin/main`, `origin/master`, `main`, `master`. It records that ref and the merge-base SHA. If none exists, stop and request `base=<ref>`.

Session scope approximates the current Codex task with all branch changes since the merge base. It can include changes that existed before this task began.

## Select the Review Depth

You decide how many rounds to run. Do not ask the user for a round count or for permission to continue. The minimum is one completed round.

- Select the initial cap from the size and risk of the change. Use `2` for a small, low-risk change, `3` to `5` for typical changes, and more for high-risk or released device software.
- When the cap stops a round with findings and more rounds have material value, raise the cap with the `extend` command. Stop when you judge that more rounds have no material value. See [Stop Early on Judgment](#stop-early-on-judgment).
- When the user supplies `max-iterations` or an exact round count, pass that value with `--cap-source user`. Do not extend a user-fixed cap. Apply other user review instructions, such as a focus area, without fixing the cap.

## Initialize the Loop

Set `SKILL_DIR` to this skill's directory. Run:

```bash
uv run --no-project python "$SKILL_DIR/scripts/run_review.py" init \
  --repo "$PWD" \
  --scope auto \
  --max-iterations <N> \
  --cap-source agent
```

Set `<N>` to the cap that you selected, or to the user's value with `--cap-source user`. For a pull request review, pass `--scope session` and set `--base` to the verified pull request target branch. Otherwise pass `--base <ref>` only when the user supplied it. Pass `--codex-model <model>` only when the user supplies it.
Retain `state_file`, `cap_source`, `selected_scope`, `base_ref`, and `merge_base` from the JSON result.
The runner stores state and artifacts in a private temporary directory unless tests specify `--state-root`.

If the runner rejects an older multi-reviewer state, preserve the original scope and cap.
Start a new loop only for the remaining rounds.

## Run One Review Round

Run this command once per logical review iteration:

```bash
uv run --no-project python "$SKILL_DIR/scripts/run_review.py" review \
  --state-file <state_file>
```

The runner starts one ephemeral `codex exec` process with high reasoning effort.
It uses the configured Codex model unless the user specifies an override.
Keep the read-only sandbox, disabled approvals, JSON events, and `--output-schema`.
Use `references/review-result.schema.json` for the result.
Do not substitute `codex exec review`, which does not forward the schema.

For session scope, one pass covers all changes from the pinned merge base through the working tree.
Include committed, staged, unstaged, and untracked changes in that pass.
Do not start a separate review for local changes or add a final reviewer.
For uncommitted scope, review only staged, unstaged, and untracked changes.

To raise an agent-selected cap, run:

```bash
uv run --no-project python "$SKILL_DIR/scripts/run_review.py" extend \
  --state-file <state_file> \
  --max-iterations <M>
```

`<M>` must be greater than the current cap. The runner refuses to extend a user-fixed cap.

The Codex CLI requires network access and write access to its configuration directory.
If Codex is unavailable, stop and report the failure. Do not substitute another reviewer.

## Verify and Fix Findings

For each returned finding:

1. Inspect the cited code and relevant diff. Confirm the behavior independently instead of treating reviewer output as authoritative.
2. Reject false positives with a concrete reason. Do not edit code only to silence a finding.
3. For a confirmed bug, add and run the smallest regression test that reproduces it. Verify the test fails before changing production code when a practical automated test exists.
4. Implement the smallest safe fix. Preserve unrelated user changes.
5. Run focused formatting, linting, type checking, and tests for the changed area.

After addressing the round, run another review round, or stop early as described below. Ask only when a necessary
API, dependency, or behavior change exceeds the scope already authorized.

## Confirm a Clean Result

When a round returns `clean`, verify the repository's required gates for that state.
Reuse passing results when no relevant input has changed. Prefer project-defined Make targets.

Any edit after a clean review or a justified early stop invalidates that result.
This includes formatting and validation fixes. Repeat the review and gates within the cap.
If no rounds remain, report `limit_reached`.

If this workflow created the goal and no required work remains, call `update_goal` with `status=complete`. When the workflow reused a broader existing goal, leave it active unless that complete objective is also achieved. Never mark an unfinished goal complete merely to exit the loop.

## Stop Early on Judgment

Stop early only if the files still match the last completed review.
After any fix, run another Codex round within the cap before you stop early.
If no rounds remain, report `limit_reached` and identify any unreviewed changes.

You can stop before a clean round when the remaining findings show diminishing returns, for example:

- only P2 or P3 findings about style or preference remain.
- the reviewer raises findings again that you rejected with a concrete reason.
- the findings ask for scope or behavior changes outside the task.

Do not stop early while a verified P0 or P1 finding is still open. An early stop is not a clean review. Run the repository gates, then report `stopped_early` with the reason and every open finding with its disposition. A justified early stop with unchanged files and passing gates completes a goal that this workflow created.

## Handle Stops and Failures

- `findings`: Fix verified findings in the main task, validate them, and continue.
- `clean`: Run the full project gates. Review again after any subsequent edit.
- `limit_reached`: For an agent-selected cap, extend the cap and continue, or stop. For a user-fixed cap, stop. Do not make another fix that cannot receive a confirming review.
- The runner retries a clearly transient process failure once.
  If the runner reports failure, stop without counting the round. Do not retry it yourself.
- Codex configuration, authentication, unavailable-model, and malformed-output failures: Stop on the first failure. Do not change models or weaken the read-only controls.

An iteration limit or first failure does not establish a terminal goal state.
Use `status=blocked` only after the same blocker recurs for at least three consecutive goal turns.
Meaningful progress must require user input or an external state change. Otherwise leave the goal active.

Do not stage, commit, push, publish, or fetch while using this skill. Repository edits needed to fix verified findings are allowed in the main task.

## Record the Review on the Pull Request

This skill does not write to GitHub. The workflow that creates or updates the pull request uses the result of this skill:

- In `## Review`, record the total rounds across all loops, the Codex reviewer, and the reviewed head SHA.
  Include the final state (`clean`, `stopped_early`, or `limit_reached`).
  For uncommitted changes, use the SHA of the commit that contains them.
- If findings remain open, post one top-level PR comment.
  Give each finding's priority, file, line range, title, and disposition.
  Identify deferred and out-of-scope findings. Explain each rejection.

## Report the Result

At handoff, report:

- selected scope.
- selected base ref and merge-base SHA for session scope.
- the Codex reviewer and any model override.
- completed logical iterations, the cap, and the cap source.
- whether the workflow created or reused the goal and its final state.
- whether a clean review was confirmed, or the reason for an early stop.
- last findings or their verified dispositions.
- focused and full validation commands with pass, fail, or not-run state.
- any blocker that needs user direction.
