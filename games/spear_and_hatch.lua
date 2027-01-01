--[[ Spear and Hatch -- throw, train, equip, sell, buy and claim on their own
     (Realm 1: 110001648522881, Realm 2 "The Corruption": 79212156924855)

     THROW    : perfect throws from behind the throw line, always takes the egg that earns the most
     TRAIN    : stands on your trainer pad for Throw Power
                both on = throw this many times, then train for this many seconds, and repeat
     VOID     : spends your free x100 luck Void Spears, never a bought one
     EQUIP    : the game's own Equip Best after a catch that beats your pen
     FUSE     : Realm 2 only: 3 of one animal + Essence become one that earns 3x
     SELL     : spare animals of the ticked rarities; locked and kept mutations are never sold
     BUY      : spears, trainer and pen slots, the cheapest of the ticked ones first. Cash (Realm 2: Essence) only.
     CLAIMS   : index, time rewards, daily reward, free spin, Hunter Guild contracts, codes

     TELEPORT : a button to the other realm, through the game's own portal. However you cross,
                the script starts again there with the same switches

     When the game asks you to tap an egg to keep playing, everything here waits until YOU have
     tapped it. That is its check for a person at the keyboard and this script does not answer it.

     RightControl opens / closes the panel (so does the Zegion logo).

     How it works (probed through zbridge, 2026-12-31, v1948). All in ReplicatedStorage.Remotes:
       MittenCarrot "Claim", x -> the x you were given (0 = middle, another one when that is taken; a
         throw from more than ~5 studs beside it is NotAtLine) -> ZephyrNimbus (meter starts) -> PlumHeron 20, void
         -> event ThrowStarted {EggEncounter {Remote, Token, Options, Best}, Hatch, ReleaseAt, ...}
         -> <Remote> Token, index = the animal is yours at once -> DaisyBlossom (skip) + ThistleHazel
         "line" until the IsThrowing attribute drops, about 5s after the start.
       Every egg's animal and income is in Options before the pick; the pick can still gain a mutation.
       The server accepts a throw from 11 studs behind the middle of the zone, refuses it (NotAtLine) from
         14, and puts you back 10 behind it. The game's own aim screen only opens inside the zone.
       A perfect release passes 0.5s after the meter starts; the bar needs 1.05s.
       BeaconTundra "EquipBest" / "SellMany", uids, true, count. The count is the confirmation.
       CottonBison "BuyBest", LinenAsh "Buy", RowanTeapot "buy", pen level; KelpMango "*" (index),
       PecanBamboo "Claim", i, day; CoconutLark "Claim", day; RowanFalcon "Spin";
       HunterGuild "Claim", difficulty, seq. All of them work from anywhere.
     PROBED AND DEAD: throwing from the pad, a second throw while IsThrowing (Busy), ThrowTarget above your
       power (you get your highest world), gaining power away from the pad.
     REALM 2 (read through zbridge, 2027-01-01, v108) is its own place with the same remotes and map. Different:
       Essence / EssencePerSecond instead of Money / MoneyPerSecond, and its own pen, animals and worlds.
       World n opens by itself at Realm2Progress.Earn[n] Essence earned in total and Unlock[n] Power (R2Seals).
       Every ThrowTargeting call wants Realm2Progress.OptFor(player), or it answers for Realm 1.
       Trainer: same LinenAsh "Buy", level in CorruptedLevel. Spears: CottonBison "Buy", id ("BuyBest" is the
         Realm 1 cash shop). Trainers and spears also need their world open (Seal).
       Fusion: 3 of one animal + Essence -> one that earns x3. ReplicatedStorage.Fusion.Ask "bag" (w = why it cannot
         go in), then "fuse", {a, b, c = uids, tx = guid}; a keeps its look and the result comes back Locked.
         Only near the machine ("far") and not while training ("busy"); a refusal spends nothing.
     REALM PORTAL: DimensionCrossing.Remotes.Request "DimensionI" / "Corruption" -> {ok, ticket, mode}, then
       Commit ticket (not at once: "ticket expired") -> Roblox teleport. Only near the portal ("too far") and only to the other realm.
     Not wired: anything for Robux (Purchase, RowanFalcon / VoidSpear "Buy", RowanThistle "buyPaid"), the
       x2 / x3 / x4 training bubbles (they check for a real tap and the server sends trap ids: tap them
       yourself, they still work while this trains), Giant Egg fights, buying guild spears, the community
       vault (wants a group join). GiveCurrency, SetPlayerPower, ThrowRequest and the other plainly
       named remotes have no caller in the game: leave them alone.

     Stop: getgenv().spearHatchStop() ]]

-- config ---------------------------------------------------------------------
local HOP = 75 -- longest single teleport in studs; 80 was the most that was tested
local SETTLE = 0.35 -- after a teleport, before the server is asked for anything; raise if throws say NotAtLine
local BEHIND = 10.3 -- studs behind the middle of the throw zone; 11.3 was accepted, 14.3 refused
local METER_WAIT = 0.5 -- meter start -> release; raise towards 1.05 if throws stop being perfect
local START_WAIT = 3 -- for the server's answer to one release
local FINISH_GAP = 0.18 -- between two "skip and bring me back" sends
local FINISH_MAX = 70 -- longest wait for a throw to end; most take 5s, the server gives up at 60
local REFUSED_MAX = 20 -- longest pause after refused throws; it starts at 2s and doubles
local THROW_GAP = 0.25-- after a throw, before the next one
local VOID_WAIT = 2.5 -- for the Void Spear to reach your hand
local PAD_WAIT = 4 -- on the pad without training starting = step onto it again
local PASS_GAP = 2 -- seconds between equip / sell / buy / claim passes
local CALL_GAP = 0.6 -- seconds between two calls of one pass; closer than that answers "Slow down"
local REFUSED_WAIT = 60 -- leave a refused purchase or claim alone for this long
local CALL_TIMEOUT = 6 -- a remote that has not answered by now counts as refused
local FUSE_FRONT = 14 -- studs in front of the Fusion Machine's prompt; 26 was accepted
local TRIP_TRIES = 3 -- trips to the portal or the Fusion Machine before giving up
local PORTAL_FRONT = 15 -- studs in front of the realm portal; 30 was accepted, 67 was "too far"
local TICKET_WAIT = 1.5 -- ticket -> Commit; at once it answers "ticket expired"
local CROSS_WAIT = 75 -- for Roblox to move you after the server said yes; the game's own limit
-- What starts again after a realm change. Always the published version, also when this copy was pasted by hand.
local RUN_AGAIN = [[loadstring(game:HttpGet("https://raw.githubusercontent.com/odessan/Zegion/main/loader.lua?t=" .. tick()))()]]
local REALMS = { [110001648522881] = true, [79212156924855] = true }
local STUCK_AFTER = 90 -- seconds on one step before the log says so

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer

