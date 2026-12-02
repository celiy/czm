# In-game testing — Gasoline Degradation

Install (or re-install after edits) from the repo root; it replaces any existing copy in the game's mods folder:

```bash
./install.sh Gasoline_Degradation
```

## Setup

1. Launch the game with `-debug` (Steam launch options) to get the Lua console.
2. Enable **Gasoline Degradation** in Mods.
3. New solo game, sandbox page **Gasoline Degradation**:
   - Days for gasoline to degrade: **7** (to see the effect quickly)
   - Delay for recently used: **off** for the first tests (carried cans and used cars don't degrade while it is on).
   - With 7 days, a full 10 L can sitting untouched: ~6.4 L after 1 day, ~2.6 L after 3 days, 0.5 L after 7 days.
4. (Optional) `GD.DEBUG = true` in `GD_Core.lua` logs every change to the console.

Lua console commands (debug):
- `GDReport()` — settings plus gasoline in your inventory, vehicles and pumps within 30 tiles.
- `GDForceCheck()` — applies the update now, without waiting for the interval.

Expected value of any object: `liters_at_stamp × 0.05 ^ (days_since_stamp / lifetime)`, minus any delay window.

## Checklist

| # | Test | Expected |
|---|---|---|
| 1 | Sandbox page | Shown with proper texts, no raw keys |
| 2 | `GDReport()` right at the start | No error; degradation day ~0 |
| 3 | Car near spawn: note the tank, advance ~1 day, `GDForceCheck()` + `GDReport()` | Tank dropped along the curve; stamp updated |
| 4 | Fill a can at a pump (with power) | Gets a stamp, no immediate loss; drops over time |
| 5 | Used pump: `GDReport()` after some time | Pump `fuelAmount` decreases |
| 6 | Go to a never-visited area late in the save (lifetime 200, e.g. day 100) | Cars and pumps there already hold ~22% of their normal gas; with a short lifetime (7) they are at the 1 L / 0 minimum — that is the curve, not a bug |
| 6b | Drop full cans on the floor, advance 1 day (lifetime 7) | ~6.5 L each, counted from when you dropped them (`GDReport()` lists them as `floor`) |
| 7a | Advance the clock far (e.g. 2× the lifetime), then spawn a full can and leave it in a crate for 1 day | Drops only by 1 day of decay (~6.4 L with lifetime 7), not straight to 0.5 L |
| 7 | Store a can in a crate, go far away 1–2 days, come back and open it | Up to date when the loot window opens |
| 8 | Can/tank at or below the minimum (0.5 L / 1 L) | Unchanged |
| 9 | Disable "Gasoline degrades" in a save | Nothing changes |
| 10 | Walk around the map for a few minutes | No noticeable stutter |
| 11 | With the delay on (14 days): drive or refuel a car, advance 1 day, `GDForceCheck()` | That car's tank is unchanged; other cars still drop. After 14+ days without touching it, it degrades again |
| 12 | Open a crate with a can in the loot window, leave, check after 1 day | Can unchanged for the delay; a can in your own backpack does not drop at all while carried; after dropping it, it only starts degrading once the delay (14 days) has passed |
| 13 | Add the mod to an existing save at day N | `GDReport()` shows degradation day ~0; cars/pumps are not instantly drained |
| 14 | Remove the mod from that save and load it | Loads without errors; gasoline already lost stays lost |

## Errors

After playing, look for errors in `~/Zomboid/console.txt`:

```bash
grep -nE "GasolineDegradation|GD_(Core|World|Client)" ~/Zomboid/console.txt | head -50
```

## Fuel stabilizer (automated, `dev/run-autotest.sh`)

| Suite | What it covers | Last result (2026-12-02) |
|---|---|---|
| `gd_stab` | Item, loot roll rules (mechanic only, never home garages, lockers or bins), treating a can, a rain barrel and a car tank through the timed action and the menus, 3 times slower decay, settling before treating, not enough / already treated / empty / water, bottles combined and used up, every vanilla action that moves gasoline (fluid transfer, pour into barrel, refuel, siphon, pump to can, pump to tank, cancelled halfway), the half rule, losing the mark when empty, inventory, world and vehicle menus, sandbox options | 74/74 |
| `gd_stab_ki5` | KI5 M923 (one tank), M49A2C with the AM General Tanker Functionality add-on (gas tank plus an 850 L cargo tank), ISO tanker trailer (1000 L): one menu option per gasoline part, treated, slower decay, siphoned gas stays treated | 21/21 |
| `gd_stab_loot` | 7 real auto repair shops refilled 40 times each: 1.1 to 1.7 bottles per shop, 1.42 on average; 3 home garages: none | 14/14 |
| `gasoline` | The original degradation suite, as a regression | 33/33 |

Run the KI5 suite with the Workshop mods active:

```bash
CZM_TEST_MODE=gd_stab_ki5 CZM_TEST_MODS=GasolineDegradation CZM_TEST_EXTERNAL=damnlib,78amgeneralM35A2,78amgeneralM49A2C,78amgeneralM50A3,AMGeneralTankerFunctionality,83amgeneralM923,isoContainers dev/run-autotest.sh
```

Test gotchas: a zombie biting the test player cancels timed actions, and a player carrying many full cans moves almost no gasoline (vanilla limits transfers by free carry weight), so the suite removes nearby zombies and clears its cans between cases.

Not covered: multiplayer, removing the mod from a save that holds bottles (the game drops items of a missing mod).
