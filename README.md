# FS25_Auftragsketten – Contract Book (Farming Simulator 25)

Bigger contracts with several steps on a **menu page of their own**, built from the game's own contracts. You see
every step with its pay, the bonus, the grand total, the deadline and the leased equipment **before** you accept.

> Status: 0.18.0 is a test version. The new parts under "Special" (stories, farm orders, small chances, village fair, herds)
> are checked by automated tests only, not yet in the running game. Back up your savegame.

## The contract book

Open the menu, page "Contracts" (book icon). Three tabs:

| Tab | What it shows |
|---|---|
| Offers | what you can accept: today, over several months, several fields, deliveries, together with other farms |
| Running | your contracts; what needs to be done now is at the top |
| Customers | who knows your farm, what that brings you, all contracts with this customer, and below the group "Finished" with the pay you got |

A delivery is shown with two numbers, never one sum: the goods (about what a normal sale pays) and the extra. Deliveries with
less than €1,000 extra are folded at the bottom ("If you are going there anyway"). Every offer starts with the same four lines:
You get / You do / By / In the end.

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
| Prepare a field | plow or cultivate → sow; picking stones after plowing is extra |
| Season | sow → harvest; fertilizing, weeds and straw are extra and paid on top if the field needs them |
| Grass | mow → wrap; tedding is extra |
| Big contract | the same work on 2–4 fields; several players can work at the same time |
| Delivery | sell an amount of your own goods at one selling point by a certain month; the premium comes on top of the normal price |
| Together | with two or more farms online: each farm takes fields of one harvest and is paid for them, or all deliver to one place and share the premium by liters |

### Special

At the top of "Offers", at most three entries at once plus one big farm order (the rest behind "Show more"). Nothing is mandatory,
nothing is lost.
Each one is marked Fields, Barn, Woods or Together.

- **Customer stories:** sixteen customers ask for your own goods, chapter by chapter. A chapter only appears when your farm
  has or can make the goods; the next one comes two months after you accepted the last. Grandpa retires asks for field work
  and hands over one of his machines at the end.
- **Farm orders:** a first order and a first load (once per farm), then at least one big order every month (party, inn, wedding, market)
  as long as your farm has goods for it, sometimes two to choose from. Open stories never push it aside. A customer box and a wish of your own farm shop come along.
- **Chances:** at most one open, then at least two quiet months. A broken truck, storm wood, a neighbor's harvest, dealer weeks.
- **Village fair:** four stages with two halves each, every half pays on its own; afterwards a wholesaler takes a lot every month.
- **Herds:** name your barns, ponds and hives. Once a month you can invite a visitor to one barn: if food, water and straw are
  full at the turn of the month, there is money for it (more for more animals; the same barn again after three months at the
  earliest). In September and October you can enter the autumn show, paid at the turn to November for well looked after animals.
  Nothing is paid unless somebody presses a button.

Server settings: `bookStory`, `bookEvents`, `bookStall`, `bookProject` (all on by default, off = as in 0.12.0).

### The farming year

The group "The farming year" in the tab "Offers" makes it worth thinking about **what** to sow.

- **Market report:** in January every field crop gets its value for the year, up to 15 % above or below normal. The value for crops
  sown in autumn is already announced in July of the year before. The game's own price list shows the prices including the report.
- **Lots:** in January and July a few crops are drawn (never all of them). Take a lot and the harvest is bought at a **fixed price**,
  10 to 20 % above the best month of the year. Sell at any selling point: the difference to the fixed price is booked every second.
- A lot covers the harvest of 3 ha, or 30 % of your own fields if that is more. One lot per draw, two from 15 ha on.
- If you do not deliver, nothing happens: no penalty, you just do not get the fixed price.
- The high season peaks of soy beans and maize are cut to 1.25, so storing one crop for ever is no longer the best plan.

### Factories of the map

Buildings that belong to nobody process your goods for a fee: every production of the map without an owner (also one
placed later), and the grain mill and the dairy of Zielonka. In the tab "Offers", group "Factories of the map":

