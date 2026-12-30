--[[ Pull a Seed -- plants, waters, pulls, keeps the best and sells the rest (102393510184784)

     PLANT    : fills every free hole with the seed you pick; Auto weighs price, garden income and grow time
     PULL     : pulls each plant once it has grown long enough, without the tap game or the cutscene
     WATER    : holds your Water Bucket between your plants (5x to 25x growth). Takes over your character.
     GARDEN   : equip best keeps your top earners planted; SELL clears the leftovers of the ticked rarities
     UPGRADE  : seed holes, garden spots, Water Bucket. Cash only, the cheapest ticked one first.
     EGGS     : buys, plants and hatches the egg you pick, then equips your best pets
     SKY      : takes and claims Zeph's quests while the balloon is here (5 of every 15 minutes)
     USE      : drinks your potions, feeds your mutation fruits

     Nothing but WATER moves you: every other action is a remote that works from anywhere.

     How it works (probed through zbridge, 2026-12-30, v142). One RemoteFunction, PlantASeedNet.Act:
       "BuySeed" key n / "Plant" hole seedRef / "Harvest" hole / "PullSeen"
         ready 15 grown seconds after planting (server-checked). Harvest needs no PullStart. The server then
         refuses the next pull ("One harvest at a time") for the length of the cutscene, 1.6 to 5s, unless
         PullSeen says it was watched: 0.1 to 0.3s.
       "Choose" uid "sell"      sells one plant by id; a Rare or better leaves a free Gen+1 seed
       the game locks (Fav) every Rare or better by itself, hence the "Sell locked plants too" switch
       "EquipBest" "apply"      without "apply" it only previews; ok = false when nothing would change
       "GrowPen" "Seeds"|"Keep", "UpgradeBucket"
       "BuyEgg" id / "PlantEgg" hole id / "Hatch" hole, "EquipBestPets"
       "SkyTalk" -> offers, "SkyTake" key, "SkyClaim"; "ClaimDaily", "SeasonClaim", "RedeemCode" text
       "PotionDrink" potion seconds, "FeedFruit" hole key
       watering has no call: hold the bucket within 12 studs and the server credits the nearest plants
     Income = value * rarity.Income / 3600 a second, so a garden spot repays a plant within minutes, and many
     quick pulls beat one long grow (simulated: Clay at 15s earns about 4x Clay at 1h).
     PROBED AND DEAD: pulling before 15s, planting in a locked hole.
     NOT WIRED: Robux (passes, boosts, Keep + Seed), New Year's Rocket, lawn events, sand worm, beanstalk,
       sky run, minigames, group reward. Lucky and Bedrock seeds you own are left for you to plant.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().pullSeedStop() ]]

-- config ---------------------------------------------------------------------
local TICK = 0.2 -- seconds between garden passes
local PULL_GAP = 0.15 -- between two pulls; raise if the log says "One harvest at a time"
local CYCLE = 0.45 -- seconds one pull + replant takes us at best; Auto grows longer when plants outrun it
local CALL_GAP = 0.12 -- between other calls in a row (planting, selling)
local READY_MARGIN = 0.5 -- grown seconds past the target; raise if the log says "Not ready yet"
local PASS_GAP = 4-- between sell / upgrade / potion passes
local SKY_GAP = 8 -- between looks at Zeph's quest while they are here
local CLAIM_GAP = 300 -- between daily / Bloom Pass claims
local REFUSED_WAIT = 30 -- leave a refused purchase or claim alone for this long
local CALL_TIMEOUT = 6 -- a call with no answer by now counts as refused
local PAYBACK = 1800 -- Auto seed: an income gain is worth this many seconds of itself; raise for pricier seeds
local SPEND_SHARE = 0.05 -- Auto seed: one seed may cost at most this share of your cash
local GROW_STEPS = { 15, 30, 60, 120, 300, 600, 1800 } -- grow times Auto chooses from, in grown seconds
local WATER_REACH = 10.5 -- studs to a plant that count as watered; the first bucket reaches 12
local FAR = 40 -- further than this from the watering spot: jump there like the game's GARDEN button does

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().pullSeedStop then
	getgenv().pullSeedStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local Kit = game:GetService("ReplicatedStorage"):WaitForChild("PlantASeed", 10)
