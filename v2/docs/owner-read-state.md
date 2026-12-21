# Read state belongs to the conversation's gateway

Linked Bots keep the window on its original gateway. That window's Bot named
Jasper is not the owner of another gateway's Jasper, even when both gateways
use the same profile and session IDs.

## Ownership and admission

Linked viewing uses the same `ChatViewing` reporter as ordinary chats. The
main-issued conversation lease binds its HTTP adapter, account identity and
connection generation. The renderer reports only a visible linked pane and its
issued identity; it cannot select a host, HTTP path or transport.

The linked directory, loading/new chats, covered panes, background windows,
read-only connections and disconnected conversations do not report viewing.
Renderer focus/visibility is checked alongside native window focus, visibility,
minimization and Mac lock/sleep state. A native focus restore asks the renderer
to sample the pane again. Switching conversations or closing the view fences
pending intents immediately. Retirement drains the original reporter before
closing its adapter and releasing the broker lease.

Each window has a private viewing device ID. Closing one window cannot DELETE
another window's lease on the same gateway. PUT and DELETE are serialized.
Canonical-to-legacy fallback happens only after a 404 and a fresh admission
check; the successful route is reused for heartbeat and withdrawal. A revoked
owner is never replaced with the window's gateway. Failed optional reports are
best effort and expire with their TTL.

## Read markers and badges

A linked read updates only the owner's local read state, through the visible
transcript's timestamp. The receipt carries an explicit account + Bot + session
key; the receiving store compares all three before changing a marker or clearing
notifications. An unknown, replaced or different account cannot fall back to a
same-named local Bot. The existing profile-keyed `seen` format stays in its own
Electron gateway partition for compatibility; it is not a cross-gateway index.
Profile-only automatic `markSeen` calls are rejected while a linked conversation
covers that local chat. Explicit local Mark as read commands remain available.
A later reply survives that update. Main-chat server
read markers additionally require the owner's Sessions sync preference and the
existing revision/generation-checked `gatewayReadMark` contract. Side chats are
never passed to that main-chat contract; their local read state and the push
add-on's chat-specific viewing protocol remain separate mechanisms.

Linked badges are ephemeral projections of the owning broker section. They
are not persisted in the link file or copied into the host window's `seen`,
`unread` or read-marker preferences. Offline/connecting/removed owners drop the
projection. Visible linked rows retain their source reads through the broker;
hide, minimize, unlink and window close release those holds. This adds no
independent polling loop and fetches no chat history for a badge.

The Dock counts the broker's unique owner summaries, not every linked row,
Browse result or window tab. An owner computes its unread conversation count
from the main chat and distinct visible ordinary side chats, preserving its
mute and hidden-Bot rules. Two same-named Bots on different gateways remain
two owners; multiple projections of either remain one owner.

## Compatibility and proof boundaries

No synced format, phone/tablet overlay or plugin deployment changes. The
existing native viewing and read-sync overlays already bind reports to the
visible conversation's client. OpenClaw retains its adapter restrictions:
linking does not invent a Hermes viewing or read-marker endpoint.

The focused two-gateway Electron fixture uses duplicate Jasper/session IDs,
independent WebSockets and an authenticated fake HTTPS adapter. It checks the
actual B-only read-marker and viewing requests, unchanged A preferences and
B-only withdrawal on blur. With `HQ_PUSH_FIXTURE_SOURCE` set to the push add-on
source directory, its real dispatcher sends through a fake APNs sender. That
proves a chat-specific silent `read` payload, not delivery to an Apple device.
Physical iPhone notification receipt remains a separate acceptance check.