- **Have it processed:** choose the product, then 5,000, 10,000, 20,000 or 30,000 liters. The choice shows what you will
  get and what selling the goods directly would give.
- Tip the goods at the building. Nothing is sold and no money changes hands. Harvest contracts at the same place come first.
- At the next change of month you are paid: amount of product x base price of that month, minus the fee (20 %, 15 % after
  100,000 liters of your farm there) and minus the value of side ingredients the business provides. What is still missing
  can be tipped one more month, then the order ends without penalty. Cancelled orders still pay what you tipped.
- All farms share 30,000 liters per business and month. After 200,000 liters from all farms it doubles for good.
- Once the order is full the business takes nothing from your trailer for as long as you keep tipping.
- A farm that buys the building ends the business; running orders are paid.
- Bought goods never make a profit: the pay per liter is capped below 1.1 times the best monthly price of the goods.
  In the months with high prices the advantage is therefore smaller.
- Only products that bring more than selling the goods directly are offered, at most three per ingredient. The grain mill and the dairy
  always pay at least 8 % more than selling at the base price (`tollMinGain`).

### Pay

- Pay is measured against farming your own field, per hour of work. It follows the crop prices of the running game: with a mod or map
  that pays 1.5 times for grain, contracts pay 1.5 times as well (`payFollowsPrices`).
- Every step has a **fixed pay** from the moment of the offer. You settle each step in the contract book and get its
  pay; the last one also pays the bonus: 10 %, 15 % or 20 % of all steps, by the size of the contract (at most 20,000).
- Extra steps (fertilizer, weeds, straw, stones, tedding) are shown below the total. They pay their own wage and do not count for the bonus.
- The rent of leased equipment depends only on the number of machines. It is shown per step and taken off when you settle.
- **Money or vehicle:** some contracts offer a vehicle for the whole contract. The pay of the steps and the bonus are kept until the end,
  then you choose the money or the vehicle (under "Special"). If you do not choose within 48 game hours, the money is paid.
  Extra steps are paid in money as always. If you cancel, you get the kept pay.
- Harvested crops, straw and grass belong to the customer: bring them to the drop-off place that the page shows while the step is running
  (key C shows it on the map). As in the normal contracts, the game takes off the value of goods that are missing. It can also pay
  something back, seed for example. The page shows both.
- Cancelled or missed: steps that are paid stay paid, there is no bonus. The rent of equipment in use is due, and in a harvest or bale step
  also the value of goods that were not delivered.

### Deadlines

Work has until the end of the next month, a harvest must be **started** while the crop is ripe. A started harvest
does not wither. Finished steps are settled by themselves in the last hour of the month.

### Damaged savegame

If one contract in the savegame is damaged, only this contract is dropped, and a copy of the file is written to
`modSettings/FS25_Auftragsketten/auftragsbuch_beschaedigt.xml`. If the whole file cannot be read, the page says so, there are no new
contracts, and the file is not overwritten.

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
- **Minimum reward:** at least `rewardFloor × area^rewardFloorExp`, 2,700 for cultivating 1 ha, about 4,700 for 2 ha. Harvesting counts
  1.3 times, plowing 1.5 times, fertilizing and spraying half of it: the pay follows the working time.
- **Contracts and own fields:** per hour of work a contract pays about 1.3 times of an own field on 1 ha (help for the start), the
  same on 3-4 ha and less on big fields. A lucky offer still pays up to 1.6 times of the normal one.
