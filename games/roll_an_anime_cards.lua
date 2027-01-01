--[[ Roll an Anime Cards -- roll, buy, sell, upgrade, fight and claim on their own (94235612133021)

     ROLL     : pulls your lever as fast as the game allows, buys a card the moment it appears
     BUY      : cards that earn more than your weakest slot, and any rarity you tick
     SELL     : tray -> (packager) -> sell table and back while the lever is locked, so no roll is lost
     EQUIP    : the game's own Equip Best after every card you get
     UPGRADES : card levels, slots, floors, floor speed / yield, luck, pedestals, machines.
                The ticked one that pays itself back soonest goes first.
     BOSS     : the free fight of every 30 minutes with your 3 strongest cards; tickets only if you say so
     TOWER    : through the portal, climbs until the team loses, comes home
     CLAIMS   : playtime, daily login, daily and weekly quests, codes
     MACHINES : grade up to the grade you pick; fuse ONLY the guaranteed batches, so no card is ever lost

     RightControl opens / closes the panel (so does the Zegion logo).

     How it works (probed through zbridge, 2027-01-01, v2037). One RemoteFunction does nearly all of it:
     Remotes.BaseAction:InvokeServer(command, ...) -> { success, reason, ... }. Every refusal is worded.
       Roll has no remote: the lever's ProximityPrompt, 7.5 studs. Locked 3.1s after a pull whatever you do.
       RollerRollEvent names the card at once; RollerPurchaseEvent:FireServer(pedestal, card) pays 0s later
         and from anywhere, so the reveal is never waited for.
       From anywhere: EquipBest mode, ClaimAllPlaytime, ClaimDaily, GetQuests, TowerRoster, BossFightRoster,
         BossFightStart refs, window (the whole fight comes back in the reply, 0.05s).
       Near only (TooFar at 20, accepted at 8): PickUpTray, SellCarry. Slots and boards take ~22 studs:
         BuySlot f, i / UpgradeCard f, i, n / UpgradeFloor f, kind / UpgradeLuck / UpgradePedestals / UnlockFloor.
       TowerFight refs, 1 then {}, n: only on the sky island (portal prompt; Teleport "Home" comes back).
         Each floor is decided in the reply.
       The same command twice within ~0.15s is TooFast.
     Movement: 150-stud hops and 3000 studs/s were kept; nothing higher was tried.
     PROBED AND DEAD: tray, sell, slots and lever from across the base; a second pull inside the lock;
       the tower from the base. ClaimFreeReward wants a group join (do that one yourself).
       Packager: PickUpTray -> PackagerLoad -> wait -> PackagerTake -> SellCarry pays 1.5x, at PackRateCents a second.
       Machines unlock through their own prompt. UseItem potion, n: same-kind boosts queue, none is wasted.
       A 2.5x rolling boost cuts the lock to 1.25s. A tower run starts at floor 1 again every time, so its
         drops (boosts, crystals) can be farmed: 181 floors took 125s.
     Read, not tested: GradeCard (grader, floor 4), FuseStart (fuser, floor 6), BossShopBuy (cheapest item is
       60 fragments), RedeemCode, boss tickets. Each logs its first reply.
     Not wired: anything for Robux (stealing a card, tickets, crystals, skips), crafting, summons, dungeons.

     Stop: getgenv().animeCardsStop() ]]

-- config ---------------------------------------------------------------------
local HOP = 150 -- longest single teleport in studs; the most that was tested
local SETTLE = 0.12 -- after a teleport, before the server is asked; raise if the log says TooFar
local LEVER_OFF = 4.5 -- studs from the lever; its prompt reaches 7.5
local NEAR = 6 -- studs from the tray, sell table and machines; 20 was refused
local BOARD = 16 -- studs from a slot or upgrade board; 22 was accepted
local ROLL_LOCK = 5 -- give up waiting for the lever to unlock after this long; it takes 3.1s
local PULL_GAP = 0.3 -- between two pulls while the server has not answered
local SELL_GAP = 9 -- seconds between two sell trips
local CALL_GAP = 0.2 -- between two calls; closer than 0.15 answers TooFast
local BUYS_PER_PASS = 8 -- most upgrades bought in one go
local BUY_LATE = 0.7 -- stop buying this long before the lever unlocks; one buy takes ~0.45s
local SMALL_DELAY = 10 -- while saving, still buy what costs less than this many seconds of income
local PACK_QUEUE = 60 -- seconds of work the packager may hold before cards are sold unpacked
local PASS_GAP = 30 -- seconds between claim / boss / shop passes
local FIGHT_GAP = 0.16 -- between two tower floors; a floor took 0.7s with 0.3
local REFUSED_WAIT = 60 -- leave a refused purchase alone for this long
local CALL_TIMEOUT = 6 -- a remote that has not answered by now counts as refused
local STUCK_AFTER = 60 -- seconds on one step before the log says so
-- What an upgrade without a direct income number is assumed to add, as a share of income. Only its
-- place in the queue depends on this: raise one to have it bought earlier.
local SHARE = { luck = 0.02, pedestal = 0.2, floor = 0.6, machine = 0.25 }

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().animeCardsStop then
	getgenv().animeCardsStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
local BaseAction = Remotes and Remotes:FindFirstChild("BaseAction")
if not BaseAction then
	warn("[cards] not Roll an Anime Cards, or an update renamed Remotes.BaseAction")
	return
