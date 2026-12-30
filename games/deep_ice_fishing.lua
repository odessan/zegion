--[[ Deep Ice Fishing -- fish, train, equip, sell, buy, quests and gifts on their own (83591035318004)

     FISH     : casts, hooks the best fish on the list, skips the reveal; about 5s a catch at 2.6K depth
     TRAIN    : stands on your gym pad and takes every 2x bubble
                both on = train until the minutes are up or a new zone opens, then fish for its minutes
     LURE     : keeps the lure you picked on the line; buys the next one when it runs out
     LIMIT    : never fishes deeper than the zone you pick
     EQUIP    : the game's own Equip Best after new catches
     SELL     : spare fish of the ticked rarities, mutations you keep are never sold
     BUY      : gym, rods and base slots, the cheapest of the ticked ones first. Cash only.
     CAPTAIN  : takes and hands in the captain's chapters, fishing in the zone each one asks for
     CLAIMS   : hourly and daily Christmas quests, the daily gift, Santa's presents, event fish

     A fish is spare only when your base is full and it earns no more than the worst fish in it.

     RightControl opens / closes the panel (so does the Zegion logo).

     How it works (probed through zbridge, 2026-12-30, v392). All in ReplicatedStorage.Remotes:
       Fishing "Cast" -> events "Cast" {t0, dur} and "Fish" [{id, f}]; "Hook", id is ignored until the dive
         ends (t0 + dur, server time) -> "Hooked"; "Skip", 999 -> "Done". Cast works within ~24 studs of the
         hole and never while the Training attribute is set.
       Training starts by itself on the pad, ends with Training "Leave". "Boost", TrainBubble doubles it for 3s.
       PenAction "sell", id / "equipBest" and Shop "Upgrade", "gym" work from the hole and the pad. The first
         two are refused from Cast to Done (attribute Fishing set), so they run between casts.
       EquipRod(i) buys only inside the rod shop ring; Shop "Upgrade", "base" and "gym" only near their
         boards (the gym's is 21 studs from the hole, so farming never has to move for it).
       Gift "Daily" pays only beside the present (refused from the hole).
       Shop "Cap", depth (0 = off) is the game's own depth limit; the captain's shallower chapters use it too.
     PROBED AND DEAD: hooking during the dive, casting while training, casting from 40 studs, EquipRod from
       the hole, new bubbles by stepping off and on the pad.
       A monster (the Shipbreaker, captain chapter 7) sends no fish list: Fishing goes to "film" for ~30s.
     NOT SEEN LIVE YET: the Frostmaw and Present Fish events, waiting out a monster's scene (written after the
       only one was caught), Anti-AFK stopping a kick.
     Not wired: anything for Robux, the Snowflake shop, the favourite-the-game gift.

     Stop: getgenv().deepIceStop() ]]

-- config ---------------------------------------------------------------------
local HOP = 140 -- longest single teleport in studs; 150 was the most ever tested, so do not raise it
local SETTLE = 0.35 -- after a teleport, before the server is asked for anything; raise if casts are refused
local CAST_WAIT = 0.35 -- for the server's reply to one Cast before it is sent again
local HOOK_GAP = 0.13 -- between two Hook sends
local SKIP_GAP = 0.12 -- between two Skip sends
local SCENE_MAX = 60 -- longest wait for a catch to finish; most take 2s, the Shipbreaker's scene about 30s
local CAST_GAP = 0.25-- after a catch, before the next cast
local BOOST_DELAY = 0.5 -- before a 2x bubble is taken; it lives 3.5s
local SELL_EVERY = 5 -- catches between two sales; selling holds up the next cast for a moment
local PASS_GAP = 3 -- seconds between captain / claim passes
local CALL_GAP = 0.3 -- seconds between two calls of one pass
local REFUSED_WAIT = 60 -- leave a refused purchase or claim alone for this long
local CALL_TIMEOUT = 6 -- a remote that has not answered by now counts as refused
local ROD_SPOT = Vector3.new(0, 0, -36) -- inside the rod shop's half of the harbour ring
local BOARD_REACH = 18 -- studs from the gym or slot board to step to; accepted at 30, refused near 50
local BOARD_NEAR = 26 -- already this close to the board = buy from here
local GIFT_REACH = 5 -- studs from the daily present; the game's own radius is 8.5

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer

