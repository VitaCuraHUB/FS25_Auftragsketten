# FS25_Auftragsketten – Contract Book (Farming Simulator 25)

Bigger contracts with several steps on a **menu page of their own**, built from the game's own contracts. You see
every step with its pay, the bonus, the grand total, the deadline and the leased equipment **before** you accept.

> Status: 0.9.0 is a test version. The contract book is new; its parts are covered by automatic tests, the test in
> the game with several players is still to come. Back up your savegame.

## The contract book

Open the menu, page "Contract book" (book icon). Four tabs:

| Tab | What it shows |
|---|---|
| Offers | what you can accept: today, over several months, several fields, deliveries, together with other farms |
| Running | your contracts; what needs to be done now is at the top |
| Customers | who knows your farm, what that brings you, and all contracts with this customer |
| Finished | finished contracts with the pay you got |

| Key | Does |
|---|---|
| Space | accept / start step / settle / take a field / join |
| X | the same with leased equipment (asks first, with the machines and the rent) |
| C | show on the map; once more removes the mark |
| Backspace | cancel the contract (asks first and says what you lose) |

A button that does not work right now is grey, and the page says why.

### Kinds of contracts

| Kind | Steps |
|---|---|
| Evening contract | harvest → bale straw → cultivate → sow, as many steps as the month allows, on one field |
| Prepare a field | stones or plow/cultivate → sow |
| Season | sow → harvest; fertilizing, weeds and straw are extra and paid on top if the field needs them |
| Grass | mow → ted → wrap |
| Big contract | the same work on 2–4 fields; several players can work at the same time |
| Delivery | sell an amount of your own goods at one selling point by a certain month; the premium comes on top of the normal price |
| Together | with two or more farms online: each farm takes fields of one harvest, or all deliver to one place |

### Pay

- Every step has a **fixed pay** from the moment of the offer. You settle each step in the contract book and get its
  pay; the last one also pays the bonus: 25 %, 35 % or 50 % of all steps, by the size of the contract (at most 40,000).
- Extra steps (fertilizer, weeds, straw) are shown below the total. They pay their own wage and do not count for the bonus.
- The rent of leased equipment depends only on the number of machines. It is shown per step and taken off when you settle.
- **Vehicle instead of money:** some contracts give a vehicle for the whole contract; the pay and the bonus are kept.
- Cancelled or missed: steps that are paid stay paid, there is no bonus and no penalty in money.

### Deadlines

Work has until the end of the next month, a harvest must be **started** while the crop is ripe. A started harvest
does not wither. Finished steps are settled by themselves in the last hour of the month.

### Customers

Every contract you finish makes a customer trust you more, a cancelled or missed one less.

| Level | From | Bonus | Delivery premium | Also |
|---|---|---|---|---|
| newcomer | 0 | – | 10 % | small and medium contracts |
| known | 3 | +2 | 15 % | large contracts |
| regular | 8 | +5 | 20 % | bigger deliveries |
| trusted | 16 | +8 | 25 % | one month more time, bigger deliveries |

### The normal contracts of the game

They stay as they are in the game's contracts menu, with these additions:

- Tags for the size: `[Small]`, `[Medium]`, `[Large]`; `[Contract]` marks work that belongs to the contract book.
- **Random reward:** 70 % ×0.85–1.15, 20 % ×1.15–1.35, 10 % ×1.35–1.60 (tagged `[Top]`).
- **Minimum reward:** at least `rewardFloor × area^rewardFloorExp`, 5,000 for 1 ha, about 8,100 for 2 ha.
- **Vehicle as reward:** every fifth contract from 10,000 on, tagged `[Vehicle]`. The vehicle comes from the server's
  shop, fits the kind of work and costs 60–100 % of the value.
- A question before leasing vehicles, with a check of the spawn place at the shop.

## Installation

**Players (one line):** open PowerShell and paste

```powershell
irm https://raw.githubusercontent.com/VitaCuraHUB/FS25_Auftragsketten/main/install.ps1 | iex
```

**Manually:** put `FS25_Auftragsketten.zip` into the mods folder of the **server and every player**
(same file for all) and activate it for the savegame.

## Settings (server)

On first start the server writes `modSettings/FS25_Auftragsketten/auftragsketten.xml` into its
profile folder. Values are read at server start; the players get them from the server.

**Contract book**