end
local Cards = require(ReplicatedStorage.CardMetadata)
local Economy = require(ReplicatedStorage.EconomyConfig)
local Luck = require(ReplicatedStorage.CardLuckConfig)
local Unlockables = require(ReplicatedStorage.UnlockablesConfig)
local Boss = require(ReplicatedStorage.BossFightConfig)
local Fuse = require(ReplicatedStorage.FuseConfig)
local Grade = require(ReplicatedStorage.GradeConfig)
local Items = require(ReplicatedStorage.InventoryItems)

local running = true
local conns = {}
local on = {} -- toggle idx -> true
local buyRarity, shopPick = {}, {}
local equipMode, stopGrade, gradeWith = "Income", "S", "Money"
local maxPayback, gradePct, towerEvery = 10, 10, 30
local stats = { rolls = 0, bought = 0, trips = 0, earned = 0, ups = 0, floors = 0, fights = 0 }
local nowNote, mark, markAt = "idle", "start", os.clock()

local function step(s)
	mark, markAt = s, os.clock()
end
local function jitter(s, f)
	return s * (1 + math.random() * (f or 0.4))
end
local function attr(name)
	return player:GetAttribute(name)
end
local function num(name)
	return tonumber(attr(name)) or 0
end
local function decode(text)
	local ok, t = pcall(HttpService.JSONDecode, HttpService, type(text) == "string" and text ~= "" and text or "[]")
	return ok and type(t) == "table" and t or {}
end
local seen = {}
local function first(name, ...)
	if not seen[name] then
		seen[name] = true
		print("[cards] first " .. name, ...)
	end
end

local function fmt(cents)
	local n = cents / 100
	local units = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }
	local i = 1
	while n >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return (i == 1 and "$%.0f%s" or "$%.2f%s"):format(n, units[i])
end
assert(fmt(99900) == "$999" and fmt(260000000) == "$2.60M")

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
local function callOnce(...)
	local args, reply = table.pack(...), nil
	task.spawn(function()
		reply = table.pack(pcall(BaseAction.InvokeServer, BaseAction, table.unpack(args, 1, args.n)))
	end)
	local t0 = os.clock()
	while not reply and os.clock() - t0 < CALL_TIMEOUT do
		task.wait()
	end
	local r = reply and reply[1] and reply[2]
	return type(r) == "table" and r or { success = false, reason = "no answer" }
end
-- TooFast is a matter of waiting; TooFar right after a teleport is the server not having seen it yet.
local function call(...)
	local r
	for try = 1, 4 do
		r = callOnce(...)
		if r.success or (r.reason ~= "TooFast" and r.reason ~= "TooFar") then
			break
		end
		task.wait(CALL_GAP * try)
	end
	first((...), HttpService:JSONEncode(r):sub(1, 300))
	return r
end

local refused = {} -- key -> when to try again
local function ready(key)
	return os.clock() >= (refused[key] or 0)
end
local function bench(key, reason)
	refused[key] = os.clock() + REFUSED_WAIT
	print(("[cards] %s refused: %s"):format(key, tostring(reason)))
end

local function myBase()
	local bases = workspace:FindFirstChild("Bases")
	return bases and bases:FindFirstChild(tostring(attr("BaseName")))
end
local function income()
	local base = myBase()
	return math.max(1, base and tonumber(base:GetAttribute("IncomeCentsPerSecond")) or 1)
end
local function ips(name, level)
	return tonumber(Cards.GetIncomePerSecondCents(name, level or 1)) or 0
end

local function where(inst)
	if inst:IsA("Attachment") then
		return inst.WorldPosition
	end
	return inst:IsA("BasePart") and inst.Position or inst:GetPivot().Position
end

-- Prompts and boards are found by their own tags, so a reskinned or moved base still works.
local function prompt(kind, root)
	for _, d in (root or myBase()):GetDescendants() do
		if d:IsA("ProximityPrompt") and d:GetAttribute("PromptKind") == kind then
			return d
		end
	end
	return nil
end
local function board(name, root)
	for _, d in (root or myBase()):GetDescendants() do
		-- StatusBoard and FinishBoard carry the same name and are not the one with the buttons
		if d:GetAttribute("BoardName") == name and d.Name:find("^Up") or (name == "UnlockFloor" and d:GetAttribute("BoardName") == name) then
			return d
		end
	end
	return nil
end
local function slots()
	local base, out = myBase(), {}
	for _, s in CollectionService:GetTagged("CardSlot") do
		if base and s:IsDescendantOf(base) then
			table.insert(out, s)
		end
	end
	return out
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

-- Height to stand at on a floor: its pivot is the underside of a 3.2 slab, a root rides ~3 above it.
local function floorY(n)
	local base = myBase()
	local floors = base and base:FindFirstChild("Floors")
	local f = floors and floors:FindFirstChild("Floor" .. (n or 1))
	return f and f:GetPivot().Position.Y + 6.5 or nil
end

-- Same spot? Height is loose: platforms and steps lift you a few studs, floors are 20 apart.
local function there(a, b, off)
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude <= off and math.abs(a.Y - b.Y) < 8
end
assert(there(Vector3.new(0, 2, 0), Vector3.new(1, 0, 0), 2) and not there(Vector3.new(0, 20, 0), Vector3.zero, 2))

-- Only the body thread calls this, so nothing else ever fights it for the character.
-- `slack`: how far off is still fine, because furniture pushes you aside when you land.
local function goTo(target, slack)
	local root = rootPart()
	while running and root and not there(root.Position, target, slack) do
		local here = root.Position
		local left = target - here
		local hop = left.Magnitude > HOP and left.Unit * HOP or left
		root.CFrame = root.CFrame.Rotation + here + hop
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(SETTLE)
		root = rootPart()
		if root and (root.Position - here).Magnitude < hop.Magnitude * 0.5 then
			first("undone hop", hop.Magnitude)
			return false -- end the trip instead of repeating it forever
		end
	end
	return running and root ~= nil
