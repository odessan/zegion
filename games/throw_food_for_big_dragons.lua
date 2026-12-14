--[[ Throw Food for Big Dragons -- throw, train, place, upgrade, sell, claim (98530552628966)

     THROW   : stands on the dock and throws the moment the server allows it (~5.2s a throw, always a
               "perfect" one). No meter, no flight, no reveal: the catch is in your bag 0.13s after the throw.
     LUCKY   : spends lucky throws you already own (x100 luck) on the next throw. Never buys any.
     STARLIGHT: spends starlight baits you already own, after the lucky throws (one boost a throw). The catch
               earns 55-450% of your best dragon, ~89% on average, whatever your reach or luck.
     TRAIN   : stands on your own weights and takes every x2 tap bonus. Throw and Train share your body, so
               switching one on switches the other off.
     PLACE   : the game's own Equip Best, pressed when an unplaced pet beats your weakest placed one.
     SELL    : unplaced pets that earn less than your weakest placed pet, only while the pen is full, never a
               rarity or mutation you ticked to keep. Permanent.
     UPGRADE : cheapest affordable of: next weights level, next bait, next pen. Cash only. Weights and pen
               need a short trip to their sign; bait is bought from where you stand.
     CLAIM   : index cash, daily missions, star quests, playtime gifts, daily reward, offline cash.

     How it works (probed through zbridge 2026-12-14, v278, throw level 128-144):
       ThrowStage:FireServer("enter") -> ThrowStage "spot" CFrame, attr ThrowSlot, a Food tool in hand
       FishingCast:FireServer("cast", {from, direction, distance, windup, bonus}) -> CatchResult {caught, ...}
     - Reach, bonus and origin are the server's: distance 12000, reach of area 19 and bonus 5000 all landed
       where a plain perfect throw does. So those arguments only have to be well formed.
     - Throw gap 5.15-5.34s (flight 3.9 + NextCatchGap 1 + ~0.3). Earlier is CatchResult reason "TooSoon",
       answered at most every 0.5s and free. windup 0 and leave + enter do not shorten it.
     - It only counts from the dock: from the base or the weights the same cast lands on "Ground".
     - Equip Best, single Sell, bait Buy and every claim here work from anywhere. Weights upgrade: refused at
       16 and 28 studs from the sign and while standing ON the weights, taken at 11. Pen: same at its sign.
     - Both are ignored without an answer until ~3s after a catch (2.4 and 2.9s silent, 3.4s taken).
     - The weights session outlives a teleport: only ExitTreadmill ends it.
     - A Sell fired ~0.16s after Equip Best was refused 3 times of 4: none refused with a 2s hold.
     - Weights: one StepReward per 0.5s; a tap doubles one step, an offer every ~5s (~5% more).
     - Movement: 40-55 stud teleports held, an 80 stud one was undone, a 30 studs/s glide was pulled back.
       So travel = jumps of at most JUMP studs, then walking if a jump does not hold.
     - The game's own throw screen opens by itself on the dock and takes the camera: muted through its own
       ThrowViewController.setEnabled(false) while Throw is on, restored once you are off the dock.
     PROBED AND DEAD: throws past your reach, a bigger bonus, a shorter gap, throwing while on the weights,
       SellInventoryItems away from the Sell stand, FreeGiftAction from afar (TooFar, needs the group too).
     MERGE (asked, not built): FusePets answers "Move closer to the Merge Machine!" and this version of the
       map has no Map.Shops.FuseMachine anywhere. Revisit if a machine shows up.
     PROBED, NOT ASKED FOR: throwing, then training through the gap (5 of 5 catches + 67% of full training).
     NOT WIRED (Robux): InstantHatch, LuckyCast buys, PackAction, playtime skip, star boosts.
     Not in the menu: PlaceInventoryItem (Equip Best covers it), autoSell settings (our Sell keeps what you
       tick), StarShop (spends event stars), IndexAction ClaimAnimal (ClaimAll covers it), walkSpeed.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().bigDragonsStop() ]]