| Setting | Default | Meaning |
|---|---|---|
| `bookCustomers`, `bookDelivery`, `bookShared` | true | customers and trust / deliveries / contracts for several farms. Off = no new ones, running contracts go on |
| `offerEvening`, `offerPrep`, `offerSeason`, `offerBale`, `offerMulti` | 2, 2, 2, 1, 3 | offers at the same time: evening, prepare, season, grass, big contract |
| `offerDelivery`, `offerSharedDelivery`, `offerSharedMulti` | 2, 1, 1 | deliveries per farm; together: deliveries, harvests |
| `maxActiveChainsPerFarm`, `maxActiveDeliveries` | 3, 2 | running contracts per farm: field work, deliveries |
| `maxRunningSteps`, `maxRunningServer` | 4, 14 | started steps per farm; started field contracts on the whole server |
| `offerMonths`, `offerEveningLastHour` | 1, 21 | how many months an offer stays; no new evening contracts after this hour on the last day of the month |
| `stepMonths`, `singleMonths`, `autoSettleHour` | 1, 1, 23 | time for a step and for a normal contract (end of the next month); hour of the automatic settling |
| `bonusSmall`, `bonusMedium`, `bonusLarge`, `bonusMax` | 25, 35, 50, 40000 | bonus in % by size, upper limit |
| `tierProbSmall`, `tierProbMedium`, `tierProbLarge` | 0.55, 0.35, 0.10 | how often each size is drawn |
| `tierLargeMaxSum`, `largeMaxOffers` | 150000, 1 | largest sum of all steps; large offers at the same time |
| `contractFruits` | wheat barley oat canola sorghum maize soybean sunflower | crops in contracts |
| `chainMinFieldHa`, `multiMinFieldHa` | 2, 0.5 | smallest field for one-field contracts / for big contracts |
| `multiMinFields`, `multiMaxFields`, `multiMaxDistance` | 2, 4, 1500 | fields of a big contract, largest distance in m |

**Customers and deliveries**

| Setting | Default | Meaning |
|---|---|---|
| `repLevel2`, `repLevel3`, `repLevel4` | 3, 8, 16 | points for each level |
| `repBonus2`, `repBonus3`, `repBonus4`, `repExtraMonths` | 2, 5, 8, 1 | bonus points per level; more time at the highest level |
| `repDone`, `repDoneBig`, `repLost` | 1, 2, 1 | points for a finished, a large or shared, and a lost contract |
| `deliveryPremium1` to `deliveryPremium4` | 10, 15, 20, 25 | premium in % per level |
| `deliveryMonthsSmall`, `deliveryMonths` | 1, 2 | months for small / for all other deliveries |
| `deliveryMinLiters`, `deliveryMaxLiters` | 5000, 150000 | amount of a delivery |
| `sharedBonusPercent`, `sharedDeliveryPremium` | 10, 15 | together: extra when all fields are done; delivery premium |

**Normal contracts and general**

| Setting | Default | Meaning |
|---|---|---|
| `leaseConfirm`, `leaseCheckServer` | true | question before leasing / the server refuses when the spawn place is full |
| `shareSmall`, `shareMedium`, `shareLarge` | 0.375, 0.375, 0.25 | size mix of the normal offers |
| `quotaMinOffers`, `quotaSlack` | 6, 1 | mix applies from this many offers; tolerance |
| `nonFieldMediumReward`, `nonFieldLargeReward` | 8000, 20000 | size of contracts without a field by reward |
| `randomReward` | true | random reward on normal field contracts |
| `rewardFloor`, `rewardFloorExp` | 5000, 0.7 | minimum reward of a field contract (1 ha), growth with the area; 0 = off |
| `vehicleReward`, `vehicleShare`, `vehicleMinValue` | true, 0.20, 10000 | vehicle reward on/off, share, minimum value |
| `vehicleEven` | true | spread vehicles evenly over the kinds of work |
| `vehicleMinPriceShare`, `vehicleMaxOffers`, `vehicleFallbackHours` | 0.60, 2, 24 | vehicle price as share of the value, offers at the same time, hours until money instead |
| `debug` | false | more log lines |

## Older versions

### 0.4.2

- An optional step (fertilize, weeds, ted, straw) no longer spoils or blocks the chain: broken off or not taken within 12 game hours, the chain goes on without it.
- Straw is decided for each field; the bonus no longer waits for a field without straw.
- Fields of the same sowing contract or step get the same crop.
- Grass chains saved by older versions need the wrapping step for the bonus.

### 0.4.1

- Sowing steps: the crop is now really checked against the current month (0.4.0 asked the game in the wrong way and could plan maize or oats in September; the step then did not appear). A plan made for another season is replaced.
- Grass chains now really work to the end: mow → ted → wrap. The game offers tedding and wrapping only on standing grass (it cuts the field and lays out grass and bales itself) and has no baling contract for grass, so the old chain stopped after mowing.
- Season chains get a last step "bale straw" after wheat, barley and oats; other crops pay the bonus right after the harvest.

### 0.4.0

- Contract details: chain, big contract and vehicle lines are at the top (the game cuts the list off), with the progress of a running chain.
- Messages say who on the farm accepted or collected a contract (name known from the request only); hint that several players can work on a big contract in parallel.
- An expired follow-up offer no longer fails the chain: it is offered again until the waiting limit, then skipped (optional) or ended with bonus.
- Vehicle reward: no extra money after a server restart; the players collect dialog says the pay is the vehicle; farm roles of FS25_ServerRules are respected.
- Big contracts only on fields of the same size class (shared leased vehicles).
- Sowing steps appear by themselves: the game only offers sowing on fields with a planned crop, so the mod plans a crop that is in season after plowing or cultivating.

## License

MIT – see `LICENSE`.
