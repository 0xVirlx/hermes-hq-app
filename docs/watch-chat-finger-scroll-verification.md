# Watch chat scrolling and chrome verification

> Historical verification of `5d86924f`: removing the carousel's own inputs was collateral, not a product decision.
> The [carousel input follow-up](watch-carousel-input-verification.md) restores them as a static, screen-owned
> layer absent during chat presentation and native carousel motion, without restoring the flying input overlay.

## Scope and limits

Baseline: `e3bdbc0d` (`origin/watch` at the start of this work). Measurements use synthetic heavy chat fixtures,
not private gateway data. The simulator baseline already followed the finger during a drag and did not reproduce
the reported wrist-only indicator jump. This work therefore does **not** establish the root cause of those two
real-device symptoms or claim them resolved. The real wrist remains the final check.

## Confirmed defects and changes

- The root's `flyingLayer` drew its own keyboard and microphone above navigation, including in `.list` after Back
  (`WatchRootView.swift` baseline lines 198–214). The carousel's settled state deliberately showed these duplicates.
  This was a second owner of input chrome, not a lingering `WatchChatView` state. Remove those controls entirely:
  the root now flies only the portrait, and only the chat creates the input row.
- The duplicate overlay used fixed horizontal translations of 170 points; chat corners used 150 points, with
  separate per-control vertical translations. A fixed translation is not a screen-relative visibility contract,
  particularly for the system-backed `TextFieldLink`. Do not claim that the exact asymmetric wrist clipping was
  reproduced: both duplicate buttons appeared on the simulator baseline. Removing the duplicate overlay eliminates
  that path. Chat controls now share one vertical transform/fade/hit-test gate, with a display-height-plus-control
  exit distance and display-width-plus-control entrance/exit distances. Cancel the chrome settling task on disappear.
- `chromeEvent` wrote through `@State` even for unchanged state-machine events. Apply the event to a copy and skip
  unchanged states before animation/state writes. The complete bubble is now equatable, rather than only its
  Markdown child: glass, attachments and thread controls are inside the boundary. Equality covers message fields,
  speaker, routing and presenter identity, with a regression test for edited/streamed/attachment/thread/routing data.
- Remove unused corner geometry observations. Once a chat is placed, ignore cosmetic portrait-slide reports:
  the resting portrait was already measured during entry. This avoids starting/cancelling geometry-report tasks
  while native finger scrolling is active.

The transcript already uses a non-lazy `VStack`, cached Markdown, plain reference bookkeeping for offsets, and
finger-priority end-follow guards. During the measured settled baseline drags, content height stayed constant,
parse counters stayed constant, and no programmatic `scrollTo` was logged. Those measurements do not support
blaming estimated lazy heights, per-frame parsing or end-follow fighting those particular fixture drags.
The ancestor Back drag remains unchanged: the baseline did not demonstrate vertical-pan interception.

## Method

Same Release configuration with `DEBUG` measurement/demo seams and `ENABLE_TESTABILITY=YES`, built with
`build-for-testing` (plain `build` rejects `-testLanguage`). All Xcode invocations used the repository slot wrapper,
`nice -n 10`, explicit owned destinations, English language and US region. Five fresh launches per size per tree.
The same heavy fixture, 5-second open wait, two 2-second opposite-direction drags and two 0.18-second opposite flicks.
Input coordinates/duration and geometry timestamps are retained with each run. Mid-drag screenshots are native captures.
Numbers are simulator-relative, not wrist frame rates; concurrent host work was not globally locked out.

Evidence is private in the common git directory at `q-watch/chatscroll/`:
`measure.py`, `analyze.py`, `baseline-{49,40}-{1..5}/`, `final-{49,40}-{1..5}/`, `analysis-final.txt`.
Intermediate `fixed-*`/`stable-*` attempts are retained rather than substituted for final measurements.

## Five-run medians

| Metric | 49 mm before | 49 mm final | 40 mm before | 40 mm final |
| --- | ---: | ---: | ---: | ---: |
| Longest busy stretch during chat open, ms | 513.9 | 427.4 | 526.1 | 526.3 |
| Longest busy stretch during scroll, ms | 26.2 | 20.2 | 24.9 | 20.4 |
| Busy stretches over 33 ms during scroll | 0 | 0 | 0 | 0 |
| Scroll overshoot above 16.7 ms, total ms | 20.6 | 4.6 | 17.6 | 4.4 |
| Message / inline parses after open and scroll | 30 / 75 | 30 / 75 | 30 / 75 | 30 / 75 |
| Process RSS after open, KiB | 317392 | 316256 | 315728 | 314816 |
| Process RSS after scroll, KiB | 318032 | 317024 | 316320 | 315552 |

In every final run, the first drag has 47–53 geometry samples inside the middle of the gesture, moving 41.5–46.5
points before lift; no `scrollTo` occurs in that interval. Content heights remain 25817.5 points (49 mm) and 30896.5
points (40 mm). Inspected `final-49-1/drag-0-mid.png` and `final-40-1/drag-0-mid.png`: the indicator stays near the
bottom while the content has moved, and the bottom input controls are fully out. The unchanged baseline also moved
before lift, so this is final acceptance evidence, not proof of reproducing/fixing the original delayed-pan symptom.

## UI and test checks

- Both sizes: open chat, scroll up to hide controls, scroll down to restore both, Back, scroll carousel. Inspected
  `final2-chrome-{49,40}/{hidden,shown,returned,carousel-mid}.png`. Back is verified by its logged event, not only
  a successful input receipt. Final carousel images have no keyboard or microphone, at rest or during scrolling.
- Both sizes: real SimulatorKit crown events move geometry; reversing direction exposes the arrow, tapping it reaches
  the bottom; a synthetic new message/reply stays at the bottom. `acceptance-{49,40}/result.json` records assertions.
- Both sizes: approval/question cards open full-screen sheets. Inspected the approval sheet at 40 mm and question
  sheet at 49 mm; AX trees include their decision/option controls. These are fixture UI checks, not live routing tests.
- Final watch unit tests: **590 passed, 0 failed, 0 skipped on each size**, read from both xcresult summaries.
  Compact summaries remain in `tests-final-{49,40}-summary.json` after bulky test/build cleanup.
- `python3 .github/scripts/leak_check.py origin/main`: `No private-looking lines.`
- `git diff --check`: clean.

## Integration blocker

`git merge-tree --write-tree origin/watch fix/all-gateways-push-every-gateway` already exits 1 on the unchanged
baseline, with conflicts in `App/Bots/BotListModel.swift`, `App/Pages/Tasks/TasksViewController.swift`,
`HermesKit/Contracts.swift`, `HermesKit/Model/RosterLayout.swift`, and `HermesKit/Net/Keychain.swift`.
The same check on this branch is not clean. None of the conflicting files are changed by this patch. Resolving
those unrelated branch-integration conflicts is outside this watch-only change; do not mark the clean-merge
acceptance criterion passed. No push or live rollout was performed.

Model: `gpt-6.1-sol`.
