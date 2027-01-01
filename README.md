# Zegion

Roblox automation scripts, one per game, served by a loader. Paste this and nothing else:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/odessan/Zegion/main/loader.lua?t=" .. tick()))()
```

The `?t=` makes each paste a fresh fetch, so a game added minutes ago works at once instead of
reading "not supported" from GitHub's 5-minute cache or the executor's own.

The loader reads `game.PlaceId`, fetches that game's script and runs it. In a game with
no script it says so and stops.

## How it fits together

```
loader.lua      PlaceId -> games/<file>.lua, fetch, run
panel.lua       the window every script builds its UI in (WindUI, topbar, shade, keys)
games/*.lua     one self-contained script per game
```

Three files deep, on purpose. A game script fetches `panel.lua` itself rather than
relying on the loader to have installed it, so **any script here also pastes and runs on
its own** — handy when you're iterating on one and don't want the loader's cache in the
way.

## Using the panel

| Key            | What                                                        |
| -------------- | ----------------------------------------------------------- |
| `RightControl` | minimise / expand — the body rolls up to a bare Zegion pill |
| `RightAlt`     | hide the window outright, for a screenshot                  |

Loops keep running under either. The red topbar button unloads the script; re-paste to
bring it back. Every script also owns a `getgenv().<name>Stop()`, and re-running one
calls the previous copy's stop first, so you never stack two panels or two loops.

Diagnostics go to the F9 console — `warn` for problems, `[name]` prefixed prints for
progress. When a script "does nothing", the answer is in there.

## Supported games

Names drift on Roblox; trust the id. The panel shows the live name on its topbar.

| Game                                | PlaceId           | Script                                 |
| ----------------------------------- | ----------------- | -------------------------------------- |
| +1 Cut Grass Adventure              | `90086669327265`  | `cut_grass_adventure.lua`              |
| +1 Jetpack for Brainrots            | `80234914611737`  | `jetpack_for_brainrots.lua`            |
| +1 Poop for Brainrots               | `87810710637189`  | `poop_for_brainrots.lua`               |
| +1 Skate for Brainrots              | `115852335239914` | `skate_for_brainrots.lua`              |
| +1 Wings for Brainrots              | `84332574190497`  | `wings_for_brainrots.lua`              |
| Arrow a Dragon                      | `103805722276790` | `arrow_a_dragon.lua`                   |
| Assassins for Animals               | `90148168792537`  | `assassins_for_animals.lua`            |
| Backflip for Eggs                   | `88611017452341`  | `backflip_for_eggs.lua`                |
| Be Flash For Brainrots!             | `136066387156306` | `flash_for_brainrots.lua`              |
| Become a Brainrot                   | `99255447043899`  | `become_a_brainrot.lua`                |
| Bite for Items                      | `124731807130219` | `bite_for_items.lua`                   |
| Bomb for Animals                    | `71238998467828`  | `bomb_for_animals.lua`                 |
| Brainblast for Brainrot             | `102990893659741` | `brainblast_for_brainrot.lua`          |
| Break Tape For Brainrots            | `104339804279870` | `break_tape_for_brainrots.lua`         |
| Break and Steal Eggs                | `114326934417838` | `break_and_steal_eggs.lua`             |
| Build a Bridge for Brainrots        | `88207898227053`  | `build_bridge_for_brainrots.lua`       |
| Build an AI                         | `125668991074299` | `build_an_ai.lua`                      |
| Build to Kill Zombie                | `105011592530400` | `build_to_kill_zombie.lua`             |
| Cast a Magnet                       | `103265940798818` | `cast_a_magnet.lua`                    |
| Cast a Net for Sea Animals          | `114009598009632` | `cast_a_net.lua`                       |
| Cast for Fish                       | `131424283721618` | `cast_for_fish.lua`                    |
| Cast for Sea Monster                | `92217196997060`  | `cast_for_sea_monster.lua`             |
| Chicken Farm                        | `137233438285284` | `chicken_farm.lua`                     |
| Cup Shuffle Zoo                     | `79226825467411`  | `cup_shuffle_zoo.lua`                  |
| Cut a Rock                          | `113742027864370` | `cut_a_rock.lua`                       |
| Build a Pyramid                     | `123720558354386` | `build_a_pyramid.lua`                  |
| Destroy a Vault                     | `91034536684382`  | `destroy_a_vault.lua`                  |
| Dig Into Secrets                    | `119409763193569` | `dig_into_secrets.lua`                 |
| Drop An Egg To The Core             | `126736795799098` | `drop_an_egg.lua`                      |
| Dream Car Collection                | `76841016201110`  | `dream_car_collection.lua`             |
| Don't Steal a Bobo                  | `120135584963579` | `dont_steal_a_bobo.lua`                |
| Don't Steal My Egg                  | `135675416428111` | `dont_steal_my_egg.lua`                |
| Fake an Egg                         | `97289366402005`  | `fake_an_egg.lua`                      |
| Ghost Catcher                       | `70577084454790`  | `ghost_catcher.lua`                    |
| Drill for Eggs                      | `120656419209274` | `drill_for_eggs.lua`                   |
| Killstreak                          | `108448382032231` | `killstreak.lua`                       |
| Warrior Evolution                   | `96124247562170`  | `warrior_evolution.lua`                |
| Hike for Eggs                       | `110432290690507` | `hike_for_eggs.lua`                    |
| Rescue a Fish                       | `126826719421373` | `rescue_a_fish.lua`                    |
| Give Food for Animals               | `120219252362013` | `give_food_for_animals.lua`            |
| Drill Block for Dumpling Squishy    | `86943068337855`  | `drill_block_for_dumpling_squishy.lua` |
| Drill Ores                          | `122572082932179` | `drill_ores.lua`                       |
| Drop a Fruit                        | `82132121666307`  | `drop_a_fruit.lua`                     |
| Clone to Steal Eggs                 | `76943966208523`  | `clone_for_eggs.lua`                   |
| +1 Strength for Eggs                | `98610101874791`  | `strength_for_eggs.lua`                |
| Fake a Brainrot                     | `110627433764494` | `fake_a_brainrot.lua`                  |
| Fall For Brainrots!                 | `86368783421928`  | `fall_for_brainrots.lua`               |
| Fish an Anime!                      | `74729868188364`  | `fish_for_anime_rng.lua`               |
| Fish for Sea Animals                | `90296841634441`  | `fish_for_sea_animals.lua`             |
| Fish for Secret Animals             | `107192230357786` | `fish_for_secret_animals.lua`          |
| Golf for Animals                    | `83797409483112`  | `golf_for_animals.lua`                 |
| Knife for Animals                   | `103535523451445` | `knife_for_animals.lua`                |
| Grow Wings                          | `135213262003668` | `grow_wings.lua`                       |
| Jujutsu Farm                        | `117316454635032` | `jujutsu_farm.lua`                     |
| Jump for Animals                    | `72019867952763`  | `jump_for_animals.lua`                 |
| Jump for Cases                      | `93545804988403`  | `jump_for_cases.lua`                   |
| Jump for SCP                        | `123724279728430` | `jump_for_scp.lua`                     |
| Jump To Steal Soccer Players        | `133294838637122` | `jump_for_soccer_players.lua`          |
| Juragan Kosan                       | `100047252348429` | `juragan_kosan.lua`                    |
| Mount Soreya                        | `118517641508250` | `mount_soreya.lua`                     |
| My Anime Mine                       | `79389059854988`  | `my_anime_mine.lua`                    |
| My Dancing Animals!                 | `102602309625870` | `dancing_animals.lua`                  |
| My Seafood Stand!                   | `72896199592423`  | `my_seafood_stand.lua`                 |
| Phonk Chess                         | `98440368952605`  | `phonk_chess.lua`                      |
| Power Blast Lucky Block             | `119822977170203` | `power_blast_lucky_block.lua`          |
| Pull a Dino                         | `127366577128237` | `pull_a_dino.lua`                      |
| Pull a Lucky Block                  | `80861715191104`  | `pull_a_lucky_block.lua`               |
| Pull a Lucky Fish                   | `112781315318195` | `pull_a_lucky_fish.lua`                |
| Pull a Seed                         | `102393510184784` | `pull_a_seed.lua`                      |
| Roll an Anime Cards                 | `94235612133021`  | `roll_an_anime_cards.lua`              |
| Roll for Pets to Fight              | `137395343406581` | `roll_for_pets_to_fight.lua`           |
| Rope an Animal                      | `140067658687251` | `rope_an_animal.lua`                   |
| Run For Brainrots!                  | `94702395375549`  | `run_for_brainrots.lua`                |
| Run For Soccer Players              | `140417239274110` | `run_for_soccer_players.lua`           |
| Save Animals! (was Steal an Animal) | `123822115505881` | `steal_an_animal.lua`                  |
| Steal a Brainrot Base               | `103050497819513` | `steal_a_brainrot_base.lua`            |
| Steal a Chicken Egg                 | `76503495566299`  | `steal_a_chicken_egg.lua`              |
| Steal a Fish Egg                    | `99183404085821`  | `steal_a_fish_egg.lua`                 |
| Steal a Seed                        | `122216176958450` | `steal_a_seed.lua`                     |
| Steal A Verity!                     | `107164765081465` | `steal_a_verity.lua`                   |
| Sniper Arena                        | `119259569670784` | `sniper_arena.lua`                     |
| Snipe for Animals                   | `134649509355224` | `snipe_for_animals.lua`                |
| Snipe for Fish                      | `96465089454093`  | `snipe_for_fish.lua`                   |
| Slash per Click                     | `101558013317432` | `slash_per_click.lua`                  |
| Assassins Leveling                  | `120731410233153` | `assassins_leveling.lua`               |
| Snow Shoveling Adventure            | `101893542756730` | `snow_shoveling_adventure.lua`         |
| Spear and Hatch                     | `110001648522881` | `spear_and_hatch.lua`                  |
| Spear and Hatch, Realm 2            | `79212156924855`  | `spear_and_hatch.lua`                  |
| Sword Loot                          | `93239606899307`  | `sword_loot.lua`                       |
| Sword to Loot                       | `106053668011557` | `sword_to_loot.lua`                    |
| Swordwave Legend                    | `113220849219354` | `swordwave_legend.lua`                 |
| Split Sea for Animals               | `88047783411976`  | `split_sea_for_animals.lua`            |
| Blue Lock Farm                      | `132767904294856` | `blue_lock_farm.lua`                   |
| Loot to Forge                       | `118805555015549` | `loot_to_forge.lua`                    |
| Lift Rock for Treasure              | `102555956950143` | `lift_rock_for_treasure.lua`           |
| Tap Buttons                         | `77404766588393`  | `tap_buttons.lua`                      |
| Tap Simulator                       | `72858262610964`  | `tap_simulator.lua`                    |
| RoChess                             | `130878180532794` | `rochess.lua`                          |
| Root for Animals                    | `108126178486037` | `root_for_animals.lua`                 |
| Throw a Case for Dumplings          | `107503891174296` | `throw_a_case_for_dumplings.lua`       |
| Throw a Seed                        | `129081220403721` | `throw_a_seed.lua`                     |
| Throw Brain for Zombies             | `75854363819554`  | `throw_brain_for_zombies.lua`          |
| Throw Egg to Space                  | `128516664027669` | `throw_egg_to_space.lua`               |
| Throw Food for Big Dragons          | `98530552628966`  | `throw_food_for_big_dragons.lua`       |
| Throw Powers for Superheroes        | `98454842475541`  | `throw_powers_for_superheroes.lua`     |
| Wake up the Animal                  | `122281262593872` | `wake_up_the_animal.lua`               |
| Wish for Anime                      | `106516810880035` | `wish_for_anime.lua`                   |
| Build an Ant Empire                 | `78490532994307`  | `build_an_ant_empire.lua`              |
| Anime Dice                          | `113290951185459` | `anime_dice.lua`                       |
| Anime Farm                          | `81833593897486`  | `anime_farm.lua`                       |
| +1 TNT Mining                       | `101304595834078` | `plus_one_tnt_mining.lua`              |
| Ride a Pet                          | `124216119978534` | `ride_a_pet.lua`                       |
| Roll a Fisherman                    | `90920025162454`  | `roll_a_fisherman.lua`                 |
| Chop a Tree                         | `110730550789828` | `chop_a_tree.lua`                      |
| Steal a Mysterious Egg (World 2)    | `117032685902228` | `steal_a_mysterious_egg.lua`           |
| Deep Fishing                        | `132239307080610` | `deep_fishing.lua`                     |
| Deep Ice Fishing                    | `83591035318004`  | `deep_ice_fishing.lua`                 |
| Sell Lemons (World 1)               | `79268393072444`  | `sell_lemons.lua`                      |
| Sell Lemons (World 2)               | `75881787709393`  | `sell_lemons_w2.lua`                   |
| Strength to Grow Arms               | `86259628805375`  | `strength_to_grow_arms.lua`            |
| Surf for Lucky Blocks               | `98916904742148`  | `surf_for_brainrots.lua`               |
| Swing Obby for Brainrots!           | `114640202062357` | `swing_obby_for_brainrots.lua`         |
| TBOD^2                              | `139063887391814` | `one_dropper_tycoon.lua`               |
| Tornado for Brainrots               | `72833051149233`  | `tornado_for_brainrots.lua`            |
| Turret Defense                      | `100641654440407` | `turret_defense.lua`                   |
| Violence District                   | `93978595733734`  | `violence_district.lua`                |

`GAMES` in `loader.lua` is the source of truth. Only ids that were actually confirmed
are in it — a wrong id is worse than a missing one, because the loader would quietly run
another game's script instead of saying "not supported".

## Adding a game

Run the loader in the new game first. It prints the exact line to add and puts the
PlaceId on your clipboard, so the round trip is paste → copy the warning → add the line:

```lua
["<PlaceId>"] = "your_script.lua",
```

Then write `games/your_script.lua`. The quickest way in is to copy the closest existing
script — they're all the same skeleton — and replace the middle:

```
header      what each control does, in the words of someone using it
config      every tunable as a named local, with why you'd change it
world       finding things, moving around
<feature>   the actual loops
shell       panel.lua -> Window -> tabs, cards, toggles
close       one shutdown(), hung off Window:OnDestroy and getgenv().<name>Stop
```

Two habits that decide whether a script survives a game update:

- **Find things by shape, not by path.** Walk services by `ClassName`, pattern-match
  remote names, filter on an attribute — a hardcoded path is a bet that the game never
  moves anything. Hardcode only when you've checked there's no stable shape, and say so
  in a comment.
- **Never trust a return value for "did it work".** Wait for the world to change instead:
  the item left the folder, a Tool appeared on your character, the prompt went dark.

`CLAUDE.md` has the long version — the full skeleton, the recurring gameplay idioms, the
remote-path shapes worth recognising, and the streaming pitfalls. It's local-only and not
served by the loader.

## Finding the remotes

Two tools live outside this repo — you paste them by hand when you want them, and nothing
fetches them, so they're deliberately not served:

- **`spy.lua`** — hooks `__namecall` and logs the game's own remote traffic. Play one loop
  of whatever you want to automate by hand and read F9; `[spy →]` gives you the exact
  remote path, method and arguments. Almost every script here started as a spy log.
- **`dump.lua`** / **`dump_v2.lua`** — one pass over the whole DataModel into
  `dump/<PlaceId>/`: the place file, every script, and a `manifest.txt` you can grep for
  `ProximityPrompt`, a zone name, an attribute, whatever — path and CFrame included,
  without ever opening Dex. `dump_v2` adds a focus pattern for when a full dump is
  minutes you don't want to spend.

## Notes

Executor only. The UI is [WindUI](https://github.com/Footagesus/WindUI), pulled in with
`HttpGet`, which Studio blocks — and a launch is four requests to
raw.githubusercontent (the library plus three icon packs), so a failure there is usually
a rate limit, not a broken script. `panel.lua` retries five times and says which of the
two failed, fetch or compile.

`raw.githubusercontent` caches for about five minutes. A pushed edit that "didn't take"
is that, not your script — flip `NOCACHE` in `loader.lua` while you're iterating.
