# Verification checkpoint

Base: `ac3f02c3f7db32afec83303255c688013460f4ee`.

## Passed

- RED before the attention fix: an explicit 30-second clarify deadline elapsed without a settle event; Needs you remained. Repeated on the exact base for both clarify and approval: both failed with one Needs you group instead of zero.
- RED before the visibility fix: the fictional directory listed 12 rows (11 main Bot Chats plus one side chat), rather than the one side chat.
- `npm run build`: passed, including TypeScript, renderer and Electron bundles.
- Focused Playwright: 12 passed across `session-panel-workspace.spec.ts` and `sessions-needs-you.spec.ts`; another 8 passed across `question-dismissal.spec.ts` and `session-drawer.spec.ts`. This covers real/dismissed/settled/expired requests, explicit gateway deadlines without settlement, a process notice carrying a question flag, an ordinary report ending with an invitation to reply, stale project status, main-chat exclusion, draft preservation, working-state completion, narrow drawers and navigation.
- OpenClaw focused spec: all 8 passed, preserving the existing gateway workflow and primary-session handling.
- Native Mac-companion and iOS source assembly: both passed. Assembly only, not compilation or native UI execution. No simulator was used.
- Screenshots use only fictional fixtures; wide and 520×500, light and dark captures were inspected. No reference snapshots were refreshed.

## Full gates — pending

The owner enabled slow mode while the full gates were running. Both task-owned full-suite jobs were stopped immediately; no full suite was restarted. Subsequent focused tests used `taskpolicy -b nice -n 20`, quiet Electron and one worker.

- Candidate `npm test` had already completed: 1472 tests, 1460 passed, 4 failed, 8 skipped. Failures are the four reported existing failure identities: `agent.test.ts:107`, `agent.test.ts:154`, `jobs.test.ts:49`, `reviewed-delivery.test.ts:39`. This is not a green full-suite result. The exact-base comparison job was still waiting for its shared slot when stopped, so that comparison remains pending.
- Candidate `npm run check:design` was interrupted after progress through test 211. It had reported the three supplied existing failure identities: `jobs-workspace.spec.ts:183`, `library-workspace.spec.ts:121`, `linked-bots-workspace.spec.ts:956`. It did not complete; no total/pass claim is made. Full candidate completion and exact-base comparison remain pending for an approved later window.
- `npm run check` was not run.
- `npm run check:pr -- <draft> origin/main` was run and rejects exactly the two intentionally unchecked final-review items (large-text/contrast review and full accessibility/VoiceOver review). Route syntax is valid. These are pending, not claimed complete.
- Final `leak_check.py origin/main` and `git diff --check origin/main`: passed.
- Physical-device and native phone/tablet UI walkthroughs were not run.

Publish as a **draft**, not a fully gated PR. The remaining full gates require an approved full-speed/evening window.

Model: `gpt-6.1-sol` (`openai-codex`).
