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
