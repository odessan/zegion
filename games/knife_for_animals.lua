--[[ Knife for Animals -- throws, trains, upgrades and claims on its own (103535523451445)

     CATCH    : throws at the best animal in reach, about one catch every 3s, with no throw animation at all
     TRAIN    : stands on your training dummy and takes every x2 bubble
     both on  : timed blocks, train X seconds, catch Y seconds, repeat
     LUCKY    : uses the Lucky Throws you already own
     BUY      : dummy, knives, pen slots; cheapest affordable first, cash only
     ANIMALS  : equip best, sell the weakest above a bag size you set
     CLAIMS   : playtime gifts, daily reward, index rewards, daily missions, like codes

     Teleports between your dummy and the throwing deck (~65 studs, two hops). Everything else is
     a remote that works from anywhere.

     How it works (probed through zbridge, 2026-12-19, v613):
       ThrowStage("enter" / "leave")   on the deck; the server sets the ThrowSlot attribute
       KnifeThrow("throw", {id, from, to})   the server answers in ~0.1s on CatchResult; the animal is in
                                       the bag then. The flight, the film and the reveal are only client
       a refused throw                 "TooSoon": the wait after a catch is that knife's flight time (longer for
                                       a further animal) plus ~1.3s. A try within ~0.65s of the last one gets no answer at all
       TreadmillTap(offer)             the x2 bubble: offer = the TreadmillTapOffer attribute, new every ~6s
       UpgradeTreadmill                from anywhere, but refused while you stand on the dummy
       Upgrade (pen) / BaitAction / EquipBest / Sell / ClaimAll / Claim / RedeemCode / LuckyCast   from anywhere
     KnifeStage (client) pins you on the deck, draws the knife and scopes the camera: it looks like the
       server undoing a teleport. It is switched off while the farm runs and back on when it stops.
     PROBED AND DEAD: throws past your reach, throws while on the dummy, throws with the knife put away
       (no answer, 0 of 12), cooldown reset by leave + enter.
     NOT BUILT: merging. FusePets answers "Move closer to the Merge Machine!" and this map has no machine.
     NOT WIRED: anything for Robux (auto throw, triple throw, instant hatch, lucky packs).

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().knifeAnimalsStop() ]]

-- config ---------------------------------------------------------------------
local TRAIN_FOR = 60 -- seconds per training block; the panel changes it
local CATCH_FOR = 60 -- seconds per catching block; the panel changes it
local THROW_PAUSE = 1.4 -- seconds after the knife's own flight time before the next throw; raise if many show as refused
local RETRY_GAP = 0.85 -- seconds between tries after that; under ~0.65 a try is ignored and restarts the wait
local BUBBLE_DELAY = 0.6 -- seconds before taking a bubble (it lasts 4)
local HOP = 40 -- longest single teleport, held live; a longer trip is cut into hops of this
local HOP_SETTLE = 0.12 -- after a hop, for the server to see the new position
local BAG_KEEP = 50 -- sell the weakest above this many animals in the bag; the panel changes it
local SHOP_EVERY = 2 -- seconds between shop / animals passes
local REFUSED_WAIT = 45 -- leave a refused purchase alone for this long
local CODES_EVERY = 900 -- seconds before a code that is not open yet is tried again
local CALL_TIMEOUT = 5 -- a remote that has not answered by now counts as refused
local AFK_EVERY = 240 -- seconds between fake key presses; the game rejoins you after ~15 min without input

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().knifeAnimalsStop then
	getgenv().knifeAnimalsStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local R = RS:WaitForChild("Remotes", 10)
local G = RS:WaitForChild("Shared", 10) and RS.Shared:WaitForChild("Game", 10)
if not R or not G then
	warn("[knife] this is not Knife for Animals, or it has not loaded: no Remotes / Shared.Game")
	return
