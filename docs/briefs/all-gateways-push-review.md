# All Gateways push: review notes

Depends on #1271/#1272. Base: `feat/all-gateways-phase1` at `401408b6`.

## Design

- The push facade retains the focused gateway's Settings interface and the answer queue. Each saved, signed-in owner has its own registration worker, persisted ledger, retry epoch, status and seal key. Registration workers never persist the facade's answer queue.
- Saved-account REST sessions register every owner with profile `*`, without keeping extra foreground sockets alive or depending on All Gateways mode. Token changes and preference sync reach every worker.
- Focus changes and Add Gateway leave registrations and delivered alerts alone. Sign-out, removal and disabled notifications retain the existing unregister/owed-removal flow.
- Primary and pooled chat alerts retain owner hash, account ID, profile and stored session. Chat taps resolve a signed-in owner, then use the existing guarded focus/navigation flow. Ambiguous untagged legacy taps fail closed. Task reminders also carry their owner and use guarded task routing.
- Remote approval answers resolve the alert's saved signed-in owner rather than the focused client. Local actions replay through that owner's client and require the exact runtime/profile/request; signing out invalidates admission.
- Local and decrypted remote chat alerts use the same owner/profile/stored-session thread encoding. Withdrawal matches scoped threads or payload-qualified legacy alerts, not a raw session alone.
- A registered owner's APNs channel owns reply delivery, including on secondary sockets. Socket-only fallback deduplication uses owner/profile/stored-session/runtime/event sequence, shared across primary/secondary focus.

## Verification

- iOS Simulator: 161 tests passed, zero failed, zero skipped. Includes the requested notification, registration, identity, viewing, All Gateways and same-profile pane suites, plus server-request and task-reminder regressions.
- Isolated unsigned Mac Catalyst host: six `AllGatewaysSidebarTests` passed, zero failed, zero skipped.
- Mac Catalyst `build-for-testing`, with signing disabled: passed.
- The first unsigned iOS test attempt lacked Keychain access. Simulator tests were rerun with normal simulator signing; the successful runs supersede that attempt. An initial Catalyst build exceeded the command time budget; an incremental retry completed successfully.

These are unit/fake-client and compilation checks, not real APNs delivery or a two-gateway UI end-to-end result. No production account or gateway was used. Review should pay particular attention to concurrent sign-out/focus during a local approval replay and to migration of existing registration ledgers.

## Deferred two-gateway fixture E2E

The optional fixture extension is not included. Proposed follow-up:

1. Parameterize `scripts/fixtures/push-gateway.py` credentials and run two independent processes on ports 9810/9811, with separate state and credentials, both exposing bot `default` and the same stored-session ID.
2. Launch the disposable simulator with the existing fixture token seam. Add gateway A and gateway B, then poll both fixtures for a profile-`*` device PUT.
3. Clear each fixture's request history, focus A → B → A, and assert neither fixture saw DELETE. Rotate the fixture token and assert both saw its new value.
4. Inject a gateway-A alert while gateway B is focused. Assert the displayed account and stored session belong to A; repeat across cold launch and a racing focus. Remove A and assert only A receives DELETE.
5. Run the harness with `zsh`; construct `HQN_REF` as a directory whose `scripts/` symlink targets the versioned `windows/ci/fixtures` directory. Preserve both fixture receipts and xcresults outside the disposable worktree.

No PR is opened by this change; independent review precedes publication.

## Follow-up review: notification-side boundaries

