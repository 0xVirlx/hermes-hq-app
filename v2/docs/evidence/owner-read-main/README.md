# Linked read acceptance on current main

Base: `eaac12c6aea23be9490a460b19e8810d1f02986a` (#1364). Tested code: `4a5043f1dc794f1a1df893dc239da6420745976c`.

## Why a read port is still needed

The same two-gateway real-Electron acceptance was run on an unmodified main application bundle, including the upstream fixture's explicit idle-active focus seam. It failed because B received zero viewing PUTs. This is evidence that linked presence/read integration is missing, **not** evidence that main falsely marked A as read. No code from the earlier stacked broker, owner-routing or alternate reporter implementation was carried over.

The local port uses the existing `src/viewing.ts` heartbeat, routes its linked owner through a drained transport transition, and uses the existing `gatewayReadMark` CAS helper. Main's broker, conversation client, `ownerReads` and `ViewingLease` implementation files are unchanged. The ordinary main/reply pair still uses that same window reporter. Main validates the token, scope, account generation, Bot and saved session; retirement waits before releasing the linked conversation adapter.

## Actual result

Three consecutive executions passed for each source-sync setting (6 cases). In the retained third sync-enabled result:

- A Jasper seen: `1797904871250` before and after.
- A unread: `["scout"]` before and after; every A Bot badge remains equal.
- Zero A read or viewing writes.
- B-only viewing and read CAS; exactly one real push-add-on fake-APNs silent `read`.
- B withdrawal uses the same viewing route/device on blur.

`owner-read-proof.json` is actual test output, not reconstructed data. `owner-read-sync-off-proof.json` records the opt-out case: B still gets its own viewing lease and silent read, while there is no linked read CAS. A's sync option never grants B permission to sync read marks; source opt-in is privately published by B's own window and is rechecked after awaits. Unknown source opt-in fails closed for CAS, not for viewing. The fixture completes B's ordinary setup read when sync is enabled before making its synthetic session unread for the linked interval. Both A snapshots flush through the existing persistence lifecycle hook; no equality assertion is relaxed.

## Images

`owner-read-light.png` and `owner-read-dark.png` are final fictional-data captures from that execution, 520 × 500 CSS px at 2× scale, largest interface text and reduced motion. Both were inspected: Gateway B attribution, transcript and composer remain readable; controls are not clipped and no private data appears. The faded first transcript row is the existing under-header scroll treatment.

Focused regression also passed ordinary main/reply viewing, native hide/lock, real add-on contract, Combined Sessions owner edits and draft preservation, linked owner routing and standalone dashboard connection (7 GUI cases). Focused units passed 31 cases.

## Full gates against the exact clean base

| Gate | Clean main `eaac12c6a` | Read port |
| --- | --- | --- |
| Node pass / fail / skip | 1826 / 4 / 9 | 1834 / 4 / 9 |
| Electron design pass / fail / skip | 295 / 2 / 8 | 297 / 2 / 8 |

Both revisions pass the 8 PR-rule tests and 116 design-rule tests. Full gates remain nonzero: Node failures match at `agent.test.ts:107`, `agent.test.ts:154`, `jobs.test.ts:49` and `reviewed-delivery.test.ts:39`; design failures match at `jobs-workspace.spec.ts:183` (scheduler blueprint save) and `library-workspace.spec.ts:121` (locale-dependent workbook formatting). No new failure identity was observed. `npm run check` builds successfully on both, then stops at those same four Node failures before the all-E2E stage.

The previously intermittent teardown cases at `placement-workspace.spec.ts:574` and `session-panel-workspace.spec.ts:98` passed in these full runs on both revisions. They did not recur; they are not classified as either a proven product regression or a proven baseline failure.

Fresh Mac `workspace.assemble` passed; its native/script inputs are unchanged by the subsequent sync-opt-in guard. This proves archive/patch/XcodeGen assembly, not compilation. Tracked-tree leak and whitespace checks passed.

No simulator, installed-app deployment, physical Apple delivery or spoken VoiceOver acceptance is claimed. The embedded All Gateways acceptance remains pending the mode's setting-scope decision.
