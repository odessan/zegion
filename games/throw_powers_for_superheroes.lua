--[[ Throw Powers for Superheroes -- throw, train, equip, upgrade, fuse, sell and claim on their own (98454842475541)

     THROW    : a perfect throw every ~6s, no cutscene; the game's own toast names what you caught
     TRAIN    : trains through the wait between throws and takes the x2 orbs
     LUCKY    : spends a saved Lucky Throw on each throw while it is on
     EQUIP    : the game's own Equip Best whenever a new catch can improve your plot
     BUY      : bar, power and plot, the cheapest of the ticked ones first. Cash only.
     FUSE     : three spare heroes of one ticked rarity into one, for the game's fee
     SELL     : spare heroes of the ticked rarities
     CLAIMS   : playtime, daily, index, zone trails, offline cash, free hero; event missions and shop

     Never moves you. A hero is spare only when your plot is full and it earns no more than the worst
     hero on it; placed, locked, bought and gift heroes are never touched.

     RightControl opens / closes the panel (so does the Zegion logo).

     How it works (probed through zbridge, 2026-12-30, v551). All in ReplicatedStorage.Remotes:
       Throw_Start() -> Throw_MeterStarted -> Throw_Resolve(1) -> Throw_Complete()   0.2s in all
         the server checks neither the meter's clock nor the flight; the next Throw_Start says "Cooldown"
         until about FlightTime (5.5s at power 428) after the resolve
       Throw_UseSuper() between start and resolve spends a saved Lucky Throw
       Training_Start / Training_Stop from anywhere; xp runs on the clock, so short stints lose nothing.
         Throw_Start while training is refused with "Training"
       Training_Bonus (event: id, expires) -> Training_TapBonus(id), once per orb
       Plot_EquipBest, Stand_Upgrade, Plot_UpgradeFence, Shop_Buy(i), Shop_Equip(i), Plot_SellMany(ids),
       Fuse_Do({ id, id, id }), Rewards_Claim(kind, arg), Doomsday_ClaimMission(key), Doomsday_Buy(key)
     PROBED AND DEAD: meter above 1 (clamped), Player_SetThrowPower above your level (clamped), an orb twice.
     A power past "Best" for the area you land in has the same odds as a dearer one, so it is not bought.
     Not wired: Shop_Prompt (Robux), trades, gifts, Ring Rush (not running when this was written).

     Stop: getgenv().throwPowersStop() ]]

-- config ---------------------------------------------------------------------
local THROW_PAD = 0.1 -- seconds past the flight time before the next throw; raise if the log says "Cooldown" a lot
local THROW_SPREAD = 0.6 -- up to this much more at random, so throws do not tick like a clock
local RETRY_GAP = 0.25 -- between tries while the server still says "Cooldown"
local ORB_DELAY = 0.3 -- seconds before an x2 orb is tapped; it lives for 4
local PASS_GAP = 3 -- seconds between equip / buy / fuse / sell passes
local CLAIM_GAP = 30 -- seconds between claim passes
local CALL_GAP = 0.4 -- seconds between two calls of one pass
local REFUSED_WAIT = 60 -- leave a refused purchase, claim or fuse alone for this long
local IDLE_RESET = 20 -- seconds between resets of the game's AFK clock; it acts at 1080
local CALL_TIMEOUT = 8-- a remote that has not answered by now counts as refused

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().throwPowersStop then
	getgenv().throwPowersStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local R = ReplicatedStorage:WaitForChild("Remotes", 10)
if not (R and R:FindFirstChild("Throw_Start")) then
	warn("[powers] this is not Throw Powers for Superheroes, or it has not loaded: no Remotes.Throw_Start")
	return
end
local Config = ReplicatedStorage.Config
local AnimalEconomy = require(Config.AnimalEconomy)
local AnimalsData = require(ReplicatedStorage.AnimalsData)
local AreasConfig = require(Config.AreasConfig)
local DoomsdayConfig = require(Config.DoomsdayConfig)
local FenceConfig = require(Config.FenceConfig)
local FoodsConfig = require(Config.FoodsConfig)
local FuseConfig = require(Config.FuseConfig)
local IndexConfig = require(Config.IndexConfig)
local RarityConfig = require(Config.RarityConfig)
local RewardsConfig = require(Config.RewardsConfig)
local StandsConfig = require(Config.StandsConfig)
local TrailsConfig = require(Config.TrailsConfig)
local BalanceCurve = require(ReplicatedStorage.Shared.BalanceCurve)
local Mutations = require(ReplicatedStorage.Shared.Mutations)
local PowerAdvice = require(ReplicatedStorage.Shared.PowerAdvice)
local Controllers = player.PlayerScripts:WaitForChild("Client"):WaitForChild("Controllers")
local DataController = require(Controllers.DataController)
local ClientState = require(Controllers.ClientState)
local HUDController = require(Controllers.HUDController)