end

local function leverSpot()
	local base = myBase()
	local lever = base and prompt("Roll", base)
	local face = base and board("BaseUpgrades", base)
	local y = floorY(1)
	if not (lever and y) then
		return nil
	end
	local at = where(lever.Parent)
	local dir = face and (where(face) - at) * Vector3.new(1, 0, 1) or Vector3.new(0, 0, 1)
	return Vector3.new(at.X, y, at.Z) + dir.Unit * LEVER_OFF, lever
end

-- Stand `off` studs from a thing, on the side the lever is on.
local function goNear(pos, off, floor)
	local y, spot = floorY(floor), leverSpot()
	if not (y and spot) then
		return false
	end
	local dir = (spot - pos) * Vector3.new(1, 0, 1)
	local root = rootPart()
	if root and there(root.Position, Vector3.new(pos.X, y, pos.Z), off + 4) then
		return true
	end
	return goTo(Vector3.new(pos.X, y, pos.Z) + (dir.Magnitude > 1 and dir.Unit or Vector3.xAxis) * off, 4)
end

-- cards ----------------------------------------------------------------------
local equipAt = nil -- when Equip Best is due

-- What every unlocked slot earns before floor bonuses; spare cards count as already placed.
local function slotIncomes()
	local list, open = {}, 0
	for _, s in slots() do
		if s:GetAttribute("Unlocked") == true then
			local name = s:GetAttribute("CardName")
			if name then
				table.insert(list, ips(name, s:GetAttribute("CardLevel")) * (tonumber(s:GetAttribute("ValueMultiplierBp")) or 10000) / 10000)
			else
				open += 1
			end
		end
	end
	for _, stack in decode(attr("CardStacks")) do
		for _ = 1, math.min(open, tonumber(stack.Quantity) or 0) do
			open -= 1
			table.insert(list, ips(stack.Name, stack.Level))
		end
	end
	for _ = 1, open do
		table.insert(list, 0)
	end
	table.sort(list)
	return list
end

-- Is this card worth its price? Returns true and why.
local function wanted(r, earning, cash)
	local cost = tonumber(r.costCents) or math.huge
	if cost > cash then
		return false
	end
	if on.BuyRarity and buyRarity[r.rarity] then
		return true, r.rarity
	end
	local gain = ips(r.cardName) - (earning[1] or math.huge)
	if on.BuyBetter and gain > 0 and cost / gain <= maxPayback * 60 then
		return true, "better"
	end
	return false
end

local locked, lockedAt, lockLen = false, 0, 3.1
local function onRoll(p)
	if type(p) ~= "table" then
		return
	elseif p.rollUnlocked then
		locked = false
	elseif type(p.results) == "table" then
		locked, lockedAt = true, os.clock()
		stats.rolls += 1
		lockLen = 3.1 / math.max(1, tonumber(p.timeScale) or 1) -- a 2.5x rolling boost unlocks after 1.25s
		if stats.rolls % 25 == 1 then
			print(("[cards] rolled %d times, %d cards bought"):format(stats.rolls, stats.bought))
		end
		local earning, cash = slotIncomes(), num("MoneyCents")
		for _, r in p.results do
			local yes, reason = wanted(r, earning, cash)
			if yes then
				Remotes.RollerPurchaseEvent:FireServer(r.pedestalName, r.cardName)
				cash -= tonumber(r.costCents)
				earning[1] = ips(r.cardName) -- two pedestals must not both replace the same slot
				table.sort(earning)
				print(("[cards] buying %s (%s, %s) for %s"):format(r.cardName, r.rarity, reason, fmt(tonumber(r.costCents))))
			end
		end
	end
end

local function onPurchase(p)
	if type(p) ~= "table" then
		return
	elseif p.success then
		stats.bought += 1
		equipAt = os.clock() + 0.6
	else
		print("[cards] card not bought: " .. tostring(p.reason))
	end
end

local function equipBest()
	equipAt = nil
	local r = call("EquipBest", equipMode)
	if r.success then
		if (tonumber(r.changed) or 0) > 0 then
			print(("[cards] equip best (%s): %d changed, income %s/s"):format(equipMode, r.changed, fmt(income())))
		end
	elseif r.reason ~= "AllSlotsLocked" then
		equipAt = os.clock() + 5
	end
end

-- body: roll, sell, upgrades -------------------------------------------------
local function pull()
	local spot, lever = leverSpot()
	if not (spot and goTo(spot, 2.5)) then
		return false
	end
	step("roll")
	local t0, before = os.clock(), stats.rolls
	while running and on.Roll and stats.rolls == before and os.clock() - t0 < 2 do
		fireproximityprompt(lever)
		local t = os.clock()
		while stats.rolls == before and os.clock() - t < PULL_GAP do
			task.wait()
		end
	end
	return stats.rolls > before
end

local function station(kind)
	local p = prompt(kind)
	return p and goNear(where(p.Parent), NEAR)
end

local function sellCarry()
	if num("CarryCount") <= 0 or not station("Sell") then
		return
	end
	local r = call("SellCarry")
	if r.success then
		stats.trips += 1
		stats.earned += tonumber(r.cents) or 0
		print(("[cards] sold %s %s for %s"):format(tostring(r.count), tostring(r.kind), fmt(tonumber(r.cents) or 0)))
	else
		print("[cards] sell refused: " .. tostring(r.reason))
	end