-- config ---------------------------------------------------------------------
local THROW_GAP = 5.1 -- seconds after a catch before the next try; the server took none before ~5.15
local THROW_RETRY = 0.15 -- beat between tries once the gap is up
local STAGE_WAIT = 1.5 -- "enter" must answer with a spot inside this
local DOCK_LIFT = 2.91 -- root height over the spot the server hands out
local OFF_SPOT = 5 -- further than this from the spot: step back onto it
local JUMP = 50 -- longest single teleport; 55 held, 80 was undone. Lower it if you get pulled back
local JUMP_SETTLE = 0.35 -- how long after a jump to check it was kept
local WALK_MAX = 25 -- seconds of walking before a trip is given up
local SIGN_OFF = Vector3.new(0, 3, 10) -- where to stand for a sign: in range, and clear of the weights
local BUY_RETRY = 0.5 -- the server ignores sign purchases until ~3s after a catch, so keep asking
local BUY_CONFIRM = 8 -- the level must move inside this
local BUY_PARK = 60 -- a refused purchase is left alone this long
local BUY_EVERY = 2
local EQUIP_GAP = 7.5 -- the game's own Equip Best cooldown; 6.5 once got its "Wait 1s" toast
local EQUIP_SETTLE = 2 -- no selling this long after an Equip Best; raise if "sell refused" shows up
local SELL_GAP = 0.4 -- between single sells
local SELL_CONFIRM = 1.5
local CLAIM_EVERY = 30
local PLAYTIME_SLOTS = 12

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().bigDragonsStop then
	getgenv().bigDragonsStop() -- re-running must not stack a second panel/loop
end

local Remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
local Shared = ReplicatedStorage:WaitForChild("Shared", 10)
local Game = Shared and Shared:WaitForChild("Game", 10)
if not (Remotes and Game) then
	warn("[dragons] this is not Throw Food for Big Dragons (no Remotes / Shared.Game)")
	return
end
local Config = require(Game.ContentConfig)
local Data = require(Game.Data)
local Missions = require(Game.DailyMissions)
local Daily = require(Game.DailyRewards)

local running = true
local conns = {}

-- The game's own UI modules; optional, so a rename costs a toast or the mute, not the farm.
local function controller(name)
	local ok, mod = pcall(function()
		return require(player.PlayerScripts.Client.Controllers[name])
	end)
	if ok and type(mod) == "table" then
		return mod
	end
	warn("[dragons] controller not found: " .. name)
	return nil
end
local ThrowView = controller("ThrowViewController")
local CatchToast = controller("CatchToast")

-- notes ----------------------------------------------------------------------
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end
local function short(n)
	n = tonumber(n) or 0
	local units = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }
	local i = 1
	while math.abs(n) >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return (i == 1 and "%.0f%s" or "%.2f%s"):format(n, units[i])
end
assert(short(950) == "950" and short(1500) == "1.50K" and short(2e14) == "200.00T")

-- world ----------------------------------------------------------------------
local function save()
	local ok, d = pcall(function()
		return Data.client()
	end)
	return ok and type(d) == "table" and d or nil
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		return char:FindFirstChild("HumanoidRootPart"), hum
	end
	return nil
end

local function base()
	local map = workspace:FindFirstChild("Map")
	local bases = map and map:FindFirstChild("Bases")
	return bases and bases:FindFirstChild(tostring(player:GetAttribute("BaseName")))
end

-- The weights model is swapped on every upgrade, so look it up each time.
local function weightsSpot()
	local b = base()
	local model = b and b:FindFirstChild("_Treadmill")
	local box = model and model:FindFirstChild("BoundingBoxPart")
	return box and box.Position + Vector3.new(0, 0.9, 0)
end

local function signSpot(name)
	local b = base()
	local sign = b and b:FindFirstChild(name)
	local button = sign and sign:FindFirstChild("UpgradeButton")
	local top = button and button:FindFirstChild("ButtonTop")
	return top and top.Position + SIGN_OFF
end

local function put(pos)
	local root = rootPart()
	if root then
		root.CFrame = CFrame.new(pos) * root.CFrame.Rotation
		root.AssemblyLinearVelocity = Vector3.zero
	end
end

-- Jumps of at most JUMP studs, each checked; a jump that is undone twice hands the rest to walking.
local function travel(goal, alive)
	local undone = 0
	while alive() and undone < 2 do
		local root = rootPart()
		if not root then
			return false
		end
		local from = root.Position
		local d = goal - from
		if d.Magnitude < 4 then
			return true
		end
		local to = d.Magnitude <= JUMP and goal or from + d.Unit * JUMP
		put(to)
		task.wait(JUMP_SETTLE)
		root = rootPart()
		if not root then
			return false
		end
		if (root.Position - to).Magnitude > 8 then
			undone += 1
		end
	end
	local t0, sent = os.clock(), 0
	while alive() and os.clock() - t0 < WALK_MAX do
		local root, hum = rootPart()
		if not root then
			return false
		end
		local flat = goal - root.Position
		if Vector3.new(flat.X, 0, flat.Z).Magnitude < 4 then
			return true
		end
		if os.clock() - sent > 1 then
			sent = os.clock()
			hum:MoveTo(goal)
		end
		task.wait(0.1)
	end
	return false