local running = true
local on = {} -- toggle idx -> state
local sellRarity, fuseRarity = {}, {} -- rarity -> true
local eventItem = nil -- key of the event shop item to buy
local stats = { caught = 0, sold = 0, earned = 0, fused = 0, orbs = 0 }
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
local function now()
	return workspace:GetServerTimeNow()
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
-- Always a table, like the game's own Remotes.Invoke: { Ok, Reason, ... }.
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
		return { Ok = false, Reason = "Timeout" }
	end
	if reply[1] and type(reply[2]) == "table" then
		return reply[2]
	end
	return { Ok = false, Reason = tostring(reply[2]) }
end

local function data()
	return DataController.GetData() or {}
end

local function toast(text, kind)
	pcall(HUDController.Notify, text, kind or "Success")
end

local refused = {} -- key -> when to try again
local function ready(key)
	return os.clock() >= (refused[key] or 0)
end
local function bench(key, why)
	refused[key] = os.clock() + REFUSED_WAIT
	print(("[powers] %s refused: %s"):format(key, tostring(why)))
end

-- farm -----------------------------------------------------------------------
-- One thread owns throwing and training: the server refuses a throw while you train.
local training = false
local nextThrow = 0
local landedArea = 0 -- the area the last throw reached; index bonuses take you past what your level says

local trainAt = 0
local function train(state)
	-- the server can end it on its own (a death); its attribute lags a moment behind our start
	if training and os.clock() - trainAt > 2 and player:GetAttribute("Training") == false then
		training = false
	end
	if training == state then
		return
	end
	if state then
		if not ready("training") then
			return
		end
		local reply = call("Training_Start")
		training, trainAt = reply.Ok == true, os.clock()
		if not training then
			bench("training", reply.Reason)
		end
	else
		training = false
		call("Training_Stop")
	end
end

local function throwOnce()
	step("throw start")
	local start = call("Throw_Start")
	if not start.Ok then
		nextThrow = os.clock() + RETRY_GAP
		if start.Reason ~= "Cooldown" then
			nextThrow = os.clock() + 2
			print("[powers] throw refused:", start.Reason)
		end
		if start.Reason == "Training" then
			call("Training_Stop") -- left over from an earlier run; your own training sets ClientState.Busy
		end
		return
	end
	if on.Lucky and (data().SuperThrows or 0) > 0 then
		local lucky = call("Throw_UseSuper")
		print("[powers] lucky throw:", lucky.Ok and "used" or lucky.Reason)
	end
	R.Throw_MeterStarted:FireServer()
	step("throw resolve")
	local hit = call("Throw_Resolve", 1)
	if not hit.Ok then
		print("[powers] throw not resolved:", hit.Reason)
		call("Throw_Cancel")
		nextThrow = os.clock() + 2
		return
	end
	nextThrow = os.clock() + (hit.FlightTime or 6) + THROW_PAD + math.random() * THROW_SPREAD
	landedArea = hit.AreaIndex or landedArea
	step("throw complete")
	for _ = 1, 4 do
		local done = call("Throw_Complete")
		if done.Ok then
			stats.caught += 1
			local text = ("%s%s (%s) $%s/s"):format(
				hit.Mutation and hit.Mutation .. " " or "",
				hit.DisplayName or hit.ModelName,
				hit.Rarity or "?",
				fmt(hit.Income or 0)
			)
			note("caught " .. text)
			toast(text)
			print("[powers] caught " .. text)
			return
		end
		print("[powers] catch not banked:", done.Reason)
		task.wait(0.5)
	end
	call("Throw_Cancel")
end

task.spawn(function()
	while running do
		local ok, err = pcall(function()
			if ClientState.Busy then -- you are throwing or training by hand
				training = false
				step("idle")
				note("waiting for you to finish")
			elseif on.Throw and os.clock() >= nextThrow then
				train(false)
				throwOnce()
			elseif on.Train then
				train(true)
				step("idle")
			else
				train(false)
				step("idle")
			end
		end)
		if not ok then
			warn("[powers] farm threw:", err)
			task.wait(1)
		end
		task.wait(0.05)
	end
end)

