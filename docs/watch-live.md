# Apple Watch: live data (phase two)

The watch app (`HermesWatch`, #1149) reads the gateway the iPhone is using. It never signs in: the iPhone hands
it the saved gateways, and the watch calls the gateway over HTTP itself.

## What the iPhone sends

`WatchSync` (App/Watch/WatchSync.swift) puts a `WatchHandoff` (HermesKit/Watch/WatchAccounts.swift) in
WatchConnectivity's application context, only while a paired watch has the app (`isPaired`, `isWatchAppInstalled`):

- every saved Hermes gateway (OpenClaw gateways are left out): its id (`StoredAccount.key`), its name as Settings shows
  it, its address, its session cookies, a Nous **access** token and its expiry, a Cloudflare Access pair, and whether
  it is reached through the iPhone's SSH tunnel;
- which gateway is current (the watch starts on it and follows it when it changes);
- the starred models (`models`) of every gateway, each gateway's own;
- the iPhone's All Gateways Together switch and its group order (`allGateways`, `gatewayOrder`; the watch's own switch defaults to it);
- the bots of **every** gateway, in Bots list order, without hidden bots: profile, name, the stored id of its Bot Chat,
  the unread dot, and `rosterKnown`. The current gateway sends its live Bots list. The others send the roster the Bots
  list last saved to disk for that gateway (`RosterDisk` files, read by `WatchParkedRoster`, laid out by the same
  `RosterBuilder`); the iPhone never connects to a gateway just for the watch. A gateway never opened on the iPhone has
  no roster and is sent with `rosterKnown: false`. An older iPhone sends bots for the current gateway only
  (`rosterKnown` nil), and the watch copes with that;
- how each gateway's list is sorted (`sort`: `recent` or `manual`, the person's Bots › Filter › Sort By for that gateway) and,
  for each bot, `pinned` and `lastActive` (seconds). The bots are already in the iPhone's list order; see **Order of the
  bots** below. An older iPhone sends none of these and the watch leaves the order as it is;
- for each bot, optionally `preview`: the start of its last visible message for the watch's list view (Settings › Bots View ›
  List). It is the text the iPhone's own Bots list shows for the row (`Bot.preview`, cleaned by
  `RosterPreview.cleanPreviewText`) passed again through `WatchPreview.line`, which uses the chat's own `VisibleText`
  filters (no routing header, turn context, machine note, card wire tag or silence marker; Markdown marks and code fences
  dropped, whitespace flat) and cuts at `WatchPreview.maxLength` = 80 characters at a word, with an ellipsis. nil when there
  is nothing to show; an older iPhone sends none and the row has no line. The watch also keeps what it saw itself (a message it
  sent, an answer it read, the chat's last line when it closed: `WatchStore.localPreview`) and shows that only while it is
  newer than the iPhone's `lastActive` for the bot. Budget: 80 characters a bot is about 100 bytes; when the handoff is over
  `WatchSync.contextBudget` the previews of every bot are dropped before any gateway's roster (`WatchSync.fit`);
- the iPhone's dictation setting (`dictation`: `hermes` or `device`), worked out the way the iPhone's own dictation
  picks who hears the words (`DictationController.canListenLocally`): `device` only with Settings › Voice › Live Words
  on and Words From set to this device, otherwise `hermes` (Words From Hermes, or Live Words off, when the recording
  goes to Hermes). Sent again when it changes (`UserDefaults.didChangeNotification`, compared with the last value).

The Nous refresh token never leaves the iPhone. The Portal rotates it on every use and treats a replayed one as theft,
so a watch that renewed it would sign the iPhone out. When the access token runs out, the watch shows "Sign-in expired
· Open Hermes HQ on your iPhone to refresh." and waits for the next handoff.

It is sent again, a second after things go quiet, whenever the sign-in's Keychain item is written
(`AccountVault.didChange`: a sign-in, a switch, a renewed cookie or token, a removal) and whenever the Bots list
changes (`shareRosterChanged`, `shareLeaving`). Each bot's face follows as a 120 px PNG (`transferFile`, metadata
`face` = profile) when its head or photo changes. Nothing secret is logged.

**Faces that didn't arrive (v7).** The iPhone's record of sent faces (`WatchFaceLedger`, in memory) marks a face sent only
when `session(_:didFinish:error:)` reports its transfer without an error (metadata: `gateway`, `face`/`gatewayFace`,
`faceKey`); while it is on its way it isn't queued again, after an error it is due at the next sync. Before, it was marked
when queued, so a transfer that failed, was cancelled by a watch app update or was removed on the watch was never sent
again in that process. The watch asks for what it lacks: 20 s after a handoff (and after activation), then every 60 s
while something is still missing (five rounds), it lists the bots whose roster entry has a `faceKey` and whose file isn't in
`WatchFaces` (every gateway the iPhone can send for, parked ones too, not SSH ones; at most 30; at most one ask a minute)
and sends `{watchFaceRequest: [{gateway, profile, faceKey}]}` (`sendMessage`, `transferUserInfo` when the iPhone isn't
reachable). The iPhone forgets those entries and sends the files again (`WatchSync.watchLacks`). An older watch never asks
and works as before; an older iPhone ignores the message. `WatchFaces.prune` keeps the folder of every gateway the handoff
names, so a parked gateway's faces (All Gateways) stay.

The watch stores the handoff in its own Keychain item (`WatchVault`, service `ai.hermes.hqnative.watch.handoff`,
`kSecAttrAccessibleAfterFirstUnlock`) and the faces in its Application Support folder.

## Account-qualified photo versions

Every gateway's face uses its own `GatewayAccount.id` when asking `BotFaces.sharePhoto`; the wire identity remains
`StoredAccount.key`. Both current and parked gateways send photos, not just generated heads. The application context's
`faceKey` and the PNG transfer's metadata name the same head-plus-photo fingerprint. `BotFaces.didChange` schedules a
new handoff for a photo update on any registered store, including a non-focused store. A known photo that cannot be
read is retried rather than delivering a generated head under that photo's version.

On the watch, a named gateway never borrows an unqualified legacy file. Each PNG has a per-file `.version` sidecar;
a file missing the advertised version is requested again, even if an old PNG exists. A successful atomic file write
invalidates that URL only, retaining the old decoded image until its replacement loads. There is no whole-cache clear.
An older phone without photo versions still works, but cannot advertise an unseen secondary photo change.

The phone's multi-gateway pool must register each secondary `BotStore.photos` with `BotFaces` and continue refreshing
those stores. The pool in this base already calls `registerSecondary` on start and adoption. No edits to the pool or
its feature branch are required for registered stores. A gateway that is not running in the pool still has only its
parked roster/head: to keep its photos live while the pool is disabled, the phone-side owner must register and refresh
that gateway's photo store too, and schedule `WatchSync` after its roster cache is persisted. This patch does not open
new gateway connections merely for the watch. DEBUG `-WatchDemoScreen allGateways -WatchGatewayAvatarDemo` uses two
fixture gateways with the same profile `default` and different synthetic PNGs through the real file loader.

## What the watch reads (HTTP only)

A normal watch app can't open a WebSocket on a real watch (Apple TN3135: `URLSessionWebSocketTask` is low-level
networking there; the simulator allows it, so it can't prove this). Requests carry the bearer token (Nous) or the
cookies, plus the Cloudflare Access headers, go only to the gateway's own host and port, and follow no redirect.