end

-- pets -----------------------------------------------------------------------
local function incomeOf(pet)
	return tonumber(pet:GetAttribute("IncomePerSecond")) or 0
end

-- PetInventory holds the UNPLACED pets only, EquippedPets the placed ones.
local function unplaced()
	local f = player:FindFirstChild("PetInventory")
	return f and f:GetChildren() or {}
end

-- Lowest placed income, how many are placed, how many fit.
local function pen()
	local f = player:FindFirstChild("EquippedPets")
	local low, n = math.huge, 0
	for _, p in ipairs(f and f:GetChildren() or {}) do
		n += 1
		low = math.min(low, incomeOf(p))
	end
	return low, n, tonumber(player:GetAttribute("PetCapacity")) or math.huge
end

local keepRarity, keepMutation = {}, {}

-- Pure, so the rule that deletes pets can be checked right here.
local function sellable(income, rarity, mutations, lowest, penFull, keepR, keepM)
	if not penFull or income <= 0 or income >= lowest or rarity == nil or keepR[rarity] then
		return false
	end
	for id in pairs(keepM) do
		if string.find(mutations or "", id, 1, true) then
			return false
		end
	end
	return true
end
assert(sellable(5, "Common", "", 10, true, {}, {}))
assert(not sellable(5, "Common", "", 10, false, {}, {})) -- pen has room
assert(not sellable(10, "Common", "", 10, true, {}, {})) -- as good as a placed one
assert(not sellable(5, "Secret", "", 10, true, { Secret = true }, {}))
assert(not sellable(5, "Common", "Ruby", 10, true, {}, { Ruby = true }))
assert(not sellable(0, "Common", "", 10, true, {}, {})) -- income not replicated yet

-- farm -----------------------------------------------------------------------
local stats = { throws = 0, best = 0, bestName = "-", last = "-", since = os.clock(), sold = 0, soldCash = 0 }
local mode -- "throw" | "train" | nil: what the body is for
local luckyOn, starOn, toastOn, buyOn = false, false, false, false
local muted = false
local atDock = false
local spot -- the dock spot the server gave us
local result -- last CatchResult
local errand -- { sign, action, key }: a purchase that needs the body

table.insert(conns, Remotes.ThrowStage.OnClientEvent:Connect(function(kind, _, cf)
	if kind == "spot" and typeof(cf) == "CFrame" then
		spot = cf.Position + Vector3.new(0, DOCK_LIFT, 0)
	end
end))
local notice -- why a sign purchase was refused; too far or mid-throw is silence
table.insert(conns, Remotes.PlayerNotification.OnClientEvent:Connect(function(kind)
	if kind == "NotEnoughMoney" then -- sells and claims talk on this remote too
		notice = kind
	end
end))
table.insert(conns, Remotes.CatchResult.OnClientEvent:Connect(function(r)
	if type(r) == "table" then
		result = r
	end
end))

local function mute(on)
	if ThrowView and muted ~= on and type(ThrowView.setEnabled) == "function" then
		muted = on
		pcall(ThrowView.setEnabled, not on)
	end
end

-- Walking or jumping away does not end training: the server keeps you "on the weights" until told.
local function leaveWeights()
	if player:GetAttribute("OnTreadmill") then
		Remotes.ExitTreadmill:FireServer()
		task.wait(0.2)
	end
end

-- Off the dock first, then unmute: the game opens its throw screen for anyone standing there.
local function leaveDock()
	if not atDock then
		return
	end
	atDock = false
	Remotes.ThrowStage:FireServer("leave")
	local root = rootPart()
	if root and spot and (root.Position - spot).Magnitude < 15 then
		put(spot - Vector3.new(0, 0, 25)) -- the game's own "leave" spot
		task.wait(JUMP_SETTLE)
	end
	mute(false)
end

local function toDock(alive)
	step("enter the dock")
	mute(true)
	leaveWeights()
	spot, result = nil, nil
	atDock = true
	Remotes.ThrowStage:FireServer("enter")
	local t0 = os.clock()
	while not spot and os.clock() - t0 < STAGE_WAIT do
		task.wait()
	end
	if not spot then
		return false
	end
	return travel(spot, alive)
end