- **Vehicle as reward:** every fifth contract from 7,000 on, tagged `[Vehicle]`. The vehicle comes from the server's
  shop, fits the kind of work, is of use to the farm and costs 100–130 % of the pay. At the end you choose money or this vehicle.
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
| `enabled` | true | false: no new offers, running contracts go on |
| `bookCustomers`, `bookDelivery`, `bookShared` | true | customers and trust / deliveries / contracts for several farms. Off = no new ones, running contracts go on |
| `offerEvening`, `offerPrep`, `offerSeason`, `offerBale`, `offerMulti` | 2, 2, 2, 1, 3 | offers at the same time: evening, prepare, season, grass, big contract |
| `offerDelivery`, `offerSharedDelivery`, `offerSharedMulti` | 2, 1, 1 | deliveries per farm; together: deliveries, harvests |
| `maxActiveChainsPerFarm`, `maxActiveDeliveries` | 3, 3 | running contracts per farm: field work, deliveries |
| `maxRunningSteps`, `maxRunningServer` | 4, 14 | started steps per farm; started field contracts on the whole server |
| `offerMonths`, `offerEveningLastHour` | 1, 21 | how many months an offer stays; no new evening contracts after this hour on the last day of the month |
| `stepMonths`, `singleMonths` | 1, 1 | months for a step and for a normal contract (1 = until the end of the next month) |
| `lastDayHour`, `autoSettleHour` | 12, 23 | last day of the month: hour of the reminder, hour of the automatic settling |
| `npcGuard` | true | the farmers of the game leave fields of running contracts alone |
| `bonusSmall`, `bonusMedium`, `bonusLarge`, `bonusMax` | 10, 15, 20, 20000 | bonus in % by size, upper limit |
| `chainMinSum`, `tierMediumSum`, `tierLargeSum` | 4500, 11000, 28000 | sum of all steps: smallest contract, from here medium, from here large |
| `tierProbSmall`, `tierProbMedium`, `tierProbLarge` | 0.55, 0.35, 0.10 | how often each size is drawn |
| `tierLargeMaxSum`, `largeMaxOffers`, `largeCooldownHours` | 105000, 1, 24 | largest sum of all steps; large offers at the same time; game hours until the next one |
| `contractFruits` | wheat barley oat canola sorghum maize soybean sunflower | crops in contracts |
| `chainMinFieldHa`, `multiMinFieldHa` | 2, 0.5 | smallest field for one-field contracts / for big contracts |
| `multiMinFields`, `multiMaxFields`, `multiMaxDistance` | 2, 4, 1500 | fields of a big contract, largest distance in m |

**Factories of the map**

| Setting | Default | Meaning |
|---|---|---|
| `bookToll` | true | false: no factories of the map, running orders are paid |
| `tollQuota`, `tollMin` | 30000, 5000 | liters per business and month for all farms; smallest order |
| `tollFee`, `tollFeeLoyal`, `tollLoyalLiters` | 20, 15, 100000 | fee in %; fee of regular customers, from this many liters |
| `tollUpgradeLiters` | 200000 | from all farms: the quota doubles; 0 = never |
| `tollCap` | 1.09 | highest pay per liter of the main ingredient, times its best monthly price |

**Customers and deliveries**

| Setting | Default | Meaning |
|---|---|---|
| `repLevel2`, `repLevel3`, `repLevel4` | 3, 8, 16 | points for each level |
| `repBonus2`, `repBonus3`, `repBonus4`, `repExtraMonths` | 2, 5, 8, 1 | bonus points per level; more time at the highest level |
| `repDone`, `repDoneBig`, `repLost` | 1, 2, 1 | points for a finished, a large or shared, and a lost contract |
| `deliveryPremium1` to `deliveryPremium4` | 10, 15, 20, 25 | premium in % per level |
| `deliveryMonthsSmall`, `deliveryMonths` | 1, 2 | months for small / for all other deliveries |
| `deliveryMinLiters`, `deliveryMaxLiters` | 5000, 150000 | amount of a delivery; goods in your own silo from the minimum on count |
| `winterWoodLiters`, `woodPricePer1000` | 8000, 800 | wood delivery from November to April (0 = none); income per 1,000 l used for its premium |
| `winterExtraOffers` | 1 | more delivery offers per farm from December to February |
| `sharedMinFields`, `sharedMaxFields` | 3, 4 | fields of a harvest for several farms |
| `sharedBonusPercent`, `sharedDeliveryPremium` | 10, 15 | together: extra in % when all fields are done; delivery premium in % |

**Normal contracts and general**