if getgenv and getgenv().spearHatchStop then
	getgenv().spearHatchStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local R = ReplicatedStorage:WaitForChild("Remotes", 10)
if not (R and R:FindFirstChild("PlumHeron") and R:FindFirstChild("BeaconTundra")) then
	warn("[spear] not Spear and Hatch, or an update renamed its remotes: no Remotes.PlumHeron")
	return
end
local Shared = ReplicatedStorage.Shared
local ZoneConfig = require(Shared.ZoneConfig)
local MapConfig = require(Shared.MapConfig)
local ThrowTargeting = require(Shared.ThrowTargeting)
local EconomyConfig = require(Shared.EconomyConfig)
local PetConfig = require(Shared.PetConfig)
local PlotConfig = require(Shared.PlotConfig)
local MutationConfig = require(Shared.MutationConfig)
local SpearCatalog = require(Shared.SpearCatalog)
local TrainingConfig = require(Shared.TrainingConfig)
local UpdateLogConfig = require(Shared.UpdateLogConfig)
-- Realm 2 is another place with its own currency, prices and world locks. Realm 1 has neither module.
local Progress = Shared:FindFirstChild("Realm2Progress") and require(Shared.Realm2Progress)
local realm2 = Progress and Progress.Active() or false
local EssenceConfig = realm2 and require(Shared.EssenceConfig)
local FusionConfig = realm2 and require(Shared.FusionConfig)
local CASH = realm2 and "Essence" or "Money"
local RATE = realm2 and "EssencePerSecond" or "MoneyPerSecond"
local function realmOpt()
	return realm2 and Progress.OptFor(player) or nil
end

local running = true
local on = {} -- toggle idx -> state
local sellRarity, keepMutation = {}, {} -- name -> true
local world = 0 -- 0 = the highest one your power reaches
local throwCount, trainSeconds = 20, 60
local crossing = false -- the realm button sets it, the farm thread does the trip
local stats = { thrown = 0, perfect = 0, best = 0, sold = 0, earned = 0, fused = 0 }
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local conns = {}
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end
local function jitter(s, f)
	return s * (1 + math.random() * (f or 0.5))
end
local function attr(name)
	return player:GetAttribute(name)
end
local function num(name)
	return tonumber(attr(name)) or 0
end
local seen = {}
local function first(name, ...)
	if not seen[name] then
		seen[name] = true
		print("[spear] first " .. name, ...)
	end
end

local function fmt(n)
	local units = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }
	local i = 1
	while n >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return (i == 1 and "%.0f%s" or "%.2f%s"):format(n, units[i])
end
assert(fmt(999) == "999" and fmt(2600000) == "2.60M")
local function price(n)
	return (realm2 and "" or "$") .. fmt(n) .. (realm2 and " Essence" or "")
end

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
local function call(name, ...)
	local args, reply = table.pack(...), nil
	local remote = typeof(name) == "Instance" and name or R[name]
	task.spawn(function()
		reply = table.pack(pcall(remote.InvokeServer, remote, table.unpack(args, 1, args.n)))
	end)
	local t0 = os.clock()
	while not reply and os.clock() - t0 < CALL_TIMEOUT do
		task.wait()
	end
	return reply and reply[1] and reply[2] or nil
end
local function why(reply)
	if type(reply) ~= "table" then
		return "no answer"
	end
	return tostring(reply.reason or reply.msg or reply.code or "no reason given")
end

local refused = {} -- key -> when to try again
local function ready(key)
	return os.clock() >= (refused[key] or 0)
end
local function bench(key, reason)
	refused[key] = os.clock() + REFUSED_WAIT
	print(("[spear] %s refused: %s"):format(key, reason))
end

local function waitFor(seconds, fn)
	local t0 = os.clock()
	while running and os.clock() - t0 < seconds do
		if fn() then
			return true
		end
		task.wait()
	end
	return fn()
end

-- The egg question belongs to the player, and events own the character: both stop every loop here.
local function paused()
	if attr("EggAsk") then
		return "tap the egg the game is asking for"
	elseif attr("GiantEggFight") ~= nil then
		return "waiting for the Giant Egg fight"
	elseif attr("AdminEventLocked") or ReplicatedStorage:GetAttribute("EventThrowLock") == true then
		return "waiting for the event"
	elseif attr("CrossingArrival") then
		return "arriving"
	end
	return nil
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

local function flat(a, b)
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude
end

-- Only the farm thread calls this, so nothing else ever fights it for the character.
local function goTo(target)
	local root = rootPart()
	while running and root and flat(root.Position, target) > 2 do
		local here = root.Position
		local left = target - here
		local hop = left.Magnitude > HOP and left.Unit * HOP or left
		root.CFrame = root.CFrame.Rotation + here + hop
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(SETTLE)
		root = rootPart()
		if root and flat(root.Position, here) < hop.Magnitude * 0.5 then
			return false -- undone: end the trip instead of repeating it forever
		end
	end
	return running and root ~= nil