local function showCatch(r)
	local animal = Config.Animals[r.speciesId]
	local name = animal and animal.DisplayName or tostring(r.speciesId)
	local full = table.concat({ r.size or "", r.mutationName or "", name }, " "):gsub("^%s+", ""):gsub("%s+", " ")
	local income = tonumber(r.income) or 0
	stats.throws += 1
	stats.last = ("%s $%s/s"):format(full, short(income))
	if income > stats.best then
		stats.best, stats.bestName = income, full
	end
	print(("[dragons] caught %s (%s) $%s/s in %s%s  #%d"):format(full, tostring(r.rarity), short(income), tostring(r.areaId), r.lucky and " LUCKY" or r.starlight and " STARLIGHT" or "", stats.throws))
	if toastOn and CatchToast and type(CatchToast.show) == "function" then
		pcall(CatchToast.show, { name = string.upper(full), mutation = r.mutation, tag = r.lucky and "LUCKY!" or r.starlight and "STARLIGHT!" or "CAUGHT!" })
	end
end

local function owned(attr)
	return tonumber(player:GetAttribute(attr)) or 0
end

local function arm(name, remote, verb, flag)
	step("arm a " .. name)
	remote:FireServer(verb)
	local t0 = os.clock()
	while not player:GetAttribute(flag) and os.clock() - t0 < 1 do
		task.wait()
	end
end

local lastCatch = 0
local warnedReason = {}
local function throwOnce(alive)
	if player:GetAttribute("BackpackFull") then
		step("idle")
		note("bag full: turn on Sell weak pets, or sell some")
		task.wait(1)
		return
	end
	local root = rootPart()
	if not root then
		atDock = false
		task.wait(0.5)
		return
	end
	if not atDock or not spot or not player:GetAttribute("ThrowSlot") then
		if not toDock(alive) then
			note("could not get onto the dock, retrying")
			warn("[dragons] dock not reached, at", tostring(root.Position))
			task.wait(1)
			return
		end
	elseif (root.Position - spot).Magnitude > OFF_SPOT then
		step("back onto the spot")
		travel(spot, alive)
	end
	local left = THROW_GAP - (os.clock() - lastCatch)
	if left > 0 then
		step("wait for the next throw")
		task.wait(math.min(left, 0.25)) -- short naps, so an errand or a stop gets in
		return
	end
	-- One boost a throw. Lucky first: a starlight dragon earns a share of your best one, and lucky throws raise it.
	if not player:GetAttribute("LuckyArmed") and not player:GetAttribute("StarlightArmed") then
		if luckyOn and owned("LuckyCasts") > 0 then
			arm("lucky throw", Remotes.LuckyCast, "Use", "LuckyArmed")
		elseif starOn and owned("StarlightBaits") > 0 then
			arm("starlight bait", Remotes.StarlightBait, "Arm", "StarlightArmed")
		end
	end
	step("throw")
	root = rootPart()
	if not root then
		return
	end
	Remotes.FishingCast:FireServer("cast", {
		from = root.Position,
		direction = Vector3.new(0, 0, 1),
		distance = math.clamp(spot.Z * -1 + (tonumber(player:GetAttribute("ThrowPower")) or 18), 40, 12000),
		windup = 0,
		bonus = 20, -- the meter's top, i.e. "PERFECT"
	})
	local t0 = os.clock()
	while not result and os.clock() - t0 < THROW_RETRY do
		task.wait()
	end
	local r = result
	if not r then
		return -- answered at most every 0.5s, or late: the next beat picks it up
	end
	result = nil -- only once read, or a late catch goes unreported
	if r.caught then
		lastCatch = os.clock()
		note("caught " .. tostring(r.speciesId))
		showCatch(r)
	elseif r.reason ~= "TooSoon" then
		local why = tostring(r.reason)
		note("throw refused: " .. why)
		if not warnedReason[why] then
			warnedReason[why] = true
			warn("[dragons] throw refused:", why, "at", tostring(root.Position))
		end
		atDock = why ~= "Ground" and atDock -- "Ground" = the server does not see us on the dock
		lastCatch = os.clock()
	end
end

local lastOffer
local trained = false -- Auto train put us on the weights
local function trainOnce(alive)
	leaveDock()
	trained = true
	if not player:GetAttribute("OnTreadmill") then
		step("to the weights")
		local pos = weightsSpot()
		if not pos or not travel(pos, alive) then
			note("cannot reach your weights, retrying")
			task.wait(1)
			return
		end
		local t0 = os.clock()
		while alive() and not player:GetAttribute("OnTreadmill") and os.clock() - t0 < 2 do
			task.wait(0.05)
		end
		if not player:GetAttribute("OnTreadmill") then
			-- already inside the box, so nothing touches it: step out and back in
			put(pos + Vector3.new(0, 0, 12))
			task.wait(JUMP_SETTLE)
			return
		end
	end
	step("idle") -- standing here is the job, not a stall
	note("training")
	local offer = player:GetAttribute("TreadmillTapOffer")
	if offer and offer ~= lastOffer then
		lastOffer = offer
		Remotes.TreadmillTap:FireServer(offer)
	end
	task.wait(0.1)
