# ConquestCash

`ConquestCash` is a Windower 4 addon for converting San d'Oria conquest points
to gil on six clients concurrently. Each client independently:

1. reads its current conquest-point balance and free Inventory slots;
2. buys as many Royal Squire's halberds as fit without crossing its saved CP
   floor or projected gil cap;
3. walks the short Northern San d'Oria route from **Achantere, T.K.** to
   **Pirvidiauce**;
4. verifies Pirvidiauce's first appraisal, sells only the exact inventory slots
   acquired by the current run, then returns to Achantere; and
5. repeats until another 4,000-point purchase would cross the floor.

The addon is intentionally specific to the current six-character setup: every
character must be pledged to San d'Oria and be able to buy rank-3 rewards. It
does not pathfind elsewhere in the city.

## Item and route choice

The intended fallback name was corrected from “Royal Squire Headband” to
**Royal Squire's Halberd** (item ID `16844`). It costs 4,000 CP. Among San
d'Oria rewards that do not depend on the weekly conquest placement, the
rank-3 halberd has the strongest dependable gil-per-CP ratio in the current
retail-derived item and conquest tables.

The fixed route is:

- purchase: **Achantere, T.K.**, Northern San d'Oria (C-8), retail entity ID
  `17723471`, conquest menu `32762`;
- sell: **Pirvidiauce**, Northern San d'Oria (D-8), retail entity ID
  `17723486`.

Pirvidiauce is a San d'Orian national shop and is about 35 yalms from
Achantere. National vendors use San d'Oria fame pricing, which can beat a
neutral Jeuno vendor at high fame. The addon prints the actual first appraisal
instead of assuming an exact payout. It refuses to sell if that quote is below
the default 4,000-gil sanity threshold.

References used for the candidate implementation:

