# Apple Watch: live data (phase two)

The watch app (`HermesWatch`, #1149) reads the gateway the iPhone is using. It never signs in: the iPhone hands
it the saved gateways, and the watch calls the gateway over HTTP itself.

## What the iPhone sends

`WatchSync` (App/Watch/WatchSync.swift) puts a `WatchHandoff` (HermesKit/Watch/WatchAccounts.swift) in
WatchConnectivity's application context, only while a paired watch has the app (`isPaired`, `isWatchAppInstalled`):

- every saved Hermes gateway (OpenClaw gateways are left out): its id (`StoredAccount.key`), its name as Settings shows
  it, its address, its session cookies, a Nous **access** token and its expiry, a Cloudflare Access pair, and whether
  it is reached through the iPhone's SSH tunnel;
- which gateway is current (the watch uses the same one; there is no switcher on the watch);
- the current gateway's bots in Bots list order, without hidden bots: profile, name, the stored id of its Bot Chat,
  the unread dot;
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

The watch stores the handoff in its own Keychain item (`WatchVault`, service `ai.hermes.hqnative.watch.handoff`,
`kSecAttrAccessibleAfterFirstUnlock`) and the faces in its Application Support folder.

## What the watch reads (HTTP only)

A normal watch app can't open a WebSocket on a real watch (Apple TN3135: `URLSessionWebSocketTask` is low-level
networking there; the simulator allows it, so it can't prove this). Requests carry the bearer token (Nous) or the
cookies, plus the Cloudflare Access headers, go only to the gateway's own host and port, and follow no redirect.

| Need | Request (hermes-agent v0.23.1) | Notes |
| --- | --- | --- |
| Session still good | `GET /api/auth/me` | On start and on Try Again |
| Bots | none: the iPhone's roster | REST `GET /api/profiles` has no Bot Chat id and no `has_avatar` (`hermes_cli/web_routers/profiles.py`); the roster with `canonical_session` is RPC `profiles.list` only |
| Faces | none: the iPhone's PNGs | Avatars are RPC `profiles.get_asset` only; no HTTP route |
| A chat's messages | `GET /api/sessions/{id}/messages?profile=&order=latest&limit=30&offset=N&inline_images=false` | `hermes_cli/web_routers/sessions.py` `get_session_messages` (`limit`, `offset`, `order=latest` → `db.get_messages(latest=True, offset=…)`; there is no `before` cursor); offset counts stored rows from the newest, so the watch moves it by the rows that arrived since (`WatchHistory.takeLatest`); newest 30 first, 30 older per scroll to the top, at most 200 kept; resolves the compression tip. The Bot Chat is hidden, so `GET /api/sessions` never lists it |
| Is a turn running | `GET /api/plugins/hermes-hq-push/serve/working`, `/sessions/working` | Optional (Hermes HQ plugin); without them a reply is done once it stays the same for two reads |

Only user and assistant rows with words are shown; tool rows, tool calls and `[System: …]` scaffolding are left out.

## Sending, replies, approvals

The dashboard gateway takes prompts only over its WebSocket (`prompt.submit` on `/api/ws`); `POST
/api/sessions/{id}/chat/stream` (SSE) exists only in the separate API server (`gateway/platforms/api_server.py`, its
own port and key), not on the gateway the iPhone signs in to. So:

- **Send**: the watch asks the iPhone (`WatchRelayMessage` through `WCSession.sendMessage`; it wakes the iPhone app in
  the background) and the iPhone sends it the way the Ask Bot shortcut does (`AskBotIntent.send`). With the iPhone out
  of reach the chat shows "Not sent. Keep your iPhone nearby and try again."
- **Reply**: the watch reads the chat every 1.5 s (`WatchReplyWatch`): "Working…" until the bot's answer after the
  message is in and no turn runs; a haptic when it ends. The answer appears whole, not word by word.
- **Approvals**: requests reach clients over the WebSocket only, and the HTTP answer route
  (`POST /api/plugins/hermes-hq-push/approvals/{id}`) needs the action token that comes in a push. The live watch
  shows no approval cards yet; the demo keeps its card and sheet.

## Screens

| Gateway state | Watch |
| --- | --- |
| No handoff, or no gateways | "Add a gateway on iPhone" |
| Current gateway uses SSH | the SSH sentence |
| No cookie and no token, Hermes refused the session (401/403 with Hermes's JSON), or the Nous token expired | "Sign-in expired" · "Open Hermes HQ on your iPhone to refresh." |
| No answer, a proxy's or Cloudflare's refusal, a redirect, 502–504 | "Can't reach this gateway" (Tailscale words for a tailnet address) + Try Again |

## Checking it without a phone

DEBUG builds accept `-WatchHandoff <base64 WatchHandoff JSON>`, which stands in for the iPhone. With the loopback
fixture gateway (`windows/ci/fixtures/performance-fixture-gateway.py`, synthetic data, a password it writes to its
credentials file), log in once, put the cookie in a handoff for `http://127.0.0.1:<port>`, and launch the watch app
with it. The demo (`-WatchDemoScreen`) and the unit tests (`WatchLiveTests`, `WatchSyncTests`) use made-up data only.

## Dictation setting on the watch

The watch's Settings (a small glass gear in the bots list's bottom-trailing corner) has one row, Dictation: Hermes or
Apple Watch. It starts with the iPhone's value. A pick on the watch wins until the iPhone's setting changes again: the
same value arriving with every handoff is not a change, a different one takes over (`WatchDictationChoice`, kept in
the watch's defaults with which side won; the footer says "From your iPhone…" or "Chosen on this watch…"). With
nothing from the iPhone the watch uses Apple Watch, the iPhone's own default.
