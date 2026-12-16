--[[ Assassins for Animals -- strikes, trains, sells and buys by itself (90148168792537)

     CATCH   : jumps to the perch, strikes the most valuable animal in reach, comes straight home.
               The game accepts 8 strikes a minute, so the rest of the minute is free for training.
     TRAIN   : hits your own dummy between strikes and pops the bubbles. More range = richer zones.
     NEW     : strikes a species you have never caught before a richer one you have.
     EQUIP   : puts your best earners in the pen when the backpack has a better one.
     SELL    : sells what earns less than your weakest pen animal. Kept kinds are never sold.
     BUY     : the cheapest next dummy / sword / pen upgrade among the ticked ones.
     CLAIMS  : finished index zones, offline cash, daily bounties.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().assassinsAnimalsStop()

     MECHANICS (probed live, v207; every remote is ReplicatedStorage.Net.*)
     - FieldEnter answers only on the strip in front of the field (teleport accepted), and is silently
       ignored while training: TrainAction "Leave" first. FieldState "Perch" {Stage, Edge, Range} follows.
     - Strike(id) says TooSoon for the first ~0.6s on the perch, then StrikeResult {Ok, Animal, Skip...}.
       8 accepted strikes per rolling 60s; the ninth is TooSoon until the oldest one ages out.
     - FieldHome is ignored until the reveal film would have ended: 3.0s for a species you own
       (Skip = true), 7-10s for a new one. Then FieldState "Home" {Destination}.
     - TrainAction "Enter" needs the body at the dummy (teleport accepted); "Boost" id pops a bubble;
       "Buy" level works from anywhere. SwordAction needs the body at the sword shop.
     - PenAction "EquipBest", SellList / SellItems, FarmUpgrade and IndexAction work from anywhere.
     - QuestAction "Claim" needs the body within 24 studs of the bounty board, OfflineAction in the pen.
     - The game rejoins you after ~17 idle minutes and counts only real input events: VirtualUser does
       not reach its timer, a VirtualInputManager key does.

     PROBED AND DEAD
     - Strike past your range (Range), a second strike in one trip (NotPerched), FieldLeave or FieldEnter
       during the reveal (ignored), training during the reveal (Deny), dummy or sword shop from afar (Far).

     NOT USED
     - Robux: PackBuy, PremiumAction, PlusAction, GiftBuy, ShopBuy, QuestAction "Skip" / "Reroll".
     - Left out on request: Krampus (KrampusTalk, ImpStrike), the Advent door (AdventOpen).
     - Not asked for: CodeRedeem, GiftClaim, EventClaim, ForgeAction, ShopEquip, LuckyArm.
     - PlaceEgg / PenSwap: EquipBest does the same job in one call. ZonePick: 0 already means your best zone. ]]

-- config ---------------------------------------------------------------------
local STRIKES, WINDOW = 8, 60.5 -- strikes the server takes per rolling minute; raise the window if TooSoon shows up
local PERCH_WAIT = 0.65 -- seconds on the perch before the first strike; raise if every first strike is TooSoon
local PATIENCE = 4 -- seconds to hold out for GOOD_SLOT; lower it for more training time
local GOOD_SLOT = 5 -- of 8 in your best zone. Strikes are the scarce thing, and slot 5 pays 5x slot 2
local TARGET_WAIT = 8 -- leave the perch after this long with nothing in reach
local HOME_EVERY = 0.55 -- FieldHome is limited to 2 a second
local HOME_MAX = 28 -- give up on a reveal after this long
local IN_OPEN = 0.65 -- how far out of its cave an animal must be; lower strikes earlier but gets refused
local BUY_EVERY = 2 -- seconds between money passes
local BAG_EVERY = 8 -- seconds between looks at the backpack, and only when it changed
local CLAIM_EVERY = 30 -- seconds between index / bounty refreshes
local REFUSED_WAIT = 60 -- leave a refused purchase or claim alone for this long
local BIG_SIZE = 5 -- "Big sizes" in Never sell means this multiplier and up (HUGE)
local AFK_EVERY = 240 -- seconds between fake key presses; the game's limit is ~1050
local STRIP = CFrame.new(0, 4, 24) -- in front of the field, where FieldEnter is accepted
local SWORD_SHOP = CFrame.new(-63, 4, 13)
local BOUNTY_BOARD = CFrame.new(38, 4, 19)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().assassinsAnimalsStop then
	getgenv().assassinsAnimalsStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local Net = RS:WaitForChild("Net", 10)
