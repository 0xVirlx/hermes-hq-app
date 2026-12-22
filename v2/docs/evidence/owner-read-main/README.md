# Linked read acceptance after current-main integration

Merged main: `c8a660f23ac810d4f0b8f0077cb9a3a10083d4d8`. Application code: `6d0d252f508c17673adc14d8b911bd0afc8e2df1`. Acceptance strengthening: `ca91a4615b18b7bdcbbf09fbc603157ea4942834`, which changes only the test. A subsequent fetch found `879aac640d0ac07a359a0202c7b58fbdc8a8d168`: it changes only iPhone dock code and its design note, with a clean `git merge-tree` result and no Electron/read overlap. Gate counts below are the actual c8a660f23 comparison, not a claimed rerun against that newer commit.

## Why the port exists

The same two-gateway real-Electron linked acceptance on unmodified main previously received zero B viewing PUTs. That demonstrates missing linked viewing integration, not a false-read finding against main. The port retains main's broker, conversation client, ownerReads and ViewingLease implementations unchanged. Its existing renderer heartbeat selects one drained owner transport and reuses gatewayReadMark CAS. It never substitutes the host's same-named Bot/session.

Main validates the token, scope, signed-in account, connection generation, Bot and saved session. Source session-sync opt-in is privately published by the source's own window and rechecked after awaits. Unknown or disabled opt-in fails closed for CAS, not for viewing. Retirement waits for withdrawal before releasing the owning adapter.

## Current acceptance

Both source-sync settings passed once each after the merge. The stronger test flushes settings with before-unload, not pagehide: it requires no B DELETE before explicit blur, then withdrawal on B's same device/route after blur.

| Source sync | A Jasper seen before = after | A unread before = after | A writes | Silent reads |
| --- | --- | --- | --- | --- |
| Enabled | `1797919087522` | `["scout"]` | 0 | 1 |
| Disabled | `1797919090169` | `["scout"]` | 0 | 1 |

Every A seen entry and every A Bot badge also compares exactly. B receives profile `jasper`, stored session `jasper-main`, TTL45. `owner-read-proof.json` and `owner-read-sync-off-proof.json` are byte-for-byte real outputs, not reconstructed responses. The raw B requests include its ordinary setup CAS; the test measures the linked interval relative to setupPatchCount and requires one additional CAS with sync enabled, zero with sync disabled. Each case dispatches one silent read through the real add-on to fake APNs; physical Apple delivery is not claimed.

## Gates versus clean c8a660f23

| Gate | Clean main | Read port |
| --- | --- | --- |
| Node pass / fail / skip | 1822 / 1 / 19 | 1831 / 1 / 19 |
| Design GUI pass / fail / skip | 292 / 1 / 12 | 294 / 1 / 12 |

Build passed. Focused units 36/36 and GUI 10/10 passed, including Chinese navigation/search/drafts and compact first launch. Both revisions pass 8 PR-rule cases and 116 design-rule cases. The matching Node failure is gateway-tabs.test.ts:79 (duplicate gateway display-name ordering); the matching design failure is library-workspace.spec.ts:121 (workbook percent locale). These are non-green full commands with no added failure identity. The fictional HOME deliberately skips installed-runtime discovery; those skips are not fixes for the older installed-runtime incompatibilities.

Fresh Mac workspace.assemble passed: archive, patches and XcodeGen only. No native compilation or simulator was used. Source and whitespace leak checks pass.

## Copy registration

New app-owned admission strings use main's shared uiText/catalog convention, with Simplified first and Traditional second. These pairs were written by the assistant and have not received fluent human linguistic review:

| English key | Simplified | Traditional |
| --- | --- | --- |
| Choose a visible conversation. | 请选择当前可见的对话。 | 請選擇目前可見的對話。 |
| Choose one linked conversation. | 请选择一个已关联的对话。 | 請選擇一個已連結的對話。 |
| Read sync is not enabled for this source. | 此来源尚未启用已读状态同步。 | 此來源尚未啟用已讀狀態同步。 |

Coverage checks require both variants and unchanged English fallback. Names, draft content and protocol values are not translated.

## Inspected captures and limits

The light/dark linked-modal images were refreshed only because main now blurs the backdrop. Both current images were inspected: source attribution, transcript and composer remain readable at 520 × 500 CSS px, 2× capture scale, with no control clipping. The top faded transcript is the existing under-header scroll treatment. No unrelated reference was refreshed.

Spoken VoiceOver, a fresh linked-modal largest-text/contrast walkthrough, physical APNs and installed-app deployment are not accepted here. The PR description leaves those review boxes unchecked instead of asserting them. This read/viewing port contains no All Gateways presentation UI; that mode remains a separate local branch.
