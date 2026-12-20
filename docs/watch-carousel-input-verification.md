# Watch carousel input restoration

## Scope

Baseline: `5d86924f` (fetched `origin/watch`). Its removal of the carousel keyboard and microphone was collateral
to the chat-scroll fix, not a product decision. Restore both original accessibility identifiers:
`watch.carousel.write` and `watch.carousel.dictate`.

`WatchCarouselInput.target` admits only a real centred bot on a settled Carousel screen, with an empty navigation
path and `entry == .list`. List mode, the Settings tile, pushed Settings, missing bots and every chat entry/open/exit
state have no input subtree. There is no fallback to the first bot. Keyboard and device-dictation submission launch
`.send(text)` for that bot; Hermes dictation launches `.dictate` for that bot.

`WatchCarouselInputView` is a separate equatable screen-owned layer inside the carousel's navigation content.
It is not in the portrait's flying layer and has no scroll-offset dependency, geometry preference writes, moving
masks or gesture recognizers. Its fixed screen position uses the same corner size, gap and bottom inset as the chat
bar. A first bottom-aligned implementation was 19 points too high on 40 mm; native screenshot comparison caught it.
The final layout matches the chat bar's positions (AX frame centres: y=178 on 40 mm, y=236 on 49 mm).

Before either system TextFieldLink presents, a primitive button style latches the carousel's Crown handoff.
Both immediate and already-queued carousel identity renewals refuse that handoff. Submission or default-focus return
releases it. The chat's separate keyboard guard remains unchanged.

## Tests and UI

All Xcode invocations used `q-xcode-slot.sh nice -n 15`, the wrapper's four-job cap, owned watch destinations,
English/US test settings and task-owned QBuild DerivedData. No archive was interrupted or slot bypassed.

- Final branch: full HermesWatch suite **597 passed, 0 failed, 0 skipped**, twice on 40 mm and twice on 49 mm.
  xcresult reports **602 parameterized executions per run**; 3 parameterized tests account for 8 runs.
- Seven added tests cover centred-bot selection and identifiers, List/Settings/moving absence, all four chat states,
  missing targets, text submission for both dictation sources, Hermes dictation dispatch and the equatable boundary.
  Existing carousel, Crown and `WatchChatScrollTests` remain green.
- Exact nightly-order composition: **642 passed, 0 failed, 0 skipped on each size**; xcresult reports
  **701 parameterized executions per size**.
- Native captures inspected on both sizes: Carousel with both corner controls; keyboard opens the real system text
  input and stays presented through the screenshot sequence; Hermes microphone opens a chat with the demo waveform.
  The 40 mm first-use Siri notice was followed by a separate check of the actual system input screen.
- Composed build on both sizes: a native finger drag centres Nova rather than Atlas; the mic then opens the avatar
  labelled `Nova menu`. The first probe expected `Nova` and stopped on that assertion; its evidence is retained,
  and the corrected exact-label probe passes. Actual Settings selection of List produces no carousel inputs.
- Native reversal: the second opposite drag enters `.interacting` while the first snap is still decelerating.
  Offsets move before its lift (40 mm: 119.5 to 44.5; 49 mm: 107 to 25), then rest at zero. The input-body counter
  is unchanged throughout both moving phases. No hit-testing overlay was added to the native carousel.
- The installed composition executable hash matches the built executable on both owned simulators. This Release
  measurement build has no debug dylib. Settings and its carousel tile also have no carousel input controls.

These are offline demo checks, not real microphone, gateway transcription, live-refresh or wrist performance claims.

## Scroll measurements

Same Release configuration with DEBUG measurement/demo seams and `ENABLE_TESTABILITY=YES`, same heavy fixture,
five fresh launches per size per tree, five-second chat-open wait, two opposite two-second drags and two opposite
0.18-second flicks. Baseline and final are measured with the same script. Simulator timing is not wrist frame rate;
the machine was not globally locked against other host work.

Five-run medians (milliseconds):

| Metric | 40 mm before | 40 mm final | 49 mm before | 49 mm final |
| --- | ---: | ---: | ---: | ---: |
| Longest busy stretch during chat open | 496.0 | 399.6 | 480.5 | 379.6 |
| Longest busy stretch during scroll | 25.4 | 29.7 | 29.5 | 28.5 |
| Scroll overshoot above 16.7 ms, total | 12.5 | 22.6 | 15.9 | 22.4 |
| Root body redraw delta during scroll | 0 | 0 | 0 | 0 |
| Carousel input body redraw delta during scroll | absent | 0 | absent | 0 |

Every final run has zero carousel-input redraws during chat scrolling and zero new block/inline parses. Content
heights stay fixed at 30896.5 points (40 mm) and 25817.5 points (49 mm). The first final 40 mm run had isolated 191.3
and 115.2 ms stalls with two root redraws, but **no input-layer redraws**. Retain rather than discard that run.
A separate five-run baseline/final 40 mm pair has median scroll maxima **27.9 / 30.0 ms** and overshoot totals
**20.3 / 21.8 ms**. Both trees have one run with two stalls and two root redraws (baseline max 103.9 ms; final max
110.2 ms), again with zero final input redraws. Their root cause is not established. These results establish the
absence of per-frame carousel-input work, not a universal frame-time improvement or elimination of pre-existing stalls.

## Nightly composition

Replay the existing nightly's first-parent merge order in a detached temporary worktree, preserving each recorded
second-parent SHA, and insert the input patch just before `fix/1149-watch-carousel-native`. Enable rerere and automatic
staging for each merge, then reject unresolved files. The replay includes `763ba551` and `1eca6f27` through the same
branches the nightly uses. It completes without unresolved conflicts.

The direct `git merge-tree --write-tree` against nightly and the complete replay both produce code tree
`e4eed5581c2dfcec0b769ccddbb80fd22acb95be` before adding this verification documentation. That exact composed code
was built, tested and used for the native-swipe and input screenshots. No feature source was resolved by guessing.

## Evidence and limits

Private synthetic evidence lives under the common git directory, `q-watch/carousel-input/`:

- `tests-final-{40,49}-{1,2}-summary.json`, `composition-tests-{40,49}-summary.json`.
- `ui-composition-{40,49}/carousel.png`, `keyboard-2.png`, `dictating.png`, Settings snapshots and AX trees.
- `ui-final2-40/keyboard-open.png`: the separate 40 mm system-input recheck.
- `native2-{40,49}/`: centred-Nova routing, real List selection, mid-finger/reversal frames, phase logs and binary hashes.
- `baseline-*`, `final2-*`, `repeat-baseline-*`, `repeat-final-*`, `analysis.json`: retained raw scroll runs and analysis.
- `replay-manifest.json`, `replay.log`: pinned nightly order and successful replay.

Only demo fixtures were used. No push, TestFlight upload, live gateway or real-device test was performed.
Task-owned DerivedData and simulators are removed after the local commit; screenshots, compact results and scripts
remain as evidence. Run the repository leak check and `git diff --check` before committing.

Model: `gpt-6.1-sol`.
