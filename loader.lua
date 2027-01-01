--[[ Zegion -- one paste for every game in this repo

     loadstring(game:HttpGet("https://raw.githubusercontent.com/odessan/Zegion/main/loader.lua?t=" .. tick()))()

     The ?t= makes every paste a fresh fetch: without it a game added minutes ago can still
     say "not supported" (GitHub's 5 min cache, or the executor's own HttpGet cache).

     Paste this and nothing else. It looks up game.PlaceId, fetches that game's script
     and runs it. In a game with no script it says so and stops.

     Adding a game: one line in GAMES. When the loader tells you a game is unsupported
     it prints the exact line to add and puts the PlaceId on your clipboard, so the
     round trip is paste -> copy the warning -> add the line.

     Re-running is safe: every script here owns a getgenv().<name>Stop() that the next
     run calls before building a second panel. ]]

-- config ---------------------------------------------------------------------
-- Raw file host + the games folder, trailing slash included. Nothing else in this file
-- is host-specific, so moving the repo is a one-line change. This loader lives one
-- level up, at .../main/loader.lua -- that's the URL you paste.
local BASE = "https://raw.githubusercontent.com/odessan/Zegion/main/games/"

-- On: the game script is fetched with ?t=, like the paste line. Off served a stale copy
-- for 10+ minutes after a push (raw.githubusercontent's 5 min cache, or the executor's
-- own HttpGet cache keyed by URL): the panel came up without the toggles just pushed.
local NOCACHE = true