local Shared = RS:WaitForChild("Shared", 10)
if not (Net and Shared and Net:FindFirstChild("FieldEnter")) then
	warn("[assassins] this is not Assassins for Animals, or it has not loaded: no Net.FieldEnter")
	return
end
local Config = Shared.Config
local FieldConfig = require(Config.FieldConfig)
local IndexConfig = require(Config.IndexConfig)
local QuestConfig = require(Config.QuestConfig)
local SwordConfig = require(Config.SwordConfig)
local TrainingConfig = require(Config.TrainingConfig)
local EggConfig = require(Config.EggConfig)
local FieldPath = require(Shared.FieldPath)
local PenArea = require(Shared.PenArea)
local Format = require(Shared.Format)
local Field = require(player:WaitForChild("PlayerScripts"):WaitForChild("Client").Controllers.FieldController)

local running = true
local on = {} -- every toggle's state, by its Idx
local keep = {} -- what Sell weak never touches, by the label in the dropdown
local conns = {}
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local stats = { catches = 0, fresh = 0, sold = 0 }
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end
local function fmt(n)
	return Format.Number(n, 2)
end
local function num(name)
	return tonumber(player:GetAttribute(name)) or 0
end

local refused = {} -- key -> when to try it again
local function ready(key)
	return os.clock() >= (refused[key] or 0)
end
local function rest(key, seconds)
	refused[key] = os.clock() + (seconds or REFUSED_WAIT)
end

local function waitFor(seconds, test)
	local t0 = os.clock()
	repeat
		if test() then
			return true
		end
		task.wait()
	until not running or os.clock() - t0 > seconds
	return false
end

local function body()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart")
	return root or nil, hum
end
local function moveTo(cf)
	local root = body()
	if root then
		root.AssemblyLinearVelocity = Vector3.zero
		root.CFrame = cf
	end
	return root ~= nil
end

-- Last reply per remote: the loops clear the slot, fire, and wait for it to fill.
local reply = {}
local function listen(name, fn)
	table.insert(conns, Net[name].OnClientEvent:Connect(function(a, b)
		reply[name] = { a, b }
		if fn then
			fn(a, b)
		end
	end))
end
local function ask(name, answer, seconds, ...)
	reply[answer] = nil
	Net[name]:FireServer(...)
	waitFor(seconds, function()
		return reply[answer] ~= nil
	end)
	local r = reply[answer]
	if r then
		return r[1], r[2]
	end
	return nil, nil
end

-- The game's own listeners for an event, switched off while we drive it ourselves: they would play the
-- leap and the reveal film, and fight us over the camera and the body.
local mutedBy = {}
local function mute(event, state, source)
	if state and not mutedBy[event] then
		local list = {}
		mutedBy[event] = list
		pcall(function()
			for _, c in getconnections(event.OnClientEvent) do
				local f = c.Function
				if f and tostring(debug.info(f, "s")):find(source, 1, true) then
					c:Disable()
					table.insert(list, c)
				end
			end
		end)
	elseif not state and mutedBy[event] then
		for _, c in mutedBy[event] do
			pcall(c.Enable, c)
		end
		mutedBy[event] = nil
	end
end
local function muteFilm(state)
	mute(Net.FieldState, state, "LeapController")
	mute(Net.StrikeResult, state, "StrikeController")
end

-- train ----------------------------------------------------------------------
local function isTraining()
	return player:GetAttribute("Training") == true
end
local function leaveTraining()
	if not isTraining() then
		return true
	end
	Net.TrainAction:FireServer("Leave")
	return waitFor(1, function()
		return not isTraining()
	end)
end

listen("TrainState", function(what, info)
	if what == "Bubble" and on.Train and type(info) == "table" and info.Id then
		Net.TrainAction:FireServer("Boost", info.Id)
	end
end)

local function startTraining()
	local stations = workspace:FindFirstChild("TrainStations")
	local station = stations and stations:FindFirstChild(tostring(player.UserId))
	local origin = station and station:GetAttribute("Origin")
	if typeof(origin) ~= "CFrame" then
		note("no dummy on your plot yet")
		return false
	end
	step("starting training")
	moveTo(origin * CFrame.new(0, 3, 0))
	-- a Deny right after coming home is normal, the next try a quarter second later lands
	for _ = 1, 12 do
		if not running or isTraining() then
			break
		end
		ask("TrainAction", "TrainState", 0.25, "Enter")
		waitFor(0.1, isTraining)
	end
	if isTraining() then
		print("[assassins] training at " .. fmt(num("Range")) .. " range")
		return true
	end
	warn("[assassins] the dummy refused: " .. tostring(reply.TrainState and reply.TrainState[2]))
	return false