| Setting | Default | Meaning |
|---|---|---|
| `leaseConfirm`, `leaseCheckServer` | true | question before leasing / the server refuses when the spawn place is full |
| `shareSmall`, `shareMedium`, `shareLarge` | 0.375, 0.375, 0.25 | size mix of the normal offers |
| `quotaMinOffers`, `quotaSlack` | 6, 1 | mix applies from this many offers; tolerance |
| `nonFieldMediumReward`, `nonFieldLargeReward` | 8000, 20000 | size of contracts without a field by reward |
| `randomReward` | true | random reward on normal field contracts |
| `payScale` | 0.7 | share of the game's reward per ha that field contracts pay |
| `leaseShareSmall`, `leaseShareMedium`, `leaseShareLarge` | 15, 25, 35 | rent of leased gear in % of the pay of that work, by gear size (never less than the rent of the game); 0 = rent of the game |
| `rewardFloor`, `rewardFloorExp` | 2700, 0.8 | minimum reward of a field contract (1 ha), growth with the area; 0 = off |
| `vehicleReward`, `vehicleShare`, `vehicleMinValue` | true, 0.20, 7000 | vehicle reward on/off, share, minimum value |
| `vehicleEven` | true | spread vehicles evenly over the kinds of work |
| `vehicleMinPriceShare`, `vehicleMaxPriceShare` | 1.0, 1.3 | new price of the vehicle as share of the pay |
| `vehicleMaxOffers`, `vehicleFallbackHours`, `rewardChoiceHours` | 2, 24, 48 | offers at the same time, hours until money if the place is full, hours until money if nobody chooses |
| `payFollowsPrices` | true | pay and contract sizes follow the crop prices of the running game |
| `marketReport`, `marketSpread`, `marketPeakMax` | true, 15, 1.25 | market report on, largest change in percent, highest season factor |
| `bookLots`, `lotOffers`, `lotPerFarm`, `lotSecondHa` | true, 3, 1, 15 | lots on, crops per draw, lots per farm and draw, own hectares for a second one |
| `lotHa`, `lotOwnShare`, `lotPriceMin`, `lotPriceMax`, `lotMonthsAfter` | 3, 0.3, 1.10, 1.20, 6 | size of a lot, fixed price compared with the best month, months to sell after the harvest |
| `debug` | false | more log lines |

## Versions

### 0.18.0

**Neu in 1.12.0: Die Leute von nebenan** is the matching release of FS25_Hofwirtschaft, and it needs this version.

- Support for the yearly projects of FS25_Hofwirtschaft: choosing a machine and handing it over. Delivered machines
  arrive washed and fuelled.
- Cards of the projects under "Special" are easier to read: heading and status lines, a portrait of the person, their
  own buttons, one button "show on the map".
- Vehicle contracts: at the end you choose money or the vehicle (100-130 % of the pay, useful to the farm). Without a
  choice the money is paid after 48 game hours.
- Partly checked in the running game: the project cards, portraits, map button and handover. Not yet with two players.

### 0.15.0

- Read-only list of the neighbouring farmers for other mods (`g_currentMission.hofNachbarn()`, server: `{ name, title }`).

### 0.14.1

- "Go there" on a fixed price in "Today" now switches the farm page to its market tab.

### 0.14.0

- Deliveries show goods and extra separately; small ones are folded at the bottom; parts of one order are counted in the title.
- Every offer starts with You get / You do / By / In the end.
- "Finished" moved below "Customers". New page title, corrected directions in all texts.
- Feeds the "Today" list of the farm page (FS25_ServerRules) with contracts that are due, running ones and offers, with jumps
  into the book. With that page there is no own reminder after joining.
- With the farm mailbox (FS25_Hofwirtschaft) new offers, fixed prices and "ready" notices go there instead of popping up.
- Read-only check for other mods: does a load already count for a contract of the book?
### 0.13.2

- The step list shows the same deadline as the notices: canola in September says "until end of September", not October.

### 0.13.1