-- PlaceId -> file. Only ids I could actually confirm are in here: a wrong id is worse
-- than a missing one, because the loader would quietly run the wrong game's script
-- instead of saying "not supported".
-- Comment is the game's CURRENT name on Roblox, which drifts -- 123822115505881 shipped
-- as "Steal an Animal" and is "Save Animals!" now. Trust the id, not the name.
local GAMES = {
	["84332574190497"] = "wings_for_brainrots.lua", -- +1 Wings for Brainrots
	["80234914611737"] = "jetpack_for_brainrots.lua", -- +1 Jetpack for Brainrots
	["123822115505881"] = "steal_an_animal.lua", -- Save Animals! (was Steal an Animal)
	["87810710637189"] = "poop_for_brainrots.lua", -- +1 Poop for Brainrots
	["115852335239914"] = "skate_for_brainrots.lua", -- +1 Skate for Brainrots
	["98916904742148"] = "surf_for_brainrots.lua", -- Surf for Lucky Blocks
	["139063887391814"] = "one_dropper_tycoon.lua", -- TBOD^2
	["104339804279870"] = "break_tape_for_brainrots.lua", -- Break Tape For Brainrots
	["137233438285284"] = "chicken_farm.lua", -- Chicken Farm
	["90086669327265"] = "cut_grass_adventure.lua", -- +1 Cut Grass Adventure
	["102602309625870"] = "dancing_animals.lua", -- My Dancing Animals!
	["86368783421928"] = "fall_for_brainrots.lua", -- Fall For Brainrots!
	["136066387156306"] = "flash_for_brainrots.lua", -- Be Flash For Brainrots!
	["72896199592423"] = "my_seafood_stand.lua", -- My Seafood Stand!
	["94702395375549"] = "run_for_brainrots.lua", -- Run For Brainrots!
	["119822977170203"] = "power_blast_lucky_block.lua", -- Power Blast Lucky Block
	["114640202062357"] = "swing_obby_for_brainrots.lua", -- Swing Obby for Brainrots!
	["88207898227053"] = "build_bridge_for_brainrots.lua", -- Build a Bridge for Brainrots
	["102990893659741"] = "brainblast_for_brainrot.lua", -- Brainblast for Brainrot
	["133294838637122"] = "jump_for_soccer_players.lua", -- Jump To Steal Soccer Players
	["140417239274110"] = "run_for_soccer_players.lua", -- Run For Soccer Players
	["74729868188364"] = "fish_for_anime_rng.lua", -- Fish an Anime RNG!
	["99255447043899"] = "become_a_brainrot.lua", -- Become a Brainrot
	["110627433764494"] = "fake_a_brainrot.lua", -- Fake a Brainrot
	["123724279728430"] = "jump_for_scp.lua", -- Jump for SCP
	["119409763193569"] = "dig_into_secrets.lua", -- Dig Into Secrets
	["72833051149233"] = "tornado_for_brainrots.lua", -- Tornado for Brainrots
	["86259628805375"] = "strength_to_grow_arms.lua", -- Strength to Grow Arms
	["93978595733734"] = "violence_district.lua", -- Violence District
	["80861715191104"] = "pull_a_lucky_block.lua", -- Pull a Lucky Block
	["103050497819513"] = "steal_a_brainrot_base.lua", -- Steal a Brainrot Base
	["86943068337855"] = "drill_block_for_dumpling_squishy.lua", -- Drill Block for Dumpling Squishy
	["122572082932179"] = "drill_ores.lua", -- Drill Ores
	["112781315318195"] = "pull_a_lucky_fish.lua", -- Pull a Lucky Fish
	["120135584963579"] = "dont_steal_a_bobo.lua", -- Don't Steal a Bobo
	["76503495566299"] = "steal_a_chicken_egg.lua", -- Steal a Chicken Egg
	["99183404085821"] = "steal_a_fish_egg.lua", -- Steal a Fish Egg
	["122216176958450"] = "steal_a_seed.lua", -- Steal a Seed
	["119259569670784"] = "sniper_arena.lua", -- Sniper Arena
	["113290951185459"] = "anime_dice.lua", -- Anime Dice
	["101304595834078"] = "plus_one_tnt_mining.lua", -- +1 TNT Mining
	["124216119978534"] = "ride_a_pet.lua", -- Ride a Pet
	["110730550789828"] = "chop_a_tree.lua", -- Chop a Tree
	["117032685902228"] = "steal_a_mysterious_egg.lua", -- Steal a Mysterious Egg (World 2)
	["132239307080610"] = "deep_fishing.lua", -- Deep Fishing
	["79268393072444"] = "sell_lemons.lua", -- Sell Lemons (World 1)
	["75881787709393"] = "sell_lemons_w2.lua", -- Sell Lemons (World 2)
	["105011592530400"] = "build_to_kill_zombie.lua", -- Build to Kill Zombie
	["88047783411976"] = "split_sea_for_animals.lua", -- Split Sea for Animals
	["88611017452341"] = "backflip_for_eggs.lua", -- Backflip for Eggs
	["132767904294856"] = "blue_lock_farm.lua", -- Blue Lock Farm
	["118805555015549"] = "loot_to_forge.lua", -- Loot to Forge
	["78490532994307"] = "build_an_ant_empire.lua", -- Build an Ant Empire
	["90920025162454"] = "roll_a_fisherman.lua", -- Roll a Fisherman
	["100641654440407"] = "turret_defense.lua", -- Turret Defense (working title -- the dump doesn't carry the game's name)
	["79226825467411"] = "cup_shuffle_zoo.lua", -- Cup Shuffle Zoo (working title -- the dump doesn't carry the game's name)
	["123720558354386"] = "build_a_pyramid.lua", -- Build a Pyramid (working title -- the dump doesn't carry the game's name)
	["102555956950143"] = "lift_rock_for_treasure.lua", -- Lift Rock for Treasure
	["77404766588393"] = "tap_buttons.lua", -- Tap Buttons
	["76841016201110"] = "dream_car_collection.lua", -- Dream Car Collection
	["114326934417838"] = "break_and_steal_eggs.lua", -- Break and Steal Eggs
	["76943966208523"] = "clone_for_eggs.lua", -- Clone to Steal Eggs
	["98610101874791"] = "strength_for_eggs.lua", -- +1 Strength for Eggs
	["91034536684382"] = "destroy_a_vault.lua", -- Destroy a Vault (also called Build a Vault)
	["107164765081465"] = "steal_a_verity.lua", -- Steal A Verity!
	["140067658687251"] = "rope_an_animal.lua", -- Rope an Animal
	["79389059854988"] = "my_anime_mine.lua", -- My Anime Mine
	["124731807130219"] = "bite_for_items.lua", -- Bite for Items
	["101558013317432"] = "slash_per_click.lua", -- Slash per Click
	["120731410233153"] = "assassins_leveling.lua", -- Assassins Leveling
	["82132121666307"] = "drop_a_fruit.lua", -- Drop a Fruit
	["101893542756730"] = "snow_shoveling_adventure.lua", -- Snow Shoveling Adventure
	["93239606899307"] = "sword_loot.lua", -- Sword Loot
	["106053668011557"] = "sword_to_loot.lua", -- Sword to Loot
	["113220849219354"] = "swordwave_legend.lua", -- Swordwave Legend
	["135675416428111"] = "dont_steal_my_egg.lua", -- Don't Steal My Egg
	["70577084454790"] = "ghost_catcher.lua", -- Ghost Catcher
	["120656419209274"] = "drill_for_eggs.lua", -- Drill for Eggs
	["108448382032231"] = "killstreak.lua", -- Killstreak
	["96124247562170"] = "warrior_evolution.lua", -- Warrior Evolution
	["110432290690507"] = "hike_for_eggs.lua", -- Hike for Eggs
	["126826719421373"] = "rescue_a_fish.lua", -- Rescue a Fish
	["120219252362013"] = "give_food_for_animals.lua", -- Give Food for Animals
	["72858262610964"] = "tap_simulator.lua", -- Tap Simulator
	["113742027864370"] = "cut_a_rock.lua", -- Cut a Rock
	["97289366402005"] = "fake_an_egg.lua", -- Fake an Egg
	["137395343406581"] = "roll_for_pets_to_fight.lua", -- Roll for Pets to Fight
	["81833593897486"] = "anime_farm.lua", -- Anime Farm
	["127366577128237"] = "pull_a_dino.lua", -- Pull a Dino
	["102393510184784"] = "pull_a_seed.lua", -- Pull a Seed
	["107192230357786"] = "fish_for_secret_animals.lua", -- Fish for Secret Animals
	["93545804988403"] = "jump_for_cases.lua", -- Jump for Cases
	["131424283721618"] = "cast_for_fish.lua", -- Cast for Fish
	["92217196997060"] = "cast_for_sea_monster.lua", -- Cast for Sea Monster
	["118517641508250"] = "mount_soreya.lua", -- Mount Soreya
	["129081220403721"] = "throw_a_seed.lua", -- Throw a Seed
	["90296841634441"] = "fish_for_sea_animals.lua", -- Fish for Sea Animals
	["106516810880035"] = "wish_for_anime.lua", -- Wish for Anime
	["75854363819554"] = "throw_brain_for_zombies.lua", -- Throw Brain for Zombies
	["122281262593872"] = "wake_up_the_animal.lua", -- Wake up the Animal
	["108126178486037"] = "root_for_animals.lua", -- Root for Animals
	["128516664027669"] = "throw_egg_to_space.lua", -- Throw Egg to Space
	["134649509355224"] = "snipe_for_animals.lua", -- Snipe for Animals
	["96465089454093"] = "snipe_for_fish.lua", -- Snipe for Fish
	["135213262003668"] = "grow_wings.lua", -- Grow Wings
	["83797409483112"] = "golf_for_animals.lua", -- Golf for Animals
	["103535523451445"] = "knife_for_animals.lua", -- Knife for Animals
	["72019867952763"] = "jump_for_animals.lua", -- Jump for Animals
	["98530552628966"] = "throw_food_for_big_dragons.lua", -- Throw Food for Big Dragons
	["98454842475541"] = "throw_powers_for_superheroes.lua", -- Throw Powers for Superheroes
	["71238998467828"] = "bomb_for_animals.lua", -- Bomb for Animals
	["90148168792537"] = "assassins_for_animals.lua", -- Assassins for Animals
	["114009598009632"] = "cast_a_net.lua", -- Cast a Net for Sea Animals
	["107503891174296"] = "throw_a_case_for_dumplings.lua", -- Throw a Case for Dumplings
	["125668991074299"] = "build_an_ai.lua", -- Build an AI
	["130878180532794"] = "rochess.lua", -- RoChess
	["126736795799098"] = "drop_an_egg.lua", -- Drop An Egg To The Core
	["100047252348429"] = "juragan_kosan.lua", -- Juragan Kosan
	["103805722276790"] = "arrow_a_dragon.lua", -- Arrow a Dragon
	["83591035318004"] = "deep_ice_fishing.lua", -- Deep Ice Fishing
	["110001648522881"] = "spear_and_hatch.lua", -- Spear and Hatch
	["79212156924855"] = "spear_and_hatch.lua", -- Spear and Hatch, Realm 2
	["98440368952605"] = "phonk_chess.lua", -- Phonk Chess
	["94235612133021"] = "roll_an_anime_cards.lua", -- Roll an Anime Cards

	-- dump / dump_v2 aren't here, and aren't in the repo at all: they're local tools you
	-- paste in when you want them, not things that should fire the moment you join.
}