end

-- catch ----------------------------------------------------------------------
local found, claimed, indexKnown = {}, {}, false -- species caught, index zones claimed
listen("IndexState", function(state)
	if type(state) == "table" then
		found = type(state.Found) == "table" and state.Found or found
		claimed = type(state.Claimed) == "table" and state.Claimed or claimed
		indexKnown = true
	end
end)
listen("FieldState")
listen("StrikeResult")

local struck = {} -- when each recent strike was accepted
local function strikesLeft()
	while struck[1] and os.clock() - struck[1] > WINDOW do
		table.remove(struck, 1)
	end
	return STRIKES - #struck
end

local pin
local function unpin()
	if pin then
		pin:Disconnect()
		pin = nil
	end
end

local function leavePerch()
	unpin()
	if player:GetAttribute("FieldMode") ~= nil then
		Net.FieldLeave:FireServer()
		waitFor(2, function()
			return player:GetAttribute("FieldMode") == nil
		end)
	end
	moveTo(STRIP)
end

local function goHome()
	local t0 = os.clock()
	while running and os.clock() - t0 < HOME_MAX do
		local what, info = ask("FieldHome", "FieldState", HOME_EVERY)
		if what == "Home" then
			unpin()
			if type(info) == "table" and typeof(info.Destination) == "CFrame" then
				moveTo(info.Destination)
			end
			return os.clock() - t0
		end
	end
	unpin()
	return nil
end

local function enterField()
	local why = "no answer"
	for _ = 1, 8 do
		if not (running and moveTo(STRIP)) then
			return nil
		end
		task.wait(0.05)
		local what, info = ask("FieldEnter", "FieldState", 0.5)
		if what == "Perch" then
			return info
		elseif what == "Denied" then
			why = tostring(type(info) == "table" and info.Why or info)
		end
	end
	note("the field refused: " .. why)
	warn("[assassins] the field refused: " .. why)
	return nil
end

-- Mystery animals carry no slot, and FieldPath.Unpack turns that into slot 1: the cheapest. Ask the
-- index which animal this zone's Mystery is, or the best target on the field ranks last.
local function worth(w)
	local mystery = IndexConfig.Mystery(w.Stage)
	local slot = w.Slot
	if mystery and mystery.Id == w.Animal then
		slot = nil
	end
	return FieldConfig.BaseCash(w.Stage, slot)
end

local function bestTarget(edge)
	local now = workspace:GetServerTimeNow()
	local best, bestWorth, bestNew
	Field:Each(function(a, b)
		local w = type(a) == "table" and a or b
		w = type(w) == "table" and (w.walker or w) or nil
		if not (w and w.T0 and w.Id and FieldPath.InOpen(w, now, IN_OPEN)) then
			return
		end
		local at = FieldPath.Position(w, now)
		if not at or at.Z >= edge - 1 then
			return
		end
		local value = worth(w) or 0
		local new = on.New == true and indexKnown and not found[w.Animal]
		if not best or (new and not bestNew) or (new == bestNew and value > bestWorth) then
			best, bestWorth, bestNew = w, value, new
		end
	end)
	return best, bestWorth, bestNew
end

