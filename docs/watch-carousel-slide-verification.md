# Carousel side-button slide restoration

This supersedes the moving-state absence in `watch-carousel-input-verification.md`.

## Behaviour

The carousel retains the last resting bot while moving. Both controls stay mounted, with the keyboard offset by
-170 points and microphone by +170 points while away, and return to zero at rest. Each away/in edge uses the original
`.spring(duration: 0.3, bounce: 0)`; Reduce Motion uses `.easeInOut(duration: 0.2)` and away opacity zero, matching the
pre-`5d86924f` modifiers. Away controls reject hit testing and disappear from accessibility immediately.

The input state observes only `phase == .settled ? centered : nil`, not scroll offsets or moving nearest-row IDs.
It retains the bot through Settings as hidden offscreen controls, as the original did, so leaving Settings can slide
back in. Pushed Settings, List mode and every chat entry/open/exit still remove the layer. The equatable boundary
compares the retained bot ID, discrete away state, dictation source and Reduce Motion setting; screen layout remains
local to its geometry reader. The portrait flight and native carousel gestures are unchanged.

## Verification

- Feature branch: full HermesWatch suite **601 passed, zero failed/skipped**, twice on 40 mm and twice on 49 mm.
  Each result contains **606 parameterized executions** (three parameterized tests, eight runs).
- Four additional unit tests cover start-away with retained target, settle/rebind, repeated unchanged moving input,
  Settings hiding, signed offsets, Reduce Motion opacity and equality breaking only for relevant state edges.
- Replayed the previously pinned nightly manifest in its original order, substituting a WIP snapshot of this patch
  at the carousel-input position. `rerere.enabled` and `rerere.autoupdate` were enabled; no unresolved files remained.
  This includes the native carousel and chat-touch branches. Composed code tree:
  `f995f3b7e69611184ee1870a926c516ff0fd1ca0`.
- That composition built and passed **646 unique tests**, zero failed/skipped, on each watch size.
- Recorded two opposite real finger swipes on the 49 mm simulator. Inspected the extracted native frames:
  `ui-composition/frames/0097.png` (1.600 s) shows both controls partway out toward opposite edges;
  `0166.png` (2.750 s) and `0167.png` (2.767 s) show them sliding inward after settlement. The second swipe repeats
  the motion (`0480.png` outward, `0560.png` inward). These are recording frames, not reconstructed UI.
- A separate swipe changed the centred target from Atlas to Nova; the microphone then opened `Nova menu` and the
  chat exposed no carousel input identifiers.
- Release configuration with DEBUG measurement/demo seams: the carousel input counter is **6 after launch, 7 after
  first swipe start, 8 after first settle, 9 after second swipe start, 10 after second settle**. Thus **four redraws
  for four state edges**, with **zero extra scroll-frame redraws**. Deceleration-to-idle counters stay 7 and 9.
  Heavy-chat scrolling keeps the input counter at 6: **zero carousel-input redraws during the chat drags**.

All builds/tests used the exclusive `q-xcode-slot.sh` wrapper, `nice -n 15`, four jobs, English/US test settings and
owned watch destinations. The SSH pre-execution guard and shared build slots caused delays. A stale test binary from
an assertion edited during the first build failed once; the final source was rebuilt and all four required runs
passed. The initial capture refused to boot a fourth simulator. With no test/recording process active, a retained
idle e2e simulator was shut down (not deleted) to free capacity for capture.

Private demo evidence is under the common git directory at `q-watch/carousel-slide/`: final and composition
`*-summary.json`, build/test logs, `replay-manifest.json`, `replay.log`, `ui-composition/slide.mp4`, the original PNG
frames, `partial-sheet.jpg`, routing result and perf logs. Task DerivedData and both owned simulators are deleted
at close. No push, archive, live gateway or real-device verification was performed.

Model: `gpt-6.1-sol`.