end

-- upgrades -------------------------------------------------------------------
local parked = {} -- key -> clock until which a refused purchase is left alone
local priceOfBait
do
	local ok, Bait = pcall(require, Game.Bait)
	if ok and type(Bait) == "table" and type(Bait.price) == "function" then
		priceOfBait = Bait.price -- nil = "coming soon"
	end
end

-- The cheapest of the three next steps. Price order is the game's own progression order, and nothing can starve.
local function nextBuy(d)
	local list = {}
	local P = Config.Progression
	local w = P.TreadmillLevels[(d.treadmillLevel or 1) + 1]
	if w and w.CashCost then
		table.insert(list, { key = "weights", cost = w.CashCost, sign = "TreadmillSign", action = "UpgradeTreadmill", field = "treadmillLevel", name = "weights " .. (d.treadmillLevel + 1) })
	end
	local b = P.BaseLevels[(d.baseLevel or 1) + 1]
	if b and b.CashCost then
		table.insert(list, { key = "pen", cost = b.CashCost, sign = "BaseSign", action = "UpgradeBase", field = "baseLevel", name = "pen " .. (d.baseLevel + 1) })
	end
	local top = 0
	for i, bait in ipairs(Config.Baits) do
		if d.foodsOwned and d.foodsOwned[bait.Id] then
			top = i
		end
	end
	local nb = Config.Baits[top + 1]
	local cost = nb and nb.Price
	if nb and priceOfBait then
		local ok, v = pcall(priceOfBait, nb.Id)
		if ok then
			cost = v
		end
	end
	if nb and cost and cost > 0 then
		table.insert(list, { key = "bait", cost = cost, id = nb.Id, name = nb.DisplayName })
	end
	local best
	for _, row in ipairs(list) do
		if (parked[row.key] or 0) < os.clock() and (not best or row.cost < best.cost) then
			best = row
		end
	end
	return best
end

