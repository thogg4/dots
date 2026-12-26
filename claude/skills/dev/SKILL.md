---
name: dev
description: Run the full Development Workflow for any code change — from Linear issue through draft PR. Use for every task that touches code, no matter how small, not just when the user invokes /dev. Also use when the user kicks off a feature, bug fix, or refactor, or asks to "start a task" or "follow the full workflow." Creates a tracked 14-step checklist and gates progression so no step is skipped or reordered.
---

# Development Workflow

Orchestrate the full 14-step workflow for every code change, regardless of size. Per `~/.claude/rules/dev-always.md`, invoke this skill proactively as soon as a task will touch code — don't wait for the user to run `/dev`. Each step must be completed and verified before moving to the next.

The substance for each step lives in slash commands, other skills, or rule files (already loaded in global context). This skill is the orchestrator — keep work moving through the checklist, do not duplicate guidance from those sources.

The session itself stays on a single model throughout, whichever the user is currently running. There are no model-switch steps. Subagents are the exception: they run on whatever model the skill that spawns them specifies (e.g. `planning-team` sets a model per role).

## On invocation

1. Create a task list containing all 14 steps below, in order, using whichever task-tracking tool the harness exposes (e.g., `TaskCreate`, `TodoWrite`). Use the step titles verbatim so progress is legible to the user.
2. As you finish each step, mark it completed and move the next step to in progress. Do not batch updates.

Do not collapse, reorder, or skip steps. If a step is genuinely not applicable (e.g., no UI to manually test), state why in one sentence and mark it completed.

## Keep going until done

Run the workflow through to the Final report in one continuous pass. Do not end your turn between steps to summarize progress, ask "should I continue?", or wait for acknowledgement. Finishing a step means starting the next one.

Stop only when you need an answer only the user can give:
- A gate the steps below define: the Linear issue interview (Step 1), task readiness (Step 3), plan acceptance, then the QA tier (Step 4), or the user's review and the QA and Review tiers (Step 12).
- A question whose answer changes what you build, or a destructive, irreversible, or outward-facing action that needs permission.

For anything else, such as naming, defaults, or choosing between equivalent approaches, pick a reasonable option, note it, and keep going. When a check fails, fix it and continue rather than reporting the failure and stopping. When you do stop, ask the question plainly. Once it's answered, pick up where you left off.

## Steps

### 1. Linear issue
If the user gave a Linear issue (an issue ID or URL), use it. Otherwise, run the `linear-ticket-interview` skill to create one.

### 2. Branch
Check the current git branch. If it's the repository's default branch (e.g. `main`/`master`), create and check out a new feature branch before making any changes, named after the task or ticket (kebab-cased). If a non-default (feature) branch is already checked out, keep working on it — don't create a new one. Also create a new git worktree if there is a .claude/worktrees/ directory.

### 3. Validate work
Run the `/validate-work` skill. Confirm the task is ready for development before advancing.

### 4. Plan
Invoke the `planning-team` skill and follow it. Do not advance until the plan has been presented to and accepted by the user.

If there's a Linear issue, run the `work-tiers:work-tiers` skill's initial run once the plan is accepted and you're out of Plan Mode (it writes files and updates Linear). Confirm the QA tier with the user and record it on the issue before Step 5. This is separate from `planning-team`'s Small/Medium/Large tier. If there's no issue, skip the QA tier and note that in the Final report.

### 5. Start Linear issue
Use the Linear MCP to move the issue from Step 1 to the team's "In Progress" or "In Development" status. This step is pre-approved, so don't ask first, and change only the status. Skip it if the issue is already in a started or completed status. If the team has neither status, use its first started-type status and note which one. If there's no issue (Step 1 couldn't create one) or the update fails, mark the step skipped with the reason and flag it in the Final report.

### 6. Build
Follow the **Planning and Building** guidelines (`~/.claude/rules/planning-and-building.md`) and invoke the `test-driven-development` skill. Don't run `git commit` until Step 14.

### 7. Manual testing
Follow the **Manual Testing** guidelines (`~/.claude/rules/manual-testing.md`). Verify the happy path and relevant edge cases.

### 8. Automated testing
Follow the **Automated Testing** guidelines (`~/.claude/rules/automated-testing.md`). Confirm coverage is solid and tests run cleanly.

### 9. CI checks
Confirm tests, linters, and other checks pass. In most projects this is `chp`. Fix any failures before proceeding.

### 10. Simplify
Run the `/simplify` skill. **For Rails projects**, also run the `rails-simplifier:simplify` skill if it's installed; if it isn't, note that in the Final report.

### 11. Review
Run the `/review` skill. Address feedback; re-run targeted reviewers if follow-up is warranted.

### 12. User review
Once your own work and reviews are complete and you're confident the code is ready, hand it off to the user for review before the draft PR is opened. Ask them to review the work and go through their Code Review for Agent Generated Code.

If there's a Linear issue, run the `work-tiers:work-tiers` skill's re-check before the hand-off. Nothing is committed yet, so diff the working tree against `origin/<base>` and include new untracked files in both `diff` and `diff_stats`. Ask the user to confirm the QA and Review tiers in the same message, then record them on the issue. If their feedback changes the diff, run the re-check again. If there's no issue, skip the tiers and note that in the Final report.

### 13. PR description
Generate the pull request title and `Why?`/`What?` description, following the title rules and description format in the `create-pr` skill (read its Steps 3-4). Use the Step 1 Linear issue, if there is one, for the ticket ID and link.

### 14. Draft PR
Make sure you're not on the default branch. Stage only the files this task changed, by explicit path (no `git add -A`, never secrets or credentials files), and commit them with the Step 13 title as the commit message. Then run the `/create-pr` skill with the Step 13 title and description, telling it to skip its confirmation items. This step is pre-approved, so don't ask first. If the commit, push, or PR creation fails, mark the step failed with the reason and flag it in the Final report.

## Final report

Once all steps are complete, send a single summary to the user with:
- A checklist showing the status of all 14 steps (completed / skipped-with-reason)
- The generated PR description and the draft PR URL (or why it wasn't created)
- The confirmed QA and Review tiers and whether they're recorded on the issue (or why they were skipped)
- Anything that needs the user's attention before merge