- Every step names its crop: "Harvest wheat", "Sow canola". The crop to sow is already fixed in the offer.
- The step you are working on says in one sentence what to do, for sowing also which seed to set.
- The deadline for sowing ends with the last month in which this crop can be sown. If you start later, the contract goes on with
  another crop and the farm is told.

### 0.13.0

- New under "Special": customer stories, farm orders, small chances, the village fair and your herds.
- Offers with rented machines show what is left after the rent.
- Running delivery contracts per farm: 3 instead of 2 (a settings file that still has the old default 2 is raised once).
- A contract for a sowing promise shows its conditions and whether they are met; fixed premiums show the amount instead of a percentage.
- The farm goods of FS25_Hofmarke are optional: without that mod other goods are asked for.

### 0.12.0

- Winter: a wood delivery from November to April for every farm, and one more delivery offer from December to February. Every log sold at the customer named in the contract counts.
- Goods lying in your own silos count as deliverable, even if nothing is ripe on your fields.
- Contracts with several steps show the deadline of the running step and of the whole job separately.

### 0.11.2

- The factories of the map stand behind one line in "Offers". It shows who takes which goods, and a button unfolds all of them. Factories with a running job of yours always stay visible.

### 0.11.1

- Work that ends this month is handed to FS25_Hofwirtschaft (1.3.2 or newer), which lists it before you go to sleep. Without that mod nothing changes.
- The reminder after joining names the contract with the next deadline.
- The log shows wage, rent and duration of every settled job.

### 0.11.0

- The market report and the fixed prices (formerly "lots") have moved out of "Offers" into a tab "Market": on the page "Our Farm" of FS25_ServerRules 0.21.0, or as a tab of the contract book without that mod. Every fixed price explains itself: what to do, by when, and what it brings.
- An offer you cannot accept right now says why at the top, right below its title, and stands behind the ones you can accept.
- Large contracts are only offered by customers who know at least one farm well enough.

### 0.10.3

- Pay in the form of a vehicle now counts as contract income for the bank of the Hofwirtschaft mod (no money is booked).

### 0.10.2

- **Season contracts no longer end in March.** The game reports the hour before the change of the month; at that moment the book looked
  at the new month with the old growth and thought winter crops would never get ripe.
- **Work you have started may be finished in the next month** (it used to expire at midnight, also while sleeping). Only sowing has to
  be finished in the same month, the book says so when it starts.
- Factories of the map pay in the last hour of the month, before the bank collects its rates, at the price of that month.
- Picking stones: in November the deadline ends with the month, the game cancels that work in winter.

### 0.10.1

- **Leased gear costs a share of the pay** of that work: 15 % for small, 25 % for medium, 35 % for large gear, never less than before.
  The game asks 260 euro per vehicle whatever its size, so big fields with leased gear paid up to 1.7 times an own field per hour.
  Contracts you have already accepted in the book keep their rent; open offers are drawn again in every savegame. A single
  contract of the game that is running with leased gear during the update pays the new rent, so finish it before.
- **Players on a server saw too much money** for single contracts when crop prices are raised by a mod: the price factor was
  applied twice on their side (1.5 times became 2.25). Only the display was wrong, the server always paid the right amount.
- Short texts in the list no longer end with a comma.

### 0.10.0

- New: the farming year with a market report and lots at a fixed price.
- New: factories of the map. Buildings without an owner process your goods for a fee.
- Pay follows the crop prices of the running game.

### 0.9.1

- Balance between contracts and farming own fields: contracts pay about half of before, by working time. Offers with the old pay
  disappear, accepted contracts keep theirs.

### 0.9.0

- New: the contract book, a menu page of its own. Running chains of 0.4.x become contracts of the book when the savegame is loaded;
  the old file stays in the savegame folder.
- New: deliveries, customers, contracts for several farms, deadlines by month, fixed pay and equipment from the offer on.
- All players and the server need the same version.

### Before

Up to 0.4.2 the mod offered chains and big contracts in the game's own contracts menu. The changes are in the commit history.

## License

MIT – see `LICENSE`.