local Client = player:WaitForChild("PlayerScripts"):WaitForChild("PlantASeedClient", 10)
if not (Kit and Client) then
	warn("[seed] this is not Pull a Seed, or it has not loaded yet")
	return
end
local Config = require(Kit.Config)
local Formula = require(Kit.Formula)
local Layout = require(Kit.Layout)
local EggKinds = require(Kit.EggKinds)
local PetKinds = require(Kit.PetKinds)
local Plants = require(Kit.Plants)
local Fruits = require(Kit.Fruits)
local SkyPlan = require(Kit.SkyPlan)
local State = require(Client.State)
local Act = require(Kit.Net).Get("Act")

local running = true
local conns = {}
local on = {} -- toggle idx -> state
local sellRarity = {} -- rarity name -> true
local seedPick = 0 -- tier, 0 = Auto
local growPick = 0 -- grown seconds, 0 = Auto, math.huge = max luck
local eggPick = "Sprout"
local eggMinutes = 10
local stats = { pulls = 0, sold = 0, earned = 0, best = 0 }
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function jitter(s, f)
	return s * (1 + (math.random() * 2 - 1) * (f or 0.25))
end

local function fmt(n)
	local units = { "", "K", "M", "B", "T", "Qd", "Qn", "Sx", "Sp", "Oc", "No" }
	local i = 1
	while n >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return (i == 1 and "%.0f%s" or "%.2f%s"):format(n, units[i])
end
assert(fmt(999) == "999" and fmt(2600000) == "2.60M")

-- An Obsidian multi dropdown hands back a map, a saved config may hand back a list.
local function ticked(picked, set)
	table.clear(set)
	for k, v in picked do
		if v == true then
			set[k] = true
		elseif type(v) == "string" then
			set[v] = true
		end
	end
	return set
end
assert(ticked({ Rare = true, Epic = false }, {}).Rare and ticked({ "Epic" }, {}).Epic)

-- InvokeServer with a deadline: a call the server never answers must not park a loop.
local function act(...)
	local args, reply = table.pack(...), nil
	task.spawn(function()
		reply = table.pack(pcall(Act.InvokeServer, Act, table.unpack(args, 1, args.n)))
	end)
	local t0 = os.clock()
	while not reply and os.clock() - t0 < CALL_TIMEOUT do
		task.wait()
	end
	if reply and reply[1] and type(reply[2]) == "table" then
		return reply[2]
	end
	return { ok = false, msg = reply and tostring(reply[2]) or "no answer" }
end

local said = {} -- one line per distinct refusal, then once a minute
local function refused(what, msg)
	local key = what .. tostring(msg)
	if os.clock() - (said[key] or -60) >= 60 then
		said[key] = os.clock()
		warn(("[seed] %s refused: %s"):format(what, tostring(msg)))
	end
end

local told = {} -- proof that a toggle works, once per run
local function first(what)
	if not told[what] then
		told[what] = true
		print("[seed] first " .. what)
	end
end

local waitUntil = {}
local function ready(key)
	return os.clock() >= (waitUntil[key] or 0)
end
local function bench(key, secs)
	waitUntil[key] = os.clock() + (secs or REFUSED_WAIT)
end

local function data()
	return State.Data
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart")
	return root or nil, hum
end

local function bag(attribute)
	local out = {}
	local pack = player:FindFirstChildOfClass("Backpack")
	for _, tool in pack and pack:GetChildren() or {} do
		if tool:GetAttribute(attribute) ~= nil then
			table.insert(out, tool)
		end
	end
	return out
end

local function price(tab, key) -- the config keys rows by number, a dump of it by string
	return tab[key] or tab[tostring(key)]
end

local function elapsed(thing, d)
	return Formula.Elapsed(thing, State.Now(), d.growMult or 1)
end