-- InvokeServer has no timeout: run it aside and give up on a clock.
local function ask(remote, ...)
	local args, out, done = { ... }, nil, false
	task.spawn(function()
		local ok, r = pcall(function()
			return remote:InvokeServer(unpack(args))
		end)
		out, done = ok and r or nil, true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < 5 do
		task.wait(0.05)
	end
	return type(out) == "table" and out or {}
end

local function bought(row, ok, why)
	if ok then
		print(("[dragons] bought %s for $%s"):format(row.name, short(row.cost)))
		note("bought " .. row.name)
	else
		parked[row.key] = os.clock() + BUY_PARK
		warn(("[dragons] %s refused (%s): trying again in %ds"):format(row.name, tostring(why or "no change"), BUY_PARK))
	end
end

-- Runs on the body thread, so a trip to a sign never fights the farm for the character.
local function runErrand(row, alive)
	step("buy " .. row.name)
	note("going to buy " .. row.name)
	local root = rootPart()
	local home = not mode and root and root.Position -- nothing else will put you back
	leaveDock()
	leaveWeights()
	local pos = signSpot(row.sign)
	if not pos or not travel(pos, alive) then
		bought(row, false, "sign not reached")
		return
	end
	local d = save()
	local before = d and d[row.field]
	local t0, ok, asked = os.clock(), false, 0
	notice = nil
	while running and before and not ok and not notice and os.clock() - t0 < BUY_CONFIRM do
		if os.clock() - asked > BUY_RETRY then -- silence = the last throw is still in flight: ask again
			asked = os.clock()
			Remotes.ProgressionAction:FireServer(row.action)
		end
		task.wait(0.05)
		d = save()
		ok = d ~= nil and d[row.field] > before
	end
	root = rootPart()
	local why = notice or ("no answer, %d studs off"):format(root and (root.Position - pos).Magnitude or -1)
	bought(row, ok, why)
	if home then
		travel(home, alive)
	end
end

-- body thread: the only thing that moves the character ------------------------
local trip -- a manual Go button
local function tripAlive()
	return running and not mode
end

task.spawn(function()
	while running do
		local m = mode
		local function alive()
			return running and mode == m
		end
		local ok, err = pcall(function()
			if trip then
				local t = trip
				trip = nil
				step("trip")
				leaveDock()
				leaveWeights()
				note(travel(t.pos, tripAlive) and "at " .. t.name or "could not reach " .. t.name)
			elseif errand then
				local row = errand
				runErrand(row, alive)
				errand = nil
			elseif m == "throw" then
				throwOnce(alive)
			elseif m == "train" then
				trainOnce(alive)
			else
				leaveDock()
				if trained then -- only our own session: training by hand is left alone
					trained = false
					leaveWeights()
				end
				step("idle")
				task.wait(0.1)
			end
		end)
		if not ok then
			errand = nil
			warn("[dragons] body loop threw:", err)
			task.wait(1)
		end
		task.wait()
	end
end)

-- loops that never move you ---------------------------------------------------
local equipOn, sellOn, claimOn = false, false, false

local function every(seconds, isOn, name, fn)
	task.spawn(function()
		while running do
			if isOn() then
				local ok, err = pcall(fn)
				if not ok then
					warn("[dragons] " .. name .. " threw:", err)
				end
			end
			task.wait(seconds)
		end
	end)
end

every(BUY_EVERY, function()
	return buyOn and not errand
end, "upgrade", function()
	local d = save()
	local row = d and nextBuy(d)
	if not row or (d.coins or 0) < row.cost then
		pending.next = row and ("%s $%s"):format(row.name, short(row.cost)) or "-"
		return
	end
	if row.key == "bait" then
		local r = ask(Remotes.BaitAction, "Buy", row.id)
		bought(row, r.ok == true, r.reason)
	else
		errand = row
	end
end)

local lastEquip = 0
local function betterWaiting()
	local low, n, cap = pen()
	for _, p in ipairs(unplaced()) do
		local inc = incomeOf(p)
		if inc > 0 and (n < cap or inc > low) then
			return true
		end
	end
	return false
end

every(1, function()
	return equipOn and os.clock() - lastEquip > EQUIP_GAP
end, "equip best", function()
	if not betterWaiting() then
		return
	end
	lastEquip = os.clock()
	local before = tonumber(player:GetAttribute("IncomeRate")) or 0
	Remotes.PetEquipmentAction:FireServer("EquipBest")
	task.wait(1.5)
	local now = tonumber(player:GetAttribute("IncomeRate")) or 0
	if now ~= before then
		print(("[dragons] equip best: $%s/s -> $%s/s"):format(short(before), short(now)))
	end
end)

every(1, function()
	return sellOn
end, "sell", function()
	for _, pet in ipairs(unplaced()) do
		if not (running and sellOn) then
			return
		end
		-- sells were refused ~0.16s into an Equip Best: let the swap finish before judging anything
		while running and sellOn and os.clock() - lastEquip < EQUIP_SETTLE do
			task.wait(0.1)
		end
		if not sellOn then
			return
		end
		-- read again for every pet: an Equip Best mid-sweep moves the bar
		local low, n, cap = pen()
		local inc = incomeOf(pet)
		if pet.Parent and sellable(inc, pet:GetAttribute("Rarity"), pet:GetAttribute("MutationIds"), low, n >= cap, keepRarity, keepMutation) then
			local value = tonumber(pet:GetAttribute("SellValue")) or 0
			local label = tostring(pet:GetAttribute("DisplayName") or pet.Value)
			Remotes.PetEquipmentAction:FireServer("Sell", pet.Name)
			local t0 = os.clock()
			while pet.Parent and os.clock() - t0 < SELL_CONFIRM do
				task.wait(0.05)
			end
			if pet.Parent then
				warn(("[dragons] sell refused: %s (now in %s)"):format(label, pet.Parent.Name))
				task.wait(5)
				return
			end
			stats.sold += 1
			stats.soldCash += value
			print(("[dragons] sold %s ($%s/s, weakest placed $%s/s) for $%s"):format(label, short(inc), short(low), short(value)))
			task.wait(SELL_GAP)
		end
	end
end)

local function claimAll()
	local d = save()
	if not d then
		return
	end
	local now = workspace:GetServerTimeNow()
	local function report(what, r)
		if r.ok == true then
			print("[dragons] claimed " .. what)
		end
	end
	for id in pairs(d.discoveredSpecies or {}) do
		if not (d.claimedIndexRewards and d.claimedIndexRewards[id]) then
			Remotes.IndexAction:FireServer("ClaimAll")
			break
		end
	end
	local ok, m = pcall(Missions.sanitize, d.dailyMissions)
	if ok and m and m.period == Missions.period(now) then
		for i = 1, Missions.SLOTS do
			if Missions.claimable(m, i) then
				report("daily mission " .. i, ask(Remotes.DailyMissionAction, "Claim", i))
			end
		end
	end
	for i, done in ipairs(d.starQuests and d.starQuests.track or {}) do
		if not done then
			report("star quest " .. i, ask(Remotes.StarQuestAction, "Claim", i)) -- "NotDone" is free
		end
	end
	local claimed = d.playtime and d.playtime.claimed or {}
	for i = 1, PLAYTIME_SLOTS do
		if not (claimed[i] or claimed[tostring(i)]) then
			report("playtime gift " .. i, ask(Remotes.PlaytimeAction, "Claim", i))
			break -- they unlock in order: the first unclaimed one decides
		end
	end
	local daily = d.dailyRewards
	if daily and (daily.claimedAt or 0) + Daily.COOLDOWN_SECONDS <= now then
		report("daily reward", ask(Remotes.DailyRewardAction, "Claim"))
	end
	if (d.offlineCash or 0) > 0 then
		Remotes.OfflineCashAction:FireServer("Claim")
	end
end
every(CLAIM_EVERY, function()
	return claimOn
end, "claim", claimAll)

-- watchdog: a parked body thread cannot report itself
task.spawn(function()
	local warned = 0
	while running do
		task.wait(5)
		if mark ~= "idle" and os.clock() - markAt > 30 and os.clock() - warned > 30 then
			warned = os.clock()
			warn(("[dragons] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Throw Food for Big Dragons", statusBar = true })
if not Window then
	running = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	return -- panel_obsidian.lua already said why
end

-- A Multi dropdown hands over a map; a config restore can hand over a list.
local function ticked(picked)
	local out = {}
	for k, v in pairs(picked or {}) do
		if type(k) == "number" then
			out[v] = true
		elseif v then
			out[k] = true
		end
	end
	return out
end
assert(ticked({ "a" }).a and ticked({ a = true }).a and not ticked({ a = false }).a)

local Tab = Window:AddTab("Main", "egg")
local Farm = Tab:AddLeftGroupbox("Farm", "target")
local throwToggle, trainToggle

-- Throw and Train share the body: switching one on switches the other off. The SetValue re-enters the other
-- callback with false, which only clears `mode` if it still belongs to that row.
local function setMode(name, state, other)
	if state then
		mode = name
		stats.since, stats.throws = os.clock(), 0
		if other and other.Value then
			other:SetValue(false)
		end
	elseif mode == name then
		mode = nil
		note("stopped")
	end
end

throwToggle = Farm:AddToggle("Throw", {
	Text = "Auto throw",
	Tooltip = "Stands on the dock and throws every ~5.2s (the server's limit), always a perfect throw, with no cutscene.",
	Default = false,
	Callback = function(state)
		setMode("throw", state, trainToggle)
	end,
})
Farm:AddToggle("Lucky", {
	Text = "Use my lucky throws",
	Tooltip = "Spends lucky throws you already own (x100 luck) while Auto throw is on. Never buys any.",
	Default = false,
	Callback = function(state)
		luckyOn = state
	end,
})
Farm:AddToggle("Starlight", {
	Text = "Use my starlight baits",
	Tooltip = "Spends starlight baits you already own while Auto throw is on, after any lucky throws. Each catch earns 55-450% of your best dragon.",
	Default = false,
	Callback = function(state)
		starOn = state
		if not state and player:GetAttribute("StarlightArmed") then
			Remotes.StarlightBait:FireServer("Disarm") -- hands the armed bait back
		end
	end,
})
trainToggle = Farm:AddToggle("Train", {
	Text = "Auto train",
	Tooltip = "Stands on your own weights and takes every x2 tap. More throw power reaches deeper areas. Switches Auto throw off.",
	Default = false,
	Callback = function(state)
		setMode("train", state, throwToggle)
	end,
})
Farm:AddToggle("Toasts", {
	Text = "Show each catch",
	Tooltip = "The game's own catch banner, since the reveal is skipped.",
	Default = true,
	Callback = function(state)
		toastOn = state
	end,
})
toastOn = true -- Default = true does not fire the callback

local Up = Tab:AddLeftGroupbox("Upgrades and rewards", "trending-up")
Up:AddToggle("Upgrade", {
	Text = "Auto buy upgrades",
	Tooltip = "Cheapest of: next weights, next bait, next pen. Cash only. Weights and pen take a short trip to their sign.",
	Default = false,
	Callback = function(state)
		buyOn = state
	end,
})
Up:AddToggle("Claim", {
	Text = "Auto claim rewards",
	Tooltip = "Index cash, daily missions, star quests, playtime gifts, daily reward and offline cash. Works from anywhere.",
	Default = false,
	Callback = function(state)
		claimOn = state
	end,
})

local Pets = Tab:AddRightGroupbox("Pets", "paw-print")
Pets:AddToggle("Equip", {
	Text = "Auto equip best",
	Tooltip = "Places your highest earners whenever something in the bag beats the pen.",
	Default = false,
	Callback = function(state)
		equipOn = state
	end,
})
Pets:AddToggle("Sell", {
	Text = "Sell weak pets",
	Tooltip = "Sells unplaced pets that earn less than your weakest placed one, only while the pen is full. Permanent.",
	Default = false,
	Callback = function(state)
		sellOn = state
	end,
})

local rarities = {}
for name in pairs(Config.Rarities) do
	table.insert(rarities, name)
end
table.sort(rarities, function(a, b)
	return Config.Rarities[a].Order < Config.Rarities[b].Order
end)
local keepDefault = {}
for _, name in ipairs(rarities) do
	if Config.Rarities[name].Order >= 6 then -- Mythic and up start protected
		keepRarity[name] = true
		table.insert(keepDefault, name)
	end
end
Pets:AddDropdown("KeepRarities", {
	Text = "Never sell these rarities",
	Values = rarities,
	Default = keepDefault,
	Multi = true,
	Callback = function(picked)
		local set = ticked(picked)
		table.clear(keepRarity)
		for k in pairs(set) do
			keepRarity[k] = true
		end
	end,
})

local mutationNames, mutationId = {}, {}
for id, m in pairs(Config.Mutations) do
	local label = ("%s x%s"):format(m.DisplayName or id, tostring(m.IncomeMultiplier))
	mutationId[label] = id
	table.insert(mutationNames, label)
end
table.sort(mutationNames)
Pets:AddDropdown("KeepMutations", {
	Text = "Never sell these mutations",
	Values = mutationNames,
	Default = {},
	Multi = true,
	Callback = function(picked)
		local set = ticked(picked)
		table.clear(keepMutation)
		for label in pairs(set) do
			if mutationId[label] then
				keepMutation[mutationId[label]] = true
			end
		end
	end,
})

local Go = Tab:AddRightGroupbox("Go to", "map-pin")
local backPos
local function goTo(name, find)
	if mode then
		note("turn Auto throw / train off first")
		return
	end
	local root = rootPart()
	local pos = find()
	if not (root and pos) then
		note(name == "back" and "nowhere to go back to yet" or "cannot find " .. name)
		return
	end
	backPos = root.Position
	trip = { name = name, pos = pos }
end
Go:AddButton({
	Text = "Dock",
	Func = function()
		goTo("the dock", function()
			-- just behind the line: on it, the game opens its own throw screen
			local ok, lane = pcall(function()
				return require(Game.ThrowStage).lane()
			end)
			return ok and lane and Vector3.new(lane.x, lane.floor + DOCK_LIFT, lane.start - 46) or nil
		end)
	end,
})
Go:AddButton({
	Text = "My weights",
	Func = function()
		goTo("your weights", weightsSpot)
	end,
})
Go:AddButton({
	Text = "My base",
	Func = function()
		goTo("your base", function()
			local b = base()
			local s = b and b:FindFirstChild("Spawn")
			return s and s:IsA("BasePart") and s.Position + Vector3.new(0, 3.5, 0) or nil
		end)
	end,
})
Go:AddButton({
	Text = "Back",
	Func = function()
		goTo("back", function()
			return backPos
		end)
	end,
})

local nowNote, nextNote, nextStrip = "idle", "-", 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	if pending.now then
		nowNote, pending.now = pending.now, nil
	end
	if pending.next then
		nextNote, pending.next = pending.next, nil
	end
	local t = os.clock()
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	local d = save()
	local mins = math.max((t - stats.since) / 60, 1 / 60)
	pcall(Window.SetStatus, Window, {
		{ "Cash", "$" .. short(d and d.coins) },
		{ "Income", "$" .. short(player:GetAttribute("IncomeRate")) .. "/s" },
		{ "Power", tostring(player:GetAttribute("ThrowPower") or "-") },
		{ "Throws", mode == "throw" and ("%d (%.1f/min)"):format(stats.throws, stats.throws / mins) or "-" },
		{ "Last", stats.last },
		{ "Best", stats.best > 0 and ("%s $%s/s"):format(stats.bestName, short(stats.best)) or "-" },
		{ "Sold", stats.sold > 0 and ("%d, $%s"):format(stats.sold, short(stats.soldCash)) or "-" },
		{ "Next buy", buyOn and nextNote or "-" },
		{ "Now", nowNote },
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
Window:AddSettingsTab("BigDragons", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running, mode = false, nil
	pcall(leaveDock) -- also gives the game its throw screen back
	mute(false)
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().bigDragonsStop = nil
end)

getgenv().bigDragonsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().bigDragonsStop = nil
end