if getgenv and getgenv().deepIceStop then
	getgenv().deepIceStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local R = ReplicatedStorage:WaitForChild("Remotes", 10)
if not (R and R:FindFirstChild("PenAction") and R:FindFirstChild("Fishing")) then
	warn("[ice] this is not Deep Ice Fishing, or it has not loaded: no Remotes.PenAction")
	return
end
local Shared = ReplicatedStorage.Shared
local FishConfig = require(Shared.FishConfig)
local ChristmasConfig = require(Shared.ChristmasConfig)
local CaptainConfig = require(Shared.CaptainConfig)
local GiftConfig = require(Shared.GiftConfig)
local LakeEvents = require(Shared.LakeEvents)
local RodConfig = require(Shared.RodConfig)

local running = true
local on = {} -- toggle idx -> state
local sellRarity, keepMutation = {}, {} -- name -> true
local lureId = ChristmasConfig.LURES[1].id
local limitZone = 1
local trainMinutes, fishMinutes = 5, 5
local stats = { caught = 0, sold = 0, earned = 0, boosts = 0 }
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
	return s * (1 + (math.random() * 2 - 1) * (f or 0.25))
end
local function attr(name)
	return player:GetAttribute(name)
end

local function fmt(n)
	local units = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No" }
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
local function call(name, ...)
	local args, reply = table.pack(...), nil
	task.spawn(function()
		reply = table.pack(pcall(R[name].InvokeServer, R[name], table.unpack(args, 1, args.n)))
	end)
	local t0 = os.clock()
	while not reply and os.clock() - t0 < CALL_TIMEOUT do
		task.wait()
	end
	if not reply then
		return false, "timeout"
	end
	return reply[1] and reply[2], reply[3]
end

local refused = {} -- key -> when to try again
local function ready(key)
	return os.clock() >= (refused[key] or 0)
end
local function bench(key, why)
	refused[key] = os.clock() + REFUSED_WAIT
	print(("[ice] %s refused: %s"):format(key, tostring(why)))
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

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

local function flat(a, b)
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude
end

-- Only the farm thread below calls this, so nothing else ever fights it for the character.
local function goTo(target, near)
	local root = rootPart()
	if not root then
		return false
	end
	if flat(root.Position, target) <= (near or 2) then
		return true
	end
	repeat
		local here = root.Position
		local left = (target - here) * Vector3.new(1, 0, 1)
		local hop = left.Magnitude > HOP and left.Unit * HOP or left
		root.CFrame = root.CFrame.Rotation + here + hop
		task.wait(SETTLE)
		root = rootPart()
		if not root or not running then
			return false
		end
		-- a hop that was undone ends the trip instead of repeating it forever
	until flat(root.Position, target) <= 6 or flat(root.Position, here) < hop.Magnitude * 0.5
	return flat(root.Position, target) <= 6
end

local function holeSpot()
	return (FishConfig.baseFrame(attr("Base")) * CFrame.new(FishConfig.STAND)).Position
end
local function trainSpot()
	return (FishConfig.trainFrame(attr("Base")) * CFrame.new(FishConfig.TRAIN.stand)).Position
end

-- depth ----------------------------------------------------------------------
-- A cap near the bottom of a zone: the list only shows fish around the depth you reach.
local function capFor(zone)
	local from = FishConfig.BIOMES[zone].gate
	local nextZone = FishConfig.BIOMES[zone + 1]
	if not nextZone or (attr("Depth") or 0) < nextZone.gate then
		return 0 -- not past it yet, nothing to hold back
	end
	return math.floor(from + (nextZone.gate - from) * 0.9)
end
local function tighter(a, b) -- 0 means no cap
	return a == 0 and b or b == 0 and a or math.min(a, b)
end
assert(tighter(0, 700) == 700 and tighter(700, 0) == 700 and tighter(900, 700) == 700 and tighter(0, 0) == 0)

local function captainNeed()
	if not on.Captain or not attr("CodAccepted") then
		return nil
	end
	local chapter = CaptainConfig.CHAPTERS[attr("CodChapter") or 0]
	local need = chapter and chapter.need
	if not need or not need.zone or need.zone > FishConfig.zoneOf(attr("Depth") or 0) then
		return nil
	end
	if (attr("CodProgress") or 0) >= need.n then
		return nil
	end
	if need.stat == "event" and CaptainConfig.eventsOn() and not LakeEvents.current() then
		return nil
	end
	return need
