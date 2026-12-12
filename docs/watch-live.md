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
- the bots of **every** gateway, in Bots list order, without hidden bots: profile, name, the stored id of its Bot Chat,
  the unread dot, and `rosterKnown`. The current gateway sends its live Bots list. The others send the roster the Bots
  list last saved to disk for that gateway (`RosterDisk` files, read by `WatchParkedRoster`, laid out by the same
  `RosterBuilder`); the iPhone never connects to a gateway just for the watch. A gateway never opened on the iPhone has
  no roster and is sent with `rosterKnown: false`. An older iPhone sends bots for the current gateway only
  (`rosterKnown` nil), and the watch copes with that;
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

## Gateway list on the watch

With more than one gateway, the name on the clock's row (top leading) has a small grey arrow on its left. Tapping the
name opens a compact list of the iPhone's gateways, the one in use ticked. An SSH gateway is grey and says "Not available
on Apple Watch"; a tailnet address says "iPhone nearby" (a hint, nothing is checked). One gateway: no arrow, no list.
Picking one shows that gateway's bots and uses its own session (`WatchStore.selectGateway`): running replies stop, chat
memory and chat states are cleared, and errors (unreachable, sign-in expired, no roster) are the chosen gateway's.
Messages the watch relays through the iPhone carry the gateway id; the iPhone sends only for its own current gateway.

The pick is the watch's own and is kept in its defaults (`WatchGatewayChoice`) until the iPhone's current gateway
changes; then the watch follows the iPhone. The last real change wins; the same handoff sent again is not a change, and
a pick made before the iPhone ever named a current gateway survives its first word. A gateway the iPhone removed falls
back to its current one. No saved roster: "No bots yet · Open this gateway once on your iPhone."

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

## Dictation setting on the watch

The watch's Settings (a small glass gear in the bots list's bottom-trailing corner) has one row, Dictation: Hermes or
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
  speech and quiet: the room's quiet level starts at the first reading and follows it (down at once, up 2 dB a second),
  speech is 12 dB above it and above -45 dBFS. After the first word two seconds of quiet fill the ring around Send and
  send the take; a word resets the ring; tapping Send sends at once; X cancels and deletes the recording. Eight seconds
  without a word end with "No Speech Detected"; a take ends at 60 s. The waveform draws the last 15 levels.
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
