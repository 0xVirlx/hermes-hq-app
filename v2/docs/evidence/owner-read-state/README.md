# Owner-read acceptance

Fictional real-Electron two-gateway fixture, 520 × 500 CSS px at 2× scale, largest text, reduced motion, light and dark. Captured after merging main `773cf8d32`; byte-identical to the inspected Gateway B heading, readable transcript and unclipped composer captures. The faded first row is the existing transcript-under-header scroll treatment.

`tests/linked-owner-reads-workspace.spec.ts` verifies B-only viewing and read CAS, exactly one fake-APNs silent read from the real push add-on, unchanged A `seen`/unread/all broker Bot badges, and matching B withdrawal on blur. The JSON is the actual before/after result, including endpoint calls and silent payload; no Apple delivery is claimed.

The fixture first completes B's ordinary setup read, then makes its fictional server mark unread for the linked interval. A snapshots flush through the existing `pagehide` persistence hook on both sides. A diagnostic run showed the stale persisted baseline already lagged the live store before the interval, with no live seen writer during it: live Jasper `1797889857080`, persisted `1797889856476`, then deferred persistence `1797889857080`. Diagnostic hooks were removed; exact equality assertions remain. Three consecutive corrected runs and the final focused regression passed.