table.insert(conns, R.Training_Bonus.OnClientEvent:Connect(function(id)
	if not (training and on.Train) then
		return -- the game's own training window is open and shows the orb itself
	end
	task.wait(jitter(ORB_DELAY))
	if running and training and call("Training_TapBonus", id).Ok then
		stats.orbs += 1
	end
end))

-- heroes ---------------------------------------------------------------------
local function rarityOf(hero)
	local row = AnimalEconomy.Get(hero.ModelName)
	return row and row.Rarity
end

-- Heroes that can go: { { id, income, rarity, hero } }, poorest first. Empty while a slot is free, because
-- then nothing is spare; anything that beats the worst placed hero stays until Equip Best has seen it.
local function spares(d)
	local best = Mutations.BestIncome(d.Animals)
	local placed, worst = 0, math.huge
	for _, hero in d.Animals or {} do
		if hero.Placed then
			placed += 1
			worst = math.min(worst, Mutations.IncomeOf(hero, best))
		end
	end
	local list = {}
	if placed < FenceConfig.SlotsFor(d.FenceLevel or 0) then
		return list
	end
	for id, hero in d.Animals do
		local kept = hero.Placed or hero.Locked or hero.LockFuse or hero.Bought or hero.Free or hero.OfBest or Mutations.GradeOf(hero)
		local rarity = rarityOf(hero)
		if not kept and rarity then
			local income = Mutations.IncomeOf(hero, best)
			if income <= worst then
				table.insert(list, { id = tostring(id), income = income, rarity = rarity, hero = hero })
			end
		end
	end
	table.sort(list, function(a, b)
		return a.income < b.income
	end)
	return list
end

local equippedAt = -1 -- NextId when Equip Best last ran: it only grows when a hero arrives
local equippedSlots = -1
local function equipPass()
	local d = data()
	local slots = FenceConfig.SlotsFor(d.FenceLevel or 0)
	if d.NextId == equippedAt and slots == equippedSlots or not ready("equip best") then
		return
	end
	local reply = call("Plot_EquipBest")
	if not reply.Ok then
		bench("equip best", reply.Reason)
		return
	end
	equippedAt, equippedSlots = d.NextId, slots
	if reply.Changed then
		print("[powers] equip best: plot changed")
	end
end

local function fusePass()
	if not ready("fuse") then
		return
	end
	local d = data()
	local byRarity = {}
	for _, row in spares(d) do
		if fuseRarity[row.rarity] and not FuseConfig.BlockReason(row.hero) then
			local group = byRarity[row.rarity] or {}
			byRarity[row.rarity] = group
			table.insert(group, row)
			if #group == FuseConfig.Inputs then -- one rarity: the game returns 100% on average, 85% when mixed
				local heroes, ids = {}, {}
				for i, r in group do
					heroes[i], ids[i] = r.hero, r.id
				end
				local plan = FuseConfig.Outcomes(heroes)
				if plan.Ok and FuseConfig.Fee(heroes) <= (d.Money or 0) then
					local reply = call("Fuse_Do", ids)
					if not reply.Ok then
						bench("fuse", reply.Reason)
						return
					end
					stats.fused += 1
					local text = ("fused 3 %s into %s"):format(row.rarity, tostring(reply.ModelName))
					note(text)
					toast(text)
					print("[powers] " .. text)
					return
				end
				byRarity[row.rarity] = {}
			end
		end
	end
end

local function sellPass()
	if not ready("sell") then
		return
	end
	local ids = {}
	for _, row in spares(data()) do
		-- a rarity you fuse is being saved up in threes
		if sellRarity[row.rarity] and not (on.Fuse and fuseRarity[row.rarity]) then
			table.insert(ids, row.id)
		end
	end
	if #ids == 0 then
		return
	end
	local reply = call("Plot_SellMany", ids)
	if not reply.Ok then
		bench("sell", reply.Reason)
		return
	end
	stats.sold += reply.Count or 0
	stats.earned += reply.Money or 0
	print(("[powers] sold %d for $%s"):format(reply.Count or 0, fmt(reply.Money or 0)))
end

-- shop -----------------------------------------------------------------------
local RANK = { Best = 3, Good = 2, Weak = 1, Far = 0 }

