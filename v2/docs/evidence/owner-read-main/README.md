# Linked read acceptance on current main

Base: `eaac12c6aea23be9490a460b19e8810d1f02986a` (#1364). Tested code: `14395600fed97eaf4b10c1bca06bf236b8d43549`.

## Why a read port is still needed

The same two-gateway real-Electron acceptance was run on an unmodified main application bundle, including the upstream fixture's explicit idle-active focus seam. It failed because B received zero viewing PUTs. This is evidence that linked presence/read integration is missing, **not** evidence that main falsely marked A as read. No code from the earlier stacked broker, owner-routing or alternate reporter implementation was carried over.

The local port uses the existing `src/viewing.ts` heartbeat, routes its linked owner through a drained transport transition, and uses the existing `gatewayReadMark` CAS helper. Main's broker, conversation client, `ownerReads` and `ViewingLease` implementation files are unchanged. The ordinary main/reply pair still uses that same window reporter. Main validates the token, scope, account generation, Bot and saved session; retirement waits before releasing the linked conversation adapter.

## Actual result

Three consecutive executions passed on the committed code. In the retained third result:

- A Jasper seen: `1797903676564` before and after.
- A unread: `["scout"]` before and after; every A Bot badge remains equal.
- Zero A read or viewing writes.
- B-only viewing and read CAS; exactly one real push-add-on fake-APNs silent `read`.
- B withdrawal uses the same viewing route/device on blur.

`owner-read-proof.json` is actual test output, not reconstructed data. The fixture completes B's ordinary setup read before making its synthetic session unread for the linked interval. Both A snapshots flush through the existing persistence lifecycle hook; no equality assertion is relaxed.

## Images

`owner-read-light.png` and `owner-read-dark.png` are final fictional-data captures from that execution, 520 × 500 CSS px at 2× scale, largest interface text and reduced motion. Both were inspected: Gateway B attribution, transcript and composer remain readable; controls are not clipped and no private data appears. The faded first transcript row is the existing under-header scroll treatment.

Focused regression also passed ordinary main/reply viewing, native hide/lock, real add-on contract, Combined Sessions owner edits and draft preservation, linked owner routing and standalone dashboard connection (7 GUI cases). Focused units passed 31 cases. Full gate comparison is recorded in the handoff receipt, not inferred from these focused passes.

No simulator, installed-app deployment, physical Apple delivery or spoken VoiceOver acceptance is claimed. The embedded All Gateways acceptance remains pending the mode's setting-scope decision.