end

local sellAt = 0
local function sellTrip()
	step("sell")
	sellAt = os.clock() + jitter(SELL_GAP)
	local base = myBase()
	local packer = on.Packager and base:GetAttribute("Unlocked_CardPackager") == true and base:FindFirstChild("CardPackager")
	sellCarry() -- left over from a stop, or from the player's own pick-up
	if packer and (tonumber(packer:GetAttribute("PackOutCents")) or 0) > 0 and station("PackTake") then
		call("PackagerTake")
		sellCarry()
	end
	if (tonumber(base:GetAttribute("TrayCount")) or 0) <= 0 or not station("Tray") then
		return
	end
	local r = call("PickUpTray")
	if not r.success then
		print("[cards] tray refused: " .. tostring(r.reason))
		return
	end
	if packer then
		local rate = math.max(1, tonumber(packer:GetAttribute("PackRateCents")) or 1)
		local inside = tonumber(packer:GetAttribute("PackInsideCents")) or 0
		if (inside + num("CarryCents")) / rate <= PACK_QUEUE and station("PackLoad") and call("PackagerLoad").success then
			return
		end
	end
	sellCarry() -- also when the packager is full: it must not hold up the money
end

-- Every ticked upgrade as { key, price, gain, buy }. Prices and income are the game's own functions.
local function candidates()
	local base, out, total = myBase(), {}, income()
	local top = num("MaxFloorUnlocked")
	local function add(key, price, gain, buy)
		price = tonumber(price)
		if price and price > 0 and gain > 0 and ready(key) then
			table.insert(out, { key = key, price = price, gain = gain, buy = buy })
		end
	end
	local floorIncome, unlocked, placed = {}, {}, 0
	local lockedSlots = {}
	for _, s in slots() do
		local f, i, name = s:GetAttribute("Floor"), s:GetAttribute("SlotIndex"), s:GetAttribute("CardName")
		if f and f <= top then
			if s:GetAttribute("Unlocked") ~= true then
				table.insert(lockedSlots, s)
			else
				unlocked[f] = (unlocked[f] or 0) + 1
			end
			if name then
				local level = tonumber(s:GetAttribute("CardLevel")) or 1
				local earns = (tonumber(s:GetAttribute("CopyValueCents")) or 0) / math.max(0.1, tonumber(s:GetAttribute("CycleSeconds")) or 5)
				placed += 1
				floorIncome[f] = (floorIncome[f] or 0) + earns
				if on.UpCards then
					-- The game sells +1 or +10. +10 only when it is small change, else it jumps the queue.
					local n, price = 1, 0
					for k = 0, 9 do
						price += tonumber((Cards.GetUpgradePriceCents(name, level + k))) or math.huge -- two returns
					end
					if price < num("MoneyCents") / 4 then
						n = 10
					else
						price = (Cards.GetUpgradePriceCents(name, level))
					end
					local label = ("%s level %d"):format(name, level + n)
					add(label, price, earns * (ips(name, level + n) / math.max(1, ips(name, level)) - 1), function()
						return goNear(where(s), BOARD, f) and call("UpgradeCard", f, i, n)
					end)
				end
			end
		end
	end
	local s = on.Slots and lockedSlots[1] -- the price depends on how many are open, not on which one it is
	if s then
		local f, i = s:GetAttribute("Floor"), s:GetAttribute("SlotIndex")
		add(("slot %d on floor %d"):format(i, f), Economy.GetCardSlotPriceCents(f, unlocked[f] or 0), total / math.max(1, placed) / 2, function()
			return goNear(where(s), BOARD, f) and call("BuySlot", f, i)
		end)
	end
	for _, f in base.Floors:GetChildren() do
		local n = f:GetAttribute("FloorNumber")
		local earns = n and floorIncome[n]
		local panel = earns and board("FloorUpgrades", f)
		if panel then
			local speed, yield = tonumber(f:GetAttribute("ScanSpeedLevel")) or 1, tonumber(f:GetAttribute("ScanYieldLevel")) or 1
			if on.Yield then
				add(("floor %d yield %d"):format(n, yield + 1), Economy.CalculateScanYieldUpgradePriceCents(yield, n), earns * (Economy.CalculateScanYieldMultiplier(yield + 1) / Economy.CalculateScanYieldMultiplier(yield) - 1), function()
					return goNear(where(panel), BOARD, n) and call("UpgradeFloor", n, "ScanYield")
				end)
			end
			if on.Speed and speed < Economy.MaxScanSpeedLevel then
				add(("floor %d speed %d"):format(n, speed + 1), Economy.CalculateScanSpeedUpgradePriceCents(speed, n), earns * (Economy.CalculateScanSeconds(speed) / Economy.CalculateScanSeconds(speed + 1) - 1), function()
					return goNear(where(panel), BOARD, n) and call("UpgradeFloor", n, "ScanSpeed")
				end)
			end
		end
	end
	local function atBoard(name, ...)
		local b = board(name)
		return b and goNear(where(b), BOARD) and call(...)
	end
	if on.Floors and #lockedSlots == 0 and Economy.FloorPriceCents[top + 1] then
		add("floor " .. top + 1, Economy.GetFloorPriceCents(top + 1), total * SHARE.floor, function()
			return atBoard("UnlockFloor", "UnlockFloor")
		end)
	end
	if on.Luck then
		add("luck " .. num("RollingLuck") + 1, Luck.GetUpgradeCostCents(num("RollingLuck")), total * SHARE.luck, function()
			return atBoard("BaseUpgrades", "UpgradeLuck")
		end)
	end
	local pedestals = num("RollingPedestals")
	if on.Pedestals and pedestals < Economy.MaxNumberOfRollingPedestals then
		add("pedestal " .. pedestals + 1, Economy.GetPedestalUpgradePriceCents(pedestals), total * SHARE.pedestal, function()
			return atBoard("BaseUpgrades", "UpgradePedestals")
		end)
	end
	if on.Machines then
		for _, m in Unlockables.List do
			local flag = Unlockables.Attribute(m.Id)
			if m.Floor <= top and base:GetAttribute(flag) ~= true then
				add(m.Id, Unlockables.GetPriceCents(m.Id), total * SHARE.machine, function()
					local model = Unlockables.Find(base, m)
					local p = model and prompt("Unlock", model)
					if not (p and goNear(where(p.Parent), NEAR)) then
						return { success = false, reason = "no unlock prompt" }
					end
					local t0 = os.clock()
					while base:GetAttribute(flag) ~= true and os.clock() - t0 < 3 do
						fireproximityprompt(p)
						task.wait(0.4)
					end
					return { success = base:GetAttribute(flag) == true, reason = "prompt did nothing" }
				end)
			end
		end
	end
	local packer = base:FindFirstChild("CardPackager")
	local rate = packer and tonumber(packer:GetAttribute("PackRateCents")) or math.huge
	if on.Packager and base:GetAttribute("Unlocked_CardPackager") == true and rate < total then
		-- what the extra speed packs, times what packing adds (1.5x - 1)
		local faster = rate * (Economy.PackagerRateGrowthNumerator / Economy.PackagerRateGrowthDenominator - 1)
		local bonus = Economy.PackagerValueNumerator / Economy.PackagerValueDenominator - 1
		add("packager speed", packer:GetAttribute("PackUpgradePriceCents"), faster * bonus, function()
			return station("PackLoad") and call("PackagerUpgrade")
		end)
	end
	table.sort(out, function(a, b)
		return a.price / a.gain < b.price / b.gain
	end)
	return out
