# FS25_Auftragsketten – Contract Chains (Farming Simulator 25)

Bigger contracts with several steps, built from the game's **own** contracts. Every step is a
normal game contract (same reward per hectare, same progress bar, same saving and multiplayer
code). The mod links them, starts follow-up steps and pays a **chain bonus** when the whole chain
is done.

> Status: tested on a dedicated server and in the game with one player (accept, lease, follow-up steps,
> bonus, vehicle reward, save and load in the middle of a chain). Season and grass chains and several
> players at the same time are only tested in part. Use at your own risk; back up your savegame.

## 0.4.2

- An optional step (fertilize, weeds, ted, straw) no longer spoils or blocks the chain: broken off or not taken within 12 game hours, the chain goes on without it.
- Straw is decided for each field; the bonus no longer waits for a field without straw.
- Fields of the same sowing contract or step get the same crop.
- Grass chains saved by older versions need the wrapping step for the bonus.

## 0.4.1

- Sowing steps: the crop is now really checked against the current month (0.4.0 asked the game in the wrong way and could plan maize or oats in September; the step then did not appear). A plan made for another season is replaced.
- Grass chains now really work to the end: mow → ted → wrap. The game offers tedding and wrapping only on standing grass (it cuts the field and lays out grass and bales itself) and has no baling contract for grass, so the old chain stopped after mowing.
- Season chains get a last step "bale straw" after wheat, barley and oats; other crops pay the bonus right after the harvest.

## 0.4.0

- Contract details: chain, big contract and vehicle lines are at the top (the game cuts the list off), with the progress of a running chain.
- Messages say who on the farm accepted or collected a contract (name known from the request only); hint that several players can work on a big contract in parallel.
- An expired follow-up offer no longer fails the chain: it is offered again until the waiting limit, then skipped (optional) or ended with bonus.
- Vehicle reward: no extra money after a server restart; the players collect dialog says the pay is the vehicle; farm roles of FS25_ServerRules are respected.
- Big contracts only on fields of the same size class (shared leased vehicles).
- Sowing steps appear by themselves: the game only offers sowing on fields with a planned crop, so the mod plans a crop that is in season after plowing or cultivating.

## What you get

| Kind | Example | How it works |
|---|---|---|
| Big contract (multi field) | Harvest fields 12, 13 and 15 | 2–4 neighbouring fields (from 0.5 ha) with the same work and the same crop. Shown as **one entry** in the contracts list (0.3.5); accepting it starts all fields for your farm, collecting it collects all finished fields. Leased vehicles come once and stay until the last field is collected; the lease costs are paid once. Counts as one contract for the farm limit |
| Prepare a field | stones (if needed) → plow/cultivate → sow | the next step is offered to your farm as soon as the previous one is collected |
| Season | sow → fertilize (if needed) → weeds (if needed) → harvest → bale straw (wheat, barley, oats) | the harvest step comes when the crop is ripe (several in-game days) |
| Grass | mow → ted → wrap | the game lays out grass and bales itself; no storing, no loading |

- **Reward:** each step pays the normal game reward. Finishing the whole chain pays
  `bonusPercent` (default 25 %) of the sum of all step rewards on top, rounded to 100.
  If the game cannot offer a next step (e.g. the field was bought), the chain ends and the bonus
  is paid for the finished steps. If you fail, cancel or let a step time out: no bonus.
- **Tags in the contracts menu:** `[Small]`, `[Medium]`, `[Large]` (the game's own field size
  classes; contracts without a field by reward), `[Chain 2/3]`, `[4 fields]` (big contract). The details
  show size, steps and the expected bonus.
- **Amount in the list (0.3.4):** a big contract shows its whole pay (all fields plus bonus) as the
  amount of every field entry; with a vehicle reward it shows the vehicle value. The details say
  "Vehicle for all 4 fields" and the pay of the single field. Display only: what is paid does not change.
- **One entry per big contract (0.3.5):** the list shows one entry for the whole contract (the other
  fields are left out of the list on each PC, nothing changes on the server or in the network). The
  details show the progress of every field. Collecting the entry collects every finished field at once
  (server). If a field fails, all fields show up again as single entries.
  When a field is done, a message says "Field 12 done - please go on to field 13 (2 left)" (0.3.6).
- **Random reward (0.2):** every field contract (chain steps and normal contracts) gets a random
  factor: 70 % ×0.85–1.15, 20 % ×1.15–1.35, 10 % ×1.35–1.60 (tagged `[Top]`). The details show
  "Reward: Top (+48 %)".
- **Minimum reward (0.3.1):** every field contract pays at least `rewardFloor × area^rewardFloorExp`
  before the random factor: 5,000 for 1 ha and below, about 8,100 for 2 ha, 13,200 for 4 ha.
  From about 7 ha the normal game reward is higher and stays unchanged. Maps with many small
  fields thus get contracts worth doing, and contracts from 10,000 on can carry a vehicle.