- [BG Wiki: San d'Oria conquest rewards](https://www.bg-wiki.com/ffxi/Conquest_Points/San_d%27Oria_Items)
- [Windower packet definitions](https://github.com/Windower/Lua/blob/dev/addons/libs/packets/fields.lua)
- [LandSandBoat conquest implementation](https://github.com/LandSandBoat/server/blob/base/scripts/globals/conquest.lua)
- [LandSandBoat Northern San d'Oria entity data](https://github.com/LandSandBoat/server/blob/base/data/zones/northern_san_doria/npcs.yaml)

LandSandBoat is useful retail-derived evidence, not an authoritative statement
of the live server's current behavior. The first one-item canary below is
therefore mandatory before a six-client run.

## Transaction speed

Conquest gear is non-stackable, so there is no legitimate single transaction
that buys or sells an entire inventory. The addon removes menu navigation while
retaining one server transaction per item:

- purchases use the conquest event's validation response before finalizing;
- the native conquest menu and its event-parameter update are hidden while the
  addon owns the transaction, so they cannot capture local movement input;
- consecutive conquest purchases have at least a one-second post-purchase
  cooldown; unanswered interactions are tried in bursts of at most three,
  followed by a late-response drain and capped backoff before the next burst;
- if an Achantere burst remains unanswered after at least one successful
  purchase, the addon drains possible late responses, vendors the safe partial
  batch, and returns for another purchase cycle;
- if conquest validation itself times out, the unfinalized menu is cancelled,
  late responses are drained, and a new menu is opened without repeating a
  finalized purchase;
- if the client remains in Event status at a safe purchase boundary, the addon
  escalates from a normal local release through the verified Achantere cancel
  and a captured-self Idle repair without submitting a purchase;
- after arriving at Pirvidiauce, the addon gives server-side position an extra
  moment to settle; unanswered shop opens are tried in bounded bursts with
  capped backoff until acknowledged;
- an unanswered shop that leaves a stale local Event status receives the same
  captured-self repair at the pre-sale boundary, without appraising or selling
  an item before a fresh shop acknowledgement;
- a timed-out appraisal is safe to discard because it cannot sell an item;
  the addon reopens the shop and appraises again;
- the first sale is appraised and sanity-checked;
- later sales send the native appraisal/confirm pair, one item at a time, and
  wait for the server's completed-sale response plus the inventory removal;
- the shop is reopened every 40 completed sales to stay below the retail
  per-session distinct-slot limit.

It never uses SellNPC's instant whole-inventory flood. That is faster on paper,
but it cannot correlate individual failures and is a higher-risk packet pattern.

## Install

Copy the complete `ConquestCash` directory to `Windower/addons/` on the machine
that runs the six clients, then load it on each client:

```text
//send @all lua load ConquestCash
```

Do **not** start while another addon owns movement or mirrors/intercepts NPC
transactions. Prepare all six clients first:

```text
//send @all ffo stop
//send @all lua unload NpcInteract
//send @all lua unload SellNPC
```

NpcInteract is especially unsafe here: it can mirror ConquestCash's injected
NPC interactions and duplicate or corrupt the per-client state machines.
FastFollow can overwrite the same movement control. SellNPC can react to the
shop-open packet before ConquestCash has verified what it owns.

Place the characters at Achantere or Pirvidiauce, or on the unobstructed line
between them. Start is refused when a character is more than the configured
route tolerance from that corridor.

## Set the conquest-point floor

The floor is per-character and persists in a separate
`data/settings_<character>.xml` file. Separate files prevent six concurrent
clients from racing while they save their settings:

```text
//ccash floor 50000
```

Set the same floor on every loaded client in one command:

```text
//ccash all floor 50000
```

The floor cannot be changed while that client is active. Stop the run first;
this keeps the boundary fixed across any purchase already being validated.

The purchase condition is strict and simple:

```text
current CP - 4000 >= configured floor
```

For example, with 58,500 CP and a 50,000 floor, the addon buys two halberds and
stops at an estimated 50,500 CP. It will not buy a third.

## Progress HUD

Starting a run reveals a three-panel display for **CP**, **GIL**, and **ETA**.
It deliberately shares THHUD's original blue/silver/gold frame,
Consolas typography, value colors, dark outline, scale range, opacity range,
and drag-to-place workflow. The copied frame assets make ConquestCash
self-contained; THHUD does not need to be loaded. ConquestCash renders the
frame slightly larger than THHUD and uses a fixed, smaller value font so rapid
transaction updates never resize the text.

CP and gil use compact rounded notation to stay visually centered: `1,000`
becomes `1K`, `100,000` becomes `100K`, `1,000,000` becomes `1M`, and a value
such as `1,140,000` becomes `1.1M`. All three live values use THHUD's gold for
stronger contrast against the blue panel.

`CP` is the addon's latest server-reported or transaction-adjusted
conquest-point balance. `GIL` totals only completed vendor responses from
the current `start`; unrelated gil changes are excluded. `ETA` says `CALC...`
until one complete buy/move/sell cycle supplies a real measured rate. It then
uses a smoothed per-item cycle rate and includes already-purchased unsold items
in the remaining workload. ETA is rounded to minutes and uses compact,
unambiguous notation such as `37m`, `2h31m`, or `28h05m`; it never displays
seconds. A stopped run displays `PAUSED`, while a completed floor run displays
`DONE`.

The default position is directly below THHUD's default position. Settings are
saved independently for each character:

```text
//ccash hud show
//ccash hud hide
//ccash hud config [on|off]
//ccash hud pos <x> <y>
//ccash hud scale <0.5-3.0>
//ccash hud opacity <0-255>
//ccash hud reset
```

In placement mode, all three panels show representative values. Drag any
panel, then run `//ccash hud config off` to save the coordinated strip. Prefix
the command with `all` to apply the same display setting to all six clients.

## Required first live canary

Do this on **one character** before using `all start`:

1. Stand beside Achantere with exactly one free Inventory slot.
2. Stop FastFollow and unload NpcInteract and SellNPC on that client.
3. Set the floor so exactly one purchase is possible.
4. Run:

   ```text
   //ccash preview
   //ccash start confirm
   ```

5. Watch it buy one halberd, walk to Pirvidiauce, print the verified gil quote,
   sell that one slot, return, and stop at the floor.

If the menu ID, validation parameters, route, or sale response differs on the
live client, use `//ccash stop`, do not run all six, and capture one manual
purchase:

```text
//ccash capture start
```

Buy one Royal Squire's halberd manually from Achantere, then run:

```text
//ccash capture stop
```

The optional PartyOps `lib/log_storage.lua` provider chooses the private
diagnostic location. `capture start` prints the resolved
`capture_<Character>.log` path, or reports that diagnostic storage is unavailable.
The file contains only the relevant parsed menu/transaction fields, not account
credentials or chat. Gameplay does not require the storage provider.

Version `0.2.6-candidate` handles conquest validation as incoming packet
`0x05C` (the event-work update used by retail), blocks the owned native
conquest and shop menus, and keeps a confirmed run armed through dropped NPC
responses, frame stalls, movement stalls, temporary status changes, zoning,
logout, and response timeouts. It accepts either the shop-open packet (`0x03E`)
or the following item-list packet (`0x03C`) as acknowledgement from
Pirvidiauce.

## Six-client operation

After the one-item canary succeeds, give every character enough free Inventory
space and place all six on the route corridor:

```text
//ccash all status
//ccash all start confirm
```

The clients start with a small deterministic stagger (at most 0.59 seconds),
then operate independently and concurrently. No leader can spend another
character's points or advance another character's transaction.

Stop every client immediately with:

```text
//ccash all stop
```

After `start confirm`, the run remains active until the conquest-point floor is
reached or the operator uses `stop`. Combat, zoning, logout, manual movement,
an unexpected menu or item, loss of route progress, a low appraisal, full
Inventory, and gil-cap risk enter an automatic hold instead of deactivating the
run. The addon checks again with capped backoff and resumes from live character
and Inventory state when the safe conditions return.

Dropped currency replies, guard menus, vendor shops, appraisals, movement
progress, and delayed local scheduler phases all have recovery loops. A
completed, tracked purchase that leaves Windower reporting stale Event status
gets a graduated recovery. The addon first applies the standard local release.
If Event persists at a boundary where no purchase was submitted, it sends only
the verified Achantere cancel. If the server release still leaves the local
flag stale, it rebuilds the character's own last self-update with Idle status.
At the equivalent pre-sale vendor boundary, it uses local release and the same
captured-self repair without inventing an unknown vendor menu ID. The partial
batch is then vended without repeating a purchase or sale.

The strict boundary is final transaction safety. Once the purchase finish or
vendor confirmation has been sent, ConquestCash never sends it again. It waits
as long as necessary and reconciles only from the eventual acknowledgement or
live Inventory evidence. This avoids duplicate purchases, duplicate sales, and
crossing the configured CP floor because of a guessed outcome.

## Commands

```text
//ccash help
//ccash status
//ccash floor <points>
//ccash preview
//ccash start confirm
//ccash stop
//ccash adopt confirm
//ccash resolve none confirm
//ccash resolve sale-none confirm
//ccash capture start
//ccash capture stop

//ccash all status
//ccash all floor <points>
//ccash all adopt confirm
//ccash all start confirm
//ccash all stop
```

`start confirm` is deliberate. It is a reminder that movement and packet-based
transactions are about to begin and that conflicting addons must be stopped.

## Recovery and limits

- While the addon remains loaded, a confirmed run does not enter a terminal
  error state. Recoverable conditions enter `recovery_hold`, preserve active
  intent, and retry with a delay that grows to a 30-second cap. `//ccash status`
  reports the recovery count, most recent recovery, and per-character runtime
  log path.
- Runtime recovery records use the optional PartyOps storage provider's
  `runtime_<character>.log` path, shown by `//ccash status`. The file rotates
  to `.previous` at 128 KiB. When the provider is unavailable, runtime logging
  is disabled and gameplay continues.
- If Windower still reports Event after an unanswered Achantere interaction,
  the run first waits for the normal release, then sends one cancellation for
  the exact Achantere ID, current target index, zone, and known menu ID. This
  path cannot select the conquest item or finalize a purchase.
- If that verified cancellation still leaves only the local status stale, the
  addon uses a real self-update captured for the current character and changes
  only its Status field to Idle. This escalation is limited to an unfinalized
  guard attempt or a completed purchase whose item and server release were
  already observed. It repeats with a bounded delay if Windower does not accept
  the local repair.
- A confirmed restart may enter the completed-purchase recovery only when all
  halberds are already tracked and no purchase or sale result is pending.
- The local menu-release and captured-self repair follow the established
  recovery used by EventGuard and Superwarp, credited to Ivaar.
- A timeout after the final purchase packet stays in an observation loop and is
  deliberately never retried. The run continues automatically when the item
  update arrives. To override an outcome that can never be observed, explicitly
  stop first, inspect both CP and Inventory, and use
  `//ccash resolve none confirm` only after verifying that no purchase occurred.
- A timeout after vendor confirmation behaves the same way. A delayed response
  or observed Inventory removal is reconciled while the addon remains loaded.
  Manual `resolve sale-none confirm` remains an operator-only escape hatch after
  an explicit stop and verification.
- Do not sort or move inventory while run-owned halberds are pending. A slot
  mismatch enters recovery and rebuilds ownership from live Inventory. During
  an active run, every matching halberd is run-owned because start refuses any
  untracked matching item.
- A loaded addon retains active intent across logout and waits for the same
  character to return to Northern San d'Oria. An addon unload, Windower exit,
  client crash, machine shutdown, permanent disconnection, or unavailable game
  server cannot execute a recovery loop. A new addon process intentionally does
  not guess which pre-existing halberds are expendable. After verifying that
  **every** Royal Squire's halberd in Inventory may be sold, use
  `//ccash adopt confirm` (or `//ccash all adopt confirm`) to restore tracking.
- The route is a straight, collision-aware progress check, not general city
  navigation. If the direct path is obstructed, movement retries until the path
  becomes usable or the operator explicitly stops the run.
- This is third-party automation, unsupported by Square Enix and Windower. Any
  packet-injecting or unattended automation may expose the account to action.

## Attribution and license

Designed and directed by Don Lawrence, with ConquestCash-specific code
developed using OpenAI Codex.

ConquestCash-specific code uses the MIT license in `LICENSE`.  The local
menu-release and captured-self status repair come through EventGuard from Superwarp by **Akaden
of Asura**, whose reset functions credit **Ivaar**.  The applicable upstream
BSD notice is retained in `ConquestCash.lua`; the MIT notice does not replace
it.  These authors have not endorsed ConquestCash.

Upstream: <https://github.com/AkadenTK/superwarp>

## Running the tests

Install the pinned dependencies described in
[`tools/OfflineTests/README.md`](../../tools/OfflineTests/README.md), then run
from the repository root with the Node executable used during setup:

```powershell
./tools/OfflineTests/Invoke-Checks.ps1 -Suite ConquestCash -NodeExe 'C:/path/to/node.exe'
```

The suite parses every Lua file and runs pure floor/inventory/route tests plus
a complete mocked purchase, movement, appraisal, sale, and floor-stop cycle.

## Read-only reporting

[`tools/ConquestCashStatus`](../../tools/ConquestCashStatus/README.md) reports
per-character CP, spendable balances and observed spending-rate ETAs using
InventoryCore telemetry and saved ConquestCash floors. It sends no game
commands. Its private progress history is ignored by Git; report scheduling
is configured separately.