end

-- The next buy: the best payback if it is affordable, else only things too small to delay it.
local function pick(list, cash, perSecond)
	for i, c in list do
		if c.price <= cash and (i == 1 or c.price <= perSecond * SMALL_DELAY) then
			return c
		end
	end
	return nil
end
do
	local big, small = { price = 1000 }, { price = 50 }
	assert(pick({ big, small }, 2000, 1) == big) -- affordable: best payback first
	assert(pick({ big, small }, 500, 10) == small) -- saving: 5s of income does not matter
	assert(pick({ big, small }, 500, 1) == nil) -- saving: 50s of income does
end

local function spend()
	for i = 1, BUYS_PER_PASS do
		if on.Roll and i > 1 and os.clock() - lockedAt > lockLen - BUY_LATE then
			return -- the lever is about to unlock
		end
		local list = candidates()
		if #list == 0 then
			nowNote = on.Roll and "rolling" or "idle"
			return
		end
		local c = pick(list, num("MoneyCents"), income())
		if not c then
			nowNote = ("saving for %s (%s)"):format(list[1].key, fmt(list[1].price))
			return
		end
		step("buy " .. c.key)
		local r = c.buy()
		if r and r.success then
			stats.ups += 1
			nowNote = "bought " .. c.key
			print(("[cards] bought %s for %s, pays back in %.0fs"):format(c.key, fmt(c.price), c.price / c.gain))
			equipAt = equipAt or (c.key:find("^slot") and os.clock() + 0.5) or nil
		elseif r and r.reason ~= "NotEnoughMoney" then
			bench(c.key, r.reason)
		else
			return -- a card bought meanwhile took the cash, or the trip failed; the next pass tries again
		end
		task.wait(jitter(CALL_GAP))
	end
end

-- machines -------------------------------------------------------------------
local function gradeOne()
	if not ready("grade") or myBase():GetAttribute("Unlocked_Grader") ~= true then
		return
	end
	local stop, best, bestIps = Grade.Rank(stopGrade), nil, 0
	for _, c in callOnce("PlacedCards").placed or {} do
		if (Grade.Rank(c.Grade) or 0) < stop and ips(c.Name, c.Level) > bestIps then
			best, bestIps = c, ips(c.Name, c.Level)
		end
	end
	if not best then
		return
	end
	local crystals = gradeWith == "Crystals"
	if crystals and num("Crystals") < Grade.CrystalCost then
		return
	elseif not crystals and (tonumber(Grade.CashCostCents(Cards.GetCard(best.Name))) or math.huge) > num("MoneyCents") * gradePct / 100 then
		return
	end
	step("grade " .. best.Name)
	if not station("Grade") then
		return
	end
	local r = call("GradeCard", best.Id, crystals)
	if r.success then
		print(("[cards] graded %s: %s"):format(best.Name, tostring(r.grade)))
	else
		bench("grade", r.reason)
	end
end

-- Only FuseConfig.Batch: the game marks those "100% success". The gamble with jokers is left to the player.
local function fuseOne()
	if not ready("fuse") or myBase():GetAttribute("Unlocked_Fuser") ~= true then
		return
	end
	for _, stack in decode(attr("CardStacks")) do
		local batch = Fuse.Batch(Cards.GetCard(stack.Name), stack)
		if batch and (tonumber(batch.priceCents) or math.huge) <= num("MoneyCents") then
			step("fuse " .. stack.Name)
			if not station("Fuse") then
				return
			end
			local r = call("FuseStart", stack.Id, {}, batch)
			if r.success then
				print(("[cards] fused %d %s into %d %s"):format(batch.inputCount, stack.Name, batch.outputCount, batch.to))
				equipAt = os.clock() + 1
			else
				bench("fuse", r.reason)
			end
			return
		end
	end