end

local ownCap = attr("DepthCap") or 0 -- what you had set, put back when nothing here needs a cap
local capTouched = false
local function setCap(cap)
	if math.abs((attr("DepthCap") or 0) - cap) < 1 then
		return
	end
	capTouched = true
	R.Shop:FireServer("Cap", cap)
	waitFor(1, function()
		return math.abs((attr("DepthCap") or 0) - cap) < 1
	end)
	print(("[ice] depth cap -> %s"):format(cap == 0 and "off" or fmt(cap)))
end
local function wantedCap()
	local cap = on.Limit and capFor(limitZone) or ownCap
	local need = captainNeed()
	return need and tighter(cap, capFor(need.zone)) or cap
end

-- farm -----------------------------------------------------------------------
-- One thread owns the character: fishing, training and every errand run in turn, never at once.
local function leaveTraining()
	if attr("Training") then
		R.Training:FireServer("Leave")
		waitFor(2, function()
			return not attr("Training")
		end)
	end
end

local lastBubble = nil
local function trainSlice()
	step("train")
	if not attr("Training") or not goTo(trainSpot(), 3) then
		goTo(trainSpot())
		local started = waitFor(3, function()
			return attr("Training") ~= nil
		end)
		if not started then
			note("the pad did not start training, trying again")
			task.wait(2)
			return
		end
	end
	note("training")
	local t0 = os.clock()
	while running and os.clock() - t0 < 1 do
		local bubble = attr("TrainBubble")
		if bubble and bubble ~= lastBubble then
			lastBubble = bubble
			task.wait(jitter(BOOST_DELAY, 0.4))
			R.Training:FireServer("Boost", bubble)
			stats.boosts += 1
			print(("[ice] 2x bubble taken at depth %s"):format(fmt(attr("Depth") or 0)))
		end
		task.wait(0.1)
	end
end

local function lurePass()
	if attr("LureOff") then
		call("Christmas", "LureOn", true)
	end
	if (attr("LureLeft") or 0) > 0 and attr("Lure") == lureId then
		return
	end
	if not ready("lure " .. lureId) then
		return
	end
	if (attr("Lure_" .. lureId) or 0) > 0 then
		local ok, why = call("Christmas", "Equip", lureId)
		if ok == false then
			bench("lure " .. lureId, why)
		end
		return
	end
	local lure
	for _, row in ChristmasConfig.LURES do
		if row.id == lureId then
			lure = row
		end
	end
	if (attr("Cash") or 0) < ChristmasConfig.lurePrice(lure, attr("LureBase")) then
		return
	end
	local ok, why = call("Christmas", "BuyLure", lureId)
	if ok then
		print("[ice] bought " .. lure.name)
	else
		bench("lure " .. lureId, why)
	end
end

local got = {} -- fishing event name -> payload, cleared before each cast
table.insert(conns, R.Fishing.OnClientEvent:Connect(function(kind, payload)
	got[kind] = payload or true
end))

local rank = {}
for i, name in FishConfig.RARITIES do
	rank[name] = i
end

-- Highest income first. A wrapped fish has no config row and is worth more than any (10+ Snowflakes, lures);
-- while the captain wants something, his kind of fish goes before both.
local function worth(entry, need)
	local fish = FishConfig.Fish[entry.f]
	if not fish then
		return entry.f == "PresentFish" and 1e30 or 0
	end
	local score = fish.income or 0
	if need and fish.home == FishConfig.BIOMES[need.zone].id then
		if need.stat ~= "rare" then
			score += 1e31
		elseif fish.rarity == "Rare" then
			score += 2e31
		elseif (rank[fish.rarity] or 0) > rank.Rare then
			score += 1e31
		end
	end
	return score
end

local function skipScene()
	local t0 = os.clock()
	while running and not got.Done and os.clock() - t0 < SCENE_MAX do
		R.Fishing:FireServer("Skip", 999)
		task.wait(jitter(SKIP_GAP))
	end
end

