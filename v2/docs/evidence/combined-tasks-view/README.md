# Combined Tasks — desktop stage 1 evidence

All tasks, gateways and conversations shown here are fictional fixtures. The local Tasks snapshot is `tests/support/sample-agent.ts`; Archive uses the authenticated Studio HTTPS/WebSocket fixture and a fixed Tasks API response. No user tasks or accounts were read or changed.

- `before.png`: existing single-gateway Tasks, before choosing the combined scope.
- `sources.png`: the Tasks-local source menu. It does not switch the window’s gateway.
- `combined-light.png`, `combined-dark.png`: owner-labelled tasks and separately qualified Design lists.
- `owner-detail.png`: opening Archive’s task with the same local ID as another gateway’s task, in Archive’s existing Tasks page.
- `offline.png`: one Archive status row and no cached Archive tasks, while local tasks stay usable.
- `compact-offline.png`: 520 × 500, increased UI scale, scrolled to the failed source. The Tasks heading and source choice remain available.

Reproduce with a built renderer:

```sh
HQ_TASKS_EVIDENCE=1 npx playwright test tests/combined-tasks-workspace.spec.ts --workers=1
```

The spec captures evidence into this folder and its isolated Playwright output directory. It verifies source ownership through real IPC and authenticated transport; a closed gateway is read without creating a window, and selecting a task opens only its owner. It asserts no combined-view writes, retains the original draft, checks pin and direct-search entry, and exercises offline, disabled Tasks, missing add-on and access-denied states. It also checks the quiet test windows are transparent and unfocused when the local quiet launcher is enabled.

Stage 1 has no cross-gateway mutation controls. Edits remain in each gateway’s existing Tasks workspace. Native iPhone/iPad UI is unchanged; native manifest assembly is a separate compatibility check, not a simulator or compilation claim.

The task reader consumes one `TaskSource` lease per gateway. Its supplier uses the existing authenticated account HTTP transport for closed gateways and the existing Tasks adapter for open windows. It creates no TasksStore, roster watcher, polling timer or Tasks-specific WebSocket. The source broker can replace this supplier without changing the renderer/operation contract. Tasks-only flights are coalesced and bounded (4 active, 32 waiting); adopting the broker must move that admission onto its shared budget rather than keeping two budgets.

## Final desktop design gate

The complete post-correction `npm run check:design` ran on `d06c5220be65cf4c63259fbcd769c88bc3a1689c`, compared with the unchanged #1332 parent `62c2bb94c0ae2d9524dc40e0292e44e74a989603`. Both builds, all 8 PR-rule tests and all 115 design-rule tests passed. Electron results: candidate **271 passed, 3 failed, 8 skipped**; parent **270 passed, 3 failed, 8 skipped**. Both commands exit 1, with exactly the same failing identities:

- `jobs-workspace.spec.ts:183` — local scheduler blueprint review/edit.
- `library-workspace.spec.ts:121` — workbook cached-value sorting/filtering.
- `linked-bots-workspace.spec.ts:956` — linked OpenClaw approval response.

The corrected generic gateway-switcher test on Jobs and the Combined Tasks feature test both passed. The committed screenshot references passed without replacement. This establishes no added design-suite failure, not an all-green suite.

All GUI suites ran serially through the shared single JS slot, with quiet mode sourced and the approved console owner checked before launch. No explicit packaged executable path, live gateway or simulator was used. This documentation-only completion commit preserves the earlier WIP history without rewriting it. The PR remains draft until #1332 lands. Model: `gpt-6.1-sol` (`openai-codex`).