| Need | Request (hermes-agent v0.23.1) | Notes |
| --- | --- | --- |
| Session still good | `GET /api/auth/me` | On Try Again only. Starting a source asks nothing: a refused or unreachable gateway shows on the first chat read, which the watch makes anyway |
| Bots | none: the iPhone's roster | REST `GET /api/profiles` has no Bot Chat id and no `has_avatar` (`hermes_cli/web_routers/profiles.py`); the roster with `canonical_session` is RPC `profiles.list` only |
| Faces | none: the iPhone's PNGs, files beside the handoff (`WatchSync.sendFaces`); the watch shows them through one shared loader with retries (`WatchAvatarLoader`) | Avatars are RPC `profiles.get_asset` only; no HTTP route |
| A chat's messages | `GET /api/sessions/{id}/messages?profile=&order=latest&limit=30&offset=N&inline_images=false` | `hermes_cli/web_routers/sessions.py` `get_session_messages` (`limit`, `offset`, `order=latest` → `db.get_messages(latest=True, offset=…)`; there is no `before` cursor); offset counts stored rows from the newest, so the watch moves it by the rows that arrived since (`WatchHistory.takeLatest`); newest 30 first, 30 older per scroll to the top, at most 200 kept; resolves the compression tip. The watch asks the gateway itself (no relay through the iPhone); a read that fails shows "Couldn't load earlier messages" with Try Again at the top of the chat (`WatchHistoryStatus.olderFailed`). The Bot Chat is hidden, so `GET /api/sessions` never lists it |
| Is a turn running | `/watch/asks` carries `working`; else `GET /api/plugins/hermes-hq-push/serve/working`, and `/sessions/working` only where the first answers 404 | Optional (Hermes HQ plugin); without them a reply is done once it stays the same for two reads. The `working` of a `/watch/asks` read counts when it is newer than the send and under two ask intervals old; a route that answered 404 is not asked again while the chat stays open |
| The bot's questions and approvals | `GET /api/plugins/hermes-hq-push/watch/asks?session=&bot=`, `POST …/watch/asks/{id}?session=&bot=` | Hermes HQ plugin 0.9.105 (`hermes-hq-push/docs/watch-api.md`); an older plugin's 404 means no cards, as before. See "Questions and approvals" below |

The watch shows the same bubbles as the iPhone's chat for the same history: `VisibleText.lines` (HermesKit/Chat/VisibleText.swift) holds the rules the iPhone's `Hydration`, `TimelineNotes`, `CronDeliveries`, `AskCards`, `DraftCards` and `MessageAlertCards` use, so there is one copy. Tool rows, silent replies (`[SILENT]`, `NO_REPLY`, bracketed stand-ins), notes, cards, cron runs that ask nothing, bot deliveries, hidden rows and the scaffolding Hermes writes around a message are left out; answers to cards show their words. Hidden rows still count toward the offset (it counts stored rows); a newest page with fewer than 10 bubbles reads further back (up to 6 pages).

## Sending, replies, approvals

The dashboard gateway takes prompts only over its WebSocket (`prompt.submit` on `/api/ws`); `POST
/api/sessions/{id}/chat/stream` (SSE) exists only in the separate API server (`gateway/platforms/api_server.py`, its
own port and key), not on the gateway the iPhone signs in to. So:

- **Send**: the watch asks the iPhone (`WatchRelayMessage` through `WCSession.sendMessage`; it wakes the iPhone app in
  the background) and the iPhone sends it the way the Ask Bot shortcut does (`AskBotIntent.send`). With the iPhone out
  of reach the chat shows "Not sent. Keep your iPhone nearby and try again."
- **Where it was written** (#1158): typed and dictated messages both end in `WatchStore.send`, so both take this road.
  The watch adds `WKInterfaceDevice.current().name` to the relay message as the optional `deviceName` (an older iPhone
  ignores the key; an older watch leaves it out). The iPhone passes `MessageOrigin(kind: .watch, name:)` to
  `AskBotIntent.send(origin:)`, and `ShareSender` adds the model-only note to `api_text`, for example
  `Hello\n\n[Sent from HQ on Apple Watch “Demo watch”]`. The name is cleaned like any device name, and a generic one
  ("Apple Watch") is dropped, leaving `[Sent from HQ on Apple Watch]`. The Ask Bot shortcut and Quick Actions send no
  origin, as before. The chat shows the typed text only; the note reaches the model alone.
- **Reply**: the watch looks at the chat every 1.5 s (`WatchReplyWatch`): "Working…" until the bot's answer after the
  message is in and no turn runs; a haptic when it ends. The answer appears whole, not word by word. A look is the
  newest row alone (`limit=1`); the whole page of 30 only when that row is new or its words changed. About 60 requests
  a minute in a turn (40 looks, 20 question reads that also say whether a turn runs), down from about 140.

**Cheap reads while a chat is open (#1149 perf A).** Every read of the open chat after the first (the idle refresh every
15 s, coming back on screen, each look of a reply) first asks for the newest row only. The same bytes, or the same
fingerprint (`WatchWire.signature`: ids, roles and words of that row, not times or counts), mean nothing is parsed and
`changed()` is not called, so the chat's body isn't recomputed. Otherwise the full page is read and parsed off the main
thread (`LiveWatchConversationSource.parsePage`, a detached task: JSON, `VisibleText`, cards); `WatchHistory.takeLatest`
says whether anything changed, and only then the chat is redrawn. An edit to an older row without a new or changed
newest row isn't seen until the chat is opened again. Nothing is asked by a timer while the app isn't on screen
(`isActive`: `WKApplication.applicationState == .active`); the person's own actions (opening, scrolling up, answering a
question) still go out. The watch has its own `URLSession` (`LiveWatchConversationSource.session`: ephemeral, no cache or
cookies, 10 s request and 25 s total timeout, waits for the network up to that, no redirect followed).
- **Questions and approvals**: see the next section.
- **Where the gateway has the Hermes HQ plugin's Watch API (0.9.104+)**, a send and its reply take the road in the next
  section instead of the iPhone relay and the 1.5 s reads; where it doesn't, everything above is as it was.

## Streaming replies and sending over HTTP (Watch API v1, #1149 perf E)

The plugin's Watch API (`docs/watch-api.md` in the plugin repo, `/api/plugins/hermes-hq-push/watch/v1`) lets the watch
send and follow a reply without the iPhone and without reading the chat over and over. Code: `HermesKit/Watch/WatchEventsWire.swift`
(pure: capabilities, send answers, the SSE parser, long-poll answers, `WatchReplyTurn`, `WatchStreamText`),
`WatchApp/WatchLiveEvents.swift` (transport, `WatchEventFollower`, `WatchCapabilityCache`, and the hook in
`LiveWatchConversationSource.reply`). Tests: `WatchEventsTests`, `WatchStreamReplyTests`.

- **Capabilities** (`GET /capabilities?profile=`) are asked at the first reply of a bot and kept 10 minutes per gateway
  and bot, a 404 or 501 too (`WatchCapabilityCache`). An answer that failed isn't kept. `canSend` is `authority && send`,
  `canFollow` is `authority && (events_sse || events_poll)`. No answer, 404, 501, `authority: false`, an `ssh`-only gateway:
  the older path, with no other request and no message.
- **Send**: `POST /sessions/{sid}/messages` with `client_id` (`watch-` + 20 hex characters, one per message), `text`,
  `mode: queue`, `origin: {kind: watch}`. 202 gives the chat's cursor from just before the send and the `admission_id`.
  A try that gets 5xx, 429 or no answer is repeated (three tries, 0.6 s and 1.2 s apart) with the same `client_id`, so
  a try that only looked lost is not a second message. 503 `authority_unavailable` (another bot of the same gateway), 404,
  501 and any other refusal (nothing was admitted): remembered, and the iPhone relay sends as before. Three tries
  without an answer: "Not sent. Couldn't reach the gateway. Try again." (it is *not* sent through the iPhone too,
  the first might have been admitted). With a gateway that follows events but doesn't take sends, the watch reads
  `GET /state` for the cursor, then relays through the iPhone as before, and still follows the events.
