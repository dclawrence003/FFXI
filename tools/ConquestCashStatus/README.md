# ConquestCash remote status

This is a separate checker from `tools/FFXIStatus`. It does not change the
existing checker or send commands to any game client.

Designed and directed by Don Lawrence, with code developed using OpenAI Codex.

Requirements: Windows PowerShell, Node.js with built-in `fetch` (tested with
Node 24.18.0), a running InventoryCore service, and the local ConquestCash
settings for the six characters listed in `core.mjs`. The PowerShell launcher
uses Node on PATH, with an optional fallback to the owner's local PartyOps
toolchain. The private PartyOps source is not bundled or required when Node
is on PATH.

Run:

```powershell
& .\tools\ConquestCashStatus\Get-ConquestCashStatus.ps1
```

It reads six `pol.exe` process states, InventoryCore's per-character currency
and telemetry endpoints, and the installed ConquestCash per-character CP floors.
It saves up to one hour of CP history under the ignored `data/` directory.
Each run replaces the rate with the CP decline from the newest observed
interval, which aligns the estimate with the checker's 15-minute schedule. The
group ETA is the largest current character ETA, since the six clients work
concurrently. The first run establishes a baseline, so ETA appears after a
later run observes a CP decrease. A CP rise, a gap of more than 30 minutes, or
resumed spending after a confirmed 30-minute stall resets that character's
rate estimate.

"Online" is a recent-telemetry proxy, not a direct logged-in signal. "CP
falling" shows observed spending, not ConquestCash's internal phase. Once CP
reaches the configured floor, any final batch may still need vending; the
checker does not claim the sale is complete. Stale data, no recent CP decline,
or missing floor settings produce no ETA. No snapshot is treated as current
after ten minutes, consistent with LootAdvisor's five-minute currency poll.

Environment overrides: `INVENTORYCORE_URL`, `CONQUESTCASH_SETTINGS_DIR`, and
`CONQUESTCASH_STATUS_STATE`. Use `-Json` for a machine-readable report.

Run the pure calculation tests with `node --test
tools/ConquestCashStatus/test/status.test.mjs`.

This reporting tool uses the MIT license in [`LICENSE`](LICENSE).
