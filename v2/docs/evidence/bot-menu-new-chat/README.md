# Bot context-menu New chat

Fictional isolated Electron fixtures from `tests/bot-menu-new-chat-workspace.spec.ts`; no live gateway or personal conversation was used. All images were opened and visually inspected.

- `before.png`: unchanged base `ac3f02c3f`, preserved from the RED test run. Atlas's menu contains Bot Info followed by Edit Bot; Jasper and its unsent draft remain open.
- `menu-light.png`: desktop 1440 × 900. Atlas's menu now has New chat immediately after Bot Info, using the existing SquarePen icon and ⌥ ⌘ N hint. Jasper is still open until that command is chosen.
- `menu-compact-dark.png`: desktop 520 × 500 with enlarged text tokens, dark/increased contrast/reduced motion. New chat remains at the top after Bot Info. The long menu uses the shared scroll container; the fixture also scrolls the last action fully into view before restoring the top. Automated menu accessibility checks found no serious/critical Axe violations.
- `atlas-compact-dark.png`: supported minimum desktop 520 × 500, dark, increased contrast, reduced motion. The command opened Atlas's new-chat composer; its independent draft is retained. This is compact Electron, not a native phone image.

The focused fixture verifies that right-clicking B while A is open opens B's new chat, that A's draft stays intact, that reopening B's new draft preserves B's text, and that both survive a restart. No prompt is submitted. Other fixtures cover real group Bots, read-only Hermes and OpenClaw gateways, and the deliberate absence of the action from linked Bot menus.

The shared no-argument `newChat()` still serves Chat actions, the sidebar creation menu and keyboard shortcuts. It delegates to `newChatFor(profile)`, which uses the existing guards and `startDraft` path. Context menus provide their own Bot ID; they do not first navigate through the focused Bot or replace a draft.

Linked menus remain unchanged. `openLinkedBot` / `LinkedDestination` offers open/history targets, not a direct owning-gateway new-draft intent accepted by the shared newChat action. The existing linked chat dialog can still start a new chat through its own scoped workflow. This PR omits a context-menu shortcut rather than calling a local-only action for the wrong gateway or adding an IPC protocol.

Desktop-only owner request. Native iPhone/iPad controls and synced data formats are unchanged. Mac and iPhone workspace assembly was checked; no native overlay was modified, no native compilation claimed, and no simulator started.