local function catchOnce()
	step("leaving the dummy")
	leaveTraining()
	muteFilm(true)
	step("entering the field")
	local perchInfo = enterField()
	if not perchInfo then
		rest("field", 5)
		return
	end
	local root, hum = body()
	if not root then
		return
	end
	local perch = FieldConfig.PerchCFrame(perchInfo.Stage) + Vector3.new(0, hum.HipHeight + root.Size.Y / 2, 0)
	unpin()
	pin = RunService.Heartbeat:Connect(function()
		root.CFrame = perch
		root.AssemblyLinearVelocity = Vector3.zero
	end)

	step("picking a target")
	local t0, result = os.clock(), nil
	local edge = FieldConfig.ReachEdge(num("Range"))
	local good = FieldConfig.BaseCash(perchInfo.Stage, GOOD_SLOT)
	while running and os.clock() - t0 < TARGET_WAIT do
		local target, value, new = bestTarget(edge)
		local waited = os.clock() - t0
		if target and waited > PERCH_WAIT and (new or value >= good or waited > PATIENCE) then
			local r = ask("Strike", "StrikeResult", 0.6, target.Id)
			if type(r) == "table" then
				result = r
				if r.Ok then
					break
				end
			end
			task.wait(0.2)
		end
		task.wait()
	end
	if not (result and result.Ok) then
		local why = result and tostring(result.Why) or "nothing in reach"
		print("[assassins] no strike: " .. why)
		note("no strike: " .. why)
		leavePerch()
		rest("field", 5) -- a strike the count missed (one of yours by hand) ages out meanwhile
		return
	end

	table.insert(struck, os.clock())
	stats.catches += 1
	local new = not result.Skip
	if new then
		stats.fresh += 1
	end
	found[result.Animal] = true
	step("waiting for the reveal")
	local took = goHome()
	local line = ("caught %s%s x%s %s: $%s/s"):format(
		new and "NEW " or "",
		tostring(result.Animal),
		tostring(result.Size or 1),
		tostring(result.Variant or "Normal"),
		fmt(result.Income)
	)
	note(line)
	print(("[assassins] %s (zone %s, home %s)"):format(line, tostring(result.Stage), took and ("%.1fs"):format(took) or "never came"))
	if not took then
		leavePerch()
	end
end

-- errands --------------------------------------------------------------------   things that need the body somewhere
local wantSword -- { id, cost } set by the money pass
local bounties = {}
listen("QuestState", function(state)
	if type(state) == "table" then
		bounties = state
	end
end)
listen("SwordResult")

local function swordErrand()
	local id = wantSword
	wantSword = nil
	if not id then
		return
	end
	step("buying a sword")
	moveTo(SWORD_SHOP)
	task.wait(0.4)
	local what, info = ask("SwordAction", "SwordResult", 1.5, "Buy", id)
	if what ~= "Bought" then
		rest("buysword")
		warn(("[assassins] sword %d was refused: %s %s"):format(id, tostring(what), tostring(info)))
		return
	end
	task.wait(0.3)
	ask("SwordAction", "SwordResult", 1.5, "Equip", id)
	note("bought sword " .. id)
	print(("[assassins] bought sword %d, holding sword %d"):format(id, num("Sword")))
end

local function bountyReady()
	local done, taken = tonumber(bounties.Done) or 0, tonumber(bounties.Claimed) or 0
	return on.Bounties and bounties.Unlocked and taken < done and taken < #QuestConfig.Rewards and ready("bounty")
end
local function offlineReady()
	return on.Offline and num("OfflineClaim") >= 5 and ready("offline")
end

local function errandDue()
	return wantSword ~= nil or bountyReady() or offlineReady()
end

local function errands()
	if not errandDue() then
		return
	end
	leaveTraining()
	local root = body()
	local from = root and root.CFrame
	swordErrand()
	if bountyReady() then
		rest("bounty", 15)
		step("claiming a bounty")
		moveTo(BOUNTY_BOARD)
		task.wait(0.4)
		local before = tonumber(bounties.Claimed) or 0
		ask("QuestAction", "QuestState", 2, "Claim")
		print(("[assassins] bounty claimed: %d -> %s"):format(before, tostring(bounties.Claimed)))
	end
	if offlineReady() then
		rest("offline", 15)
		step("claiming offline cash")
		local pen = PenArea.Pen(player:GetAttribute("Plot"))
		local center = pen and PenArea.Get(pen).center
		if center then
			local amount = num("OfflineClaim")
			moveTo(CFrame.new((typeof(center) == "CFrame" and center.Position or center) + Vector3.new(0, 3, 0)))
			task.wait(0.4)
			Net.OfflineAction:FireServer("Claim")
			local ok = waitFor(2, function()
				return num("OfflineClaim") < amount
			end)
			print(("[assassins] offline cash $%s: %s"):format(fmt(amount), ok and "claimed" or "refused"))
		end
	end
	if from and not (on.Catch or on.Train) then
		moveTo(from)
	end
end