local misses = 0
local function castOnce()
	step("cast: getting to the hole")
	leaveTraining()
	if not goTo(holeSpot(), 6) then
		note("could not reach the hole, trying again")
		task.wait(1)
		return
	end
	if on.Lure then
		step("cast: lure")
		lurePass()
	end
	local need = captainNeed()
	step("cast")
	table.clear(got)
	local t0 = os.clock()
	repeat
		R.Fishing:FireServer("Cast")
		waitFor(CAST_WAIT, function()
			return got.Cast
		end)
	until got.Cast or not running or os.clock() - t0 > 3
	waitFor(2, function()
		return got.Fish
	end)
	local cast, list = got.Cast, got.Fish
	if attr("Fishing") == "film" and not got.Hooked then
		-- a monster (the captain's Shipbreaker) takes the hook by itself: no list, a long scene
		step("monster scene")
		note("a monster took the hook")
		skipScene()
		misses = 0
		stats.caught += 1
		print("[ice] caught a monster")
		return
	end
	if type(cast) ~= "table" or type(list) ~= "table" or #list == 0 then
		misses += 1
		R.Fishing:FireServer("Leave") -- a cast left over from a re-paste blocks new ones
		note("cast refused, trying again")
		print(("[ice] cast refused (%d in a row)"):format(misses))
		task.wait(jitter(math.min(misses, 5)))
		return
	end
	table.sort(list, function(a, b)
		return worth(a, need) > worth(b, need)
	end)
	step("dive")
	note(("fishing, %d on the list"):format(#list))
	while running and workspace:GetServerTimeNow() < cast.t0 + cast.dur do
		task.wait()
	end
	step("hook")
	local pick, sent = 1, 0
	t0 = os.clock()
	while running and not got.Hooked and os.clock() - t0 < 6 do
		R.Fishing:FireServer("Hook", list[pick].id)
		sent += 1
		if sent % 6 == 0 then
			pick = pick % #list + 1 -- this one swam off
		end
		task.wait(jitter(HOOK_GAP))
	end
	if not running then
		return
	end
	local hooked = got.Hooked
	if type(hooked) ~= "table" then
		misses += 1
		R.Fishing:FireServer("Leave")
		print(("[ice] lost: nothing took the hook in %d tries"):format(sent))
		task.wait(1)
		return
	end
	misses = 0
	step("reveal")
	skipScene()
	stats.caught += 1
	local fish = FishConfig.Fish[hooked.fish]
	local size = FishConfig.SIZES[hooked.size]
	local mutation = FishConfig.MUTATIONS[hooked.mut]
	local text = ("%s %s%s"):format(
		size and size.name or "?",
		mutation and mutation.name ~= "" and mutation.name .. " " or "",
		fish and fish.name or tostring(hooked.fish)
	)
	note("caught " .. text)
	print(("[ice] caught %s (%s)"):format(text, fish and fish.rarity or "?"))
	task.wait(jitter(CAST_GAP, 0.5))
	waitFor(1, function()
		return not attr("Fishing")
	end)
end

-- errands --------------------------------------------------------------------
local function highestRod()
	local owned, top = attr("Rods") or 1, 1
	for i = 1, #RodConfig do
		if math.floor(owned / 2 ^ (i - 1)) % 2 == 1 then
			top = i
		end
	end
	return top
end

-- A spot in reach of your own gym or slot board: where you stand if that is close enough, nil if it is not loaded.
local function boardSpot(gym)
	local here = rootPart()
	for _, board in CollectionService:GetTagged("UpgradeBoard") do
		if here and board:GetAttribute("Base") == attr("Base") and board:GetAttribute("Gym") == gym then
			if flat(here.Position, board.Position) <= BOARD_NEAR then
				return here.Position
			end
			local out = (holeSpot() - board.Position) * Vector3.new(1, 0, 1)
			return board.Position + out.Unit * BOARD_REACH
		end
	end
	return nil
end

-- Go, do it, and come back to where you stood when nothing else is going to move you on.
local function trip(spot, near, fn)
	local root = rootPart()
	local home = root and root.Position
	if home and flat(home, spot) > (near or 2) then
		leaveTraining()
	end
	local ok, why = goTo(spot, near), "could not get there"
	if ok then
		ok, why = fn()
	end
	if home and not (on.Fish or on.Train) then
		goTo(home)
	end
	return ok, why
end

local function buyPass()
	local options = {}
	if on.Gym then
		local level = attr("TrainLevel") or 0
		local spot = boardSpot(true)
		table.insert(options, {
			key = "gym",
			name = "gym level " .. level + 1,
			price = spot and FishConfig.trainPrice(level),
			spot = spot,
			buy = function()
				R.Shop:FireServer("Upgrade", "gym")
			end,
			done = function()
				return (attr("TrainLevel") or 0) > level
			end,
		})
	end
	if on.Rods then
		local i = highestRod() + 1
		local rod = RodConfig[i]
		if rod and not FishConfig.rodLocked(rod) then
			table.insert(options, {
				key = "rod",
				name = rod.name,
				price = rod.price,
				spot = ROD_SPOT,
				buy = function()
					R.EquipRod:FireServer(i)
				end,
				done = function()
					return highestRod() >= i
				end,
			})
		end
	end
	if on.Slots then
		local slots = attr("Slots") or 0
		local spot = boardSpot(false)
		table.insert(options, {
			key = "slot",
			name = "base slot " .. slots + 1,
			price = spot and FishConfig.SLOT_PRICE[slots + 1],
			spot = spot,
			buy = function()
				R.Shop:FireServer("Upgrade", "base")
			end,
			done = function()
				return (attr("Slots") or 0) > slots
			end,
		})
	end
	local best
	for _, o in options do
		if o.price and ready(o.key) and (not best or o.price < best.price) then
			best = o
		end
	end
	if not best or (attr("Cash") or 0) < best.price then
		return
	end
	step("buy " .. best.name)
	note("buying " .. best.name)
	local ok, why = trip(best.spot, nil, function()
		best.buy()
		return waitFor(2, best.done), best.name .. " at " .. fmt(best.price)
	end)
	if ok then
		print(("[ice] bought %s for %s"):format(best.name, fmt(best.price)))
	else
		bench(best.key, why)
	end
end

local function giftPass()
	if not GiftConfig.ready(player) or not ready("daily gift") then
		return
	end
	local scenery = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Scenery")
	local presents = scenery and scenery:FindFirstChild("ChristmasPresents")
	local present = presents and presents:FindFirstChild("DailyGift")
	if not present then
		bench("daily gift", "the present is not loaded")
		return
	end
	step("daily gift")
	note("opening the daily gift")
	local at = present:GetPivot().Position
	local spot = at - (at * Vector3.new(1, 0, 1)).Unit * GIFT_REACH -- on the lake side of it
	local ok, why = trip(spot, nil, function()
		return call("Gift", "Daily")
	end)
	if ok then
		print("[ice] daily gift opened")
	else
		bench("daily gift", why)
	end
end

local function sleighPass()
	local event, ends = LakeEvents.current()
	if event ~= "SleighDrop" then
		return
	end
	local spot, id = LakeEvents.drop(attr("Base"), ends, ChristmasConfig.now())
	if not spot or attr("LastSleigh") == id or not ready("present " .. id) then
		return
	end
	step("sleigh present")
	note("opening Santa's present")
	local before = attr("Snowflakes") or 0
	if trip(spot, 0.5, function()
		return waitFor(4, function()
			return attr("LastSleigh") == id
		end)
	end) then
		task.wait(0.2)
		print(("[ice] Santa's present: +%d Snowflakes"):format((attr("Snowflakes") or 0) - before))
	else
		bench("present " .. id, "it did not open")
	end
end

local function guarded(name, fn)
	local ok, err = pcall(fn)
	if not ok then
		warn(("[ice] %s threw: %s"):format(name, tostring(err)))
		task.wait(1)
	end
end

local phase = nil -- only while both toggles are on, so turning the second one on always starts with training
local function setPhase(name)
	phase = { name = name, since = os.clock(), zone = FishConfig.zoneOf(attr("Depth") or 0) }
	print(("[ice] %s next, zone %d"):format(name, phase.zone))
end

local function job()
	local event = LakeEvents.current()
	if on.EventFish and event and event ~= "SleighDrop" then
		return "fish"
	end
	if not (on.Fish and on.Train) then
		phase = nil
		return on.Fish and "fish" or on.Train and "train" or nil
	end
	if not phase then
		setPhase("train")
	end
	local spent = os.clock() - phase.since
	if phase.name == "train" then
		if spent > trainMinutes * 60 or FishConfig.zoneOf(attr("Depth") or 0) > phase.zone then
			setPhase("fish")
		end
	elseif spent > fishMinutes * 60 then
		setPhase("train")
	end
	return phase.name
end

-- base -----------------------------------------------------------------------
local bag = nil
table.insert(conns, R.Shop.OnClientEvent:Connect(function(kind, list)
	if kind == "Inventory" then
		bag = list
	end
end))

local function inventory()
	bag = nil
	R.Shop:FireServer("Inventory")
	waitFor(3, function()
		return bag
	end)
	return bag
end

-- Pure, so the rule that decides what is gone for good can be checked below.
local function spares(list, slots, rarities, keep)
	local placed, worst = 0, math.huge
	for _, fish in list do
		if fish.placed then
			placed += 1
			worst = math.min(worst, fish.income)
		end
	end
	local out = {}
	if placed < slots then
		return out
	end
	for _, fish in list do
		local row = FishConfig.Fish[fish.species]
		local mutation = FishConfig.MUTATIONS[fish.mutation or 1]
		if not fish.placed and fish.income <= worst and row and rarities[row.rarity] and mutation and not keep[mutation.name] then
			table.insert(out, fish)
		end
	end
	return out
end
do
	local species, row = next(FishConfig.Fish)
	local list = {
		{ id = 1, species = species, income = 10, mutation = 1, placed = true },
		{ id = 2, species = species, income = 10, mutation = 1 },
		{ id = 3, species = species, income = 11, mutation = 1 },
		{ id = 4, species = species, income = 5, mutation = 2 },
	}
	local tick, silver = { [row.rarity] = true }, { [FishConfig.MUTATIONS[2].name] = true }
	local sold = spares(list, 1, tick, silver)
	assert(#sold == 1 and sold[1].id == 2, "sell rule: only the spare, unmutated one")
	assert(#spares(list, 1, tick, {}) == 2, "sell rule: a mutation that is not kept goes too")
	assert(#spares(list, 2, tick, {}) == 0 and #spares(list, 1, {}, {}) == 0, "sell rule: base not full, rarity off")
end

-- The server refuses both of these while a line is down or a catch is on screen, so the farm thread runs
-- them between two casts instead of the pass loop below.
local equippedAt, equippedSlots = -1, 0
local function equipPass()
	if stats.caught == equippedAt and attr("Slots") == equippedSlots or attr("Fishing") then
		return
	end
	local caught, slots = stats.caught, attr("Slots")
	local before = attr("IncomeBase") or 0
	step("equip best")
	if not call("PenAction", "equipBest") then
		return -- true even when nothing better was in the bag; anything else is a refusal, so try again
	end
	equippedAt, equippedSlots = caught, slots
	task.delay(1, function()
		local after = attr("IncomeBase") or 0
		if after > before then
			print(("[ice] equip best: income %s -> %s"):format(fmt(before), fmt(after)))
		end
	end)
end

local soldAt, nextSell = -SELL_EVERY, 0
local function sellPass()
	if stats.caught - soldAt < SELL_EVERY and os.clock() < nextSell or attr("Fishing") then
		return
	end
	step("sell")
	local caught = stats.caught
	local list = inventory()
	if not list then
		return
	end
	soldAt, nextSell = caught, os.clock() + 30
	for _, fish in spares(list, attr("Slots") or math.huge, sellRarity, keepMutation) do
		if not (running and on.Sell) then
			return
		end
		step("sell " .. fish.species)
		if call("PenAction", "sell", fish.id) then
			stats.sold += 1
			stats.earned += FishConfig.sellValue(fish.income)
			print(("[ice] sold %s for %s"):format(fish.species, fmt(FishConfig.sellValue(fish.income))))
		end
		task.wait(jitter(CALL_GAP))
	end
end

local wasTraining = false
task.spawn(function()
	while running do
		if not (rootPart() and attr("Base")) then
			step("idle")
			task.wait(0.5)
			continue
		end
		-- Equip before Sell, so that what is left over really is spare
		if on.Equip then
			guarded("equip best", equipPass)
		end
		if on.Sell then
			guarded("sell", sellPass)
		end
		if on.Gym or on.Rods or on.Slots then
			guarded("buy", buyPass)
		end
		if on.Gift then
			guarded("daily gift", giftPass)
		end
		if on.Sleigh then
			guarded("sleigh", sleighPass)
		end
		guarded("depth cap", function()
			setCap(wantedCap())
		end)
		local what = job()
		if what == "fish" then
			guarded("cast", castOnce)
		elseif what == "train" then
			wasTraining = true
			guarded("train", trainSlice)
		else
			if wasTraining then
				leaveTraining()
				note("idle")
			end
			step("idle")
			task.wait(0.3)
		end
		if what ~= "train" then
			wasTraining = false
		end
		task.wait()
	end
end)

-- passes ---------------------------------------------------------------------
-- Nothing below moves you or needs the line up, so it runs alongside the farm.
local function captainPass()
	local chapter = CaptainConfig.CHAPTERS[attr("CodChapter") or 0]
	if not chapter or not ready("captain") then
		return
	end
	if attr("CodAccepted") then
		if (attr("CodProgress") or 0) < chapter.need.n then
			return
		end
		local ok, why = call("Captain", "HandIn")
		if not ok then
			bench("captain", why)
			return
		end
		print("[ice] captain: handed in " .. chapter.title)
		task.wait(jitter(CALL_GAP))
	end
	if CaptainConfig.CHAPTERS[attr("CodChapter") or 0] and not attr("CodAccepted") then
		call("Captain", "Talk")
	end
end

local function claimPass()
	local quests = HttpService:JSONDecode(attr("Quests") or "{}")
	for _, kind in { "hourly", "daily" } do
		local set = quests[kind]
		for i, id in set and set.ids or {} do
			local quest = ChristmasConfig.questById[id]
			local key = kind .. " quest " .. id
			if quest and not set.done[i] and (set.n[i] or 0) >= quest.goal and ready(key) then
				local ok, why = call("Christmas", "Claim", kind .. "|" .. i)
				if ok then
					print("[ice] quest claimed: " .. quest.text)
				else
					bench(key, why)
				end
				task.wait(jitter(CALL_GAP))
			end
		end
	end
end

task.spawn(function()
	local passes = {
		{ "Captain", captainPass },
		{ "Claims", claimPass },
	}
	while running do
		for _, pass in passes do
			if running and on[pass[1]] then
				guarded(pass[1], pass[2])
			end
		end
		task.wait(jitter(PASS_GAP))
	end
end)

-- watchdog: a parked farm thread cannot report itself
task.spawn(function()
	while running do
		task.wait(5)
		if mark ~= "idle" and os.clock() - markAt > 30 then
			warn(("[ice] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Deep Ice Fishing", statusBar = true })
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
local function minutes(box, idx, text, default, set)
	box:AddInput(idx, {
		Text = text,
		Default = tostring(default),
		Numeric = true,
		Finished = true,
		Callback = function(value)
			set(math.max(0.5, tonumber(value) or default))
		end,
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

local Tab = Window:AddTab("Main", "fish")
local Farm = Tab:AddLeftGroupbox("Farm", "fish")
toggle(Farm, "Fish", "Auto fish", "Casts, hooks the fish that earns the most and skips the reveal.")
toggle(Farm, "Train", "Auto train", "Trains on your gym pad and takes every 2x bubble.")
minutes(Farm, "TrainMinutes", "Minutes to train", trainMinutes, function(n)
	trainMinutes = n
end)
minutes(Farm, "FishMinutes", "Minutes to fish", fishMinutes, function(n)
	fishMinutes = n
end)
Farm:AddLabel("With both on it trains first, then fishes, and repeats. Reaching a new zone ends the training early.", true)

local lureNames, lureByName = {}, {}
for i, lure in ChristmasConfig.LURES do
	lureNames[i] = ("%s, %d min of income (%s)"):format(lure.name, lure.mins, lure.text)
	lureByName[lureNames[i]] = lure.id
end
toggle(Farm, "Lure", "Use lure", "Keeps the lure below on your line, 5 catches each. Fishes without one until you can pay, and the ticked purchases may spend the cash first.")
Farm:AddDropdown("LurePick", {
	Text = "Lure",
	Values = lureNames,
	Default = 1,
	Callback = function(name)
		lureId = lureByName[name] or lureId
	end,
})

local zoneNames, zoneByName = {}, {}
for i, zone in FishConfig.BIOMES do
	zoneNames[i] = zone.name
	zoneByName[zone.name] = i
end
toggle(Farm, "Limit", "Depth limit", "Never fishes deeper than the zone below. Off gives you back the limit you had set in the game.")
Farm:AddDropdown("LimitZone", {
	Text = "Deepest zone",
	Values = zoneNames,
	Default = 1,
	Callback = function(name)
		limitZone = zoneByName[name] or limitZone
	end,
})

local Fishes = Tab:AddLeftGroupbox("Your fish", "warehouse")
toggle(Fishes, "Equip", "Equip best", "Puts your best earners in the base after new catches.")
toggle(Fishes, "Sell", "Auto sell", "Sells spare fish of the ticked rarities. Cannot be undone.")
local mutationNames = {}
for i, mutation in FishConfig.MUTATIONS do
	if i > 1 then
		table.insert(mutationNames, mutation.name)
	end
end
picker(Fishes, "SellRarity", "Rarities to sell", FishConfig.RARITIES, { "Common", "Uncommon", "Rare" }, sellRarity)
picker(Fishes, "KeepMutation", "Mutations to keep", mutationNames, table.clone(mutationNames), keepMutation)
Fishes:AddLabel("Spare = your base is full and the fish earns no more than the worst one in it.", true)

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
toggle(Buy, "Gym", "Gym levels", "More depth per rep. The cheapest of the ticked purchases always goes first.")
toggle(Buy, "Rods", "Rods", "The next rod up. Steps over to the rod shop for a second.")
toggle(Buy, "Slots", "Base slots", "Room for one more fish. Steps over to the board for a second.")

local Rewards = Tab:AddRightGroupbox("Quests and gifts", "gift")
toggle(Rewards, "Captain", "Captain quests", "Takes and hands in his chapters. Fishes in the zone he asks for, even a shallower one, until it is done.")
toggle(Rewards, "Claims", "Christmas quests", "Claims hourly and daily quests once they are finished.")
toggle(Rewards, "Gift", "Daily gift", "Opens the present once it is ready, after 15 minutes of play each day.")

local Events = Tab:AddRightGroupbox("Events", "snowflake")
toggle(Events, "Sleigh", "Santa's presents", "Steps over to each present during Sleigh Drop, between two catches.")
toggle(Events, "EventFish", "Event fish", "Fishes through Frostmaw, Frost Sky and Present Fish, even when it is time to train.")

local Misc = Tab:AddRightGroupbox("Other", "settings")
toggle(Misc, "AntiAfk", "Anti-AFK", "Stops Roblox from kicking you after 20 idle minutes.", true)

local nowNote, nextStrip = "idle", 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	if pending.now then
		nowNote, pending.now = pending.now, nil
	end
	local t = os.clock()
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	local depth = attr("Depth") or 0
	pcall(Window.SetStatus, Window, {
		{ "Cash", ("$%s (+%s/s)"):format(fmt(attr("Cash") or 0), fmt(attr("Income") or 0)) },
		{ "Depth", ("%s, %s"):format(fmt(depth), FishConfig.BIOMES[FishConfig.zoneOf(depth)].name) },
		{ "Caught", tostring(stats.caught) },
		{ "2x", tostring(stats.boosts) },
		{ "Sold", ("%d ($%s)"):format(stats.sold, fmt(stats.earned)) },
		{ "Now", nowNote },
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- The game has no idle clock of its own, only Roblox's 20 minute kick.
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
Window:AddSettingsTab("DeepIceFishing", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running = false
	local fishing = mark == "cast" or mark == "dive" or mark == "hook"
	table.clear(on)
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	if fishing then
		R.Fishing:FireServer("Leave") -- or the line stays down and your own next cast is refused
	end
	if wasTraining and attr("Training") then
		R.Training:FireServer("Leave")
	end
	if capTouched then
		R.Shop:FireServer("Cap", ownCap)
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().deepIceStop = nil
end)

getgenv().deepIceStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().deepIceStop = nil
end