end

-- tower ----------------------------------------------------------------------
local function strongest(cards, size)
	local list, team = table.clone(cards), {}
	table.sort(list, function(a, b)
		return a.HP * a.DMG > b.HP * b.DMG
	end)
	for _, c in list do
		for _ = 1, tonumber(c.TowerFree or c.Quantity) or 1 do
			if #team < size then
				table.insert(team, c.Ref)
			end
		end
	end
	return team
end
do
	local weak, strong = { HP = 1, DMG = 1, Ref = "w" }, { HP = 2, DMG = 2, Ref = "s", Quantity = 2 }
	assert(table.concat(strongest({ weak, strong }, 3)) == "ssw")
end

local towerAt = 0
local function towerRun()
	towerAt = os.clock() + towerEvery * 60
	step("tower portal")
	local portal = prompt("SkyTravel")
	if not (portal and goNear(where(portal.Parent), 6)) then
		return
	end
	local t0 = os.clock()
	while running and attr("AtSkyIsland") ~= true and os.clock() - t0 < 8 do
		fireproximityprompt(portal)
		task.wait(0.4)
	end
	if attr("AtSkyIsland") ~= true then
		print("[cards] tower: the portal did not open")
		return
	end
	task.wait(0.5)
	local roster = call("TowerRoster")
	local floor, won = tonumber(roster.floor) or 1, 0
	local team = strongest(roster.cards or {}, Boss.TeamSize)
	local trait, crystals = num("TraitCrystals"), num("Crystals")
	while running and on.Tower and #team > 0 do
		step("tower floor " .. floor)
		nowNote = "tower floor " .. floor
		local r = call("TowerFight", floor == 1 and team or {}, floor)
		if r.drops and next(r.drops) then
			print("[cards] tower drop on floor " .. floor .. ": " .. HttpService:JSONEncode(r.drops))
		end
		if not r.success then
			print(("[cards] tower floor %d refused: %s"):format(floor, tostring(r.reason)))
			break
		elseif not r.won or r.complete then
			break
		end
		won, floor = won + 1, floor + 1
		stats.floors = math.max(stats.floors, won)
		task.wait(jitter(FIGHT_GAP))
	end
	call("TowerLeave")
	print(("[cards] tower done: %d floors won, +%d trait crystals, +%d crystals"):format(won, num("TraitCrystals") - trait, num("Crystals") - crystals))
	step("tower home")
	t0 = os.clock()
	while attr("AtBase") ~= true and os.clock() - t0 < 6 do
		callOnce("Teleport", "Home") -- also when stopped: nobody gets left on the island
		task.wait(0.4)
	end
end

local function bodyPass()
	if not (myBase() and rootPart()) then
		nowNote = "waiting for your character"
		task.wait(1)
		return
	end
	if attr("AtBase") == false then
		nowNote = "waiting: you are not at your base"
		step("away")
		task.wait(1)
		return
	end
	if on.Tower and os.clock() >= towerAt then
		towerRun()
	end
	if locked and os.clock() - lockedAt > ROLL_LOCK then
		locked = false
	end
	if on.Roll and not locked and not pull() then
		first("unanswered pull")
	end
	if on.Sell and os.clock() >= sellAt then
		sellTrip()
	end
	spend()
	if on.Grade then
		gradeOne()
	end
	if on.Fuse then
		fuseOne()
	end
	if on.Roll and running then
		local spot = leverSpot()
		if spot then
			goTo(spot, 2.5) -- wait for the unlock beside the lever
		end
		while running and on.Roll and locked and os.clock() - lockedAt < ROLL_LOCK do
			task.wait()
		end
		task.wait(jitter(0.05, 3))
	else
		task.wait(0.5)
	end
	step("idle")
end

-- claims, boss, shop: nothing here moves the character -----------------------
local function bossFight()
	local window = Boss.Window()
	local boss = Boss.BossForWindow(window)
	local state = Boss.FightState(window, num("BossFightWindow"), decode(attr("BossFightKilled"))[boss.Id], num("BossTickets"))
	if not (state == "Free" or (state == "Ticket" and on.BossTickets)) then
		return
	end
	local team = strongest(call("BossFightRoster").cards or {}, Boss.TeamSize)
	if #team == 0 then
		return
	end
	task.wait(jitter(CALL_GAP))
	local r = call("BossFightStart", team, window)
	if r.success then
		stats.fights += 1
		print(("[cards] boss %s: %s bars, +%s fragments%s"):format(boss.Id, tostring(r.bars), tostring(r.fragments), r.won and ", beaten" or ""))
	else
		print("[cards] boss refused: " .. tostring(r.reason))
	end
end

local function bossShop()
	local fragments = decode(attr("BossFragments"))
	for _, boss in Boss.Bosses do
		for _, item in boss.Shop do
			local key = boss.Id .. " " .. item.Id
			if shopPick[item.Id] and ready(key) and (tonumber(fragments[boss.Id]) or 0) >= item.Price then
				local r = call("BossShopBuy", boss.Id, item.Id)
				if r.success then
					print("[cards] boss shop: bought " .. key)
				else
					bench(key, r.reason)
				end
				return -- one per pass, so the next one sees the real balance
			end
		end
	end