- **Chain tiers (0.2):** each new chain offer draws its tier: small 55 %, medium 35 %, large 10 %
  (sums 8,000–19,000 / 19,000–35,000 / 50,000–67,000 without bonus; bonus 25/35/50 %, max 40,000).
  At most 1 large offer at a time and a 24 in-game hour pause after one was accepted. A large
  chain may run on **2 neighbouring fields in a row** (accept one field, both start).
- **Vehicle as reward (0.3):** after the euro value is set, a roll decides money (80 %) or a
  vehicle (20 %, from 10,000 on, at most 2 such offers at a time). The vehicle comes from the
  server's shop (= the active mod package), fits the kind of work (mowing → mowers/tractors, …)
  and costs 60–100 % of the value. Money or vehicle: single contracts: vehicle instead of the reward.
  Chains and big contracts (0.3.3): vehicle instead of the whole pay (all steps plus bonus); the step
  money is held back and paid only if the chain stops early. Tagged `[Vehicle]`, details show the vehicle and its value. It is
  spawned at the shop when the reward is collected; if the spawn place stays blocked for
  24 in-game hours, the money is paid instead.
  Every contract is drawn on its own (the same kind may come several times in a row), but kinds
  the game offers often get a smaller chance and rare kinds a bigger one, so the vehicles spread
  evenly over all kinds of work. A counter per kind goes to the log (`akVehicles` on the console).
- **Balanced offers:** the normal offers are kept at a size mix (default 37.5 % small, 37.5 %
  medium, 25 % large); chains come on top (default 2 big contracts + 1 of each chain kind).
- **Leasing vehicles:** before accepting with leased vehicles you get a question
  ("make sure the spawn place at the shop is free – lease vehicles?") including a check of the
  spawn place. The server also refuses a lease start when the spawn place is full (otherwise the
  game deletes the vehicles and fails the contract).

## Installation

**Players (one line):** open PowerShell and paste

```powershell
irm https://raw.githubusercontent.com/VitaCuraHUB/FS25_Auftragsketten/main/install.ps1 | iex
```

**Manually:** put `FS25_Auftragsketten.zip` into the mods folder of the **server and every player**
(same file for all) and activate it for the savegame.

## Settings (server)

On first start the server writes `modSettings/FS25_Auftragsketten/auftragsketten.xml` into its
profile folder. Values are read at server start.

| Setting | Default | Meaning |
|---|---|---|
| `bonusPercent` | 25 | chain bonus in % of the sum of the step rewards |
| `leaseConfirm` / `leaseCheckServer` | true / true | question before leasing / server refuses when the spawn place is full |
| `offerMulti`, `offerPrep`, `offerSeason`, `offerBale` | 4, 1, 1, 1 | offered chains at the same time |
| `maxActiveChainsPerFarm` | 2 | running chains per farm |
| `multiMinFields`, `multiMaxFields`, `multiMaxDistance` | 2, 4, 1500 | fields per big contract, max distance (m) |
| `chainMinFieldHa`, `multiMinFieldHa` | 2, 0.5 | minimum field size for chains / for big contracts |
| `multiTypes` | harvest plow cultivate sow fertilize herbicide mow bale | kinds of work for big contracts |
| `waitOptionalHours`, `waitPrepHours`, `waitBaleHours`, `waitSeasonHours` | 12, 48, 48, 240 | in-game hours to wait for a next step |
| `shareSmall`, `shareMedium`, `shareLarge` | 0.375, 0.375, 0.25 | size mix of the normal offers |
| `quotaMinOffers`, `quotaSlack` | 6, 1 | mix applies from this many offers; tolerance |
| `nonFieldMediumReward`, `nonFieldLargeReward` | 8000, 20000 | size of contracts without a field by reward |
| `randomReward` | true | random reward factor on field contracts |
| `rewardFloor`, `rewardFloorExp` | 5000, 0.7 | minimum reward of a field contract (1 ha), growth with the area; 0 = off |
| `tierProbSmall`, `tierProbMedium`, `tierProbLarge` | 0.55, 0.35, 0.10 | tier draw for new chain offers (a chain is never bigger than drawn) |
| `largeMaxOffers`, `largeCooldownHours` | 1, 24 | large offers at the same time; pause after accepting one |
| `vehicleReward`, `vehicleShare`, `vehicleMinValue` | true, 0.20, 10000 | vehicle reward on/off, share, minimum value |
| `vehicleEven` | true | spread vehicles evenly over the kinds of work |
| `vehicleMinPriceShare`, `vehicleMaxOffers`, `vehicleFallbackHours` | 0.60, 2, 24 | vehicle price share of the value, offers at the same time, hours until money instead |
| `debug` | false | more log lines |

Console (server): `akStatus` lists all chains, `akOffer multi|prep|season|bale` creates an offer.

## License

MIT – see `LICENSE`.