end
local data = require(G.Data).client -- data() is the whole save
local Config = require(G.ContentConfig)
local Scale = require(G.AnimalScale)
local Bait = require(G.Bait)
local PenSlots = require(G.PenSlots)
local Stage = require(G.ThrowStage)
local Missions = require(G.DailyMissions)
local Playtime = require(G.PlaytimeGifts)
local Daily = require(G.DailyRewards)
local LikeCodes = require(G.LikeCodes)
local ThrowXp = require(G.ThrowXp)
local FishingCast = require(G.FishingCast) -- the knife's flight time by distance
local Controllers = player:WaitForChild("PlayerScripts"):WaitForChild("Client"):WaitForChild("Controllers")
local Field = require(Controllers.FieldController)
local KnifeStage = require(Controllers.KnifeStage)
local CatchToast = require(Controllers.CatchToast)

local running = true
local on = {} -- every toggle's state, by its Idx
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local stats = { caught = 0, best = 0, bubbles = 0 }
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end
local function attr(name)
	return player:GetAttribute(name)
end
local function jitter(s, f)
	return s * (1 + (math.random() * 2 - 1) * (f or 0.25))
end

local function fmt(n)
	local units = { "", "K", "M", "B", "T", "Qd", "Qn", "Sx", "Sp", "Oc", "No", "Dc" }
	local i = 1
	while n >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return (i == 1 and "%.0f%s" or "%.2f%s"):format(n, units[i])
end
assert(fmt(999) == "999" and fmt(2600000) == "2.60M")

local function waitFor(test, seconds)
	local t0 = os.clock()
	while not test() do
		if os.clock() - t0 > seconds then
			return false
		end
		task.wait()
	end
	return true
end

-- InvokeServer with a deadline: a call the server never answers must not park a loop.
local function call(name, ...)
	local args, reply = table.pack(...), nil
	task.spawn(function()
		reply = table.pack(pcall(R[name].InvokeServer, R[name], table.unpack(args, 1, args.n)))
	end)
	waitFor(function()
		return reply
	end, CALL_TIMEOUT)
	if reply and reply[1] then
		return reply[2]
	end
	return nil
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

local function hopTo(pos)
	for _ = 1, 20 do
		local root = rootPart()
		if not root then
			return false
		end
		local d = pos - root.Position
		local last = d.Magnitude <= HOP
		player.Character:PivotTo(CFrame.new(last and pos or root.Position + d.Unit * HOP) * root.CFrame.Rotation)
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(jitter(HOP_SETTLE))
		if last then
			return true
		end
	end
	return false
end

local function padSpot()
	local map = workspace:FindFirstChild("Map")
	local bases = map and map:FindFirstChild("Bases")
	local base = bases and bases:FindFirstChild(tostring(attr("BaseName")))
	local mill = base and base:FindFirstChild("_Treadmill")
	local box = mill and mill:FindFirstChild("BoundingBoxPart")
	return box and box.Position + Vector3.new(0, 1, 0) or nil
end

local function offPad()
	if attr("OnTreadmill") then
		R.ExitTreadmill:FireServer()
		return waitFor(function()
			return not attr("OnTreadmill")
		end, 2)
	end
	return true
end

-- no animation ---------------------------------------------------------------
-- KnifeStage draws the knife, scopes the camera and pins you; the CatchResult handlers play the flight
-- films and reveals. All of it is client only, so the catch is the same without it.
local muted = false
local quieted, catchConn = {}, nil
local result -- the latest CatchResult
local hidden = {} -- knife part -> its own transparency
local function showKnife()
	for p, t in hidden do
		p.Transparency = t
	end
	table.clear(hidden)
end
local function setMuted(state)
	if state == muted then
		return
	end
	muted = state
	local ok, err = pcall(KnifeStage.setEnabled, not state)
	if not ok then
		warn("[knife] KnifeStage.setEnabled threw:", err)
	end
	if state then
		pcall(function()
			for _, c in getconnections(R.CatchResult.OnClientEvent) do
				c:Disable()
				table.insert(quieted, c)
			end
		end)
		catchConn = R.CatchResult.OnClientEvent:Connect(function(r)
			result = r
		end)
		if attr("ThrowSlot") then
			task.wait(1) -- it was mid-stage: it fades out and lets go of you
		end
	else
		showKnife()
		catchConn:Disconnect()
		for _, c in quieted do
			pcall(c.Enable, c)
		end
		table.clear(quieted)
	end
