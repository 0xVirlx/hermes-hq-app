# Linked conversation ownership

The existing Linked Bots dialog now opens an owner-bound conversation through the
main-process gateway source broker. There is no new All Gateways selector or window.
This builds on the gateway source broker in #1336.

## Boundary

Main validates the saved link and resolves its account to one adapter. A broker
lease captures its connection incarnation and grants. Every subsequent request
carries the offered account identity, opaque connection generation, Bot and session,
in addition to the existing dialog token and session-selection scope. Main compares
all of them with the current conversation before invoking the adapter.

The account value is an opaque digest of the signed-in identity. The lease generation
is an opaque random value, not a host, path, credential or serialized broker stamp.
Neither display names nor the window's selected gateway participate in resolution.
Each adapter method checks its lease before and after awaiting. Connection acquisition,
authenticated file reads and upload commit also check the original lease. A missing,
removed, offline, reauthenticated or repermissioned source fails closed. It never
substitutes another Jasper or automatically replays an uncertain operation.

History and session-list reads, text/file/memo sends, attachment grants and saves,
Stop, supported approval responses and typed chat model changes all stay on that
adapter. The model endpoint constructs its target in main; it does not accept a
renderer-selected profile, session, revision, RPC or host. Warning-requiring model
changes still need review in the original gateway; this change adds no model picker.
Read here means transcript/history reads, not a new read-marker or viewing heartbeat.
Owner-scoped read synchronization and delivered-alert behavior remain separate work.

Adapters retain their own restrictions. In particular, OpenClaw deliberately refuses
approval responses through this client. Its linked view no longer offers buttons
that can only fail; it asks the person to review in the original gateway. Hermes
approval responses keep their exact reviewed request and owner checks.

## Drafts

Text drafts use the main-issued signed-in account identity, conversation kind, Bot
and saved session ID (falling back to the current session ID). One unsent new-chat
slot is separate from main and saved chats. Transport generations are deliberately
not part of the durable key. Each renderer/window keeps its own sessionStorage and
memory copy; drafts do not enter gateway sync. Assigned new-chat IDs migrate only
the original draft, and outstanding receipts remain unconfirmed across reload.
The old identity-less draft namespace is not imported into a different signed-in
owner. Attachment grants remain main-owned and are never serialized as text drafts.

## Evidence and limits

- `tests/conversation-owner.test.ts`: lease resolution, generation/grant revocation
  and post-await fencing. The initial RED run failed all three cases before the
  broker conversation API existed.
- `tests/linked-owner-routing.test.ts`: identical Jasper/session identities on A/B;
  B-only history, attachment, model, send, Stop and supported decisions; title
  changes; selection changes during send; A → B → A; forged owners; source removal.
- `tests/linked-owner-routing-workspace.spec.ts`: real IPC and two fictional
  OpenClaw websocket endpoints; B-only text/file send and Stop; A/B drafts after
  renderer reload; stale-generation rejection; preserved OpenClaw approval refusal;
  one BrowserWindow throughout; compact largest-text light/dark and axe checks.
- The existing Hermes-from-OpenClaw linked test verifies actual Hermes send and
  approval-response RPCs reach Hermes, not the window's OpenClaw gateway.
- Native macOS accessibility was checked for the fictional owner label and Stop
  action in the isolated fixture's exact PID. This checks the VoiceOver interface,
  not a spoken VoiceOver session. No simulator or physical-device test was run.

Fictional compact largest-text captures:

| Running reply | Restricted OpenClaw request |
| --- | --- |
| ![Light Stop](owner-routing/stop-light.png) | ![Light restricted request](owner-routing/restricted-light.png) |
| ![Dark Stop](owner-routing/stop-dark.png) | ![Dark restricted request](owner-routing/restricted-dark.png) |

Full `npm test`, `npm run check:design` and `npm run check` remain pending for the
unrestricted verification window. Focused results are not a substitute for them.
Mac workspace assembly verifies archive/overlay/project generation, not compilation.
iPhone and iPad sources and synchronized formats are unchanged by this Mac-only work.