- **Following**: SSE first (`GET /events` with `Accept: text/event-stream`, `URLSession.bytes`, its own session with
  45 s idle and 330 s total timeouts), then long-polls (`wait=25`, answered whole), then the older reads of the chat. A
  stream that ends (the gateway closes it after 300 s) or drops opens again from the last cursor (`Last-Event-ID` and
  `after=`, 1 s, 2 s pauses), 3 failures in a row go on to long-polls, 3 more to the older reads. A page instead of an
  event stream (a proxy) counts as a failure. 401/403 end it as signed out. A stream is closed at once when the
  chat is left (`close`), and when the app isn't on screen (`isActive` is looked at every 2 s while following, and
  `resumed()` lifts it); it opens again from the cursor when the app is back. One stream at a time.
- **Drawing**: `delta` adds words to the bot's bubble; a `segment` (a tool line) ends a bubble and starts the next. The
  bubble is redrawn at most every 100 ms (the first words at once). Its Markdown part is whole paragraphs only (up to
  the last blank line outside a code fence) and advances at most every 0.5 s and at a segment's or the turn's end;
  what comes after it (`WatchMessage.liveTail`) is drawn as plain text, so a word never makes the bubble parse Markdown.
  The store hears each new text (it marks the chat as streaming). `turn.done` ends the turn at once (no waiting for two
  equal reads): the chat's newest page is read once (again after 0.4 s, twice, if its answer isn't stored yet) and the
  drawn bubbles go in the same step as the stored ones come, so the answer is never on screen twice and never missing. If
  the stored chat has no answer yet, the bubble stays until a read of it has one (`settledBaseline`).
- **`gap`** (frames missed, Hermes restarted): the chat's page and `GET /state` are read again; a turn no longer
  running ends there, else the events go on from the state's cursor. The words after a gap aren't drawn, the stored
  answer comes at the end. `ask` events (approvals and questions, when the gateway says `approvals` and `questions`)
  read `/watch/asks` at once, and while the events are followed the asks aren't polled (3 s without the API, 8 s idle).
- **Not on this road**: an `ssh`-only gateway, a bot whose gateway process has no session authority (503), a plugin older than
  0.9.104. Nothing is shown about it.

Measured on a fake gateway with the plugin's behaviour (scenario `reply` of the #1149 baseline script, a 60 s turn of
words every 120 ms, Release with the debug seams, Apple Watch Ultra 49 mm simulator): over SSE the first words are on
screen 7 ms after the gateway sent them (median of all words 5 ms) and the turn costs 3.8 requests a minute (the
capabilities, the send, the stream, and the one page read at the end); over long-polls the first words come after
0.26 s (the gateway holds a poll 0.25 s after its first event), the rest in batches about every 2 s (the pace), at 33
requests a minute. A bot that writes without a pause can't go below that over long-polls without the words coming in
bigger and bigger batches; a turn with long silent stretches costs about 2.5 requests a minute. The older road made
about 60 (140 before the cheap reads). The simulator's numbers: each redraw of the growing bubble takes the main thread
about 18 ms (7.6 redraws a second, 14 % busy over the turn), which on the real watch is to be seen.

### Trying it on a real gateway