end

local function throwSpot(place)
	local map = workspace:FindFirstChild("Map")
	local field = map and map:FindFirstChild("Field")
	local line = field and field:FindFirstChild("ThrowLine")
	local zone = line and line:FindFirstChild("ThrowZone")
	if not zone then
		return nil
	end
	local back = zone.Position - MapConfig.FieldDirection * BEHIND
	return Vector3.new(back.X + place, MapConfig.LobbyY + 3, back.Z)
end

local function trainSpot()
	local plot = workspace.PetPlots:FindFirstChild("Plot" .. num("PlotId"))
	local contents = plot and plot:FindFirstChild("Contents")
	local station = contents and contents:FindFirstChild("TrainingStation")
	local zone = station and station:FindFirstChild("TrainZone", true)
	return zone and zone.Position + Vector3.new(0, 1, 0)
end

-- throw ----------------------------------------------------------------------
local started, rejected
table.insert(conns, R.ThrowStarted.OnClientEvent:Connect(function(throw)
	if throw.UserId == player.UserId then
		started = throw
	end
end))
table.insert(conns, R.ThrowRejected.OnClientEvent:Connect(function(reason)
	rejected = tostring(reason)
end))

local ownTarget = num("ThrowTarget") -- the player's own world pick, put back at stop
local sentTarget = ownTarget
local function setTarget(order)
	if order ~= 0 and not ThrowTargeting.IsValidTarget(num("Power"), order, realmOpt()) then
		order = 0
	end
	if order ~= sentTarget then
		sentTarget = order
		R.SetSetting:FireServer("ThrowTarget", order)
		task.wait(0.15)
	end
end

-- The egg with the highest income; the server's own favourite when the list has no numbers.
local function richest(encounter)
	local pick, top = tonumber(encounter.Best) or 1, 0
	for i, option in encounter.Options or {} do
		local income = option.Mutation and tonumber(option.Mutation.Income) or 0
		if income > top then
			pick, top = i, income
		end
	end
	return pick, top
end
do
	local pick = richest({ Best = 1, Options = { { Mutation = { Income = 5 } }, { Mutation = { Income = 9 } }, {} } })
	assert(pick == 2 and richest({ Best = 3 }) == 3)
end

local function freeVoids()
	return num("LuckCharges") - num("VoidPaid")
end

-- Arms a free Void Spear for the next release. False = throw the normal spear.
local function armVoid()
	step("void")
	local reply = call("VoidSpear", "Use")
	local held = waitFor(VOID_WAIT, function()
		local char = player.Character
		return attr("VoidArmed") == true and char ~= nil and char:GetAttribute("SpearId") == "Void_Spear"
	end)
	if not held then
		bench("void spear", why(reply))
		call("VoidSpear", "Disarm")
	end
	return held
end

-- Runs even after a stop: a throw left open keeps the player anchored for a minute.
local function finishThrow()
	local t0 = os.clock()
	while attr("IsThrowing") == true and os.clock() - t0 < FINISH_MAX do
		R.DaisyBlossom:FireServer()
		R.ThistleHazel:FireServer("line")
		task.wait(jitter(FINISH_GAP))
	end
end

local function stopTraining()
	if attr("IsTraining") == true then
		R.TrainingStop:FireServer()
		waitFor(1.5, function()
			return attr("IsTraining") ~= true
		end)
	end
end

-- The first hop off the trainer pad was once undone, so a trip that starts there gets more than one try.
local function leaveFor(target)
	for try = 1, TRIP_TRIES do
		stopTraining()
		if goTo(target) then
			return true
		elseif not running then
			break
		end
		print(("[spear] hop undone, try %d, training %s"):format(try, tostring(attr("IsTraining"))))
	end
	return false
end

local refusals = 0 -- in a row
local place = 0 -- x on the throw line the server gave us last
local function throwOnce()
	step("to the line")
	if attr("IsThrowing") == true then
		finishThrow()
	end
	stopTraining()
	-- The place on the line is the server's to give: with somebody on the middle it answers another x.
	-- Claimed after arriving: one claimed from the trainer pad was refused at the line.
	local spot = throwSpot(place)
	local there = spot and goTo(spot)
	if there then
		place = tonumber((call("MittenCarrot", "Claim", 0))) or 0
		there = goTo(throwSpot(place))
	end
	if not there then
		note("cannot reach the throw line")
		task.wait(1)
		return false
	end
	setTarget(world)
	step("throw")
	local void = on.Void and freeVoids() > 0 and ready("void spear") and armVoid()
	started, rejected = nil, nil
	R.ZephyrNimbus:FireServer()
	task.wait(jitter(METER_WAIT, 0.25))
	R.PlumHeron:FireServer(20, void or nil)
	waitFor(START_WAIT, function()
		return started or rejected
	end)
	local throw = started
	if not throw then
		local root = rootPart()
		print("[spear] throw refused:", rejected or "no answer", "at", root and tostring(root.Position))
		note("throw refused: " .. (rejected or "no answer"))
		refusals += 1
		call("MittenCarrot", "Release") -- a fresh place for the next try
		local wait = jitter(math.min(2 ^ refusals, REFUSED_MAX))
		waitFor(wait, function()
			return not on.Throw
		end)
		return false
	end
	refusals = 0

	step("pick")
	local got = throw.Hatch
	local encounter = throw.EggEncounter or throw.TutorialEncounter
	if type(encounter) == "table" and type(encounter.Token) == "string" then
		local index = richest(encounter)
		local reply = call(encounter.Remote or "TutorialEggPick", encounter.Token, index)
		if type(reply) == "table" then
			got = reply
		else
			print("[spear] egg pick got no answer, index", index)
		end
	else
		first("throw without eggs to pick", throw.ZoneId, "split", throw.Split ~= nil)
	end
	local mutation = type(got) == "table" and got.Mutation or {}
	local income = tonumber(mutation.Income) or 0
	stats.thrown += 1
	stats.perfect += throw.Perfect and 1 or 0
	stats.best = math.max(stats.best, income)
	local name = tostring(mutation.Name or got and got.Name)
	print(("[spear] threw %d: %s, %s, %s/s%s"):format(stats.thrown, tostring(throw.ZoneId), name, price(income), void and ", VOID" or ""))
	note("caught " .. name)

	step("landing")
	finishThrow()
	task.wait(jitter(THROW_GAP))
	return true
