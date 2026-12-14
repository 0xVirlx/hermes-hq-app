# All Gateways: pages, sections and the gateway selectors

Status: phase 1 in progress (branch `feat/all-gateways-phase1`, stacked on #1249 and the avatars fix #1251).
Supersedes the "one gateway at a time, no All Gateways" decisions in `3x-botslist.md` §17 and `3x-groups.md` D2 for
devices where All Gateways is on.

All Gateways (Settings › Gateways, or the Mac sidebar's foot) lists every saved Hermes gateway at once. One gateway is
still "in use" at a time (its client is `AppModel.client`; the others stay connected in `MultiGatewayPool`), and opening
a chat on another gateway focuses that one (`AppModel.focusGatewayForUnifiedOpen`). OpenClaw gateways are never part
of it.

## 1. Decisions (owner, binding)

| # | Decision |
|---|---|
| D1 | One section order for every page, saved on the device (`GatewayGroupPrefs.order`, `hqn.gatewayGroups.order`). It can be changed from any page's section header: Move Up / Move Down in the header menu, the same two as VoiceOver actions, and on the Mac by dragging a header onto another's place (`GatewayGroupPrefs.move(_:to:among:)`). |
| D2 | A section's fold is saved per page (`GatewayPageState.collapsedKey`: `hqn.gatewayGroups.collapsed.<page>`; Bots keeps `hqn.gatewayGroups.collapsed`). |
| D3 | While All Gateways is on, a page's gateway selector filters **that page only**: All Gateways (sections) or one gateway. It never switches the whole app and never turns All Gateways off. Switching the whole app stays in the sidebar's foot and in Settings. |
| D4 | Pages that can't take sections share one "pages gateway": the gateway their one-gateway selector picks, the one the Mac's "Tools · *Gateway*" heading names. Opening a chat on another gateway does not move it (see §6 for what phase 1 does). |
| D5 | While All Gateways is on, the places (Settings › Tabs order, the sidebar's separators, the iPhone bar) follow one layout for every Hermes gateway (`SidebarLayout.unifiedId`, `hqn.tabOrder.all-gateways`, as the workspace tabs' `WorkspaceTabList.unifiedStorageKey`). It starts once as the gateway in use's layout. With All Gateways off each gateway's own layout comes back. |
| D9 | A gateway that is offline, sleeping, signed out or not set up always keeps its section header with its status dot, and one row under it with what to do (Reconnect, Wake Gateway, Sign In Again…; "Connecting…" while it connects). |

## 2. The selectors (owner, 2026-12-14)

| Where | One gateway mode | All Gateways mode |
|---|---|---|
| Sidebar foot (Mac) and Settings › Gateways | The app's mode: All Gateways, or one gateway (= the whole app on it, as before). Add Gateway…, Manage Gateways… | Same: the app's mode. |
| Page top, a page that takes sections (Bots; Sessions, New Chat, Tasks, Tiles in phase 2) | **No selector.** At most the gateway's name as a plain line where the page had one (Bots, Sessions), no menu. | **All Gateways** (sections) plus each Hermes gateway (that page shows only that one). The page's own filter (D3). |
| Page top, a page that shows one gateway (Terminal, Files, Changes, Kanban, Star Map, Spawn Tree, Settings and the Gateway page, Messaging, Marketplace / Capabilities / Connectors, plugin pages, Import Sessions; Jobs and More) | **No selector.** Jobs, More and Kanban keep the gateway's name as a plain line; a page tab shows nothing. | Each Hermes gateway only, **no All Gateways item**. The pick is the shared pages gateway (D4). |

Rules:

1. The foot and Settings hold the global mode. One gateway means the whole app is on that gateway.
2. A page's own selector exists only while All Gateways is in effect (two or more Hermes gateways saved, a Hermes one in
   use). `GatewayPageSelector.isShown`.
3. A sections page offers All Gateways plus each gateway. `GatewayPageSelector.items(.sections, …)`.
4. A one-gateway page offers each gateway only. `GatewayPageSelector.items(.single, …)`.
5. Bots follows the same rule. Before this change its title menu was the global switcher: it offered "All Gateways"
   whenever two Hermes gateways were saved, also in one gateway mode (`GatewayTitleSwitcher.allGatewaysItem` was gated
   by `AllGatewaysMode.canEnable`, not by the mode), and picking a gateway turned All Gateways off. Now, in one gateway
   mode, it is a plain line; in All Gateways mode it filters the Bots page only.

A page's line names what the page shows: "All Gateways" only on a sections page showing sections. Sessions said "All
Gateways" while it listed one gateway; until it takes sections (phase 2) it is a one-gateway page and names that gateway.

The page menus hold only these choices. Add Gateway…, Hermes Cloud…, Manage Agent and Manage Gateways… stay in the
foot's menu and in Settings. On the iPhone and iPad (no sidebar foot) the app's mode is changed in Settings › Gateways.

## 3. The gateway sections building block

- `HermesKit/Gateways/GatewaySections.swift` (pure, unit-tested in `Tests/Gateways/GatewaySectionsTests.swift`):
  `GatewaySections.build` (shared order, the page's folds and filter, Move Up / Move Down availability over the whole
  order), `GatewaySection` (header facts, the D9 action, the spoken line), `GatewayPageFilter`, `GatewayPageState`
  (per-page folds and filter, `GatewayPageState.didChange` with the page as object), `GatewayPageSelector` (§2's rules)
  and `UnifiedGatewayRoster.filtered(to:)`.
- `App/Gateways/GatewaySectionsSource.swift`: the sections for one page, rebuilt on a pool change, a focus hop, a
  switch, the mode, the order, the page's own state. Looks a gateway's client up by account id every time
  (`AppModel.client` for the one in use, the pool's client, else `SignInService.pooledClient(for:)`). Header actions
  (fold, move, move onto, the header menu `AppModel.gatewayHeaderMenu`, the D9 row) and VoiceOver actions.
  `GatewayPageAdapter` is a `PagesServices` for one gateway (account, client and bots by account id), so a page can be
  built for a gateway other than the one in use.
- `App/Gateways/GatewaySectionHeader.swift`: the header in UIKit (`GatewaySectionHeaderView`, a collection view
  supplementary view, drag to reorder on the Mac) and SwiftUI (`GatewaySectionHeader`).
- Bots keeps its own header (`BotSectionHeaderView` and the Mac sidebar's `MacSidebarHeading`) in phase 1: it already
  draws the same facts and uses the same menu, and moving the busiest list onto a new header is phase 2 work with its
  own screenshots. It does take the page filter (D3) and reorders the shared order (D1) the same three ways: Move Up /
  Move Down in the header menu, the same two as VoiceOver actions, and on the Mac a header dragged onto another
  gateway's section (the Bots list, `BotsOrganizer`'s gateway drag, and the sidebar's headings,
  `MacSidebar.gatewayLanding`).

## 4. Page inventory

| Page | Kind | Phase 1 | Target |
|---|---|---|---|
| Bots | sections | sections; selector All Gateways + each (filter) | — |
| Sessions | sections | one gateway (the one in use); selector each gateway | sections (phase 2) |
| New Chat | sections | one gateway | sections (phase 2) |
| Tasks | sections | one gateway (pages gateway); selector each gateway | sections (phase 2) |
| Tiles | sections | one gateway (pages gateway); selector each gateway | sections (phase 2) |
| Jobs, More | one gateway | selector each gateway | — |
| Files, Terminal, Changes | one gateway | selector each gateway | — |
| Kanban, Star Map, Spawn Tree | one gateway | selector each gateway | — |
| Settings, the Gateway page | one gateway | selector each gateway | — |
| Messaging, Marketplace, Capabilities, Connectors, plugin pages | one gateway | selector each gateway | — |
| Import Sessions | one gateway | selector each gateway | — |

Every page tab built by `PagesTabs.pageTab` gets the selector (`PagesTabs.attachTitleSwitcher`,
`labelsInOneGatewayMode: false`: nothing new in one gateway mode).

## 5. The Mac sidebar on a cross-gateway open (phase 1)

Opening a chat on another gateway used to rebuild the whole sidebar (`MainTabController.setViewControllers` called
`MacSidebar.rebuild()` every time), glide the bots' rows and fold and unfold the usage block. Now:

- `MacSidebar.placesChanged()` rebuilds only when the places look different (order, names, Tools, separators);
  otherwise each row is pointed at its new controller where it stands and the Tools heading's words change in place.
- A focus hop (`MacSidebar.gatewayFocusChanged`) changes the bots' rows without the glide for two seconds.
- `SidebarUsageEngine` keeps each gateway's settled plans for the launch: a hop back shows them at once, and the block
  doesn't animate when it changes with the gateway.
- DEBUG counters `MacSidebar.debugRebuilds` / `debugGlides`; the `-HQDemoAllGateways` tour prints them around a
  cross-gateway open.

## 6. Phases

**Phase 1** (this branch): §5; the building block (§3); the selectors (§2) on Bots, Sessions, Jobs, More, Kanban and
every page tab; Sessions' line fixed; D5; this spec.

Left from phase 1 for phase 2: **the pages gateway does not yet stay put when a chat on another gateway opens.** The
pages are still rebuilt for the focused gateway on a focus hop (now without the sidebar rebuilding or moving), so D4
holds for the one-gateway selector's pick but a chat open still moves it. The blocker: `AppModel` makes chats only on
the gateway in use (`chat(for:)`, `newChat`, `tileChat`, `taskChat` and `wire(_:)` read its single `client`,
`botStore` and `sessionStore`), and 17 places in the pages open chats through `PagesServices`. A page kept on gateway A
while B is in use would open A's chats on B. Phase 2 makes chats for any gateway (per-gateway stores in the pool, or a
focus hop before the open), then stops rebuilding pages on focus and builds them through `GatewayPageAdapter`.

**Phase 2**: Sessions, New Chat, Tasks and Tiles as sections pages (`GatewaySectionsSource` + the shared header); Bots
on the shared header; the pages gateway kept across chat opens (above).

**Phase 3**: the remaining one-gateway pages reviewed for sections where it helps (Files across gateways, Kanban
boards per gateway), search across gateways on every page, and the iPad sidebar's foot.