end

local KINDS = { UseMoney = "^Money", UseLuck = "^Luck", UseSpeed = "^RollSpeed" }
local function usePotions()
	for id, count in decode(attr("Potions")) do
		local potion = Items.Potion(id)
		for idx, kind in KINDS do
			if on[idx] and potion and potion.Kind:find(kind) and (tonumber(count) or 0) > 0 and ready(id) then
				local r = call("UseItem", id, 1)
				if r.success then
					print("[cards] used " .. potion.Name)
				else
					bench(id, r.reason)
				end
				task.wait(jitter(CALL_GAP))
			end
		end
	end
end

local dailyAt = 0
local function claims()
	if on.Playtime and (call("ClaimAllPlaytime").success) then
		print("[cards] claimed playtime rewards")
		equipAt = os.clock() + 1
	end
	if on.Daily and workspace:GetServerTimeNow() >= dailyAt then
		task.wait(jitter(CALL_GAP))
		local r = call("ClaimDaily")
		dailyAt = tonumber(r.nextAt) or 0
		if r.success then
			print("[cards] claimed the daily reward")
			equipAt = os.clock() + 1
		end
	end
	if on.Quests then
		task.wait(jitter(CALL_GAP))
		for tab, state in call("GetQuests").state or {} do
			for _, q in type(state) == "table" and state.Quests or {} do
				if q.Done and not q.Claimed then
					task.wait(jitter(CALL_GAP))
					local r = call("ClaimAllQuests", tab)
					print(("[cards] %s quests: %s"):format(tab, r.success and "claimed" or tostring(r.reason)))
					break
				end
			end
		end
	end
end

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Roll an Anime Cards", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local function toggle(box, idx, text, tip)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = function(value)
			on[idx] = value or nil
		end,
	})
end
local function slider(box, idx, text, default, min, max, tip, set)
	box:AddSlider(idx, { Text = text, Default = default, Min = min, Max = max, Rounding = 0, Tooltip = tip, Callback = set })
end
local function picker(box, idx, text, values, tip, set)
	box:AddDropdown(idx, {
		Text = text,
		Values = values,
		Default = {},
		Multi = true,
		Tooltip = tip,
		Callback = function(picked)
			ticked(picked, set)
		end,
	})
end
local function choice(box, idx, text, values, default, set)
	box:AddDropdown(idx, { Text = text, Values = values, Default = default, Callback = set })
end

local Main = Window:AddTab("Main", "dices")
local Farm = Main:AddLeftGroupbox("Roll and sell", "dices")
toggle(Farm, "Roll", "Auto roll", "Pulls your lever the moment it unlocks. About one roll every 3.3 seconds, the game's limit.")
toggle(Farm, "BuyBetter", "Buy better cards", "Buys a rolled card that earns more than your weakest slot and pays itself back in time.")
slider(Farm, "Payback", "Pays back within (minutes)", maxPayback, 1, 120, "Raise it to buy more expensive cards.", function(v)
	maxPayback = v
end)
toggle(Farm, "BuyRarity", "Buy by rarity", "Buys every card of the ticked rarities you can afford, for the index or for fusing.")
local rarities = {}
for _, r in Cards.Rarities do
	if #Cards.GetCardsByRarity(r) > 0 and Cards.IsRollable(Cards.GetCardsByRarity(r)[1]) then
		table.insert(rarities, r)
	end
end
picker(Farm, "BuyRarities", "Rarities", rarities, nil, buyRarity)
toggle(Farm, "Equip", "Auto equip best", "The game's own Equip Best after every new card. Cards you locked in a slot stay.")
choice(Farm, "EquipMode", "Equip by", { "Income", "Rarity" }, equipMode, function(v)
	equipMode = v
end)
toggle(Farm, "Sell", "Auto sell", "Takes the printed cards from your tray to the sell table between two rolls.")
toggle(Farm, "Packager", "Use the packager", "Needs Auto sell. Packs sell for more than cards. Also buys packing speed once it falls behind. Floor 2.")

local Up = Main:AddRightGroupbox("Upgrades", "trending-up")
Up:AddLabel("The ticked one that pays itself back soonest is bought first.", true)
toggle(Up, "UpCards", "Card levels")
toggle(Up, "Slots", "Card slots")
toggle(Up, "Floors", "New floors", "Needs every slot of your top floor.")
toggle(Up, "Yield", "Floor yield")
toggle(Up, "Speed", "Floor speed")
toggle(Up, "Luck", "Roll luck")
toggle(Up, "Pedestals", "Roll pedestals", "Each one adds a card to every roll.")
toggle(Up, "Machines", "Unlock machines", "Packager, showcases, grader, auto roller, fuser, crafter as your floors open them.")

local Modes = Window:AddTab("Modes", "swords")
local BossBox = Modes:AddLeftGroupbox("Boss", "skull")
toggle(BossBox, "Boss", "Auto boss fight", "The free fight of every 30 minutes, with your 3 strongest cards. Works from your base.")
toggle(BossBox, "BossTickets", "Use boss tickets", "Keeps fighting the same boss with your tickets until it is beaten.")
toggle(BossBox, "BossShop", "Buy from the boss shop", "Spends fragments on the ticked items.")
local shopItems = {}
for _, item in Boss.Bosses[1].Shop do
	table.insert(shopItems, item.Id)