end

-- train ----------------------------------------------------------------------
local function trainFor(seconds)
	step("to the pad")
	local before, t0, idle = num("Power"), os.clock(), 0
	while running and on.Train and not crossing and not paused() and os.clock() - t0 < seconds do
		if attr("IsTraining") == true then
			idle = 0
		elseif idle == 0 or os.clock() - idle > PAD_WAIT then
			idle = os.clock()
			local spot = trainSpot()
			if spot then
				local root = rootPart()
				if root and flat(root.Position, spot) <= 2 then
					root.CFrame += Vector3.new(0, 1, 0) -- already there: land on it again
				else
					goTo(spot)
				end
			else
				note("your trainer pad is not loaded")
			end
		end
		step("train")
		note(("training, +%s power"):format(fmt(num("Power") - before)))
		task.wait(0.5)
	end
	print(("[spear] trained %.0fs: +%s power"):format(os.clock() - t0, fmt(num("Power") - before)))
	if not on.Train and attr("IsTraining") == true then
		R.TrainingStop:FireServer() -- switched off or unloaded: the pad holds you at WalkSpeed 0 otherwise
	end
end

-- animals --------------------------------------------------------------------
local function incomeOf(pet)
	local info = PetConfig.Get(pet.Value)
	if info and realm2 then
		return PetConfig.GetInstanceDisplayMoneyPerSecond(info, pet:GetAttribute("Size"), pet:GetAttribute("Visual"),
			player, nil, pet:GetAttribute("Fusion")), info
	end
	return info and MutationConfig.Apply(info.Income, pet:GetAttribute("Size"), pet:GetAttribute("Visual")) or 0, info
end

-- The unplaced animals, the worst income in the pen, and whether the pen is full.
local function look()
	local inventory = player:FindFirstChild("PetInventory")
	local placed = {}
	for _, uid in string.split(attr("PlacedPets") or "", ",") do
		placed[uid] = true
	end
	local spare, worst, count = {}, math.huge, 0
	for _, pet in inventory and inventory:GetChildren() or {} do
		local income, info = incomeOf(pet)
		if placed[pet.Name] then
			count += 1
			worst = math.min(worst, income)
		elseif info then
			table.insert(spare, { pet = pet, income = income, rarity = info.Rarity })
		end
	end
	return spare, worst, count >= PlotConfig.Tier(num("PlotLevel")).Slots
end

-- Species this player has fused before. Each new one counts towards a permanent Power / flight bonus.
local function fusedSpecies()
	local ok, state = pcall(HttpService.JSONDecode, HttpService, attr("Fusion") or "{}")
	local done = {}
	for _, index in ok and type(state) == "table" and state.d or {} do
		done[FusionConfig.Species[index] or index] = true
	end
	return done
end

-- Worth three animals: a species never fused, or a result that would earn a place in the pen.
local function worthFusing(species, income, done, worst, full)
	return FusionConfig.Order[species] ~= nil
		and (not done[species] or not full or income * FusionConfig.Income > worst)
end

local function equipBest()
	local spare, worst, full = look()
	local better = false
	for _, s in spare do
		better = better or not full or s.income > worst
	end
	if not better then
		return
	end
	local before = num(RATE)
	local reply = call("BeaconTundra", "EquipBest", nil, false)
	if type(reply) == "table" and reply.ok then
		task.wait(1)
		print(("[spear] equipped best: %s/s -> %s/s"):format(price(before), price(num(RATE))))
	elseif type(reply) ~= "table" or not reply.busy then
		bench("equip best", why(reply))
	end
	task.wait(CALL_GAP)
end