-- picker ---------------------------------------------------------------------
-- What one pull is worth: its sale value, or, when it would beat the worst garden spot, the income it adds
-- over PAYBACK seconds. ponytail: ignores mutations and the seed a Rare leaves, both of which only add.
local boosts = {} -- the server's own list of active luck boosts, from the last pull
local function pullWorth(tier, grown, worst)
	local layer = Formula.SeedLayer(tier)
	local power = Formula.RollLuck(Formula.GrowLuck(layer, grown), boosts)
	local rarity = Formula.Chances(Config.Rarities, power)
	local size = Formula.Chances(Config.Sizes, power)
	local variant = Formula.Chances(Config.Variants, power)
	local sum = 0
	for r, R in Config.Rarities do
		for s, S in Config.Sizes do
			for v, V in Config.Variants do
				local value = Config.BiomeValue[layer] * R.Mult * S.KgMult ^ Config.ValueKgPow * V.Mult
				local gain = worst and (value * R.Income / 3600 - worst) * PAYBACK or 0
				sum += rarity[r] * size[s] * variant[v] * math.max(value, gain)
			end
		end
	end
	return sum
end

local buyable = {} -- { tier, key, name, price }, cheapest first
for tier, seed in Config.Seeds do
	local cost = price(Config.SeedPrices, tier)
	if cost and Config.OnSale(seed, os.time()) then
		table.insert(buyable, { tier = tier, key = seed.Key, name = seed.Name, price = cost })
	end
end
table.sort(buyable, function(a, b)
	return a.price < b.price
end)

local function worstSpot(d)
	if not on.EquipBest then
		return nil
	end
	local worst = math.huge
	for i = 1, d.bedsUnlocked do
		worst = math.min(worst, d.beds[i] and d.beds[i].rate or 0)
	end
	return worst
end

local speedSeen = 1 -- grown seconds per real second at the last pulls: water, potions and pets included
local picked, pickedAt = {}, {} -- onlyTier or 0 -> best { seed, grown }
local function best(d, onlyTier)
	local key = onlyTier or 0
	if picked[key] and os.clock() - pickedAt[key] < 10 then
		return picked[key]
	end
	local worst, speed, top = worstSpot(d), math.max(d.growMult or 1, speedSeen), nil
	for _, seed in buyable do
		if onlyTier == seed.tier or (not onlyTier and (seed.price <= d.coins * SPEND_SHARE or seed == buyable[1])) then
			for _, grown in GROW_STEPS do
				local every = math.max(CYCLE, grown / speed / d.holesUnlocked)
				local rate = (pullWorth(seed.tier, grown, worst) - seed.price) / every
				if not top or rate > top.rate then
					top = { seed = seed, grown = grown, rate = rate }
				end
			end
		end
	end
	picked[key], pickedAt[key] = top, os.clock()
	local name = top and ("%s, %ds"):format(top.seed.name, top.grown)
	if not onlyTier and name and name ~= pending.autoName then
		pending.autoName = name
		print(("[seed] auto picks %s grown (growth speed %.1fx)"):format(name, speed))
	end
	return top
end

local function growTarget(d, hole)
	if growPick == math.huge then
		return Formula.LuckTime(Formula.HoleLayer(hole), Config.Luck.Max)
	elseif growPick > 0 then
		return growPick
	end
	local top = best(d, hole.tier)
	return top and top.grown or GROW_STEPS[1]
end

-- garden ---------------------------------------------------------------------
local function pullPass(d)
	for i = 1, d.holesUnlocked do
		local hole = running and on.Pull and d.holes[i]
		if hole and elapsed(hole, d) >= math.max(Config.Seeds[hole.tier].Ready, growTarget(d, hole)) + READY_MARGIN then
			step("pull hole " .. i)
			local seen = elapsed(hole, d) / math.max(1, State.Now() - hole.t0)
			local r = act("Harvest", i)
			if r.ok then
				speedSeen += (math.clamp(seen, 1, 100) - speedSeen) * 0.1
				stats.pulls += 1
				boosts = r.plan and r.plan.extra or boosts
				local rec = r.rec
				stats.best = math.max(stats.best, rec.odds or 0)
				if (rec.rarity or 1) >= 5 or stats.pulls % 25 == 1 then
					local rarity = Config.Rarities[rec.rarity]
					print(("[seed] pulled %s (%s), %d so far"):format(rec.sp, rarity and rarity.Name or "?", stats.pulls))
				end
				act("PullSeen")
			elseif r.msg ~= "Not ready yet" then -- our clock ran ahead of the server's: next pass gets it
				refused("pull", r.msg)
			end
			task.wait(jitter(PULL_GAP))
		end
	end
end