local function powerOffer(d, offers)
	local owned = d.OwnedFoods or {}
	local area = math.max(landedArea, PowerAdvice.AreaOf(d.Level, d.ThrowPower))
	local have, top = 0, nil
	for i = 1, FoodsConfig.Count() do
		if owned[i] or owned[tostring(i)] then
			top = i -- odds never fall with a dearer power, so the dearest owned is the one to hold
			have = math.max(have, RANK[PowerAdvice.Kind(FoodsConfig.Get(i), area)])
		end
	end
	if top and top ~= d.EquippedFood and ready("equip power") then
		local reply = call("Shop_Equip", top)
		if reply.Ok then
			print("[powers] equipped " .. FoodsConfig.Get(top).Name)
		else
			bench("equip power", reply.Reason)
		end
	end
	for i = (top or 0) + 1, FoodsConfig.Count() do
		local food = FoodsConfig.Get(i)
		local rank = RANK[PowerAdvice.Kind(food, area)]
		if rank > have then
			have = rank -- list goes up in price: the first of each better grade is the cheapest one
			table.insert(offers, { what = food.Name, price = BalanceCurve.GetItemPrice(player, food), remote = "Shop_Buy", arg = i })
		end
	end
end

local function buyPass()
	local d = data()
	local offers = {}
	if on.Bar then
		local bar = StandsConfig.Get((d.Stand or 0) + 1)
		if bar then
			table.insert(offers, { what = bar.Name, price = BalanceCurve.GetItemPrice(player, bar), remote = "Stand_Upgrade" })
		end
	end
	if on.Plot then
		local plot = FenceConfig.Upgrades[(d.FenceLevel or 0) + 1]
		if plot then
			table.insert(offers, { what = "plot " .. plot.Slots .. " slots", price = plot.Price, remote = "Plot_UpgradeFence" })
		end
	end
	if on.Power then
		powerOffer(d, offers)
	end
	-- ponytail: cheapest first, prices climb ~8x a step; rank by payback if one of the three ever lags behind
	table.sort(offers, function(a, b)
		return a.price < b.price
	end)
	for _, offer in offers do
		if ready(offer.what) then
			if offer.price > (d.Money or 0) then
				return -- save for the cheapest one, never spend past it
			end
			local reply = call(offer.remote, offer.arg)
			if not reply.Ok then
				bench(offer.what, reply.Reason)
				return
			end
			local text = ("bought %s for $%s"):format(offer.what, fmt(offer.price))
			note(text)
			toast(text)
			print("[powers] " .. text)
			return
		end
	end
end

-- claims ---------------------------------------------------------------------
local function claim(what, ...)
	local key = table.concat({ "claim", what, tostring((...)) }, " ")
	if not ready(key) then
		return false
	end
	local reply = call("Rewards_Claim", what, ...)
	if reply.Ok then
		print("[powers] claimed " .. what .. " " .. tostring((...) or ""))
	else
		bench(key, reply.Reason)
	end
	task.wait(jitter(CALL_GAP))
	return reply.Ok == true
end

local function unclaimed(found, taken)
	for name, state in found or {} do
		if state == true and (taken or {})[name] ~= true then
			return true
		end
	end
	return false
end
assert(unclaimed({ A = true }, {}) and not unclaimed({ A = true }, { A = true }) and not unclaimed(nil, nil))

local giftsTaken = 0
local offlineDone = false
local function claimPass()
	local d = data()
	if not offlineDone then
		offlineDone = true
		print("[powers] offline cash:", call("Offline_Claim").Ok and "claimed" or "nothing waiting")
		if d.FreeAnimalClaimed == false then
			print("[powers] free hero:", call("Shop_ClaimFree").Ok and "claimed" or "not available")
		end
	end
	local open = 0
	local played = now() - (player:GetAttribute("PlaytimeStart") or math.huge)
	for _, gift in RewardsConfig.Playtime do
		open += gift.Time <= played and 1 or 0
	end
	if open > giftsTaken then
		claim("Playtime", "All")
		giftsTaken = open
	end
	if d.Daily and now() - (d.Daily.LastAt or 0) >= RewardsConfig.Daily.Cooldown then
		claim("Daily")
	end
	if unclaimed(d.Index, d.IndexClaimed) then
		claim("IndexAll")
	end
	for _, list in { IndexConfig.Mutations, IndexConfig.EventMutations } do
		for _, m in list do
			local name = type(m) == "table" and m.Name or m
			if type(name) == "string" and unclaimed((d.IndexMut or {})[name], (d.IndexMutClaimed or {})[name]) then
				claim("IndexAll", nil, name)
			end
		end
	end
	local worn = d.EquippedTrail ~= "" and TrailsConfig.ByArea[d.EquippedTrail]
	local best, bestBonus = nil, worn and worn.Bonus or 0
	for _, area in AreasConfig.List do
		local trail, full = TrailsConfig.ByArea[area.Key], true
		for _, hero in AnimalsData[area.Key] or {} do
			full = full and (d.Index or {})[hero.ModelName] == true
		end
		if trail and full and AnimalsData[area.Key] then
			local have = (d.TrailsClaimed or {})[area.Key] == true or claim("Trail", area.Key)
			if have and trail.Bonus > bestBonus then
				best, bestBonus = area.Key, trail.Bonus
			end
		end
	end
	if best then
		claim("TrailEquip", best)
	end