end
picker(BossBox, "BossItems", "Items", shopItems, nil, shopPick)
local TowerBox = Modes:AddLeftGroupbox("Infinity Tower", "castle")
toggle(TowerBox, "Tower", "Auto tower", "Goes through the portal, climbs until your team loses, comes home. Rolling pauses meanwhile.")
slider(TowerBox, "TowerEvery", "Every (minutes)", towerEvery, 1, 120, nil, function(v)
	towerEvery = v
	towerAt = math.min(towerAt, os.clock() + v * 60)
end)

local Free = Modes:AddRightGroupbox("Claims", "gift")
toggle(Free, "Playtime", "Playtime rewards")
toggle(Free, "Daily", "Daily login reward")
toggle(Free, "Quests", "Daily and weekly quests")
local code = ""
Free:AddInput("Code", {
	Text = "Code",
	Default = "",
	Finished = true,
	Callback = function(text)
		code = text
	end,
})
Free:AddButton({
	Text = "Redeem code",
	Func = function()
		if code == "" then
			return
		end
		local r = call("RedeemCode", code)
		Library:Notify({ Title = "Code", Description = r.success and "Redeemed" or tostring(r.reason), Time = 5 })
	end,
})
local Boosts = Modes:AddRightGroupbox("Boosts", "flask-conical")
toggle(Boosts, "UseMoney", "Use 2x Money")
toggle(Boosts, "UseSpeed", "Use 2x Rolling")
toggle(Boosts, "UseLuck", "Use 2x Luck")

local Machines = Window:AddTab("Machines", "wrench")
local GradeBox = Machines:AddLeftGroupbox("Grader (floor 4)", "badge-check")
toggle(GradeBox, "Grade", "Auto grade", "Grades your best earning placed card until it has the grade below, then the next one.")
local grades = {}
for _, g in Grade.Grades do
	table.insert(grades, g.Id)
end
choice(GradeBox, "StopGrade", "Stop at", grades, stopGrade, function(v)
	stopGrade = v
end)
choice(GradeBox, "GradeWith", "Pay with", { "Money", "Crystals" }, gradeWith, function(v)
	gradeWith = v
end)
slider(GradeBox, "GradePct", "Most of your cash per grade (%)", gradePct, 1, 100, nil, function(v)
	gradePct = v
end)
local FuseBox = Machines:AddRightGroupbox("Fuser (floor 6)", "merge")
toggle(FuseBox, "Fuse", "Auto fuse", "Only the guaranteed batches (10 copies for 2 Shiny, and so on). Never risks a card.")

local Extra = Machines:AddRightGroupbox("Extra", "settings-2")
-- The roller reads this attribute on your client only; your saved game setting is not touched.
local ownCutscenes = attr("CutscenesEnabled")
Extra:AddToggle("NoCutscenes", {
	Text = "Skip card cutscenes",
	Tooltip = "A rare roll no longer takes your camera for 8 seconds.",
	Default = false,
	Callback = function(value)
		player:SetAttribute("CutscenesEnabled", if value then false else ownCutscenes)
	end,
})
toggle(Extra, "AntiAfk", "Anti AFK")

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- threads --------------------------------------------------------------------
table.insert(conns, Remotes.RollerRollEvent.OnClientEvent:Connect(onRoll))
table.insert(conns, Remotes.RollerPurchaseEvent.OnClientEvent:Connect(onPurchase))

local VirtualUser = game:GetService("VirtualUser")
table.insert(conns, player.Idled:Connect(function()
	if on.AntiAfk then
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end
end))

-- The strip is drained here: a loop thread loses the right to touch the UI after its first write.
local nextStrip = 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	local t = os.clock()
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	pcall(Window.SetStatus, Window, {
		{ "Cash", ("%s (+%s/s)"):format(fmt(num("MoneyCents")), fmt(income())) },
		{ "Rolls", ("%d, %d bought"):format(stats.rolls, stats.bought) },
		{ "Sold", fmt(stats.earned) },
		{ "Upgrades", tostring(stats.ups) },
		{ "Now", nowNote },
	})
end))

local function loop(name, gap, fn)
	task.spawn(function()
		while running do
			local ok, err = pcall(fn)
			if not ok then
				warn(("[cards] WARN %s: %s"):format(name, tostring(err)))
				task.wait(2)
			end
			if gap > 0 then
				task.wait(jitter(gap))
			end
		end
	end)
end
loop("body", 0, bodyPass)
loop("equip", 0.3, function()
	if not on.Equip then
		equipAt = os.clock() -- so switching it on equips at once, not after the next new card
	elseif equipAt and os.clock() >= equipAt then
		equipBest()
	end
end)
local passAt = 0
loop("claims", 1, function()
	if os.clock() < passAt or not (on.Playtime or on.Daily or on.Quests or on.Boss or on.BossShop or on.UseMoney or on.UseSpeed or on.UseLuck) then
		return
	end
	passAt = os.clock() + jitter(PASS_GAP)
	claims()
	if on.Boss then
		bossFight()
	end
	if on.BossShop then
		bossShop()
	end
	usePotions()
end)
loop("watchdog", 10, function()
	if mark ~= "idle" and mark ~= "away" and os.clock() - markAt > STUCK_AFTER then
		print(("[cards] stuck %.0fs at: %s"):format(os.clock() - markAt, mark))
	end
end)

-- last, so the autoload finds every control
Window:AddSettingsTab("RollAnAnimeCards", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running = false
	table.clear(on)
	player:SetAttribute("CutscenesEnabled", ownCutscenes)
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().animeCardsStop = nil
end)

getgenv().animeCardsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().animeCardsStop = nil
end