local function sellSpare()
	local spare, worst, full = look()
	if not full then
		return
	end
	local uids, saved = {}, {}
	local done = on.Fuse and fusedSpecies()
	for _, s in spare do
		local pet = s.pet
		local species = pet.Value
		if done and (saved[species] or 0) < 3 and worthFusing(species, s.income, done, worst, full) then
			saved[species] = (saved[species] or 0) + 1 -- up to three wait for the Fusion Machine
		elseif sellRarity[s.rarity] and s.income <= worst and pet:GetAttribute("Locked") ~= true
			and pet:GetAttribute("Fusion") == nil -- a fused one cost three animals and Essence
			and not keepMutation[pet:GetAttribute("Visual") or "Normal"] and attr("CarriedPetUid") ~= pet.Name then
			table.insert(uids, pet.Name)
		end
	end
	if #uids == 0 then
		return
	end
	local reply = call("BeaconTundra", "SellMany", uids, true, #uids)
	if type(reply) == "table" and reply.ok then
		stats.sold += #uids
		stats.earned += tonumber(reply.total) or 0
		print(("[spear] sold %d for %s"):format(#uids, price(tonumber(reply.total) or 0)))
	elseif type(reply) ~= "table" or not reply.busy then
		bench("sell", why(reply))
	end
	task.wait(CALL_GAP)
end

-- fuse (Realm 2) --------------------------------------------------------------
local unfusable = {} -- uid -> true: bought, event or gifted animals, which only the server can tell apart

-- The best-earning trio you can pay for: the best one keeps its look, the two worst go in with it.
local function nextFusion()
	local inventory = player:FindFirstChild("PetInventory")
	local groups = {}
	for _, pet in inventory and inventory:GetChildren() or {} do
		if FusionConfig.Order[pet.Value] and pet:GetAttribute("Fusion") == nil and pet:GetAttribute("Locked") ~= true
			and not unfusable[pet.Name] and attr("CarriedPetUid") ~= pet.Name then
			groups[pet.Value] = groups[pet.Value] or {}
			table.insert(groups[pet.Value], { pet = pet, income = (incomeOf(pet)) })
		end
	end
	local done = fusedSpecies()
	local _, worst, full = look()
	local pick
	for species, list in groups do
		if #list >= 3 and FusionConfig.Cost(species) <= num(CASH) and ready("fuse " .. species) then
			table.sort(list, function(a, b)
				return a.income > b.income
			end)
			local trio = { list[1].pet }
			for i = #list, 2, -1 do
				local pet = list[i].pet
				if #trio < 3 and not keepMutation[pet:GetAttribute("Visual") or "Normal"] then
					table.insert(trio, pet)
				end
			end
			if #trio == 3 and worthFusing(species, list[1].income, done, worst, full)
				and (not pick or list[1].income > pick.income) then
				pick = { species = species, trio = trio, income = list[1].income }
			end
		end
	end
	return pick
end

local function fuseOnce(pick)
	step("fuse")
	local Ask = ReplicatedStorage.Fusion.Ask
	local bag = call(Ask, "bag")
	for _, item in type(bag) == "table" and bag.list or {} do
		if item.w and item.w ~= "placed" then
			unfusable[item.u] = item.w ~= "carried" and item.w ~= "locked" or nil -- those two can change
		end
	end
	for _, pet in pick.trio do
		if unfusable[pet.Name] then
			return -- the next pass picks another trio
		end
	end
	local lobby = workspace.Map:FindFirstChild("Lobby")
	local machine = lobby and lobby:FindFirstChild("FusionMachine")
	local prompt = workspace.Effects:FindFirstChild("FusionPrompt")
	local root = rootPart()
	if not (machine and prompt and root) then
		bench("fuse " .. pick.species, "the Fusion Machine is not loaded")
		return
	end
	local front = ((prompt.Position - machine:GetPivot().Position) * Vector3.new(1, 0, 1)).Unit
	local spot = prompt.Position + front * FUSE_FRONT
	if not leaveFor(Vector3.new(spot.X, MapConfig.LobbyY + 3, spot.Z)) then
		bench("fuse " .. pick.species, "cannot reach the Fusion Machine")
		return
	end
	if not (running and on.Fuse) or paused() then
		return
	end
	local name = tostring(PetConfig.Get(pick.species).DisplayName)
	local ids = { a = pick.trio[1].Name, b = pick.trio[2].Name, c = pick.trio[3].Name }
	ids.tx = HttpService:GenerateGUID(false)
	local reply = call(Ask, "fuse", ids)
	if type(reply) == "table" and reply.again then
		task.wait(CALL_GAP)
		reply = call(Ask, "fuse", ids) -- same tx: the server sees one order, not two
	end
	if type(reply) == "table" and reply.ok then
		stats.fused += 1
		note("fused " .. name)
		print(("[spear] fused 3 %s: %s/s -> %s/s"):format(name, price(pick.income), price(pick.income * FusionConfig.Income)))
	else
		bench("fuse " .. pick.species, why(reply))
	end
	task.wait(CALL_GAP)
end

-- realm ----------------------------------------------------------------------
local OTHER = realm2 and { id = "DimensionI", model = "DimensionIPortal", name = "Realm 1" }
	or { id = "Corruption", model = "CorruptionPortal", name = "Realm 2" }

-- The game's own portal trip without the cutscene. Returns why it did not happen.
local function crossRealm()
	step("cross")
	note("going to " .. OTHER.name)
	local lobby = workspace.Map:FindFirstChild("Lobby")
	local portal = lobby and lobby:FindFirstChild(OTHER.model)
	local middle = throwSpot(0)
	if not (portal and middle) then
		return "the portal is not loaded"
	end
	local at = portal:GetPivot().Position
	local spot = at + ((middle - at) * Vector3.new(1, 0, 1)).Unit * PORTAL_FRONT
	if not leaveFor(Vector3.new(spot.X, MapConfig.LobbyY + 3, spot.Z)) then
		return "cannot reach the portal"
	end
	local remotes = ReplicatedStorage.DimensionCrossing.Remotes
	local ticket = call(remotes.Request, OTHER.id)
	if type(ticket) ~= "table" or not ticket.ok then
		return why(ticket)
	end
	task.wait(TICKET_WAIT)
	if not running then
		return "stopped"
	end
	local failed = attr("CrossingFailed")
	local reply = call(remotes.Commit, ticket.ticket)
	if type(reply) == "table" and not reply.ok then
		return why(reply)
	end
	print("[spear] crossing to " .. OTHER.name)
	waitFor(CROSS_WAIT, function()
		return attr("CrossingFailed") ~= failed
	end)
	return "the crossing did not complete"
end

-- The one thread that moves the character.
task.spawn(function()
	local thrown = 0
	while running do
		local reason = paused()
		local fusion = on.Fuse and not reason and attr("IsThrowing") ~= true and nextFusion()
		if reason and (on.Throw or on.Train or on.Fuse or crossing) then
			step("paused")
			note(reason)
			task.wait(0.5)
		elseif crossing then
			local ok, problem = pcall(crossRealm)
			crossing = false
			if running then
				note(OTHER.name .. ": " .. tostring(problem))
				warn(("[spear] %s failed: %s"):format(OTHER.name, tostring(problem)), ok)
			end
		elseif fusion then
			local ok, err = pcall(fuseOnce, fusion)
			if not ok then
				bench("fuse " .. fusion.species, tostring(err))
			end
		elseif on.Throw and (not on.Train or thrown < throwCount) then
			local ok, result = pcall(throwOnce)
			if not ok then
				warn("[spear] throw failed: " .. tostring(result))
				task.wait(1)
			elseif result then
				thrown += 1
			end
		elseif on.Train then
			thrown = 0
			-- in slices when it trains alone, so the log gets a line now and then
			local ok, err = pcall(trainFor, trainSeconds)
			if not ok then
				warn("[spear] training failed: " .. tostring(err))
				task.wait(1)
			end
		else
			thrown = 0
			step("idle")
			task.wait(0.25)
		end
	end
end)

-- buy ------------------------------------------------------------------------
local function ownedSpear(id)
	local owned = player:FindFirstChild("OwnedSpears")
	return owned ~= nil and owned:FindFirstChild(id) ~= nil
end

-- Realm 2: the spears of open worlds that beat every spear you own, weakest first.
local function corruptedSpears()
	local best = math.max(SpearCatalog.BestStandardLuck(ownedSpear), SpearCatalog.BestCorruptedLuck(ownedSpear))
	local list = {}
	for _, spear in SpearCatalog.CorruptedList do
		if spear.Luck > best and spear.Seal <= Progress.SealsOf(player) then
			table.insert(list, spear)
		end
	end
	return list
end

local function nextSpearPrice()
	if realm2 then
		local spear = corruptedSpears()[1]
		return spear and spear.EssencePrice
	end
	local best = 0
	for _, spear in SpearCatalog.List do
		if ownedSpear(spear.Id) then
			best = math.max(best, spear.Order)
		end
	end
	for _, spear in SpearCatalog.List do
		if spear.Order == best + 1 then
			return spear.Price
		end
	end
	return nil
end

local function buySpear()
	local held = attr("EquippedSpearId")
	local reply, want
	if realm2 then
		for _, spear in corruptedSpears() do
			if spear.EssencePrice <= num(CASH) then
				want = spear.Id
			end
		end
		reply = call("CottonBison", "Buy", want)
	else
		reply = call("CottonBison", "BuyBest")
	end
	if type(reply) ~= "table" or not reply.ok then
		return false, why(reply)
	end
	-- Limited spears scale with the best shop spear you own, so one you held goes back in your hand.
	for _, spear in SpearCatalog.LimitedList do
		if spear.Id == held then
			task.wait(CALL_GAP)
			call("CottonBison", "Equip", held)
			want = nil
		end
	end
	if want and attr("EquippedSpearId") ~= want then
		task.wait(CALL_GAP)
		call("CottonBison", "Equip", want)
	end
	return true, tostring(want or reply.equipped or attr("EquippedSpearId"))
end

local PURCHASES = {
	{ key = "Spear", price = nextSpearPrice, buy = buySpear },
	{
		key = "Trainer",
		price = function()
			if realm2 then
				local trainer = Progress.Trainers[Progress.TrainerOf(player) + 1]
				return trainer and trainer.Seal <= Progress.SealsOf(player) and trainer.Cost or nil
			end
			local machine = TrainingConfig.GetNextMachine(num("MachineLevel"))
			return machine and machine.Cost
		end,
		buy = function()
			local reply = call("LinenAsh", "Buy")
			return type(reply) == "table" and reply.ok == true, type(reply) == "table" and reply.level and "level " .. reply.level or why(reply)
		end,
	},
	{
		key = "Pen",
		price = function()
			local level = num("PlotLevel")
			if level >= PlotConfig.ReleasedMax() then
				return nil
			end
			return realm2 and EssenceConfig.PlotCostFor(level + 1) or PlotConfig.Tier(level + 1).Cost
		end,
		buy = function()
			local level = num("PlotLevel")
			R.RowanTeapot:FireServer("buy", level)
			local ok = waitFor(3, function()
				return num("PlotLevel") > level
			end)
			return ok, "level " .. num("PlotLevel")
		end,
	},
}

-- Cheapest first, and it saves for that one: a dearer purchase never jumps the queue.
local function buyNext()
	local pick, cost
	for _, item in PURCHASES do
		local asked = on[item.key] and ready(item.key) and item.price()
		if asked and (not cost or asked < cost) then
			pick, cost = item, asked
		end
	end
	if not pick or num(CASH) < cost then
		return
	end
	local ok, detail = pick.buy()
	if ok then
		print(("[spear] bought %s: %s"):format(pick.key, detail))
	else
		bench(pick.key, detail)
	end
	task.wait(CALL_GAP)
end

-- claims ---------------------------------------------------------------------
local function claim(key, ...)
	local reply = call(...)
	local ok = type(reply) == "table" and reply.ok == true
	if ok then
		print("[spear] claimed " .. key)
	else
		bench(key, why(reply))
	end
	task.wait(CALL_GAP)
	return ok, reply
end

local function claimTimeRewards()
	local state = call("PecanBamboo", "State")
	task.wait(CALL_GAP)
	if type(state) ~= "table" or not state.ok or state.rewardsOn == false then
		bench("time rewards", why(state))
		return
	end
	for _, reward in state.rewards do
		if not reward.claimed and state.seconds >= reward.minutes * 60 then
			if not claim("time rewards", "PecanBamboo", "Claim", reward.i, state.day) then
				return
			end
		end
	end
end

local function claimContracts()
	local state = call("HunterGuild", "State")
	task.wait(CALL_GAP)
	for _, contract in type(state) == "table" and state.contracts or {} do
		if contract.p >= contract.n and contract.s then
			claim("guild contract", "HunterGuild", "Claim", contract.d, contract.s)
		end
	end
end

local function claimAll()
	if on.Index and num("IndexClaimable") > 0 and ready("index") then
		claim("index", "KelpMango", "*")
	end
	if on.TimeRewards and num("TimeRewardsReady") > 0 and ready("time rewards") then
		claimTimeRewards()
	end
	if on.Daily and attr("DailyClaimable") == true and ready("daily reward") then
		claim("daily reward", "CoconutLark", "Claim", num("DailyClaimed") + 1)
	end
	local freeSpin = workspace:GetServerTimeNow() >= num("SpinFreeAt")
	if on.Spin and freeSpin and ready("free spin") then
		claim("free spin", "RowanFalcon", "Spin")
	end
	if on.Guild and num("HunterGuildClaimable") > 0 and ready("guild contract") then
		claimContracts()
	end
end

local redeeming = false
local function redeemCodes()
	if redeeming then
		return
	end
	redeeming = true
	local tried = {}
	for _, entry in UpdateLogConfig.Entries do
		for _, code in entry.Codes or {} do
			if running and not tried[code.Code] and not paused() then
				tried[code.Code] = true
				local reply = call("RedeemCode", code.Code)
				local answer = type(reply) == "table" and tostring(reply.msg or reply.code) or "no answer"
				print(("[spear] code %s: %s"):format(code.Code, answer))
				note(code.Code .. ": " .. answer)
				task.wait(2) -- two codes inside a second answer "Busy"
			end
		end
	end
	redeeming = false
end

-- One thread for every bag, shop and reward call, so they never land in one burst.
task.spawn(function()
	while running do
		if not paused() then
			local ok, err = pcall(function()
				if on.Equip and ready("equip best") then
					equipBest()
				end
				if on.Sell and ready("sell") then
					sellSpare()
				end
				buyNext()
				claimAll()
			end)
			if not ok then
				warn("[spear] errand failed: " .. tostring(err))
			end
		end
		task.wait(jitter(PASS_GAP))
	end
end)

task.spawn(function()
	while running do
		task.wait(5)
		if mark ~= "idle" and mark ~= "paused" and os.clock() - markAt > STUCK_AFTER then
			warn(("[spear] stuck at '%s' for %.0fs"):format(mark, os.clock() - markAt))
			markAt = os.clock()
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Spear and Hatch", statusBar = true })
if not Window then
	running = false
	for _, c in conns do
		c:Disconnect()
	end
	return -- panel_obsidian.lua already said why
end

local function toggle(box, idx, text, tip, default)
	on[idx] = default or nil
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = default or false,
		Callback = function(value)
			on[idx] = value
		end,
	})
end
local function slider(box, idx, text, default, min, max, set)
	box:AddSlider(idx, {
		Text = text,
		Default = default,
		Min = min,
		Max = max,
		Rounding = 0,
		Callback = set,
	})
end
local function picker(box, idx, text, values, default, set)
	ticked(default, set)
	box:AddDropdown(idx, {
		Text = text,
		Values = values,
		Default = default,
		Multi = true,
		Callback = function(picked)
			ticked(picked, set)
		end,
	})
end

local Tab = Window:AddTab("Main", "egg")
local Farm = Tab:AddLeftGroupbox("Farm", "target")
toggle(Farm, "Throw", "Auto throw", "Perfect throws from behind the line. Takes the egg that earns the most.")
local worldNames, worldByName = { "Highest unlocked" }, { ["Highest unlocked"] = 0 }
for i, zone in ZoneConfig.Zones do
	table.insert(worldNames, zone.DisplayName)
	worldByName[zone.DisplayName] = i
end
Farm:AddDropdown("World", {
	Text = "World",
	Values = worldNames,
	Default = 1,
	Tooltip = "A world your power does not reach yet counts as Highest unlocked.",
	Callback = function(name)
		world = worldByName[name] or 0
	end,
})
toggle(Farm, "Void", "Use Void Spear", "Throws your free Void Spears (x100 luck) as soon as you have one. Bought ones are left alone.")
toggle(Farm, "Train", "Auto train", "Stands on your trainer pad. Power is what unlocks the next world.")
slider(Farm, "ThrowCount", "Throws per round", throwCount, 1, 100, function(n)
	throwCount = n
end)
slider(Farm, "TrainSeconds", "Training seconds per round", trainSeconds, 10, 900, function(n)
	trainSeconds = n
end)
Farm:AddLabel("With both on it throws a round, trains a round, and repeats.", true)

local Animals = Tab:AddLeftGroupbox("Your animals", "paw-print")
toggle(Animals, "Equip", "Equip best", "Puts your best earners in the pen after a catch that beats it.")
if realm2 then
	toggle(Animals, "Fuse", "Auto fuse", "Turns 3 of one animal plus Essence into one that earns 3x. The best one keeps its look; the other two are never a mutation you keep. Cannot be undone.")
end
toggle(Animals, "Sell", "Auto sell", "Sells spare animals of the ticked rarities. Cannot be undone.")
local rarityNames, mutationNames, keepDefault = {}, {}, {}
for name in EconomyConfig.Rarity.Order do
	table.insert(rarityNames, name)
end
table.sort(rarityNames, function(a, b)
	return EconomyConfig.Rarity.Order[a] < EconomyConfig.Rarity.Order[b]
end)
for _, visual in MutationConfig.Visuals do
	table.insert(mutationNames, visual.Id) -- the game shows Astral as "Universe"
	if visual.Id ~= "Normal" and visual.Id ~= "Golden" then
		table.insert(keepDefault, visual.Id)
	end
end
picker(Animals, "SellRarity", "Rarities to sell", rarityNames, { "Common", "Rare" }, sellRarity)
picker(Animals, "KeepMutation", "Mutations to keep", mutationNames, keepDefault, keepMutation)
Animals:AddLabel("Spare = your pen is full and the animal earns no more than the worst one in it. Locked animals are never sold.", true)

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
toggle(Buy, "Spear", "Best spear", "More luck. The cheapest of the ticked purchases always goes first.")
toggle(Buy, "Trainer", "Trainer upgrades", "More power per training hit.")
toggle(Buy, "Pen", "Pen upgrades", "Room for two more animals each time.")

local Rewards = Tab:AddRightGroupbox("Rewards", "gift")
toggle(Rewards, "Index", "Index rewards", "Cash and luck for new animals and finished worlds.")
toggle(Rewards, "TimeRewards", "Time rewards", "Claims each one as soon as its minutes are up.")
toggle(Rewards, "Daily", "Daily reward", "Claims the day's reward when it opens.")
toggle(Rewards, "Spin", "Free spin", "The one free Lucky Spin a day. Never uses tickets.")
toggle(Rewards, "Guild", "Hunter Guild contracts", "Claims finished contracts. Spending the tokens is up to you.")
Rewards:AddButton({
	Text = "Redeem codes",
	Tooltip = "Tries every code in the game's own update log.",
	Func = function()
		task.spawn(redeemCodes)
	end,
})

local Misc = Tab:AddRightGroupbox("Other", "settings")
Misc:AddButton({
	Text = "Teleport to " .. OTHER.name,
	Tooltip = "Goes through the realm portal once the current throw is done. The script starts again there with the same switches.",
	Func = function()
		crossing = true
	end,
})
toggle(Misc, "AntiAfk", "Anti-AFK", "Stops Roblox from kicking you after 20 idle minutes.", true)

local nowNote, nextStrip, asked = "idle", 0, false
table.insert(conns, RunService.Heartbeat:Connect(function()
	if pending.now then
		nowNote, pending.now = pending.now, nil
	end
	local t = os.clock()
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	local asking = attr("EggAsk") == true
	if asking and not asked then
		print("[spear] the game asks for an egg: waiting for you")
		pcall(function()
			Library:Notify({ Title = "Spear and Hatch", Description = "Tap the egg the game is asking for. The script waits until you do.", Time = 20 })
		end)
	end
	asked = asking
	local power = num("Power")
	local zone = ZoneConfig.Zones[ThrowTargeting.ReachOrder(power, realmOpt())]
	local goal = "all open"
	if realm2 then
		local order, earn, need = Progress.NextSeal(Progress.SealsOf(player))
		if order then
			goal = ("%s: %s/%s earned, %s/%s power"):format(ZoneConfig.Zones[order].DisplayName,
				fmt(num("EssenceEarned")), fmt(earn), fmt(power), fmt(need))
		end
	end
	pcall(Window.SetStatus, Window, {
		{ realm2 and "Essence" or "Cash", ("%s%s (+%s/s)"):format(realm2 and "" or "$", fmt(num(CASH)), fmt(num(RATE))) },
		{ "Power", ("%s, %s"):format(fmt(power), zone.DisplayName) },
		{ "Thrown", ("%d (%d perfect)"):format(stats.thrown, stats.perfect) },
		{ "Best", price(stats.best) .. "/s" },
		{ "Sold", ("%d (%s)"):format(stats.sold, price(stats.earned)) },
		{ "Now", asking and "tap the egg the game is asking for" or nowNote },
		realm2 and { "Next world", ("%s (fused %d)"):format(goal, stats.fused) } or nil, -- last: a nil in the middle would cut the list
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

local VirtualUser = game:GetService("VirtualUser")
table.insert(conns, player.Idled:Connect(function()
	if on.AntiAfk then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end
end))

-- last, so the autoload finds every control
Window:AddSettingsTab("SpearAndHatch", {})

-- carry ----------------------------------------------------------------------
-- A realm is its own Roblox place, so the trip ends every script. The executor starts this one again on
-- arrival with the same switches, whether the button or the player used the portal.
local carried = {} -- the switches of the last realm; Auto fuse has none in Realm 1 but must survive the visit
local queueNext = queue_on_teleport or queueonteleport
local queued = false
table.insert(conns, player.OnTeleport:Connect(function(_, place)
	if queued or not queueNext or not REALMS[place] then
		return
	end
	queued = true
	for idx, value in on do
		carried[idx] = value
	end
	local state = HttpService:JSONEncode({
		on = carried,
		options = { ThrowCount = throwCount, TrainSeconds = trainSeconds, SellRarity = sellRarity, KeepMutation = keepMutation },
	})
	queueNext(("getgenv().spearHatchCarry = %q\nif not game:IsLoaded() then game.Loaded:Wait() end\n%s"):format(state, RUN_AGAIN))
end))

local carry = getgenv().spearHatchCarry
getgenv().spearHatchCarry = nil
if carry then
	local ok, err = pcall(function()
		local state = HttpService:JSONDecode(carry)
		carried = state.on
		for idx, value in state.options do -- before the switches: Auto sell must not start on the default lists
			Library.Options[idx]:SetValue(value)
		end
		for idx, value in state.on do
			if Library.Toggles[idx] then
				Library.Toggles[idx]:SetValue(value)
			end
		end
	end)
	print("[spear] back after the realm change" .. (ok and "" or ", switches lost: " .. tostring(err)))
end

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running = false
	table.clear(on)
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	if sentTarget ~= ownTarget then
		R.SetSetting:FireServer("ThrowTarget", ownTarget)
	end
	task.spawn(function()
		finishThrow()
		call("MittenCarrot", "Release") -- gives the place on the line back
	end)
end

Library:OnUnload(function()
	stopAll()
	getgenv().spearHatchStop = nil
end)

getgenv().spearHatchStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().spearHatchStop = nil
end