end

-- The server ignores every throw made without the knife in hand, so it stays equipped and is only made
-- invisible on this screen, with the arm-out pose stopped. The tool itself is empty: what you see is a
-- model in workspace.KnifeViews welded to your hand, one per player.
local function hideKnife()
	local char = player.Character
	local views = workspace:FindFirstChild("KnifeViews")
	if not char then
		return
	end
	for _, view in views and views:GetChildren() or {} do
		local grip = view.Name == "Hand" and view:FindFirstChild("KnifeViewGrip", true)
		if grip and (grip.Part0 and grip.Part0:IsDescendantOf(char) or grip.Part1 and grip.Part1:IsDescendantOf(char)) then
			for _, p in view:GetDescendants() do
				if p:IsA("BasePart") and p.Transparency < 1 then
					hidden[p] = p.Transparency
					p.Transparency = 1
				end
			end
		end
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local animator = hum and hum:FindFirstChildOfClass("Animator")
	local pose = char:FindFirstChild("toolnone", true)
	local anim = pose and pose:FindFirstChildOfClass("Animation")
	if animator and anim then
		for _, track in animator:GetPlayingAnimationTracks() do
			if track.Animation and track.Animation.AnimationId == anim.AnimationId then
				track:Stop(0)
			end
		end
	end
end

-- animals --------------------------------------------------------------------
local function incomeOf(c)
	local a = Config.Animals[c.assetId]
	return a and Scale.itemIncome(a, c) or 0
end

-- What the bag holds against the pen: the bag weakest first, the pen's weakest (0 while a pen slot is
-- empty, since anything improves that).
local function split(list, capacity, income)
	local bag, placed, floor = {}, 0, math.huge
	for id, c in list do
		if c.kind == "Pet" then
			local i = income(c)
			if c.state == "Placed" then
				placed += 1
				floor = math.min(floor, i)
			elseif c.state == "Inventory" then
				table.insert(bag, { id = id, income = i })
			end
		end
	end
	table.sort(bag, function(a, b)
		return a.income < b.income
	end)
	return bag, placed < capacity and 0 or floor
end

-- How many of the weakest to sell: never one that beats the pen, never below `keep`.
local function sellable(bag, floor, keep)
	local n = 0
	for i = 1, #bag - keep do
		if bag[i].income >= floor then
			break
		end
		n = i
	end
	return n
end
do
	local function c(state, i)
		return { kind = "Pet", state = state, i = i }
	end
	local list = { a = c("Placed", 5), b = c("Inventory", 1), d = c("Inventory", 9), e = c("Inventory", 2) }
	local function inc(x)
		return x.i
	end
	local bag, floor = split(list, 1, inc)
	assert(floor == 5 and bag[1].income == 1 and bag[3].income == 9)
	assert(sellable(bag, floor, 0) == 2 and sellable(bag, floor, 2) == 1 and sellable(bag, floor, 9) == 0)
	assert(sellable(bag, select(2, split(list, 2, inc)), 0) == 0) -- a pen slot is free: sell nothing
end