end

local function missionPass()
	local d = data().Doomsday or {}
	for _, m in DoomsdayConfig.Missions do
		if ((d.Progress or {})[m.Key] or 0) >= m.Goal and (d.Claimed or {})[m.Key] ~= true and ready("mission " .. m.Key) then
			local reply = call("Doomsday_ClaimMission", m.Key)
			if reply.Ok then
				print(("[powers] mission %s: +%s coins"):format(m.Key, tostring(reply.Coins)))
			else
				bench("mission " .. m.Key, reply.Reason)
			end
			task.wait(jitter(CALL_GAP))
		end
	end
end

local function eventBuyPass()
	local d = data()
	local item = eventItem and DoomsdayConfig.ShopItem(eventItem)
	if not item or (d.DoomCoins or 0) < item.Price or not ready("event " .. item.Name) then
		return
	end
	if item.OneTime and ((d.Doomsday or {}).Bought or {})[item.Key] then
		return
	end
	local reply = call("Doomsday_Buy", item.Key)
	if reply.Ok then
		print("[powers] event shop: bought " .. item.Name)
	else
		bench("event " .. item.Name, reply.Reason)
	end
end

-- Nothing here touches throwing or training, so it runs alongside the farm. Order matters: Equip Best
-- first, so that what is left over really is spare.
task.spawn(function()
	local claimAt = 0
	while running do
		local passes = {
			{ "Equip", equipPass },
			{ "Fuse", fusePass },
			{ "Sell", sellPass },
		}
		if on.Bar or on.Plot or on.Power then
			table.insert(passes, { nil, buyPass })
		end
		if os.clock() >= claimAt then
			claimAt = os.clock() + CLAIM_GAP
			table.insert(passes, { "Claims", claimPass })
			table.insert(passes, { "Missions", missionPass })
			table.insert(passes, { "EventBuy", eventBuyPass })
		end
		for _, pass in passes do
			if running and (pass[1] == nil or on[pass[1]]) then
				local ok, err = pcall(pass[2])
				if not ok then
					warn(("[powers] %s pass threw: %s"):format(pass[1] or "Buy", tostring(err)))
				end
				task.wait(jitter(CALL_GAP))
			end
		end
		task.wait(jitter(PASS_GAP))
	end
end)

-- watchdog: a parked farm thread cannot report itself
task.spawn(function()
	while running do
		task.wait(5)
		if mark ~= "idle" and os.clock() - markAt > 45 then
			warn(("[powers] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Throw Powers for Superheroes", statusBar = true })
if not Window then
	running = false
	for _, c in conns do
		c:Disconnect()
	end
	return -- panel_obsidian.lua already said why
end

local function toggle(box, idx, text, tip)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = function(value)
			on[idx] = value
		end,
	})
end

local rarities = {}
for i, row in RarityConfig.List do
	rarities[i] = row.Name
end
local function rarityPicker(box, idx, text, set, default)
	ticked(default, set)
	box:AddDropdown(idx, {
		Text = text,
		Values = rarities,
		Default = default,
		Multi = true,
		Callback = function(picked)
			ticked(picked, set)
		end,
	})
end

local Tab = Window:AddTab("Main", "zap")
local Farm = Tab:AddLeftGroupbox("Farm", "zap")
toggle(Farm, "Throw", "Auto throw", "A perfect throw about every 6 seconds, without the cutscene. The wait is the server's.")
toggle(Farm, "Train", "Auto train", "Trains wherever you stand and takes the x2 orbs. With Auto throw on, it fills the wait between throws.")
toggle(Farm, "Lucky", "Use lucky throws", "Spends one saved Lucky Throw on every automatic throw while this is on.")

