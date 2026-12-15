# All Gateways: the Mac sidebar on a cross-gateway open

All Gateways lists every saved Hermes gateway at once. One gateway is still "in use" at a time, and opening a chat on
another gateway focuses that one (`AppModel.focusGatewayForUnifiedOpen`). This note is about what the Mac sidebar does
while that happens.

Opening a chat on another gateway used to rebuild the whole sidebar (`MainTabController.setViewControllers` called
`MacSidebar.rebuild()` every time), glide the bots' rows and fold and unfold the usage block. Now:

- `MacSidebar.placesChanged()` rebuilds only when the places look different (order, names, Tools, separators);
  otherwise each row is pointed at its new controller where it stands and the Tools heading's words change in place.
- A focus hop (`MacSidebar.gatewayFocusChanged`) changes the bots' rows without the glide for two seconds.
- The usage block holds every gateway's accounts, keyed per gateway and bot (#1164, `SidebarUsageEngine` scopes), so a
  hop changes only which accounts are marked current: the block neither empties nor asks the gateways again..
- A gateway whose Kanban was never probed on the device starts from the previous gateway's answer on a hop
  (`PagesTabs(unprobedKanban:)`), so the Kanban place doesn't leave the sidebar and come back when the probe lands (a
  cold hop rebuilt the sidebar twice for that). A gateway that really has no Kanban still changes the places: the
  pages follow the gateway in use.
- DEBUG counters `MacSidebar.debugRebuilds` / `debugGlides` and `debugRebuildNotes` (why each rebuild ran); the
  `-HQDemoAllGateways` tour prints them around a cross-gateway open. On an unsigned Mac build the tour keeps its
  stand-in accounts in memory (`AccountVault.memoryOnly`, DEBUG), as the build has no Keychain to save the hop in.

## The open callback runs only when the hop landed

`SettingsHub.switchTo(_:preserveLists:)` returns without switching when another hop is running or the account changed
while it waited. `focusGatewayForUnifiedOpen` used to run its open callback anyway, which looks a bot up by profile name
on whichever gateway is in use: two gateways with a same-named bot opened the wrong one. It now checks that the gateway
in use is the one asked for (`AppModel.focusLanded(on:current:)`) before it opens anything.