-- loader ---------------------------------------------------------------------
if not game:IsLoaded() then
	game.Loaded:Wait() -- PlaceId is set before this, but HttpGet during join is flaky
end

-- The built-in toast, not WindUI: pulling a 1.3MB UI library down just to say "no
-- script for this game" is the one case where the panel isn't worth its own download.
local function notify(title, text)
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", {
			Title = title,
			Text = text,
			Duration = 6,
		})
	end)
end

local id = tostring(game.PlaceId)
local file = GAMES[id]

if not file then
	notify("Not supported", "No script for PlaceId " .. id)
	-- The console gets the line to paste rather than just the id, so adding a game is
	-- copy-paste and not retyping. Clipboard too, when the executor has it.
	warn(("[zegion] %s is not supported. Add to GAMES:\n\t[\"%s\"] = \"your_script.lua\","):format(id, id))
	if setclipboard then
		pcall(setclipboard, id)
	end
	return
end

-- Both failures are worth telling apart on screen: a fetch that failed is the host or
-- the filename, a compile that failed is the script itself.
local url = BASE .. file .. (NOCACHE and ("?t=" .. tick()) or "")
local ok, source = pcall(game.HttpGet, game, url)
if not ok then
	notify("Zegion failed", "Couldn't fetch " .. file)
	warn("[zegion] HttpGet", url, source)
	return
end

local fn, err = loadstring(source)
if not fn then
	notify("Zegion failed", file .. " didn't compile")
	warn("[zegion] loadstring", err)
	return
end

notify("Zegion", file)
fn()