local Heroes = Tab:AddLeftGroupbox("Heroes", "users")
toggle(Heroes, "Equip", "Equip best", "Puts your best earners on the plot after new catches.")
toggle(Heroes, "Fuse", "Fuse spares", "Fuses three spare heroes of one ticked rarity into one, for a fee. Random result. Cannot be undone.")
rarityPicker(Heroes, "FuseRarity", "Rarities to fuse", fuseRarity, { "Common", "Uncommon", "Rare" })
toggle(Heroes, "Sell", "Sell spares", "Sells spare heroes of the ticked rarities, except those being saved to fuse. Cannot be undone.")
rarityPicker(Heroes, "SellRarity", "Rarities to sell", sellRarity, { "Common", "Uncommon", "Rare" })
Heroes:AddLabel("Spare = your plot is full and the hero earns no more than the worst one on it. Locked and bought heroes are kept.", true)

local Buy = Tab:AddRightGroupbox("Upgrade", "shopping-cart")
toggle(Buy, "Bar", "Pull-up bar", "More XP per rep. The cheapest of the ticked upgrades is always bought first.")
toggle(Buy, "Power", "Power", "Buys a power only when it improves the odds in the area you land in, then equips it.")
toggle(Buy, "Plot", "Plot", "More hero slots.")

local Extras = Tab:AddRightGroupbox("Rewards", "gift")
toggle(Extras, "Claims", "Claim rewards", "Playtime, daily, index, zone trails, offline cash and the free hero.")

local Event = Tab:AddRightGroupbox("Monarch event", "crown")
toggle(Event, "Missions", "Claim missions", "Claims each Invasion mission once it is finished.")
toggle(Event, "EventBuy", "Buy event item", "Buys the item below whenever you have the Monarch Coins. Eggs go to your inventory.")
local itemNames, itemKey = {}, {}
for i, item in DoomsdayConfig.Shop do
	itemNames[i] = ("%s (%d)"):format(item.Name, item.Price)
	itemKey[itemNames[i]] = item.Key
end
eventItem = itemKey[itemNames[1]]
Event:AddDropdown("EventItem", {
	Text = "Item",
	Values = itemNames,
	Default = 1,
	Callback = function(name)
		eventItem = itemKey[name]
	end,
})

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
	local d = data()
	pcall(Window.SetStatus, Window, {
		{ "Level", tostring(d.Level or "?") },
		{ "Cash", ("$%s (+%s/s)"):format(fmt(d.Money or 0), fmt(player:GetAttribute("IncomeRate") or 0)) },
		{ "Caught", tostring(stats.caught) },
		{ "Orbs", tostring(stats.orbs) },
		{ "Fused", tostring(stats.fused) },
		{ "Sold", ("%d ($%s)"):format(stats.sold, fmt(stats.earned)) },
		{ "Now", (on.Throw or stats.caught > 0) and nowNote or training and "training" or nowNote },
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- The game moves you to a new server after 18 minutes without input, which would end the script. Its clock
-- does not hear VirtualUser clicks (probed), so set the upvalue IdleSeconds() reads.
local idleSeconds = require(Controllers.AFKRejoin).IdleSeconds
task.spawn(function()
	while running do
		local ok, err = pcall(function()
			for i, v in debug.getupvalues(idleSeconds) do
				if type(v) == "number" then
					debug.setupvalue(idleSeconds, i, os.clock())
				end
			end
			assert(idleSeconds() < 5, "the idle clock did not reset")
		end)
		if not ok then
			warn("[powers] cannot hold off the game's AFK rejoin (18 min without input):", err)
			return
		end
		task.wait(IDLE_RESET)
	end
end)

-- Roblox's own 20 minute kick does hear them.
local VirtualUser = game:GetService("VirtualUser")
table.insert(conns, player.Idled:Connect(function()
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end)
end))

-- last, so the autoload finds every control
Window:AddSettingsTab("ThrowPowersForSuperheroes", {})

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
	if training then
		training = false
		task.spawn(call, "Training_Stop") -- or the server keeps you training and refuses your own throws
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().throwPowersStop = nil
end)

getgenv().throwPowersStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().throwPowersStop = nil
end
