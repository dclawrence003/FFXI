# Supplies

**Always be prepared.** Supplies tops up the current character's main Inventory
at a nearby Curio Vendor Moogle. It buys the difference between current stock
and the configured targets, leaving excess stock alone. Each character runs
independently, so the same command can be used on all six clients.

Version **0.1.3** adds one-time Grape Daifuku day orders. Offline tests exercise the actual
addon with a simulated Windower client and vendor. Retail Curio transactions
still require attended validation; installation alone does not establish that
a running client has loaded or successfully used the addon.

0.1.3 adds `//supplies day <number>` to buy four extra stacks per day without
changing saved targets. See [Extra Grape Daifuku](#extra-grape-daifuku).

0.1.2 fixes the shop-open decoder: its two-byte field announces the number of
shop items, rather than a fixed value of four. It waits for that complete list
before buying, retries an unanswered initial NPC interaction up to three total
attempts, and reports which stage timed out. Submitted purchases are never retried.

## Defaults

All characters receive these targets, measured in individual items:

| Supply | Target |
|---|---:|
| Echo Drops | 12 |
| Holy Water | 12 |
| Remedy | 12 |
| Prism Powder | 24 |
| Silent Oil | 24 |
| Reraiser | 1 |
| Hi-Reraiser | 1 |

| Character | Foods, 12 of each |
|---|---|
| Dolomedes (Dolo) | Red Curry Bun, Grape Daifuku |
| Tackleberry | Red Curry Bun, Grape Daifuku, **Black Curry Bun** |
| Kickpuncher | Red Curry Bun, Grape Daifuku |
| Barneystinson | Red Curry Bun, Rolanberry Daifuku, Grape Daifuku, Pear Crepe |
| Smalls | Red Curry Bun, Rolanberry Daifuku, Grape Daifuku, Pear Crepe |
| Achoo | Red Curry Bun, Rolanberry Daifuku, Grape Daifuku, Pear Crepe |

Other character names default to the common supplies with no food target.
Names are matched without case sensitivity. Rolanberry Daifuku is the item
abbreviated `Rolan. Daifuku` in Windower resources.

## Install and run

When ready for an attended test, copy this folder to `Windower/addons/Supplies/`.
Keep `Supplies.lua`, `profiles.lua`, `lib/` and `LICENSE` together. It requires
the normal Windower 4 `config`, `packets` and LuaSocket libraries. Loading alone
does not shop or move the character.

Stand idle within six yalms of a Curio Vendor Moogle in **Port San d'Oria**,
**Port Bastok**, or **Port Windurst**, with menus closed:

```text
//lua load Supplies
//supplies plan
//supplies start
//supplies status
//supplies stop
```

`//supplies` alone also starts a run. `plan` and
`status` are read-only. The addon opens medicine and food shops as needed,
prints confirmed purchases, then reports either all targets met or the remaining
shortages. It never walks, trades, sells, drops, or moves items between bags.

With the separate **Send** addon loaded on all clients, the existing broadcast
commands are convenient once every character is beside a vendor:

```text
//send @all lua load Supplies
//send @all supplies plan
//send @all supplies start
//send @all supplies stop
```

Every client must have Supplies loaded. Reports appear on each client; this is
independent restocking, without a party completion barrier or central dashboard.

### Extra Grape Daifuku

Beside a Curio Vendor Moogle, with menus closed:

```text
//supplies day 1
//supplies day 5
```

Each day buys **4 additional stacks**, with 12 items per stack. `day 1` buys
48 Grape Daifuku; `day 5` buys **20 stacks / 240 items**. Existing stock is not
subtracted: starting with 12 and buying five days leaves 252, provided nothing
else changes Inventory during the run.

This run buys only Grape Daifuku. Normal targets and saved overrides remain
unchanged, including a disabled Grape Daifuku target. `//supplies start` still
performs normal restocking afterward and leaves excess stock alone. For all
clients beside a vendor, use `//send @all supplies day 5`.

Use a whole number from 1 to 999. Purchases still use main Inventory only and
respect available space, current gil and your reserve. If the order cannot be
filled, the addon reports how many items were bought and the remaining shortage.
`status` shows day-order progress; `stop` stops it. Every new `day` command
requests that full additional quantity again, including after a partial run.
There is no automatic daily schedule, transfer to other bags or purchase retry.

### Switching from Boyscout

Supplies is the renamed addon. Stop any active shopping run and unload the old
addon before loading Supplies so that only one copy can own the vendor:

```text
//send @all boyscout stop
//send @all lua unload Boyscout
//send @all lua load Supplies
```

The new commands start with `//supplies`; the old `//boyscout` and `//bsc`
aliases are retired. Stock targets and purchasing behavior are unchanged.
If transferring an existing installation manually, preserve its
`data/settings.xml` under `Supplies/data/settings.xml`. Do not overwrite an
existing Supplies settings file without comparing it first.

## Change targets

Commands save overrides for **the character receiving the command** in the
standard ignored `data/settings.xml`. Quantity `0` disables an item. For example:

```text
//supplies set "Grape Daifuku" 24
//supplies set "Red Curry Bun" 0
//supplies set "Black Curry Bun" 12
//supplies reset "Grape Daifuku"
//supplies reserve 100000
```

`reset` restores the profile default. Item names, underscore keys and item IDs
are accepted. Targets allow 0–999 units, except the two Rare reraisers, which
allow only 0 or 1. The default gil reserve is zero. Edits are refused during
an active or unresolved run.

[profiles.lua](profiles.lua) holds the shared default roster. Changes to it
take effect after reloading; saved overrides take precedence (`-1` in settings
means use the profile). To introduce a different medicine or food, add its
verified item ID, stack size, name, Rare flag and category (1 medicine, 4 food)
to [lib/catalog.lua](lib/catalog.lua), then add the target in `profiles.lua`.
Do not add prices or fixed shop positions: both come from the current shop.

## Purchase behavior and interruptions

- Only **main Inventory** satisfies a target. Stock in Sack, Satchel, Case,
  storage, or Temporary items does not count toward ready-to-use supplies.
  A Rare reraiser found in another permanent bag is reported for manual movement
  to Inventory, avoiding a futile duplicate purchase.
- All inventory stacks are counted. Available partial stacks and empty slots
  determine capacity. Purchases are limited to one stack per transaction and
  the remaining target. Each run has a fixed initial quantity budget, so using
  supplies during a run cannot create an endless replenishment loop.
- Current shop prices, current gil and the reserve bound each transaction.
  Limited gil or space can produce a partial purchase and a shortage report.
  Items absent from the shop are skipped; Rhapsodies unlocks can affect stock.
- Shop pages must be contiguous from offset zero, match the item count announced
  by the shop-open response, and settle for 1.5 seconds. The addon uses the same
  page-offset indexing documented for the client. Missing pages or an absent
  announcement cause a timeout without purchasing from that shop. Changed or
  conflicting lists stop further purchases.
- An unanswered initial NPC interaction can be attempted three times, 12 seconds
  apart, while the character remains idle beside the same vendor with menus
  closed. Shop selection and purchases are not automatically retried. Timeout
  messages distinguish waiting for the NPC menu from waiting for shop data;
  `status` retains the last stop reason and stage.
- Each purchase requires the matching server shop receipt **and** the expected
  inventory increase and gil decrease before another purchase. There is a
  0.6-second interval between purchases. No unanswered purchase is retried.
- Stop, logout, zoning, loss of vendor proximity, unexpected menus and other
  addons' shop/interaction commands stop spending. A queued Supplies action is
  checked again before it can leave the client. Manual actions pass through.
  Run without other shopping or inventory automation; those can invalidate the
  shop session or purchase evidence. An active SellNPC queue is incompatible.
- Stopping cannot reverse a purchase already sent. The addon can reconcile its
  late receipt while stopped, but does not resume. A timeout or inconsistent
  response leaves the transaction unresolved and prevents another start.
  After checking actual Inventory and gil, closing menus and waiting at least
  the 12-second transaction timeout, `//supplies resolve confirm` explicitly
  acknowledges that manual check. Use it on the same character in the same zone.
  The next start recounts stock. Do not unload/reload to bypass uncertainty.

## Validation and first retail acceptance

From the repository root:

```powershell
./tools/OfflineTests/Invoke-Checks.ps1 -Suite Supplies
```

The shared runner needs its configured Node/Python tools; see the
[offline setup](../../tools/OfflineTests/README.md). It parses and bytecode
compiles every Supplies Lua file under real Lua 5.1, then runs the actual addon
entry and runtime against modeled client APIs, packet encoding, vendor pages,
receipts and inventory updates. Cases include all six profiles (including
Tackleberry's Black Curry Buns), partial stacks, excess stock, stock omissions,
Rare ownership, insufficient gil/space, packet ordering, interference,
interruptions, invalid settings and unresolved purchases. Shop regressions cover
non-four-item announcements, multiple pages, missing middle/tail pages, count
conflicts, and bounded initial-interaction retries with late replies. These
protocol-derived fixtures are not captured retail packets.

Day-order cases verify the exact additional quantity on all six profiles,
unchanged saved targets and ordinary restocking, repeated explicit orders,
invalid arguments, partial stacks, insufficient gil/space, unavailable stock,
interruption and unresolved-purchase handling. Native day-order acceptance
remains separate from these simulated checks.

These tests establish the modeled behavior only. They do not validate native
Windower packet encoding, retail event IDs/timing, actual server acceptance or
six loaded clients. The first attended retail acceptance should use a temporary
profile with just one missing common item, observe the exact gil and inventory
change and a clean menu exit, then restore defaults and test medicine-to-food
transition before broadcasting to all six. Use existing PartyOps capture/replay
for retained evidence; Supplies adds no competing journal or capture system.

## Attribution and references

Designed and directed by **Don Lawrence**, with code developed using **OpenAI
Codex**. Original implementation under [MIT](LICENSE); external libraries keep
their own licenses. No upstream addon implementation is bundled.

References inspected October 31, 2026:

- [Windower packet definitions](https://github.com/Windower/Lua/blob/dev/addons/libs/packets/fields.lua)
  and local Windower item resources for IDs and stack sizes.
- [atom0s/XiPackets shop-list layout](https://github.com/atom0s/XiPackets/tree/main/world/server/0x003C)
  for client indexing across multiple shop pages.
- [atom0s/XiPackets shop-open layout](https://github.com/atom0s/XiPackets/tree/main/world/server/0x003E),
  inspected November 4, 2026, for the two-byte shop item count.
- [LandSandBoat Curio NPC](https://github.com/LandSandBoat/server/blob/base/scripts/zones/Port_San_dOria/npcs/Curio_Vendor_Moogle.lua)
  and [shop implementation](https://github.com/LandSandBoat/server/blob/base/scripts/globals/shop.lua)
  for candidate menu 9601 and categories 1/4. This is emulator evidence,
  not proof of current retail behavior.

See [repository notices](../../THIRD_PARTY_NOTICES.md) for the dependency and
behavioral-reference boundaries.