SSE from a shell (placeholders; the plugin must be 0.9.104+ and the bot the gateway's launch profile):

```sh
H=https://hermes.example.com; B=$H/api/plugins/hermes-hq-push/watch/v1; AUTH='Authorization: Bearer <token>'
curl -s -H "$AUTH" "$B/capabilities?profile=<bot>"                                   # authority, send, events_sse true
curl -s -H "$AUTH" "$B/sessions/<session id>/state?profile=<bot>"                    # cursor
curl -N -H "$AUTH" -H 'Accept: text/event-stream' "$B/sessions/<session id>/events?profile=<bot>&after=<cursor>"
# in a second shell: send, then watch the first one print retry:, : cursor, turn.started, delta ..., turn.done
curl -s -H "$AUTH" -H 'Content-Type: application/json' -X POST "$B/sessions/<session id>/messages?profile=<bot>" \
  -d '{"client_id":"watch-test-0001","text":"Say hello in three sentences.","mode":"queue"}'   # run it twice: same admission_id
```

(`-H 'Cookie: <name>=<value>'` instead of the bearer for a cookie sign-in.) On the watch, with a real plugin:

- 5 minutes of a streamed reply on LTE (Wi-Fi off, iPhone away), then through the iPhone as the link (Wi-Fi off on
  the watch): words arrive while the wrist is up, the bubble doesn't jump when the Markdown part advances, and the
  answer isn't there twice at the end.
- Wrist down in the middle of a reply and up again: the stream closes, then opens from the cursor; no text lost or repeated.
- Leave the chat in the middle of a reply: no request goes on (check the gateway's access log); open the chat again later: the answer is there.
- A bot that isn't the gateway's launch profile: the send still works through the iPhone, with no message about it.
- A plugin before 0.9.104 (or the plugin off): as before; a gateway restart in the middle of a reply (`gap`): the answer is whole at the end.
- Airplane mode in the middle of a reply and back: the reply ends without a hang; the battery in a 5 minute turn.

## Questions and approvals

A turn that waits on the bot's question (`clarify`) or on a command approval reaches the iPhone over the WebSocket
(`clarify.request`, `approval.request`), which a watch app can't open. The Hermes HQ plugin (0.9.105) reads the same
list over HTTP and answers through Hermes's own answer path (`SessionAuthority.respond`, what the iPhone's
`clarify.respond` / `approval.respond` reach), so Hermes publishes `clarify.settled` / `approval.settled` and the card
goes from the iPhone too. The plugin's contract is `hermes-hq-push/docs/watch-api.md`; the watch's side is
`WatchAsksWire` (HermesKit/Watch/WatchAsksWire.swift) and `LiveWatchConversationSource`.

- **When it reads**: `GET /watch/asks?session=<Bot Chat>&bot=<profile>` when the chat opens, every 3 s while a turn
  runs (the answer's own `working`, or the watch waiting for a reply), every 8 s otherwise (`asksIdle`), not while the app is off screen, at once when a reply ends
  and when the app comes back on screen (`WatchStore.resumed`). Only the chat on screen is read; closing it stops the
  reads. `bot`, not `profile`: Hermes sends a plugin request whose `?profile=` names another bot to that bot's own
  plugin host, where no chat runs.
- **Cards**: each waiting one is a message at the end of the chat (`WatchAsk.message`, id `ask-<id>`): a question is
  the existing question card, sheet or inline entry (`WatchQuestion`, Inline Questions); an approval is the existing
  approval card and sheet or inline buttons (Inline Approvals), with only the decisions Hermes offers
  (`WatchMessage.approvalChoices`): Run, Reject, and More… when Allow for This Chat or Always Allow is offered. A
  command longer than the plugin shows whole (8,000 characters) can only be rejected on the watch, with a line that
  says so. The demo's "Demo approval" line stays the demo's.
- **Answering**: a tap sends at once (`POST /watch/asks/{id}`, `{"answer": …}` or `{"choice": "once" | "session" |
  "always" | "deny"}`). A question shows the answer while it goes, then the card goes; an approval turns into a short
  line ("Run Once…") and goes. No answer at all, or 502–504, is sent once more (the plugin takes the same answer twice
  as one). 409/410 (answered on the iPhone, timed out, the turn ended): the card goes with "Already answered, or no
  longer waiting." Any other failure brings the card back waiting (a new id, so its view starts over) with "Your answer
  wasn't sent. Tap it again to retry." or "Your decision wasn't sent. Try again."
- **Wrist taps** (`WatchAskHaptic`): a click on a decision, `.notification` when a question or approval comes in while
  the chat is open (not for those already there when it opened), `.success` when Hermes took the answer, `.failure`
  when it wasn't sent. The simulator plays none: check them on a watch.
- **An older plugin**: its 404 (FastAPI's own `{"detail": "Not Found"}`) or a 501 means no cards and no more reads
  until the chat opens again, exactly as before 0.9.105.
- **Checking it**: `-WatchDemoScreen liveQuestion|liveQuestionSheet|liveApproval|liveApprovalSheet` runs the live source
  on a made-up gateway in the plugin's own format (`WatchDemoLiveAsks`); add `-WatchInline questions` or
  `-WatchInline approvals` for the inline entries. `WatchAsksTests` covers the decoding, the requests, the answers and
  when it reads.

## Gateway list on the watch

With more than one gateway, the name on the clock's row (top leading; the clock is top trailing, there is no gear up there) has a small grey arrow on its left. Tapping the
name opens a compact list of the iPhone's gateways, the one in use ticked. An SSH gateway is grey and says "Not available
on Apple Watch"; a tailnet address says "iPhone nearby" (a hint, nothing is checked). One gateway: no arrow, no list.
Picking one shows that gateway's bots and uses its own session (`WatchStore.selectGateway`): running replies stop, chat
memory and chat states are cleared, and errors (unreachable, sign-in expired, no roster) are the chosen gateway's.
Messages the watch relays through the iPhone carry the gateway id; the iPhone sends only for its own current gateway.

The pick is the watch's own and is kept in its defaults (`WatchGatewayChoice`) until the iPhone's current gateway
changes; then the watch follows the iPhone. The last real change wins; the same handoff sent again is not a change, and
a pick made before the iPhone ever named a current gateway survives its first word. A gateway the iPhone removed falls
back to its current one. No saved roster: "No bots yet · Open this gateway once on your iPhone."

### All Gateways Together (v4)

The iPhone has the same mode (Settings › Gateways › Show All Gateways Together, and an "All Gateways" row at the top of
its gateway menu, `AllGatewaysMode`): its Bots list then shows every Hermes gateway's bots in groups, in the order
the person gave them (`GatewayGroupPrefs.order`, else the saved order; picking a gateway in the menu leaves the mode).
The watch does the same with the rosters it already has:

- The handoff carries the iPhone's switch (`allGateways`) and its group order (`gatewayOrder`, renamed from
  `GatewayAccount.id` to `StoredAccount.key` by `WatchSync.handoff`; a gateway it doesn't name follows in saved order).
  `WatchSync` sends again when either changes. An older iPhone sends neither: the mode stays off.
- The watch's own switch is **All Gateways** in Settings (shown only with two gateways the watch can use; SSH ones don't
  count). Its default is the iPhone's value, off if the iPhone never said. It follows the dictation rule
  (`WatchAllGatewaysChoice`, in the watch's defaults): the watch's flip stays until the iPhone's switch changes again,
  and the same value sent again with every handoff is not a change.
- On: the carousel lists every usable gateway's bots, gateways in the iPhone's order, bots in each roster's order
  (`WatchAllGateways.bots`). A bot's row id is `<gateway>␟<profile>` (two gateways can have an `atlas`); its chat id is
  still the profile. The centred bot shows its gateway's name in 10 pt grey under its own. A gateway without a saved
  roster adds nothing. The clock's row says "All"; the arrow and list stay, with **All Gateways** as the first row,
  ticked in the mode and then no single gateway is. **Picking a gateway in the list ends the mode** (as on the iPhone);
  picking All Gateways turns it on. The Settings switch does the same.
- Opening a bot of another gateway makes that gateway the one the live source reads (`WatchStore.focus`, the same
  switch as picking it in the list: running replies stop, chat memory is cleared) while the mode stays on. A gateway the
  watch can't read from (signed out, SSH) doesn't blank the carousel: another one is read.
- A send for a gateway that is not the iPhone's current one is still refused by the iPhone. The watch shows its
  answer in a small glass note in the chat with the gateway's name: "Not sent. Switch to Studio on your iPhone first."
  A model or thinking change says the same in the bot menu.
- DEBUG: `-WatchDemoScreen allGateways` (and `settings`, which now runs on the three demo gateways so the switch shows).

## Order of the bots (v5)

The carousel, in one gateway and in All Gateways Together, lists the bots as the iPhone's Bots list does for the person's
Filter › Sort By (`BotSortOrder`), which the iPhone keeps **per gateway**:

- **Recent Activity** (default): pinned first (tiles in the order they were dragged to), then the newest message first, ties
  in roster order. `BotRoster`/`RosterBuilder` give it; `BotList.sorted` and the watch use the same comparison
  (`WatchBotOrder.recencySorted`). Activity is `Bot.lastActive` (the Bot Chat's last message time), pins are `Bot.pinned`.
- **Manual**: the saved order (`BotDeviceState.rowOrder`, profile names). `BotStore.rowsManual` is true while it exists.
  The watch never moves a bot.
- The current gateway sends its live list (`BotStore.bots`); another gateway sends what its saved cache lays out
  (`WatchParkedRoster`, `rowOrder` read from `botstate-<key>.json`). Sort, pins and times are sent again when they change
  (`AppModel.botsChanged` → `WatchSync.rosterChanged`, which skips a change the watch has no use for).
- All Gateways Together: gateways stay in groups in the iPhone's group order, each group in its own gateway's sort, as on
  the iPhone.
- **Pinned first (v8).** In both views (carousel and list), under Recent Activity and Manual and with an iPhone that sends no
  sort, pinned bots are on top, in the order the iPhone sent them (`WatchBotOrder.pinnedFirst`, a stable partition; Manual
  used to leave a pin wherever it was dragged). A message sent here never moves a pinned bot nor goes above one. In All
  Gateways Together the pins of every gateway come first (gateway order), then each gateway's group. In the list under Sections
  the first block is **Pinned**, as on the iPhone; under None the pins are on top with no header. A pinned bot wears a small
  `pin.fill` (8 pt, accent colour) right of its name, in the list and under the portrait in the carousel (`WatchPinMark`): it
  is fixed size, so a long name is cut, not the pin, and it is clear of the unread badge, which stays on the portrait's rim.
  VoiceOver says "pinned" after the name. Screens `pinned-list-49.png`, `pinned-carousel-49.png`; DEBUG `-WatchDemoGroups pinned`.
- Sections: the order sent is the iPhone's list order as it is (pins, then sections), so with Group By › Sections the
  watch keeps it until it has news of its own.

**Live changes on the watch.** The watch itself learns of activity when it sends a message or reads the answer
(`WatchStore.noteActivity`). In Recent Activity such a bot moves ahead of the other unpinned bots, but only if that time is
newer than the iPhone's `lastActive` (a watch clock that runs behind moves nothing); the next handoff replaces it with the
iPhone's own order. Manual and an iPhone that sends no sort ignore it. **What I chose for when it moves**
(`WatchStore.reconcileOrder`): never while a finger or fling is on the carousel, and never while a chat is open. The list
is covered then; the change is held and applied (1) when the carousel comes to rest (`carouselMoving(false)`), or (2) as
the chat gives way to the list, before the carousel is put back on the opened bot (`willReturnToList`). When it is applied
with the carousel standing, the view scrolls back to the bot in the middle by id (`HermesWatchApp`'s `store.bots` change),
so the bot in the middle stays in the middle even if its row moved. Not checked on a real watch or in the simulator's
UI: the unit tests (`WatchBotOrderTests`) cover the order and the holding, not the scroll.

## How fast a change reaches the watch (v8)

| What changes on the iPhone | Reaches the watch |
| --- | --- |
| A pin, a bot's section, the order, Sort By, unread, a last message (the Bots list rebuilds: `BotStore.rebuild` → `AppModel.botsChanged` → `WatchSync.rosterChanged`, which compares `WatchSyncRoster.rows`, where pin, section, order and `manual` are part) | the handoff is sent 1 s after the last change (the burst delay in `WatchSync.schedule`), only while the iPhone app runs and a paired watch has the app |
| Group By (a defaults key, `hq.bots.groupBy`, watched with the dictation setting) | the same, 1 s after the key changes |
| Any of them while the app on the iPhone is not running | next time it runs, or when the watch asks (below) |
| Delivery of a context | the system decides when the watch app gets it (`didReceiveApplicationContext`: at once with the app in front and the iPhone near, else at its next launch or wake) |

**Asking (`WatchHandoffRefresh`, `WatchHandoffRequest`).** When the watch app comes to the front (`scenePhase` `.active`), appears,
or returns to the bots list, and the last handoff it got is older than 30 s (or none came since launch) and the iPhone is
reachable (`WCSession.isReachable`), it sends the message `watchWantsHandoff` (`sendMessage`, with a reply handler); at most once
in 30 s whatever the triggers. The iPhone reads its Bots list again (`WatchSync.rosterSource`, the current gateway's
`BotStore`), builds the handoff from its state of that moment **even when nothing changed**, sends it as the context when it differs from
the last one, and returns it in the reply (an identical context is not delivered again; a reply always is). The watch takes the
reply as any handoff. A handoff that arrives by either way counts as fresh, equal to the last one or not. An iPhone build that
doesn't know the message answers with an error or nothing, so nothing is lost; no retry before 30 s. Unreachable (iPhone far
away or its app not able to run): no ask, the watch keeps the last handoff. Not measured on a real pair: the reply carries the whole
handoff (under the 100,000-byte budget); if the system refuses a reply that size, the context send still delivers it.

## Kept chats, handoff in place, prefetch (v9)

**Kept chats (stale while revalidate).** A chat that was open before is on screen in the first frame of the next visit, and the
gateway's newest page is merged in quietly; nothing blinks and the transcript stays at its end.

| Where | What |
| --- | --- |
| Memory (`LiveWatchConversationSource.remembered`) | the last 4 chats, as `WatchChatSnapshot`; read synchronously by `open`, so the first render already holds them |
| Disk (`HermesKit/Watch/WatchChatCache.swift`, an actor) | `Caches/WatchChats/<8 bytes of SHA-256 of the gateway id>/<profile>.json`; read a moment after `open` when memory has nothing |

- *What is kept*: the newest 60 bubbles after `VisibleText` (fewer when their words pass 400,000 bytes), the cards the tool calls
  draw, the stored row ids that place the next older page (`rowsRead`, `newestRow`, `reachedStart`), the chat's id and the roster's
  Bot Chat id. When bubbles are left out, `rowsRead` is lowered to the number of kept row ids, so the next older page overlaps what
  is kept (`takeOlder` shows a row once) instead of skipping rows. A different Bot Chat id in the roster (a new chat on the iPhone)
  means the kept chat is ignored.
- *What is never kept*: tokens, cookies, the gateway's id as it is (its digest only), tool rows, raw answers, an approval's command,
  the watch's own notes, **questions and approvals**: they are read from the plugin every time a chat opens (`/watch/asks`) and show
  only when that read has answered.
- *Merge*: `WatchHistory.takeLatest` as before: a kept chat is a loaded history, the newest page's rows replace their copies and new
  rows go at the end; 30 or more new rows start the chat again from the newest page. A gateway that does not answer leaves the kept
  chat on screen; only a refused session (`signInExpired`) is said.
- *Writes*: one second after the last change (many changes, one write), atomic, `completeUntilFirstUserAuthentication`. At most 12 chats
  and 3 MB in all (oldest first out); a chat that alone would not fit is not written. A file that is not this build's is deleted.
- *Cleanup*: `WatchLink.take` prunes the cache with the faces: a gateway the iPhone no longer has, or one with no session, loses its
  chats; no gateway at all removes everything (also at launch with no saved handoff). iOS may empty Caches at any time: the watch
  then reads the gateway as before.
- DEBUG `-WatchChatCache clear` starts a launch with nothing kept (measurements).

**Handoff in place (`WatchStore.updateInPlace`).** The iPhone hands over again whenever a bot says something. When the gateway is the
one being read (same id and address) and the bots list is on screen, `LiveWatchConversationSource.update(account:)` replaces the roster
and the credentials where the source stands: the open chat, its messages, a reply on its way, the questions on screen and the pending
answers stay. Only another gateway or address, or a notice on screen (sign-in over, no answer), starts a new source as before. An open
chat whose Bot Chat id changed in the roster is closed and opened again. Before this, a handoff with the chat open emptied it and left
it on "loading" (the source was replaced and the chat view asks for its messages only when it appears).

**Prefetch (`WatchStore.prefetch`).** The carousel calls it after resting 0.6 s on a bot, the bots list for bots with something
unread. The source reads the bot's newest page into its kept chats (memory and disk), so the first open also comes from them. Limits:
one read at a time (three may wait, the rest are dropped; the carousel asks again when it rests), a bot at most once per
`prefetchGap` (60 s, counted from the start of the read), only with the app on screen, never for the chat that is open, never for a bot
of another gateway in All Gateways Together, and not on a link that is metered (`WatchNetworkCost`: `NWPathMonitor` `isExpensive`
(cellular, hotspot) or `isConstrained` (Low Data Mode), or no path yet) or in Low Power Mode. Not checked on a real watch: whether the
watch reports a link through the iPhone as `isExpensive`.

**A streamed reply meets the kept chats.** The kept chat is built from the stored history only (`WatchChatSnapshot(history, …)`), never
from the bubbles of a streamed reply (`stream.messages`), and `WatchMessage.liveTail` is left out of its `CodingKeys`: nothing that is
still arriving reaches memory's copy or the disk. Leaving a chat mid-reply keeps the chat as stored and closes the stream. When the
turn ends, the stored page is merged into the history first (`take`), the drawn bubbles go in the same step, and only then is the chat
kept again, so the answer is on the disk once. A handoff of the same gateway (`update(account:)`) leaves the stream open and the
bubble where it is; a new Bot Chat id behind the open chat, or another gateway (the source is replaced and its replies cancelled),
closes it. A prefetch only reads the newest page of a chat: it never asks for capabilities and never opens a stream. Tests:
`WatchStreamCacheTests`.

**Long-poll pace (decision).** SSE is the main road (about 4 requests a minute while a bot writes). The long-poll road keeps its 2 s
pause after a poll that brought words: about 33 requests a minute for a bot that writes without a pause, words in batches. That is
accepted; it is not shortened to reach 10 a minute (that would need 6 s batches).

## Group By in the list (v8)

Settings › Bots View › **List** adds a second row, **Group By**: **Sections** or **None**, as Filter › Group By on the iPhone
(`BotGroupBy`, key `hq.bots.groupBy`). With the carousel the row is hidden and the carousel is unchanged.
(`WatchGroupBy`, `WatchBotGroups`, HermesKit/Watch/WatchGroups.swift; screens `list-sections-49.png`, `list-none-49.png`,
`settings-list-49.png`, `settings-carousel-49.png`, `list-sections-40.png`.)

- **What the iPhone sends.** `WatchHandoff.groupBy` (`sections` or `none`) and, per bot, `WatchRosterBot.section` (the name
  `BotList.compose` files it under; nil for an unassigned bot or a pinned one). The sections' order is not sent: it is the order of
  each section's first bot in the roster the iPhone sent, which is how `compose` orders them. Group chats are not on the watch, so
  they are not sent. A change of Group By (a defaults key, watched with the dictation setting) or of a bot's section or pin sends a
  new handoff after the usual 1 s (`rosterChanged` compares the rows, and `section` is part of them).
- **Default and override.** The watch follows the iPhone until the person picks a value in Settings; that value is the watch's own
  from then on (`WatchLocalSettings.groupBy`, nil until chosen; no way back to "follow the iPhone" short of reinstalling).
  An iPhone that sends nothing is **None**: one list, no headers. A saved choice a later build wrote that this one doesn't know is dropped.
- **Sections.** Small grey headers (11 pt semibold, like a system List section header), the bots under each in the order the iPhone's
  Sort By gives, a section with no bot has no header, **Unassigned** has one only when it holds a bot and another header exists.
  When there is nothing to name (no section, no pin) Sections looks like None. The Settings tile stays last. **None**: one list in the
  iPhone's order, no header.
- **All Gateways Together.** Gateways keep their groups. Under Sections each gateway has its own sections, headed
  "Section · Gateway" ("Unassigned · Gateway"), in the iPhone's gateway order: two gateways may both have a "Work" and they are
  not the same section. Under None it is the one combined list.
- **Budget.** `section` is a short string per bot and `groupBy` one word. `WatchSync.fit` still cuts the grey preview lines first
  and then other gateways' rosters; the sections stay (`WatchGroupSyncTests`).

## Screens

| Gateway state | Watch |
| --- | --- |
| No handoff, or no gateways | "Add a gateway on iPhone" |
| Current gateway uses SSH | the SSH sentence |
| No cookie and no token, Hermes refused the session (401/403 with Hermes's JSON), or the Nous token expired | "Sign-in expired" · "Open Hermes HQ on your iPhone to refresh." |
| The chosen gateway has no saved roster on the iPhone | "No bots yet" · "Open this gateway once on your iPhone." |
| No answer, a proxy's or Cloudflare's refusal, a redirect, 502–504 | "Can't reach this gateway" (Tailscale words for a tailnet address) + Try Again |

## Checking it without a phone

DEBUG builds accept `-WatchHandoff <base64 WatchHandoff JSON>`, which stands in for the iPhone. With the loopback
fixture gateway (`windows/ci/fixtures/performance-fixture-gateway.py`, synthetic data, a password it writes to its
credentials file), log in once, put the cookie in a handoff for `http://127.0.0.1:<port>`, and launch the watch app
with it. The demo (`-WatchDemoScreen`) and the unit tests (`WatchLiveTests`, `WatchSyncTests`) use made-up data only.

## Bot menu and thinking level

A tap on the bot's portrait in the middle of the chat's bottom bar opens the bot menu (`WatchBotMenuView`): a small
portrait, the name, a **Model** row and a **Thinking** row, in small type. The Model list holds only the models starred
on the iPhone (`ModelPrefs.favorites`, sent as `WatchAccount.models`), plus the chat's own model when it isn't one of
them. The Thinking row opens the full-screen gauge (`WatchThinkingGauge`): an arc of square controls from the lower
left to the lower right. Only the first lit is Off; all of them lit is the model's top level; the path between the lit
controls glows and carries a slow light. A finger on the arc or the Digital Crown moves it, each level plays a haptic,
the level's name sits under the arc and the round check in the middle keeps it. Reduce Motion turns off the glow, the
running light and the springs (a short fade remains).

Which levels the gauge shows comes from the picked model: the gateway catalog's `reasoning_efforts` (Off first when the
model `can_disable_reasoning`; unknown counts as yes). When the catalog doesn't list levels, the whole scale (Off,
Minimal, Low, Medium, High, Extra High, Max, Ultra) is shown, as the iPhone's menu does. A model that doesn't think
has no gauge ("Not on this model"). Changing the model keeps the level when the new model takes it, else the nearest.

The watch doesn't write to the gateway itself: model and level go to the iPhone in a WatchConnectivity message
(`WatchRelaySettings`), the iPhone changes the bot's chat the way its own model menu does (`ShareSender`) and answers
with the state. When the iPhone is out of reach, the chat isn't known on the iPhone yet, or the gateway is slow, the
menu says so in a sentence and nothing changes. The message carries the gateway id like a sent message does: the iPhone
changes a chat on its own current gateway only and otherwise answers "Not changed. Switch to this gateway on your
iPhone first." Starred models are sent for every gateway (each has its own), so the menu lists them on whichever
gateway the watch is looking at. DEBUG: `-WatchDemoScreen botMenu|thinkingGauge`, `-WatchThinking
<level>`, `-WatchGaugeDemo` (the simulator can't turn the Crown, so the demo calls the same `select(_:)` the Crown does).

## Dictation setting on the watch

The watch's Settings (the carousel's last element, or the list's last tile, "Settings") has **Bots View** (Carousel, the default, or List; kept on the watch only) and Dictation: Hermes or
Apple Watch. It starts with the iPhone's value. A pick on the watch wins until the iPhone's setting changes again: the
same value arriving with every handoff is not a change, a different one takes over (`WatchDictationChoice`, kept in
the watch's defaults with which side won; the footer says "From your iPhone…" or "Chosen on this watch…"). With
nothing from the iPhone the watch uses Apple Watch, the iPhone's own default.

## Dictation

watchOS has no Speech framework, so the watch can't hear words itself the way the iPhone does.

- **Apple Watch**: the mic is a `TextFieldLink`, the system's text input with its own dictation. What it returns is sent
  as an ordinary message. Nothing of ours runs while it is open.
- **Hermes**: the watch records (`WatchApp/WatchRecorder.swift`, `AVAudioRecorder`, AAC in M4A at 24 kHz mono, as the
  iPhone's `DictationRecorder`) and reads the microphone level every 0.1 s. `WatchSilenceDetector` turns levels into
  speech and quiet. The room's quiet level (`floor`) is the lowest reading of the first 0.5 s, never above -40 dBFS (a
  person who speaks at once doesn't set it to their voice). Speech starts at 12 dB above it and -45 dBFS, two readings in
  a row (one loud reading, a tap on the table, is not a word), and is kept at 6 dB above it (hysteresis: softer syllables
  don't end a sentence). A dip of up to 0.3 s inside speech (hangover) is still speech. The floor never rises during
  speech or the hangover; in quiet it rises 2 dB a second, only after 1 s of unbroken quiet and only from readings within
  8 dB of it (a fan turning on is followed, a long sentence can't drag it up). Missing readings (a late timer) are not
  quiet: each reading counts 0.1 s whenever it arrives. After the first word the first 0.7 s of quiet (counted from the
  end of the hangover, a breath) fill nothing; then the ring around Send fills
  evenly over 2.0 s (drawn from the clock every frame, `TimelineView(.animation)`) and 2.7 s of quiet send the take.
  Nothing else delays it: the ring's clock starts after the last word and its hangover. The end of a take happens once: a second
  Send, the ring full again or the chat closing while the words travel send nothing more (`WatchDictation`, and the
  recorder deactivates its audio session once). A word empties the ring in 0.2 s; tapping Send sends at once; X cancels and deletes the recording. Eight seconds
  without a word end with "No Speech Detected"; a take ends at 60 s. The waveform (`WatchWaveform`) draws the last 15 levels and lives the whole take: quiet readings push level 0, so
  the bars run down to a calm swell (low bars, a wave drifting across them, phase from the clock in a `TimelineView`),
  and speech lifts each bar above it as before. Reduce Motion: in quiet the bars rest, small and still. DEBUG
  `-WatchDemoScreen chat -WatchDictateDemo` starts a take with the demo engine (words, then quiet).
  Settings › Auto-Send After Silence (on by default, kept on the watch only) off: no ring and no sending by quiet; only
  Send sends, X or Back drops the take, and the 60 s limit still applies.
- Before recording, as the iPhone does: the microphone permission (`AVAudioApplication.requestRecordPermission`,
  `NSMicrophoneUsageDescription` in the watch's Info.plist, no entitlement) and `GET /api/config?profile=<bot>`
  (`stt.enabled: false` stops it; an answer slower than 2 s or unreadable counts as on).
- The take goes to the bot's gateway like the iPhone's (`VoiceGateway.transcribe`): `POST /api/audio/transcribe?profile=<bot>`
  with `{"data_url": "data:audio/x-m4a;base64,…", "mime_type": "audio/x-m4a"}`, 45 s timeout; hermes-agent
  `hermes_cli/web_routers/audio.py` `transcribe_audio_upload` answers `{"ok", "transcript", "provider"}`. The words are
  sent to the bot as an ordinary message (through the iPhone, like typed text).
- Messages, in the iPhone's words (`DictationController`): Speech to Text off (`stt.enabled: false` or the 400
  `STT is disabled…`) → "Voice Unavailable / Speech to Text is off on your gateway…"; an empty transcript → "No Speech
  Detected / Try recording again."; microphone refused → "Microphone Access Is Off"; Hermes' 401/403 → "Sign-in
  expired"; no answer or a proxy's refusal → "Voice Transcription Failed" (couldn't reach the gateway), another
  `detail` shown as it came; the recorder not starting → "Voice Recording Failed".
- Not checked in the simulator: real recording, levels and the permission prompt on a watch, AAC accepted by the
  gateway's Speech to Text from a watch take, and the system's dictation inside `TextFieldLink` (the simulator shows
  only its keyboard).

## Complication and the app icon (v8)

The complication (`WatchComplication/`, extension `HermesWatchComplication`) is the app's icon; a tap opens Hermes HQ on the
bots list (`hermeshq-watch://bots`). It follows the icon the iPhone wears (Settings › Appearance › App Icon).

- **What the iPhone sends.** `WatchHandoff.icon`: the name of the icon set worn now (`AppIcons.handoffName`): `AppIcon`
  (the app's own), `AppIcon-Matrix`, or a pinned look, `AppIcon-Matrix-Dark`. A change of icon (`AppIcons.changed`)
  sends the handoff again. An older iPhone sends none; the watch keeps what it had. Nothing yet: the app's own icon.
- **What the watch does.** `WatchLink` gives it to `WatchIconStore.take`, which keeps it and, when it differs from what was
  kept, calls `WidgetCenter.reloadAllTimelines()`. A name this build has no picture for (an icon added later on the iPhone)
  is drawn as the app's own icon (`WatchIcon.parse`).
- **Where it is kept.** The app and its complication are two processes with no App Group (the watch App IDs have none, and
  adding one needs new provisioning profiles). They share one Keychain item (`WatchIconKeychain`, access group
  `$(AppIdentifierPrefix)ai.hermes.hqnative.watch.shared`, `WatchApp/HermesWatch.entitlements` and
  `WatchComplication/HermesWatchComplication.entitlements`). A profile's `TEAM.*` keychain group already covers it: no
  portal or profile change. If the group is not in a build's entitlements the item stays in the app's own group and the
  complication draws the app's own icon. The watch app's own group stays first, so the handoff's `WatchVault` is unchanged.
- **Pictures.** `WatchComplication/Assets.xcassets`: for each icon of `AppIconChoice.all` three 120 px images, `wc-<icon>-light`,
  `-dark` and `-tint`, scaled from the iPhone's icon sets (`scripts/make-watch-complication-icons.py`; 14 × 3, about 250 KB
  compiled; run it again when an icon is added, `WatchIcon.ids` is the list and a test compares it with `AppIconChoice.all`).
  A watch face is dark, so an icon that follows the phone's appearance uses its dark image; a pinned Light icon its light one.
- **Families** (`OpenHQFace`, shared with the watch app for the DEBUG gallery): circular and corner, the icon as a rounded
  square (0.84 of the circle, so its corners stay inside; the corner adds the label "HQ"); rectangular, the icon and
  "Hermes HQ"; inline, a template symbol and "Hermes HQ" (inline takes no colour picture). Faces that allow colour
  (`widgetRenderingMode == .fullColor`) get the colour icon (`widgetAccentedRenderingMode(.fullColor)`); accented and vibrant
  faces the greyscale one (the iPhone's tinted icon, `.accentedDesaturated`).
- **The app's icon in the watch's app grid cannot change.** watchOS has no alternate icons: `setAlternateIconName` and
  `alternateIconName` are `API_UNAVAILABLE(watchos)` in `UIApplication.h` (WatchOS 27.2 SDK), and `WKApplication` has
  nothing like them. The Home Screen icon stays the watch's `AppIcon`; only the complication follows the iPhone.
- **Checking it.** DEBUG launch argument `-WatchComplications [<icon name>]` draws `OpenHQFace` in every family, full colour
  and tinted (the face's accent tint is only approximated there). `xcrun simctl launch <watch> <bundle>.watchkitapp
  -WatchComplications AppIcon-Matrix`. The Keychain sharing between the two processes is not exercised by the simulator tests
  (they use the app's own group); check on a real watch that a change of icon on the iPhone shows within a few seconds.

## Rich content and Open on iPhone

What the iPhone draws in a bubble, the watch draws as far as a small screen allows (`WatchApp/WatchRichView.swift`).
The iPhone's own renderer (`MarkdownRenderer`) is swift-markdown into UIKit attributed strings, so it isn't shared;
`HermesKit/Watch/WatchRichText.swift` is a Foundation-only block parser (headings, lists, code, quotes, tables, rules,
images, display math, links) and `AttributedString(markdown:)` does the words inside a block.

| iPhone chat | Watch |
| --- | --- |
| Paragraphs, bold, italic, strike, inline code | Same (`WatchInline`); unfinished markers hidden while a reply arrives |
| Headings | Small, semibold (level 1 bold) |
| Lists (bullets, numbers, tasks, nesting) | Same, with markers and indent |
| Code (fenced, with language) | A still preview in the bubble (language, first 6 lines cut short, "N more lines", an expand mark); a tap opens a sheet: all of it (up to 500 lines), monospace 11 pt, wrapped (Wrap: Off scrolls sideways), scrolled with the Crown |
| Block quote, GitHub alerts | Bar at the side; alert name above |
| Links, bare addresses, a link alone on a line | Tinted; a tap opens a sheet: Open on iPhone (browser Handoff) or Open here; other schemes go nowhere |
| Tables | A still preview in the bubble (header and 3 rows of the first 3 columns, one line each, "5 columns · 12 rows", an expand mark); a tap opens a sheet: ≤ 3 columns a grid, more a card per row (`WatchTableLayout`), scrolled with the Crown |
| Images (https) | Inline picture; a relative or failed one: Open on iPhone card |
| Math (`$$ … $$`, `\[ … \]`, ```math) | The source in monospace, as a code preview and sheet (the iPhone's typesetter is UIKit); inline `$…$` stays as text |
| Mermaid, `MEDIA:` files, pages, videos | Open on iPhone card |
| Alert, draft, product, flight, hotel cards | Small cards from the stored tool call (`WatchCards`), at most three per call, then an "N more" Open on iPhone card |
| Order, task deck, goal/tasks offers, plugin cards | Open on iPhone card |
| Ask and approval cards | Not here: the watch's own question and approval cards |

A card message has the id `row-<id>-cards`; `WatchHistory.row` reads the number from it.

**Open on iPhone.** A tap on one of those cards, or on a link, puts an `NSUserActivity` on offer
(`WatchOpenTarget`, type `ai.hermes.hq.watch.open-chat`, carrying the gateway id, the profile, the chat's stored id and the
message's stored row) and the watch says what to do: wake the iPhone and swipe up from the Hermes HQ icon at the bottom
of the Lock Screen, or tap it in the app switcher. Needs Handoff on and both devices near each other. The iPhone lists the
type in `NSUserActivityTypes` (`App/Info.plist`); `AppDelegate.scene(_:continue:)`, and `willConnectTo` on a cold
launch, hand it to `WatchOpenRouting`, which opens the chat as a tapped alert does (`NotificationHub.openScoped` for
another gateway, with the usual switching) and sets `ChatViewController.revealsRow`. The chat that opens finds the
message holding that stored row (`WatchRowAnchor`: its own row, or the last message before it, since a turn folds its
tool rows into its first) and scrolls to it as Find does. A link goes as a web-page activity, which opens the iPhone's
browser.

Why Handoff, not a notification: the other road is `WCSession.sendMessage` waking the iPhone app, which posts a local
notification whose tap opens the chat. That needs the iPhone reachable and the app awake, and it shows a banner on the iPhone (with the iPhone locked and the watch on the wrist, the system
mirrors it back to the watch, which is where the person already is). Handoff is silent, works with no WatchConnectivity
session, and the Lock Screen icon is the system's own, but it has to be noticed. Both need the devices near; neither
can force the iPhone's screen on.

Limits: a message older than what the iPhone's chat has loaded leaves the chat at its newest end (the watch holds the
latest 200; the iPhone's first page may hold fewer). Handoff can't be checked in the simulator (no Handoff between paired
simulators): the activity's content, the iPhone's parsing and the row lookup are unit-tested (`WatchOpenTargetTests`,
`WatchOpenRoutingTests`).

**Long messages (v5).** A message's Markdown is parsed once per text (`WatchRichCache`, keyed by id and text): a short
one (up to 2,000 characters) in the body's first pass, a longer one off the main thread while its first words show
plainly. The cache holds at most 120 messages and 600,000 characters; closing a chat doesn't empty it, so opening the chat again parses nothing. Only the blocks a bubble shows get their words styled (`AttributedString(markdown:)`) when a message is parsed; the rest stay split Markdown and are styled when the sheet first reads them (`WatchRichDocument.blocks` styles an index on its first read). A bubble draws
about 1,400 characters (at most 14 blocks) and then **Show more**, which opens the whole message in a sheet (up to 400
blocks, drawn lazily). Tables and code in a bubble are still previews with a small expand mark: nothing in a bubble
scrolls, so the Digital Crown always scrolls the chat; a tap opens the table (grid or cards) or the code (wrapped, a
Wrap switch) in a sheet the Crown scrolls, closed with the system X. `WatchRichView` is Equatable, so the chat's own
state (the bar sliding away, the down arrow) doesn't redraw the messages.

## Closures for WatchConnectivity and other APIs with their own queue (#1149)

The watch target's default isolation is `@MainActor`, so a closure written there is `@MainActor`. `WCSession.sendMessage`'s
`replyHandler` and `errorHandler` are called on WatchConnectivity's own queue and its header does not mark them `Sendable`;
Swift 6 then checks the isolation when the closure runs, and off the main queue that is a trap (`EXC_BREAKPOINT` in
`dispatch_assert_queue`). On a real watch that killed the app at launch (the handoff ask), on the bots list, after a
dictated message and after a thinking-level change. The simulator never showed it: an unpaired `WCSession` never answers.

**Rule.** A closure given to WCSession, or to any API that calls it on a queue of its own (a C or Objective-C callback
without `Sendable` in its signature), is written `{ @Sendable … }` in a `nonisolated` scope, touches no main-actor state and
hops with `Task { @MainActor in … }`. Parameters that carry such a closure are `@escaping @Sendable`. All of the watch's
`sendMessage` calls are in `WatchLinkTransport` (`WatchApp/WatchLink.swift`), tested in `WatchLinkTransportTests` with a
`WCSession` that answers from an `OperationQueue` (before the fix those tests die with SIGTRAP in `dispatch_assert_queue`).
Check a build: the disassembly of `WatchLink`, `PhoneRelay` and `WatchLinkTransport` must not call
`swift_task_isCurrentExecutor` from a `([String: Any]) -> ()` or `(Error) -> ()` closure.

Also in `WatchLinkTransport`:
- **One answer.** `WatchReplyOnce` takes the first outcome (reply, failure, the time limit, cancellation); a second resume of
  the continuation would trap, and none left the chat on "sending" for good. A task cancelled before it starts sends
  nothing (`arm` returns false and `start` does not run), so a cancelled screen never sends a message.
- **The watch waits longer than the iPhone works.** The iPhone's slowest send is `session.resume` (60 s) plus
  `prompt.submit` (60 s) in `ShareSender`; `WatchLinkTransport.sendLimit` is 175 s, above the iPhone's own limit
  (`WatchSync.relayLimit`, 160 s), so the watch normally hears the iPhone's words. A model or level change
  (`ShareSender.chatSettings`, 45 to 60 s a step) has `settingsLimit`, 75 s.
- **"Not confirmed" is not "Not sent".** When the limit runs out, or WatchConnectivity says the answer was lost
  (`WCError` 7011, 7012), the message may have gone: `WatchRelayError.unconfirmed` ("Not confirmed. Check the chat.") and
  `WatchSettingsFailure.unconfirmed`, never `phoneAway`. After an unconfirmed settings change the chat's model and level
  are read again, so the menu shows what the chat has.
- **Face requests** go with a reply handler: a message without one reaches only a delegate that has the variant without a
  reply, and the iPhone's has the one with (it now has both), so the request was lost and the user-info fallback never ran.
- **A message is sent once per id.** The id is made once per message (`WatchRelayIDs`, held by
  `LiveWatchConversationSource`), never in `PhoneRelay.send`. The same words sent again in the same chat after an
  unanswered try (iPhone away, unconfirmed) reuse the id, so the iPhone answers with the first send's outcome instead of
  sending a second time; an answer from the iPhone (sent, or its refusal) ends the message and the next one gets a new
  id. The iPhone (`WatchRelayLedger`, `WatchSync.relay`) sends an id once and answers a repeat, or one that arrives while
  the first is being sent, with the same outcome. Chosen over "answer at once, outcome later": it needs no second
  message type, and an older watch (no id) or iPhone (ignores it) works as before. The Watch API v1 does the same with its
  `client_id` (`WatchEventsWire.clientID`, one per message).
- **What the ledger forgets.** Only an error that means nothing went out (`signedOut`, `noRoster`, another gateway, a
  failure before `prompt.submit`) is forgotten, so trying again sends. `ShareFailure.unconfirmed` (`prompt.submit` went
  out and its answer never came), and an error nobody told apart, are kept as the outcome with "HQ couldn't confirm it
  arrived. Check the chat." (`AskBotError.share` keeps the failure for this). The ledger holds at most 64 ids and drops
  the oldest *finished* one, never a send in progress. A send still going after `relayLimit` is answered "unconfirmed"
  to everyone who waits for it (a watchdog), and an id whose send outlived the ledger's 300 s is reported lapsed to its
  waiters, so `relayWaiters` does not grow. `WatchSync.clock` is the one clock `begin` and `finish` read.
- **A cancelled send says nothing.** `CancellationError` shows no note and no failure in the chat or the bot menu.
- **Checked by tests.** `WatchLinkTransportTests` (a `FakeSession` that can answer without waiting, or only when told,
  and concurrent outcomes), `WatchIsolationRulesTests` (a `sendMessage(` outside `WatchLinkTransport` fails the tests),
  and on the iPhone `WatchSyncDelegateTests` (every branch of `didReceiveMessage` answers once), `WatchRelayLedgerTests`
  and `WatchSyncRelayTests`.