local function freeHoles(d)
	local out = {}
	for i = 1, d.holesUnlocked do
		if not d.holes[i] and not (d.pets.eggHoles and d.pets.eggHoles[i]) then
			table.insert(out, i)
		end
	end
	return out
end

local function plantPass(d)
	local free = freeHoles(d)
	-- free seeds from your own Rare+ plants first: they cost nothing and earn more each generation
	for _, tool in bag("SeedRef") do
		if tool:GetAttribute("Heir") and #free > 0 and running and on.Plant then
			step("plant own seed")
			local r = act("Plant", free[1], tool:GetAttribute("SeedRef"))
			if r.ok then
				table.remove(free, 1)
				first("free seed planted")
			else
				refused("planting " .. tool.Name, r.msg)
			end
			task.wait(jitter(CALL_GAP))
		end
	end
	if #free == 0 then
		return
	end
	local seed
	if seedPick == 0 then
		local top = best(d)
		seed = top and top.seed
	else
		for _, s in buyable do
			seed = s.tier == seedPick and s or seed
		end
	end
	if not seed then
		return
	end
	local have = d.seeds[seed.key] or 0
	local want = math.min(#free - have, math.floor(d.coins / seed.price))
	if want > 0 and ready("seed") then
		step("buy " .. seed.name)
		local r = act("BuySeed", seed.key, want)
		if r.ok then
			have += r.qty or want
		else
			refused("buying " .. seed.name, r.msg)
			bench("seed", 5)
		end
	end
	for n = 1, math.min(#free, have) do
		if not (running and on.Plant) then
			return
		end
		step("plant hole " .. free[n])
		local r = act("Plant", free[n], seed.key)
		if not r.ok then
			refused("planting " .. seed.name, r.msg)
			return
		end
		first("seed planted")
		task.wait(jitter(CALL_GAP))
	end
end

local function eggPass(d)
	local growing = 0
	for i = 1, d.holesUnlocked do
		local egg = d.pets.eggHoles and d.pets.eggHoles[i]
		if egg then
			local kind, grown = EggKinds.ById[egg.kind], elapsed(egg, d)
			if kind and grown >= math.max(kind.Ready, eggMinutes * 60) and ready("hatch") then
				step("hatch hole " .. i)
				local r = act("Hatch", i)
				if r.ok then
					print(("[seed] hatched %s"):format(r.pet and r.pet.id or "a pet"))
					act("EquipBestPets")
				else
					refused("hatching", r.msg)
					bench("hatch", 10)
				end
			else
				growing += 1
			end
		end
	end
	local free = freeHoles(d)
	if growing > 0 or #free == 0 or #d.pets.list >= PetKinds.MaxOwned or not ready("egg") then
		return
	end
	step("plant egg")
	local kind = EggKinds.ById[eggPick]
	if (d.eggs[eggPick] or 0) < 1 then
		if not (kind and kind.Price) or d.coins < kind.Price then
			return
		end
		local r = act("BuyEgg", eggPick)
		if not r.ok then
			refused("buying an egg", r.msg)
			bench("egg")
			return
		end
	end
	local r = act("PlantEgg", free[1], eggPick)
	if r.ok then
		print("[seed] planted " .. kind.Name)
		task.wait(0.4) -- the plant pass must see this hole taken
	else
		refused("planting an egg", r.msg)
		bench("egg")
	end
end

task.spawn(function()
	while running do
		local d = data()
		for _, pass in d and { { "Pull", pullPass }, { "Eggs", eggPass }, { "Plant", plantPass } } or {} do
			if on[pass[1]] and running then
				local ok, err = pcall(pass[2], data())
				if not ok then
					warn("[seed] " .. pass[1] .. " pass threw:", err)
					task.wait(1)
				end
			end
		end
		step("idle")
		task.wait(jitter(TICK))
	end
end)

-- water ----------------------------------------------------------------------
-- The spot with the most of your growing plants in reach; the bucket itself waters only its first few.
local function waterSpot(d)
	local growing = {}
	for i = 1, d.holesUnlocked do
		if d.holes[i] or (d.pets.eggHoles and d.pets.eggHoles[i]) then
			table.insert(growing, (Layout.HoleWorld(d.plot, i)).Position)
		end
	end
	local level = (d.bucket or 0) + 1
	local reach = math.max(WATER_REACH, (Config.Bucket.Range[level] or 12) - 1.5)
	local top, topScore = nil, 0
	for a = 1, #growing do
		for b = a, #growing do
			local spot = (growing[a] + growing[b]) / 2 + (a == b and Vector3.new(4, 0, 0) or Vector3.zero)
			local count, far = 0, 0
			for _, pos in growing do
				local dist = ((pos - spot) * Vector3.new(1, 0, 1)).Magnitude
				if dist <= reach then
					count, far = count + 1, math.max(far, dist)
				end
			end
			local score = math.min(count, Config.Bucket.Plants[level] or 1) - far / 1000
			if score > topScore then
				top, topScore = spot, score
			end
		end
	end
	return top
end

local spotNow
task.spawn(function()
	while running do
		local d = data()
		local root, hum = rootPart()
		if on.Water and d and d.plot and root and hum then
			local ok, err = pcall(function()
				local spot = waterSpot(d)
				-- all holes empty for a beat between pulls: stay where we were
				spotNow = spot or spotNow
				if not spotNow then
					return
				end
				local flat = ((root.Position - spotNow) * Vector3.new(1, 0, 1)).Magnitude
				if flat > FAR then
					player.Character:PivotTo(Layout.SpawnCFrame(d.plot))
				elseif flat > 2 then
					hum:MoveTo(Vector3.new(spotNow.X, root.Position.Y, spotNow.Z))
				end
				local bucket = bag("Bucket")[1]
				if bucket then
					hum:EquipTool(bucket)
				end
				if player.Character:GetAttribute("PAS_Watering") then -- written by the server
					first("plant watered")
				end
			end)
			if not ok then
				warn("[seed] watering threw:", err)
			end
		end
		task.wait(0.5)
	end
end)

local function dropBucket()
	local _, hum = rootPart()
	local held = player.Character and player.Character:FindFirstChildOfClass("Tool")
	if hum and held and held:GetAttribute("Bucket") then
		hum:UnequipTools()
	end
end

-- shop -----------------------------------------------------------------------
-- "Big Golden Radish [0.41 kg]" is a golden Radish, "Golden Potato Patch" is a plain species: only the words
-- before the species name count, and the tool carries no variant attribute.
local function isVariant(toolName, species)
	local at = species and toolName:find(species, 1, true)
	local before = at and toolName:sub(1, at - 1) or toolName
	return before:find("Golden") ~= nil or before:find("Prismatic") ~= nil
end
assert(isVariant("Big Golden Radish [0.4 kg]", "Radish") and not isVariant("Golden Potato Patch [0.4 kg]", "Golden Potato Patch"))

-- The game locks every Rare or better by itself, so a lock is not proof the player wants it kept.
local function protected(tool)
	local plant = Plants.ById[tool:GetAttribute("Sp")]
	return (tool:GetAttribute("Fav") == true and not on.SellLocked) or isVariant(tool.Name, plant and plant.Name)
end

-- The list is taken BEFORE equip best runs, so a plant pulled meanwhile is never sold unjudged.
local function keepSellPass()
	local list = bag("PlantUid")
	if on.EquipBest then
		local r = act("EquipBest", "apply")
		if not r.ok and not tostring(r.msg):find("already in your garden") then
			refused("equip best", r.msg)
			return -- never sell past a garden that was not judged
		elseif r.ok then
			print("[seed] equip best: garden improved")
			task.wait(0.5) -- the swapped plants change hands between bag and garden
		end
	end
	if not on.Sell then
		return
	end
	local n, total = 0, 0
	for _, tool in list do
		if not (running and on.Sell) then
			break
		end
		local rarity = Config.Rarities[tool:GetAttribute("Rarity") or 0]
		if tool.Parent and tool.Parent:IsA("Backpack") and rarity and sellRarity[rarity.Name] and not protected(tool) then
			local r = act("Choose", tool:GetAttribute("PlantUid"), "sell")
			if r.ok then
				n, total = n + 1, total + (r.total or 0)
			else
				refused("selling " .. tool.Name, r.msg)
			end
			task.wait(jitter(CALL_GAP))
		end
	end
	if n > 0 then
		stats.sold += n
		stats.earned += total
		print(("[seed] sold %d for $%s"):format(n, fmt(total)))
	end
end

local function upgradePass()
	local d = data()
	local offers = {}
	local function offer(idx, cost, ...)
		if on[idx] and cost and ready(idx) then
			table.insert(offers, { idx = idx, cost = cost, args = { ... } })
		end
	end
	offer("Holes", price(Config.SeedPenPrices, math.floor(d.holesUnlocked / 2) + 1), "GrowPen", "Seeds")
	offer("Spots", price(Config.KeepPenPrices, math.floor(d.bedsUnlocked / 2) + 1), "GrowPen", "Keep")
	offer("Bucket", Config.Bucket.Prices[(d.bucket or 0) + 1], "UpgradeBucket")
	table.sort(offers, function(a, b)
		return a.cost < b.cost
	end)
	local o = offers[1]
	if o and d.coins >= o.cost then
		local r = act(table.unpack(o.args))
		if r.ok then
			print(("[seed] bought %s for $%s"):format(o.idx, fmt(o.cost)))
		else
			refused("upgrade " .. o.idx, r.msg)
		end
		bench(o.idx, r.ok and 3 or REFUSED_WAIT) -- let the new row reach our copy of the save
	end
end

local function potionPass()
	for key, count in data().bottles or {} do
		local kind, secs = tostring(key):match("^(%a+):(%d+)$")
		if kind and (tonumber(count) or 0) >= 1 and ready("potion" .. kind) then
			local r = act("PotionDrink", kind, tonumber(secs))
			if r.ok then
				print(("[seed] drank %s for %d min"):format(kind, tonumber(secs) / 60))
				bench("potion" .. kind, tonumber(secs)) -- one of a kind at a time
			else
				refused("drinking " .. kind, r.msg)
				bench("potion" .. kind)
			end
			task.wait(jitter(CALL_GAP))
		end
	end
end

local function fruitPass()
	local d = data()
	for _, tool in bag("Fruit") do
		local key, target = tool:GetAttribute("Fruit"), nil
		for i = 1, d.holesUnlocked do
			local hole = d.holes[i]
			if hole and Fruits.Fits(hole, key) and (not target or hole.tier > d.holes[target].tier) then
				target = i
			end
		end
		if target and ready("fruit") then
			local r = act("FeedFruit", target, key)
			if r.ok then
				print(("[seed] fed %s to hole %d"):format(key, target))
			else
				refused("feeding " .. key, r.msg)
				bench("fruit", 10)
			end
			task.wait(jitter(CALL_GAP))
		end
	end
end

-- Quests this script finishes by farming, and the toggle each goal needs.
local GOALS = {
	pull = "Pull",
	rare = "Pull",
	big = "Pull",
	kinds = "Pull",
	mutated = "Pull",
	epic = "Pull",
	plant = "Plant",
	sell = "Sell",
	hatch = "Eggs",
	water = "Water",
	luck = "Water",
}
local function doable(quest)
	for _, goal in quest.Goals do
		if not (GOALS[goal[1]] and on[GOALS[goal[1]]]) then
			return false
		end
	end
	return true
end

local function skyPass()
	if not SkyPlan.Read(workspace:GetAttribute("PAS_Sky")) then
		return -- Zeph is away
	end
	local sky = data().sky or {}
	if sky.q and not sky.done then
		return -- still working on it
	end
	local r = act("SkyTalk")
	if not r.ok then
		return refused("Zeph", r.msg)
	end
	if data().sky and data().sky.done then
		local c = act("SkyClaim")
		if not c.ok then
			return refused("claiming the sky quest", c.msg)
		end
		print("[seed] sky quest claimed" .. (c.chest and ", with the Sky Chest" or ""))
		r = act("SkyTalk")
	end
	local top
	for _, key in r.offers or {} do
		local quest = SkyPlan.ByKey[key]
		if quest and doable(quest) and (not top or quest.Tier > top.Tier) then
			top = quest
		end
	end
	if top then
		local t = act("SkyTake", top.Key)
		if t.ok then
			print("[seed] sky quest taken: " .. top.Do)
		else
			refused("taking a sky quest", t.msg)
		end
	end
	return nil
end

local function claimPass()
	local daily = data().daily or {}
	if State.Now() - (daily.last or 0) >= Config.Daily.Gap then
		local r = act("ClaimDaily")
		if r.ok then
			print("[seed] daily reward: " .. tostring(r.text))
		else
			refused("daily reward", r.msg)
		end
	end
	local r = act("SeasonClaim")
	if r.ok then
		print(("[seed] Bloom Pass: %d rewards"):format(type(r.list) == "table" and #r.list or 1))
	end
end

-- Nothing here touches the character, so it runs alongside the garden thread.
task.spawn(function()
	local nextAt = {}
	local function due(idx, gap)
		if on[idx] and os.clock() >= (nextAt[idx] or 0) then
			nextAt[idx] = os.clock() + gap
			return true
		end
		return false
	end
	while running do
		if data() then
			for _, pass in
				{
					{ on.EquipBest or on.Sell, keepSellPass },
					{ on.Holes or on.Spots or on.Bucket, upgradePass },
					{ on.Potions, potionPass },
					{ on.Fruits, fruitPass },
					{ due("Sky", SKY_GAP), skyPass },
					{ due("Claims", CLAIM_GAP), claimPass },
				}
			do
				if pass[1] and running then
					local ok, err = pcall(pass[2])
					if not ok then
						warn("[seed] shop pass threw:", err)
					end
				end
			end
		end
		task.wait(jitter(PASS_GAP))
	end
end)

-- watchdog: a parked garden thread cannot report itself
task.spawn(function()
	while running do
		task.wait(5)
		if mark ~= "idle" and os.clock() - markAt > 30 then
			warn(("[seed] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Pull a Seed", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local function toggle(box, idx, text, tip, off)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = function(value)
			on[idx] = value
			if not value and off then
				off()
			end
		end,
	})
end

local Tab = Window:AddTab("Main", "sprout")
local Farm = Tab:AddLeftGroupbox("Farm", "sprout")
toggle(Farm, "Plant", "Auto plant", "Fills every free hole. Free seeds from your own Rare or better plants go first.")
local seedNames, seedByName = { "Auto" }, { Auto = 0 }
for _, s in buyable do
	local name = ("%s ($%s)"):format(s.name, fmt(s.price))
	table.insert(seedNames, name)
	seedByName[name] = s.tier
end
Farm:AddDropdown("Seed", {
	Text = "Seed",
	Tooltip = "Auto picks the best payback for your cash. It never spends over 5% of your cash on one seed.",
	Values = seedNames,
	Default = 1,
	Callback = function(name)
		seedPick = seedByName[name] or 0
	end,
})
toggle(Farm, "Pull", "Auto pull", "Pulls each plant once it has grown long enough. No tapping, no cutscene.")
local growNames = { "Auto", "As soon as ready", "1 minute", "5 minutes", "30 minutes", "Max luck" }
local growByName =
	{ ["As soon as ready"] = 15, ["1 minute"] = 60, ["5 minutes"] = 300, ["30 minutes"] = 1800, ["Max luck"] = math.huge }
Farm:AddDropdown("Grow", {
	Text = "Pull after",
	Tooltip = "Growth time, so watering makes it shorter. Max luck takes a day or more without water.",
	Values = growNames,
	Default = 1,
	Callback = function(name)
		growPick = growByName[name] or 0
	end,
})
toggle(
	Farm,
	"Water",
	"Auto water",
	"Walks between your plants and holds the Water Bucket: 5x to 25x growth. Takes over your character.",
	dropBucket
)

local Garden = Tab:AddLeftGroupbox("Garden", "flower")
toggle(Garden, "EquipBest", "Equip best plants", "Keeps your highest $/s plants in the garden.")
toggle(Garden, "Sell", "Sell plants", "Sells plants in your bag of the rarities below. Cannot be undone. Turn on Equip best too.")
local rarityNames = {}
for _, r in Config.Rarities do
	table.insert(rarityNames, r.Name)
end
sellRarity.Common, sellRarity.Uncommon, sellRarity.Rare = true, true, true
Garden:AddDropdown("SellRarity", {
	Text = "Rarities to sell",
	Tooltip = "Golden and Prismatic plants are never sold.",
	Values = rarityNames,
	Default = { "Common", "Uncommon", "Rare" },
	Multi = true,
	Callback = function(map)
		ticked(map, sellRarity)
	end,
})
toggle(
	Garden,
	"SellLocked",
	"Sell locked plants too",
	"The game locks every Rare or better by itself, so Rares only sell with this on. Each one sold leaves a free, stronger seed."
)

local Buy = Tab:AddRightGroupbox("Upgrade", "shopping-cart")
toggle(Buy, "Holes", "Seed holes", "Two more holes a level. With several on, the cheapest is bought first.")
toggle(Buy, "Spots", "Garden spots", "Two more plants earning a level. With several on, the cheapest is bought first.")
toggle(Buy, "Bucket", "Water Bucket", "Waters more plants, faster. With several on, the cheapest is bought first.")

local Eggs = Tab:AddRightGroupbox("Eggs", "egg")
toggle(Eggs, "Eggs", "Auto eggs", "Grows one egg at a time in one of your holes, hatches it and equips your best pets.")
local eggList, eggNames, eggByName = {}, {}, {}
for _, egg in EggKinds.List do
	if egg.Price and EggKinds.OnSale(egg.Id) then
		table.insert(eggList, egg)
	end
end
table.sort(eggList, function(a, b)
	return a.Price < b.Price
end)
for _, egg in eggList do
	local name = ("%s ($%s)"):format(egg.Name, fmt(egg.Price))
	table.insert(eggNames, name)
	eggByName[name] = egg.Id
end
Eggs:AddDropdown("Egg", {
	Text = "Egg",
	Values = eggNames,
	Default = 1,
	Callback = function(name)
		eggPick = eggByName[name] or "Sprout"
	end,
})
Eggs:AddSlider("EggMinutes", {
	Text = "Hatch after",
	Tooltip = "Growth time. Longer means a luckier hatch; a Sprout Egg is at max luck after 60.",
	Default = eggMinutes,
	Min = 1,
	Max = 180,
	Rounding = 0,
	Suffix = " min",
	Callback = function(value)
		eggMinutes = value
	end,
})

local Extras = Tab:AddRightGroupbox("Extras", "gift")
toggle(Extras, "Sky", "Sky quests", "Takes the hardest of Zeph's quests your other toggles can finish, and claims it.")
toggle(Extras, "Claims", "Claim rewards", "Daily reward and free Bloom Pass tiers.")
toggle(Extras, "Potions", "Use potions", "Drinks a potion whenever that kind is not already running.")
toggle(Extras, "Fruits", "Use fruits", "Feeds your mutation fruits to your best growing plant.")
local codeText = ""
Extras:AddInput("Code", {
	Text = "Code",
	Default = "",
	Finished = false,
	Callback = function(text)
		codeText = text
	end,
})
Extras:AddButton({
	Text = "Redeem code",
	Func = function()
		if codeText ~= "" then
			task.spawn(function()
				local r = act("RedeemCode", codeText)
				pending.now = tostring(r.msg or r.text or (r.ok and "code redeemed" or "code refused"))
				print("[seed] code: " .. pending.now)
			end)
		end
	end,
})

local nowNote, noteUntil, nextStrip = "idle", 0, 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	local t = os.clock()
	if pending.now then
		nowNote, noteUntil, pending.now = pending.now, t + 6, nil
	end
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	local d, income = data(), 0
	for _, bed in d and d.beds or {} do
		income += bed and bed.rate or 0
	end
	pcall(Window.SetStatus, Window, {
		{ "Cash", ("$%s (+%s/s)"):format(fmt(d and d.coins or 0), fmt(income)) },
		{ "Pulls", tostring(stats.pulls) },
		{ "Sold", ("%d ($%s)"):format(stats.sold, fmt(stats.earned)) },
		{ "Best", "1 in " .. fmt(stats.best) },
		{ "Seed", seedPick == 0 and on.Plant and pending.autoName or "-" },
		{ "Now", t < noteUntil and nowNote or mark },
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

local VirtualUser = game:GetService("VirtualUser")
table.insert(conns, player.Idled:Connect(function()
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end)
end))

-- last, so the autoload finds every control
Window:AddSettingsTab("PullASeed", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running = false
	if on.Water then
		dropBucket()
	end
	table.clear(on)
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().pullSeedStop = nil
end)

getgenv().pullSeedStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().pullSeedStop = nil
end