-- farm -----------------------------------------------------------------------   one thread owns the body
local function farmCycle()
	local mode = player:GetAttribute("FieldMode")
	if (on.Catch or on.Train) and mode ~= nil then -- a run stopped halfway, or you are up there yourself
		step("coming home first")
		muteFilm(true)
		if mode == "Reveal" then
			goHome()
		else
			leavePerch()
		end
		return
	end
	if not body() then
		step("waiting for the character")
		task.wait(0.5)
		return
	end
	if mode == nil then
		errands()
	end
	if on.Catch and strikesLeft() > 0 and ready("field") then
		catchOnce()
		return
	end
	if not on.Catch then
		muteFilm(false)
	end
	if on.Train then
		if not isTraining() then
			if not ready("train") then
				task.wait(0.2)
				return
			end
			if not startTraining() then
				rest("train", 3)
				return
			end
		end
		if on.Catch then
			note(("training, next strike in %ds"):format(math.max(0, math.ceil(WINDOW - (os.clock() - (struck[1] or 0))))))
		else
			note("training")
		end
	elseif on.Catch then
		note("8 strikes used, waiting for the minute")
	end
	step("idle")
	task.wait(0.2)
end

task.spawn(function()
	while running do
		local ok, err = pcall(farmCycle)
		if not ok then
			unpin()
			warn("[assassins] farm cycle threw:", err)
			task.wait(2)
		end
	end
end)

-- buy ------------------------------------------------------------------------
listen("FarmState")
local function moneyPass()
	local rows = {}
	if on.BuyDummy then
		local level = num("TrainLevel") + 1
		local dummy = TrainingConfig.Levels[level]
		if dummy and dummy.Price then
			table.insert(rows, { key = "dummy", label = "dummy " .. level, price = dummy.Price, attr = "TrainLevel", remote = "TrainAction", args = { "Buy", level } })
		end
	end
	if on.BuyPen then
		local level = num("FarmLevel") + 1
		local price = EggConfig.FarmPrice(level)
		if price then
			table.insert(rows, { key = "pen", label = "pen level " .. level, price = price, attr = "FarmLevel", remote = "FarmUpgrade", args = { level } })
		end
	end
	if on.BuySword then
		local id = SwordConfig.NextPurchase(SwordConfig.Owned(player:GetAttribute("OwnedSwords")))
		local sword = id and SwordConfig.List[id]
		if sword and sword.Cost then
			table.insert(rows, { key = "sword", price = sword.Cost, id = id })
		end
	end
	table.sort(rows, function(a, b)
		return a.price < b.price
	end)
	for _, row in rows do
		if num("Money") >= row.price and ready("buy" .. row.key) then
			if row.key == "sword" then
				wantSword = row.id -- the farm thread goes to the shop
				return
			end
			local before = num(row.attr)
			Net[row.remote]:FireServer(table.unpack(row.args))
			if waitFor(2, function()
				return num(row.attr) > before
			end) then
				note("bought " .. row.label)
				print(("[assassins] bought %s for $%s"):format(row.label, fmt(row.price)))
			else
				rest("buy" .. row.key)
				warn(("[assassins] %s was refused"):format(row.label))
			end
			return
		end
	end
end

-- animals --------------------------------------------------------------------
local MUTATIONS, BIG, MYSTERY = "Mutations", "Big sizes", "Mystery"
local function kept(row, set)
	local variant = row.MU or row.V or "Normal"
	return (set[MUTATIONS] and variant ~= "Normal")
		or (set[BIG] and (tonumber(row.Sz) or 1) >= BIG_SIZE)
		or (set[MYSTERY] and row.T == MYSTERY)
		or false
end

-- What the backpack holds that beats the pen, and what is safe to sell. `rows` is the game's own list.
local function sortBag(rows, slots, set)
	local floor, inPen, better, weak = math.huge, 0, false, {}
	for _, r in rows do
		if r.Pen then
			inPen += 1
			floor = math.min(floor, tonumber(r.Inc) or 0)
		end
	end
	local full = inPen >= slots
	for _, r in rows do
		if not r.Pen and r.H ~= false then -- H = hatched
			if not full or (tonumber(r.Inc) or 0) > floor then
				better = true
			elseif not r.NS and not kept(r, set) then
				table.insert(weak, r.Id)
			end
		end
	end
	return better, weak