- Local approval payloads now distinguish `runtime` from `stored`, carry the immutable `request_id` (or `approval_id`), canonical approval digest, server `expires_at`, owner hash, saved account ID and persisted login generation. Missing identity or server expiry never receives a freshly invented lifetime. Such alerts open the chat for review, not a legacy transport-ID answer.
- The notification adapter requires an independently bound live center mapping and an exact immutable-request/digest match before using the existing digest-aware answer API. It never calls `bound` using notification data. Cold/unbound alerts open for review. `LocalApprovalIdentity.answer` is the single TODO adapter for the separate approval API branch; `ServerRequests.swift` is intentionally untouched.
- Live seal lookup retains `(owner, key)`; decryption and opened-proof verification reject a claimed owner different from that key's owner. Proofs cover the entire dispatch object, including settlement/read/profile/action metadata. Local actions require a non-push trigger and the local approval category. Remote actions require the same complete identity, current login generation and expiry before admission to the token-authenticated remote path. Existing plugin approval payloads lack these fields and are deliberately review-only (no action category); the fields must be supplied by an updated plugin before its remote actions are restored. Unverifiable persisted legacy pending answers are discarded on upgrade, not replayed.
- Sign-out pins the departing saved account and retires its login generation before the first await. Reconciliation/token sync exclude the retiring worker. A new login queues behind its old worker's PUT/DELETE and cannot admit old local actions. Session rejection retires that owner too.
- Registration ledgers migrate into `hermes.push.ownerLedgers.v2` before workers are made. Confirmed ownership, candidates, uncertain legacy ownership and detached owed removals are retained. The map is written before old single-owner state is consumed. Notification-off upgrades still run DELETE; failed deletion remains indexed across restart. Unknown ownership waits for an independently known owner rather than guessing.
- Pending answers, settlement and feedback IDs are scoped by owner plus request. Local request withdrawal retains an owner-scoped transport-to-notice index. Chat reads capture their originating chat's persisted owner and profile. Sign-out removes only that owner's inventory; ambiguous legacy inventory is not matched by raw session alone.

### Unresolved server contracts: APNs fallback and same-host accounts

The read-only `origin/watch` plugin inspection found two constraints that a client-only patch cannot make disappear:

1. `push.py` `Push.payload` emits kind/session/request/profile/account but no stable reply event ID, runtime/sequence or written timestamp. `collapse_id` is only kind+session (or request), not reply identity. Therefore a reliable socket/APNs event-level fallback and late-duplicate suppression need an explicit shared event ID in the plugin and socket event. This patch makes failed/transient owner registration health stop suppressing socket banners immediately; the 20-second foreground fallback is **not implemented**. A suspended/background app cannot run a reliable socket timer; APNs remains the background delivery path, and foreground fallback cannot promise delivery after suspension or termination.
2. `push.py` `Store` uses `device_id` as its primary key **and** deletes every other row with the same APNs token on each upsert. `dashboard/plugin_api.py` PUT passes through this store and DELETE removes the device slot. An owner-qualified device ID alone would still collide on token deduplication. Concurrent two-account registrations on the same host are therefore **not supported reliably by this plugin contract**; plugin changes must qualify both the slot and token deduplication by owner. The client re-syncs surviving owners after removal, but that is restoration, not proof of simultaneous same-host support. No plugin files were modified.

### Follow-up verification receipts

- `build/push-review-frozen.xcresult`: iOS Simulator, **107 logical test cases passed**, zero failed/skipped; 15 suites. Includes 12 `AllGatewaysPushReviewTests`, 12 `AllGatewaysPushTests`, all requested notification suites, All Gateways foundation/settings/milestone suites, same-profile gateway panes and the ported queue/ledger regression suite. The xcresult tree also contains exactly 107 passed `Test Case` nodes.
- `build/push-review-catalyst-verified-build.xcresult`: Mac Catalyst `build-for-testing` passed with `CODE_SIGNING_ALLOWED=NO`.
- `build/push-review-catalyst-verified-tests.xcresult`: `AllGatewaysSidebarTests` passed, **7 logical test cases**, zero failed/skipped. One parameterized case has four arguments, so the per-device invocation count is 10; the tree has seven passed `Test Case` nodes and four passed `Arguments` nodes. The built host's `CFBundleDisplayName` was read back as `Q Push Review` before the successful launch.
- Earlier attempts are retained as history: a new-test optional-Bool assertion did not compile; a ported test still expected old four-owner debt truncation; the first Catalyst run had one sidebar rebuild-count failure. Those were superseded by the receipts above. The Catalyst rerun changed the isolated display-name build setting, not sidebar product code. Its initial host used the wrong display-name key; the corrected run checked both display-name keys and the actual built plist before launching.
- `git diff --check`, `python3 .github/scripts/leak_check.py origin/main` and an added-line privacy grep passed. No push, plugin modification or production deployment was performed.

Unit/fake-client notification-center seams are not real APNs delivery or a two-gateway UI E2E proof. The timed fallback and simultaneous same-host account contract remain unresolved as described above.