local equipAt, equippedFor = 0, nil
local function animalPass(d)
	local bag, floor = split(data.collectibles(), PenSlots.capacity(d), incomeOf)
	local top = bag[#bag]
	if on.EquipBest and top and top.income > floor then
		if os.clock() >= equipAt then
			-- the same animal still waiting after an equip means the game will not place it: slow down
			equipAt = os.clock() + (equippedFor == top.id and 60 or 6)
			equippedFor = top.id
			local before = attr("IncomeRate") or 0
			R.PetEquipmentAction:FireServer("EquipBest")
			task.wait(1.2)
			print(("[knife] equipped best: $%s/s -> $%s/s"):format(fmt(before), fmt(attr("IncomeRate") or 0)))
		end
		return -- what counts as weak is about to change
	end
	if on.SellWeak then
		local n = sellable(bag, floor, attr("BackpackFull") and math.min(BAG_KEEP, #bag - 10) or BAG_KEEP)
		local sold = 0
		for i = 1, math.min(10, n) do
			if not (running and on.SellWeak) then
				break
			end
			R.PetEquipmentAction:FireServer("Sell", bag[i].id)
			sold += 1
			task.wait(jitter(0.35))
		end
		if sold > 0 then
			note(("sold %d weak animals"):format(sold))
			print(("[knife] sold %d weak animals (under $%s/s), %d were in the bag"):format(sold, fmt(floor), #bag))
		end
	end
end

-- shop -----------------------------------------------------------------------
local refused = {} -- label -> when to try it again
local shopping = false
-- Buys the cheapest next upgrade you can pay. Returns true when it needs you off the dummy first.
local function shopPass(d)
	local rows = {}
	local dummy, base = data.treadmillLevel(), data.baseLevel()
	local function add(flag, label, price, buy, grounded)
		if on[flag] and price and price <= d.coins and os.clock() >= (refused[label] or 0) then
			table.insert(rows, { label = label, price = price, buy = buy, grounded = grounded })
		end
	end
	local mill, slot = Config.Progression.TreadmillLevels[dummy + 1], Config.Progression.BaseLevels[base + 1]
	add("BuyDummy", "training dummy " .. dummy + 1, mill and mill.CashCost, function()
		R.ProgressionAction:FireServer("UpgradeTreadmill")
		return waitFor(function()
			return data.treadmillLevel() > dummy
		end, 2)
	end, true)
	add("BuySlots", "pen level " .. base + 1, slot and slot.CashCost, function()
		R.PetEquipmentAction:FireServer("Upgrade")
		return waitFor(function()
			return data.baseLevel() > base
		end, 2)
	end)
	local knife = Bait.bestToBuy(d) -- the best affordable one: skipping tiers is allowed and cheaper
	add("BuyKnives", tostring(knife), knife and Bait.price(knife), function()
		local got = call("BaitAction", "Buy", knife)
		return type(got) == "table" and got.ok
	end)
	table.sort(rows, function(a, b)
		return a.price < b.price
	end)
	local row = rows[1]
	if not row then
		return false
	end
	if row.grounded and attr("OnTreadmill") then
		return true
	end
	if shopping then
		return false
	end
	shopping = true
	local ok, got = pcall(row.buy)
	shopping = false
	if ok and got then
		note("bought " .. row.label)
		print(("[knife] bought %s for $%s"):format(row.label, fmt(row.price)))
	else
		refused[row.label] = os.clock() + REFUSED_WAIT
		note(row.label .. " was refused")
		warn(("[knife] %s refused: %s"):format(row.label, tostring(got)))
	end
	return false
end

-- claims ---------------------------------------------------------------------
local claimAt = {} -- claim -> when to try it again
local function due(key, wait)
	if os.clock() < (claimAt[key] or 0) then
		return false
	end
	claimAt[key] = os.clock() + wait
	return true
end

local codeDone = {}
local function codePass()
	local names = { Config.Likes.FirstCode }
	for _, goal in Config.Likes.Goals do
		table.insert(names, LikeCodes.name(goal))
	end
	for _, name in names do
		if not running or not on.Codes then
			return
		end
		if not codeDone[name] then
			local got = call("RedeemCode", name)
			local kind = type(got) == "table" and got.kind or tostring(got)
			if kind == "CodeBusy" then
				task.wait(jitter(2))
				got = call("RedeemCode", name)
				kind = type(got) == "table" and got.kind or tostring(got)
			end
			codeDone[name] = kind == "CodeRedeemed" or kind == "CodeUsed" or kind == "CodeExpired"
			if kind == "CodeRedeemed" then
				note("redeemed " .. name)
			end
			print(("[knife] code %s: %s"):format(name, kind))
			task.wait(jitter(1.5))
			if kind == "CodeNotYet" then
				return -- codes open in order of likes: the rest are not open either
			end
		end
	end
end

local function claimPass(d)
	local now = workspace:GetServerTimeNow()
	if on.Gifts then
		for i, gift in Playtime.state(d, now).gifts do
			if gift.ready and not gift.claimed and due("gift" .. i, 60) then
				local got = call("PlaytimeAction", "Claim", i)
				note("playtime gift " .. i)
				print(("[knife] playtime gift %d: %s"):format(i, type(got) == "table" and tostring(got.ok or got.reason) or tostring(got)))
				task.wait(jitter(0.8))
			end
		end
		if Daily.state(d.dailyRewards, now).ready and due("daily", 60) then
			local got = call("DailyRewardAction", "Claim")
			print("[knife] daily reward:", type(got) == "table" and tostring(got.ok or got.reason) or tostring(got))
		end
	end
	if on.IndexRewards then
		local claimed, new = data.claimedIndexRewards(), 0
		for species in data.discoveredSpecies() do
			new += claimed[species] and 0 or 1
		end
		if new > 0 and due("index", 30) then
			R.IndexAction:FireServer("ClaimAll")
			print(("[knife] index: claimed %d new animals"):format(new))
		end
	end
	if on.Missions and Missions.unlocked(d) then
		local s = Missions.sanitize(d.dailyMissions)
		if s.period == Missions.period(now) then
			for i = 1, Missions.SLOTS do
				if Missions.claimable(s, i) and due("mission" .. i, 60) then
					local got = call("DailyMissionAction", "Claim", i)
					note("daily mission " .. i)
					print(("[knife] mission %d: %s"):format(i, type(got) == "table" and tostring(got.ok or got.reason) or tostring(got)))
					task.wait(jitter(0.8))
				end
			end
		end
	end
end

-- farm -----------------------------------------------------------------------
local function totalXp() -- the ThrowXp attribute alone starts over at each level
	return ThrowXp.total(attr("ThrowLevel") or 1, attr("ThrowXp") or 0)
end

local function train(seconds, keepGoing)
	step("to the dummy")
	if attr("ThrowSlot") then
		R.ThrowStage:FireServer("leave")
	end
	local t0, xp0, b0 = os.clock(), totalXp(), stats.bubbles
	local seen, misses = nil, 0
	note("training")
	while running and keepGoing() and os.clock() - t0 < seconds do
		step("training")
		local spot, root = padSpot(), rootPart()
		if not spot or not root then
			note(spot and "waiting for your character" or "your base has no training dummy yet")
			task.wait(1)
		elseif not attr("OnTreadmill") then
			hopTo(spot)
			local onIt = waitFor(function()
				return attr("OnTreadmill")
			end, 1.5)
			misses = onIt and 0 or misses + 1
			if misses == 4 then
				warn("[knife] the dummy does not take us: OnTreadmill stays off")
			end
		else
			local offer = attr("TreadmillTapOffer")
			if offer and offer ~= seen then
				seen = offer
				task.wait(jitter(BUBBLE_DELAY, 0.5))
				R.TreadmillTap:FireServer(offer)
				stats.bubbles += 1
			end
			-- dummies and pen slots are refused while standing here: step off, buy, the loop steps back on
			local d = data()
			if d and shopPass(d) and offPad() then
				step("buying off the dummy")
				shopPass(data())
			end
			task.wait(0.2)
		end
	end
	step("off the dummy")
	offPad()
	print(("[knife] trained %.0fs: +%s XP, %d bubbles, range level %s"):format(
		os.clock() - t0,
		fmt(totalXp() - xp0),
		stats.bubbles - b0,
		tostring(attr("ThrowLevel"))
	))
end

local function enterDeck()
	local lane = Stage.lane()
	if not lane then
		return false
	end
	for slot = 1, Stage.slotCount(lane.halfWidth) do
		hopTo(Stage.spot(lane, slot).Position + Vector3.new(0, 3, 0))
		R.ThrowStage:FireServer("enter")
		if waitFor(function()
			return attr("ThrowSlot")
		end, 1) then
			return true
		end
	end
	return false
end

local skip = {} -- animal id -> when it may be aimed at again (caught, or the server said miss)
local function bestTarget()
	local best, income = nil, -1
	for _, x in Field.list() do
		if x.reachable and x.root and os.clock() >= (skip[x.id] or 0) then
			local a = Config.Animals[x.speciesId]
			if a and a.IncomePerSecond > income then
				best, income = x, a.IncomePerSecond
			end
		end
	end
	return best
end

-- What CatchToast.show takes. Its own handler is muted with the reveal, so it is fed by hand.
local function toastFor(r)
	local a = Config.Animals[r.speciesId] or {}
	local color = Config.Rarities[a.Rarity] and Config.Rarities[a.Rarity].Text
	if typeof(color) == "ColorSequence" then
		color = color.Keypoints[#color.Keypoints].Value
	end
	local name = a.DisplayName or tostring(r.speciesId)
	if type(r.mutationName) == "string" and r.mutationName ~= "" then
		name = r.mutationName .. " " .. name
	end
	return {
		name = name:upper(),
		nameColor = typeof(color) == "Color3" and color or nil,
		mutation = type(r.mutation) == "string" and r.mutation or nil,
		odds = (tonumber(r.oneIn) or 0) >= 2 and "1 in " .. fmt(r.oneIn) or nil,
		tag = "$" .. fmt(r.income or 0) .. "/s",
	}
end

local readyAt, luckyAt = 0, 0
local function catch(seconds, keepGoing)
	step("to the deck")
	note("to the deck")
	local t0, c0 = os.clock(), stats.caught
	if not offPad() then
		warn("[knife] could not step off the dummy")
	end
	local silent, refusals, ignored = 0, 0, 0
	while running and keepGoing() and os.clock() - t0 < seconds do
		step("catching")
		local root = rootPart()
		if attr("BackpackFull") then
			note("the bag is full: turn on Sell the weakest, or sell some")
			break
		elseif not root then
			note("waiting for your character")
			task.wait(1)
		elseif not attr("ThrowSlot") then
			if not enterDeck() then
				note("no free spot on the deck")
				task.wait(2)
			end
		else
			hideKnife()
			if on.Lucky and (attr("LuckyCasts") or 0) > 0 and not attr("LuckyArmed") and os.clock() >= luckyAt then
				luckyAt = os.clock() + 5
				R.LuckyCast:FireServer("Use")
				print(("[knife] lucky throw armed, %d left"):format(attr("LuckyCasts") - 1))
			end
			task.wait(math.max(0, readyAt + math.random() * 0.5 - os.clock()))
			local target = bestTarget()
			if not target then
				note("no animal in reach")
				task.wait(0.5)
			else
				result = nil
				local distance = (target.root.Position - root.Position).Magnitude
				R.KnifeThrow:FireServer("throw", {
					id = target.id,
					from = root.Position + Vector3.new(0, 1.5, 0),
					to = target.root.Position,
				})
				local gap = jitter(RETRY_GAP, 0.12)
				local sent = os.clock()
				waitFor(function()
					return result
				end, gap)
				local r = result
				if r and r.caught then
					readyAt, silent = sent + FishingCast.flight(distance) + THROW_PAUSE, 0
					skip[target.id] = os.clock() + 30
					stats.caught += 1
					stats.best = math.max(stats.best, r.income or 0)
					note(("caught %s ($%s/s)"):format(tostring(r.speciesId), fmt(r.income or 0)))
					if on.Toast then
						pending.toast = toastFor(r)
					end
					print(("[knife] caught %s %s $%s/s"):format(tostring(r.rarity), tostring(r.speciesId), fmt(r.income or 0)))
				else
					if r then
						refusals += 1
					else
						silent, ignored = silent + 1, ignored + 1
						print(("[knife] no answer: %s zone %s at %s"):format(target.speciesId, tostring(target.order), tostring(target.root.Position)))
						if silent % 4 == 0 then
							skip[target.id] = os.clock() + 10 -- gone, or just out of reach: try another
						end
						if silent == 16 then
							warn("[knife] 16 throws with no answer, taking the spot again")
							silent = 0
							R.ThrowStage:FireServer("leave")
							task.wait(0.5)
						end
					end
					task.wait(math.max(0, gap - (os.clock() - sent)))
				end
			end
		end
	end
	if next(skip) then
		for id, t in skip do
			if os.clock() >= t then
				skip[id] = nil
			end
		end
	end
	print(("[knife] caught %d in %.0fs, %d refused, %d ignored"):format(stats.caught - c0, os.clock() - t0, refusals, ignored))
end

task.spawn(function()
	local turn = "train"
	while running do
		local ok, err = pcall(function()
			if not (on.Train or on.Catch) then
				step("idle")
				if muted then
					offPad()
					if attr("ThrowSlot") then
						R.ThrowStage:FireServer("leave")
					end
					setMuted(false)
					note("idle")
				end
				task.wait(0.3)
				return
			end
			setMuted(true)
			local both = on.Train and on.Catch
			if both and turn == "train" or not on.Catch then
				train(both and TRAIN_FOR or math.huge, function()
					return on.Train and (both and on.Catch or not both and not on.Catch)
				end)
				turn = "catch"
			else
				catch(both and CATCH_FOR or math.huge, function()
					return on.Catch and (both and on.Train or not both and not on.Train)
				end)
				turn = "train"
				if not both and attr("BackpackFull") then
					task.wait(2)
				end
			end
		end)
		if not ok then
			warn("[knife] farm cycle threw:", err)
			task.wait(2)
		end
	end
end)

-- upgrades, animals and claims: none of these move the character
task.spawn(function()
	while running do
		for _, row in { { "shop", shopPass }, { "animals", animalPass }, { "claims", claimPass } } do
			local d = data()
			if running and d then
				local ok, err = pcall(row[2], d)
				if not ok then
					warn(("[knife] %s pass threw:"):format(row[1]), err)
				end
			end
		end
		task.wait(jitter(SHOP_EVERY))
	end
end)

task.spawn(function()
	while running do
		if on.Codes and due("codes", CODES_EVERY) then
			local ok, err = pcall(codePass)
			if not ok then
				warn("[knife] code pass threw:", err)
			end
		end
		task.wait(1)
	end
end)

-- anti-AFK: the game's own timer only hears real input events, so press a key nothing is bound to
task.spawn(function()
	local VirtualInput = game:GetService("VirtualInputManager")
	while running do
		local ok, err = pcall(function()
			VirtualInput:SendKeyEvent(true, Enum.KeyCode.F13, false, game)
			task.wait(0.1)
			VirtualInput:SendKeyEvent(false, Enum.KeyCode.F13, false, game)
		end)
		if not ok then
			warn("[knife] anti-AFK key failed:", err)
		end
		local t0 = os.clock()
		while running and os.clock() - t0 < AFK_EVERY do
			task.wait(1)
		end
	end
end)

-- watchdog: a parked farm thread cannot report itself
task.spawn(function()
	while running do
		task.wait(5)
		if mark ~= "idle" and os.clock() - markAt > 25 then
			warn(("[knife] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Knife for Animals", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local function toggle(box, idx, text, tip)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = function(state)
			on[idx] = state
		end,
	})
end
local function number(box, idx, text, tip, default, low, high, set)
	box:AddInput(idx, {
		Text = text,
		Tooltip = tip,
		Default = tostring(default),
		Numeric = true,
		Finished = true,
		Callback = function(value)
			set(math.clamp(tonumber(value) or default, low, high))
		end,
	})
end

local Tab = Window:AddTab("Main", "target")
local Farm = Tab:AddLeftGroupbox("Farm", "target")
toggle(Farm, "Catch", "Auto catch", "Throws at the best animal in reach, about one every 3s. No knife, no scope, no flight, no reveal.")
toggle(Farm, "Train", "Auto train", "Stands on your training dummy and takes every x2 bubble.")
Farm:AddLabel("With both on it trains, then catches, then repeats:", true)
number(Farm, "TrainFor", "Train for (seconds)", "Length of one training block.", TRAIN_FOR, 5, 3600, function(n)
	TRAIN_FOR = n
end)
number(Farm, "CatchFor", "Catch for (seconds)", "Length of one catching block.", CATCH_FOR, 5, 3600, function(n)
	CATCH_FOR = n
end)
toggle(Farm, "Lucky", "Use Lucky Throws", "Arms the Lucky Throws you already own, one per catch. Never buys any.")
on.Toast = true -- Default = true does not fire the callback
Farm:AddToggle("Toast", {
	Text = "Show what I caught",
	Tooltip = "The game's own catch toast: animal, odds, income.",
	Default = true,
	Callback = function(state)
		on.Toast = state
	end,
})

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
Buy:AddLabel("Cheapest affordable first. Cash only.", true)
toggle(Buy, "BuyDummy", "Training dummy", "The next dummy as soon as you can pay. Steps off the dummy for a second to buy.")
toggle(Buy, "BuyKnives", "Knives", "The best knife you can pay; skips the tiers below it.")
toggle(Buy, "BuySlots", "Pen slots", "One more animal earning per level.")

local Pets = Tab:AddRightGroupbox("Animals", "paw-print")
toggle(Pets, "EquipBest", "Equip best", "Puts your best earners in the pen whenever the bag holds a better one.")
toggle(Pets, "SellWeak", "Sell the weakest", "Sells bag animals that earn less than the weakest in your full pen, weakest first. Cannot be undone.")
number(Pets, "BagKeep", "Keep in the bag", "Sells only above this many animals.", BAG_KEEP, 0, 240, function(n)
	BAG_KEEP = math.floor(n)
end)

local Claims = Tab:AddLeftGroupbox("Claims", "gift")
toggle(Claims, "Gifts", "Playtime and daily gifts", "Claims each gift when it is ready.")
toggle(Claims, "IndexRewards", "Index rewards", "Claims the reward of every newly found animal.")
toggle(Claims, "Missions", "Daily missions", "Claims finished missions. The game unlocks them at 52.9M total XP.")
toggle(Claims, "Codes", "Redeem codes", "Tries the like codes, and again every 15 minutes for new ones.")

local conns = {}
local nowNote, nextStrip = "idle", 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	if pending.now then
		nowNote, pending.now = pending.now, nil
	end
	if pending.toast then
		local toast = pending.toast
		pending.toast = nil
		local ok, err = pcall(CatchToast.show, toast)
		if not ok then
			warn("[knife] the game's toast threw:", err)
		end
	end
	local t = os.clock()
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	pcall(Window.SetStatus, Window, {
		{ "Level", tostring(attr("ThrowLevel")) },
		{ "Income", "$" .. fmt(attr("IncomeRate") or 0) .. "/s" },
		{ "Caught", ("%d (best $%s/s)"):format(stats.caught, fmt(stats.best)) },
		{ "Bubbles", tostring(stats.bubbles) },
		{ "Now", nowNote },
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("KnifeForAnimals", {})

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
	if attr("OnTreadmill") then
		R.ExitTreadmill:FireServer()
	end
	if attr("ThrowSlot") then
		R.ThrowStage:FireServer("leave")
	end
	setMuted(false)
end

Library:OnUnload(function()
	stopAll()
	getgenv().knifeAnimalsStop = nil
end)

getgenv().knifeAnimalsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().knifeAnimalsStop = nil
end
