# SlipKeeper

Storage slips in a window, for Ashita v4 on FFXI Valhalla. Store or retrieve with the Porter Moogle
one item at a time, move gear between bags, or keep named lists that span several slips.

## Install

Copy the `addons/slipkeeper` folder into your Ashita v4 `addons` folder, then in game:

```
/addon load slipkeeper
/slk
```

## The window

- **Store**: everything you hold that a slip takes, with a **Store** button. Below it, **Cannot be
  stored** lists augmented and Magian trial items, and anything else that is blocked, with the reason.
- **Slips**: each slip with how many of its items are stored. Tick **Stored**, **Not stored** or both
  to list them, and **Slips I do not have** to see what the others take. Has **Get**, **Store**,
  **Fetch slip**, and a button to put your slips away in another bag (not a wardrobe).
  For a slip you do not have, tick **Slips I do not have**, pick it, and **Buy slip** (1000 gil,
  asks for a second click).
- **Lists**: saved per character. Make a list, then add items with **+ list** on the other tabs
  (it adds to the list picked on this tab) or by name. **Get all** and **Store all** work through
  the whole list. **Fetch all** brings the items and their slips to your inventory, and
  **Put away** sends the items to a bag you pick.
- **Move**: move items or slips between any two bags in reach, one at a time or all shown.

**Store** and **Get** first fetch the slip, and for storing the item, from another bag in reach.

## Bags in reach

Inventory, Satchel, Sack, Case and Wardrobes work anywhere. Mog Safe, Mog Safe 2, Storage and Mog
Locker work only in your Mog House. There is no Porter Moogle there, so use **Fetch all** in the
Mog House, then walk to one.

When a button cannot be used, the reason is shown in its place.

## The moogle's menu

Retrieving takes three steps: trade the slip, the server opens a menu, the client replies with the
item picked. The server has no single packet for it. SlipKeeper hides the menu and replies for you,
as Porter does. Buying works the same way: talk, then reply with the slip number. A menu appears if
you trade or talk by hand.

What SlipKeeper says is also written to `config/addons/slipkeeper/slipkeeper.log`, with each menu
the server opens during a job.

## Commands

| Command | Does |
|---|---|
| `/slk` | open or close the window |
| `/slk get <list>` | retrieve a list |
| `/slk store <list>` | store a list |
| `/slk fetch <list>` | bring a list and its slips to your inventory |
| `/slk put <list> <bag>` | move a list from your inventory to a bag |
| `/slk stop` | stop moving, or stop after closing the current menu |

## What you need

- Stand within 6 yalms of a Porter Moogle.
- The slip in your inventory, or in a bag in reach so it can be fetched.
- Free inventory slots for whatever is fetched or retrieved.

## Limits

- One trade holds one slip and up to seven items, so a list takes at least one trade per slip.
- **Augmented and Magian trial gear is never stored.** The server source has no augment check and
  gives items back plain, so storing them would lose the augment. An augmented or worn copy in your
  inventory blocks that item, because the server removes the first copy it finds.
- **Porter's pack is less strict**: it stores augmented items on some slips. Check before using it
  on augmented gear.
- The server does not tell the client that a slip changed until you zone. SlipKeeper remembers what
  it did since you zoned in. Reloading the addon loses that; zone once to be accurate again.
- SlipKeeper never repeats a trade. If the moogle does not answer, it stops.
- The slip contents table comes from the DSP server source. Valhalla may differ for some items.
- Valhalla's rules prohibit automated actions and modified packets. This addon sends talk, trade and
  menu packets, and moves items with packets, for you; using it is your own risk.

## Credits

The Porter Moogle packet sequence follows **Porter** by Thorny, under the MIT license
(see `addons/slipkeeper/LICENSE-Porter`). Do not run Porter's pack or unpack while SlipKeeper is working.

## License

GPL v3. The Porter-derived parts keep Porter's MIT notice (`addons/slipkeeper/LICENSE-Porter`).

## Tests

`python addons/slipkeeper/tests/run.py` (needs `lupa`). It runs against a fake game, not the real one.
