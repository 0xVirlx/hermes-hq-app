# Bot-exchange collapse parity

All captures use the public Electron fixture and a fictional garden conversation. No live gateway, private history, simulator or packaged application was used. Before captures use unchanged `origin/main` at `ac3f02c3f7db32afec83303255c688013460f4ee`; after captures use this change. The same fixture contains an inbound Bot message, a long reply addressed to that Bot, a delivery-runner completion, an owner-facing answer, a literal user-written copy of the Bot header, and an unsent draft.

## Evidence

| State | Light | Dark |
| --- | --- | --- |
| Before, 1440 × 900 | [Before](before-light-wide.png) | [Before](before-dark-wide.png) |
| After, 1440 × 900 | [After](after-light-wide.png) | [After](after-dark-wide.png) |
| Before, 520 × 500 | [Before](before-light-compact.png) | [Before](before-dark-compact.png) |
| After, 520 × 500 | [After](after-light-compact.png) | [After](after-dark-compact.png) |
| Expanded, 520 × 500 | [Expanded](expanded-light-compact.png) | [Expanded](expanded-dark-compact.png) |

Before: the long reply to Nova is fully expanded, the completion is only a generic “Background task finished”, and the user's literal header incorrectly becomes Bot activity. After: the three-message exchange is a closed “With Nova · 3 messages” row; the final report and literal user copy remain visible. Expanding shows the sender and actual reply, not the runner command or gateway footer. Long expanded content scrolls normally. The existing HTML disclosure retains keyboard focus and the draft.

The screenshots were inspected, including a contact sheet of all six compact states. All Electron launches used the local quiet hook. No visual references were updated.

## Source audit

Paths and lines below refer to the fetched base unless stated otherwise.

- `HermesKit/Chat/Hydration.swift:250–289`: recovers Bot deliveries before generic background notices and normalizes inbound sender messages after origin/turn context removal.
- `HermesKit/Groups/GroupRowWords.swift:178–200`: parses Bot display name, handle and body separately.
- `HermesKit/Groups/BotDMs.swift:23–68,123–146`: identifies the delivery runner, resolves JSON/legacy replies and preserves failure/no-reply outcomes.
- `App/Chat/UpdateGroups.swift:308–331`: determines whether a settled reply addresses the other Bot, without imposing the progress-summary length limit. A completed delivery does not automatically make the final owner-facing answer Bot talk.
- `App/Chat/UpdateGroups.swift:786–827`: builds “With …” summaries, closed by default.
- `App/Chat/ChatViewController.swift:7877–7881`: opens a grouped update through the existing row interaction.
- `v2/scripts/workspace.py:13,231–232`: the phone is pinned to native revision `96104dafcd1227c34a49a52be01d16fe55af7d4c` and applies the background/unread and internal-Bot patches.
- `v2/native/a tester-1297-internal-bot-alerts.patch:185–204`: adds modern `dm_delivery.py` and `--target` support to the native implementation.
- `v2/src/shared/timeline.ts:192–224`: the former sender regex accepted ordinary user text, kept `(@handle)` inside the name, and treated delivery completions as generic process notices.
- `v2/src/shared/chat-steps.ts:60–72,379–387,438–447`: the former Bot-reply fold reused the 600-character progress limit; a single delivery could not form an activity disclosure.
- `v2/src/shared/messages.ts:281,621–624`: saved history and live injection already share `visibleRow`; the fix stays at that common projection boundary.

Native appearance/interaction is the reference, not a reason to copy every legacy heuristic. Desktop now requires an internal gateway display kind plus an exact delivery marker, or structured Bot author attribution; a text-only legacy row is ambiguous and remains visible. A `typed_ask` stamp overrides internal classification. Existing preview/unread fixtures now explicitly mark platform injections; unclassified sender headers are not silently reclassified. Hidden/refused/unknown rows and explicitly empty public projections keep their existing visibility restrictions.

## Receiving-side request and path examples

The second fixture uses Jasper and Nova. It includes a Bot-attributed request with `Constraints:` and `Reply needed:` text and a brace-expansion filename, followed by the same text typed by the person. The recipient request collapses; the typed copy does not. Mouse, keyboard, largest UI scale, increased contrast, live socket delivery and history reload are exercised.

| State, 520 × 500 | Light | Dark |
| --- | --- | --- |
| Before, recipient | [Before](before-recipient-light.png) | [Before](before-recipient-dark.png) |
| After, recipient | [After](after-recipient-light.png) | [After](after-recipient-dark.png) |

Native receiving-side handling is `HermesKit/Groups/DeliveryMessages.swift:35–45` (user-role delivery becomes a sender message), then `App/Chat/ChatRow.swift:849–856` and `App/Chat/BackgroundResults.swift:185–196` (compact “From …” background-result row), followed by `UpdateGroups`. `App/Chat/Debug/FakeChatSession.swift:726,827` records the delivery command's Bot author (`id: bot:<profile>`, `is_bot: true`). No native renderer branch matches `Reply needed:` or `Constraints:`; these are payload text. The native renderer still uses the normalized delivery-prefix/sender path rather than directly reading `is_bot`. Desktop additionally consumes the canonical structured `author`/`turn_author` identity described by `v2/vendor/hermes/gateway-contract.generated.ts:5916–5921,6096–6102`, without treating a pasted footer as authority.

The separate brace-expansion fix is in `src/shared/mediaText.ts` at `deliverable` and its inferred-token call. Previously any absolute `.png` token, including an inline-code naming pattern, became an attachment without checking whether the token was a path pattern. Automatic inference now rejects `{one,two}` patterns; explicit `MEDIA:`/`@file:` deliveries remain available for real files with literal brace names. A bogus inferred attachment also triggered `chat-steps.ts`'s attachment barrier (`backgroundReplies` and `quietHistory`), which explains why this receiving-side request could stay expanded even after sender attribution was recognized. `tests/brace-paths.test.ts` failed before that fix and passes after it; the recipient Playwright test asserts the pattern stays in the text and produces no file chip or preview control.

## Reproduction

Run `npm run build`, then `npx playwright test tests/bot-exchanges.spec.ts tests/bot-recipient.spec.ts --workers=1`. The focused test covers mouse and keyboard disclosure, the single-message case, long replies, light/dark, minimum desktop size, draft preservation, live delivery and history reload. `tests/bot-exchanges.test.ts` additionally covers exact typed copies, metadata provenance, malformed/quoted headers, origin wrappers, HQ notes, both delivery scripts, silent outcomes and failures.

For baseline screenshots only, run the same spec on the base with `HQ_BOT_EXCHANGE_BEFORE=1` and `-g 'bot exchanges disclose'`. The flag bypasses after-only assertions, not product rendering. Before the fix, the regression unit file failed all five tests.

## Verification status

- RED: five initial regression tests failed on the original code; both recipient-attribution tests failed before their implementation; the separate brace-pattern test produced a phantom attachment before its fix.
- Final throttled run: `npm run build` passed; focused unit selection passed 102/102; focused Playwright passed 6/6 with one worker and quiet mode. The final focused run covered the shared gateway/message boundary, both delivery directions, minimum layout, largest UI scale, high contrast, mouse/keyboard disclosure, saved/live history, literal user copies and brace paths.
- Full `npm test`, `npm run check:design` and base-failure comparison remain pending for the evening under the owner's Slow Mode instruction. This task's full-run processes were stopped; the interrupted candidate unit run is not a complete test result. The pull request is intentionally a draft until those gates are completed.

No iPhone/iPad source changed; their existing native code was inspected, not run. Native device behavior and a live VoiceOver session were not exercised in this simulator-free desktop task.