end
do
	local pen = { Id = "p", Pen = true, Inc = 10, H = true }
	local low = { Id = "a", Pen = false, Inc = 5, H = true, V = "Normal", Sz = 1 }
	local gold = { Id = "b", Pen = false, Inc = 5, H = true, MU = "Gold", V = "Gold", Sz = 1 }
	local better, weak = sortBag({ pen, low, gold }, 1, { [MUTATIONS] = true })
	assert(not better and #weak == 1 and weak[1] == "a")
	better, weak = sortBag({ pen, low, gold }, 2, {})
	assert(better and #weak == 0) -- a free slot: nothing is weak yet
	better, weak = sortBag({ pen, low, gold }, 1, {})
	assert(not better and #weak == 2)
end

local bagDirty = true
local function watchBag(bag)
	if bag:IsA("Backpack") then
		bagDirty = true
		table.insert(conns, bag.ChildAdded:Connect(function()
			bagDirty = true
		end))
	end
end
table.insert(conns, player.ChildAdded:Connect(watchBag)) -- a respawn brings a new Backpack
for _, child in player:GetChildren() do
	watchBag(child)
end
table.insert(conns, player:GetAttributeChangedSignal("PenMax"):Connect(function()
	bagDirty = true
end))
listen("SellData")
listen("EggEvent")

local function bagPass()
	if not (bagDirty and (on.Equip or on.Sell) and ready("bag")) then
		return
	end
	rest("bag", BAG_EVERY)
	local rows = ask("SellList", "SellData", 3)
	if type(rows) ~= "table" then
		return
	end
	bagDirty = false
	local better, weak = sortBag(rows, num("PenMax"), keep)
	if better and on.Equip then
		local before = num("IncomePerSecond")
		Net.PenAction:FireServer("EquipBest")
		task.wait(1.2)
		print(("[assassins] equip best: $%s/s -> $%s/s"):format(fmt(before), fmt(num("IncomePerSecond"))))
		bagDirty = true -- what counts as weak has just changed
		return
	end
	-- With Equip off a better animal may sit in the bag: it is never in `weak`, so selling stays safe.
	if on.Sell and #weak > 0 then
		local batch = table.move(weak, 1, math.min(#weak, 200), 1, {}) -- the server's cap per call
		reply.EggEvent = nil
		Net.SellItems:FireServer(batch)
		local info
		waitFor(3, function()
			local r = reply.EggEvent
			info = r and r[1] == "Sold" and r[2] or nil
			return info ~= nil
		end)
		if info then
			stats.sold += tonumber(info.N) or #batch
			note(("sold %d weak animals"):format(tonumber(info.N) or #batch))
			print(("[assassins] sold %s weak animals for $%s"):format(tostring(info.N), fmt(info.M)))
		else
			rest("bag")
			bagDirty = true
			warn(("[assassins] selling %d animals was not confirmed"):format(#batch))
		end
	end
end

-- claims ---------------------------------------------------------------------
local function claimPass()
	Net.IndexAction:FireServer("Refresh") -- New species needs it too, so it runs whatever is ticked
	if on.Index and waitFor(2, function()
		return indexKnown
	end) then
		task.wait(0.5)
		for _, zone in IndexConfig.Sections do
			local key = "index" .. tostring(zone.Id)
			if zone.Id ~= "ChristmasPrism" and not claimed[zone.Id] and IndexConfig.Complete(zone, found) and ready(key) then
				rest(key)
				ask("IndexAction", "IndexState", 2, "ClaimArea", zone.Id)
				print(("[assassins] index zone %s: %s"):format(tostring(zone.Id), claimed[zone.Id] and "claimed" or "refused"))
			end
		end
	end
	if on.Bounties then
		ask("QuestAction", "QuestState", 2, "Sync")
		if bounties.Unlocked and not bounties.Met then -- the talk that starts the list, once ever
			Net.QuestAction:FireServer("Met")
		end
	end
end

task.spawn(function()
	local nextClaims = 0
	while running do
		for name, pass in { money = moneyPass, bag = bagPass } do
			local ok, err = pcall(pass)
			if not ok then
				warn("[assassins] " .. name .. " pass threw:", err)
			end
		end
		if os.clock() >= nextClaims then
			nextClaims = os.clock() + CLAIM_EVERY
			local ok, err = pcall(claimPass)
			if not ok then
				warn("[assassins] claim pass threw:", err)
			end
		end
		task.wait(BUY_EVERY)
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
			warn("[assassins] anti-AFK key failed:", err)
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
		if mark ~= "idle" and os.clock() - markAt > HOME_MAX + 5 then
			warn(("[assassins] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Assassins for Animals", statusBar = true })
if not Window then
	running = false
	for _, c in conns do
		c:Disconnect()
	end
	return -- panel_obsidian.lua already said why
end

local function toggle(box, idx, text, tip, default)
	on[idx] = default or false -- Default does not fire the Callback
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = default or false,
		Callback = function(state)
			on[idx] = state
			if idx == "Train" and not state then
				Net.TrainAction:FireServer("Leave")
			elseif idx == "Equip" or idx == "Sell" then
				bagDirty = true
			end
		end,
	})
end

local Tab = Window:AddTab("Main", "sword")
local Farm = Tab:AddLeftGroupbox("Farm", "sword")
toggle(Farm, "Catch", "Auto catch", "Strikes the richest animal in reach and comes straight home, reveal hidden. The game allows 8 strikes a minute.")
toggle(Farm, "Train", "Auto train", "Hits your dummy whenever no strike is due, and pops the bubbles.")
toggle(Farm, "New", "New species first", "Goes for animals missing from your index before richer ones. Their reveal takes 7-10s instead of 3s.", true)

local Claims = Tab:AddLeftGroupbox("Claims", "gift")
toggle(Claims, "Index", "Index rewards", "Claims a zone's reward once every animal in it is found.")
toggle(Claims, "Offline", "Offline cash", "Teleports to your pen and collects what it earned while you were away.")
toggle(Claims, "Bounties", "Daily bounties", "Teleports to the board and claims finished bounties. Opens at zone " .. QuestConfig.UnlockStage .. ".")

local Animals = Tab:AddRightGroupbox("Animals", "paw-print")
toggle(Animals, "Equip", "Equip best", "Puts your best earners in the pen whenever the backpack has a better one.")
toggle(Animals, "Sell", "Sell weak animals", "With the pen full, sells what earns less than your weakest pen animal. Cannot be undone.")
local function ticked(picked) -- a Multi dropdown hands over a map; a saved config can hand over a list
	local set = {}
	for k, v in picked do
		if type(k) == "number" then
			set[v] = true
		elseif v then
			set[k] = true
		end
	end
	return set
end
assert(ticked({ "a" }).a and ticked({ b = true }).b and not ticked({ c = false }).c)
local KINDS = { MUTATIONS, BIG, MYSTERY }
for _, kind in KINDS do
	keep[kind] = true
end
Animals:AddDropdown("Keep", {
	Text = "Never sell",
	Tooltip = "Big sizes means x" .. BIG_SIZE .. " and up.",
	Values = KINDS,
	Default = KINDS,
	Multi = true,
	Callback = function(picked)
		local set = ticked(picked)
		table.clear(keep)
		for kind in set do
			keep[kind] = true
		end
		bagDirty = true
	end,
})

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
toggle(Buy, "BuyDummy", "Training dummies", "The next dummy as soon as you can pay. More range per hit.")
toggle(Buy, "BuySword", "Swords", "The next sword, equipped right away. Teleports to the shop.")
toggle(Buy, "BuyPen", "Pen slots", "The next pen level, +2 slots.")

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
	pcall(Window.SetStatus, Window, {
		{ "Range", fmt(num("Range")) },
		{ "Income", "$" .. fmt(num("IncomePerSecond")) .. "/s" },
		{ "Caught", ("%d (%d new)"):format(stats.catches, stats.fresh) },
		{ "Sold", tostring(stats.sold) },
		{ "Now", nowNote },
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("AssassinsForAnimals", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running = false
	table.clear(on)
	unpin()
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	if isTraining() then
		Net.TrainAction:FireServer("Leave")
	end
	muteFilm(false)
	-- Mid-trip the server still holds you on the field, and the film that would bring you back was muted.
	if player:GetAttribute("FieldMode") ~= nil then
		moveTo(STRIP)
		task.spawn(function()
			for _ = 1, 20 do
				if player:GetAttribute("FieldMode") == nil then
					break
				end
				Net[player:GetAttribute("FieldMode") == "Reveal" and "FieldHome" or "FieldLeave"]:FireServer()
				task.wait(0.6)
				if getgenv().assassinsAnimalsStop then
					break -- a new copy is running, and this would throw it off its own perch
				end
			end
		end)
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().assassinsAnimalsStop = nil
end)

getgenv().assassinsAnimalsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().assassinsAnimalsStop = nil
end
