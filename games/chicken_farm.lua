--[[ Chicken Farm -- eggs, cash, chickens, tiers, rebirth, claims (137233438285284)

     EGGS    : every egg is collected by id the moment it drops (Collect Egg; accepted from across the plot,
               probed at 58 studs). Separate toggles deposit them (Deposit Eggs) and empty the cash collector
               (Collect Cash). All remotes from where you stand: nothing walks. ~0.45 DDe/s steady at R19.
     DEPOSIT : a deposit pays eggs x your Deposit upgrade x the world Egg Multiplier
               (ReplicatedStorage.Values.EggMultiplier, 0.5x..1.5x, re-rolled on a countdown; a weekend
               "MaximizeEggMultiplier" event pins it at 1.5x). "Deposit at" holds eggs until the multiplier
               reaches the slider. Held eggs are kept by the server, never lost.
     BUY     : Buy Chickens with the largest amount you can pay for (1000 / 100 / 25 / 5 / 1). The server
               merges every 3 of a tier into 1 of the next by itself, so Merge Chickens is never needed.
               Buying pauses while a Buy Tier upgrade is waiting on cash, and once the rebirth price is
               within "Save for rebirth" minutes of income (Networth per second), so the cash can pile up.
               A cash target alone never trips: buying spends every coin the moment it lands.
     TIER    : Upgrade Buy Tier Level once you have the chickens and the cash (capped by rebirth: 38 at R19).
     PROCESS : Upgrade Process Level x10 whenever ten levels cost under PROCESS_SHARE of your cash.
     REBIRTH : Rebirth the moment cash covers Chickens.GetRebirthReq (x4 cash boost at R19 -> R20).
     OBBY    : Claim Obby with no obby run: x2 eggs for 5 min, every 15 min (Chickens.OBBY_COOLDOWN).
     CLAIMS  : one toggle each: playtime rewards as they come due, the next index reward, offline earnings.
     LUCKY   : lucky blocks dropped on your plot (or given by playtime): Collect Lucky Block, Open Lucky
               Block (cash), Claim Opened Chicken. A tier-t chicken counts 3^(t-1) toward TotalChickens, so a
               block is opened when its expected count per cash beats buying 1000 chickens, and chicken
               buying waits for it. Playtime block 19 (Ancient, tiers 42-45, 7.94 DDe) was ~3x buying.
     GEMS    : the cheapest ticked gem upgrade you can afford (Purchase Upgrade). Gems from diamond eggs
               stop at GemsCollected 500.

     Every number comes from Paper.Stats.GetValue (the game's own stat mirror), every price from the
     game's Chickens module, so a balance patch is picked up for free.

     Probed and dead (do not re-probe):
       Collect Egg on an id already collected, or a made-up id   ignored, no eggs
       Rebirth below the price           refused "You need $X more to afford this!"
       Admin Panel Access                false. Studio Test (EggBoost, MaxUpgrades, OldBuyTiers,
                                         RebirthCash, ResetUpgrades) is Studio only
     Not wired (Robux / ads): Prepare Skip Rebirth, Request Product Skip Upgrade, lucky block reroll,
       cash multipliers, Watch Ad / Claim Cash Rewards / Claimed Instant Process.
     Not wired (no use): Merge Chickens (Buy merges), Claim Group Reward (needs the Roblox group),
       Claim Quest / Claim Quest Bonus / Claim Streak (Tables.Quests.Enabled = false), Redeem Code (no code
       list in the client), Equip Tag (cosmetic), Claimed Offline Reward is the ad double of offline.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().chickenFarmStop() ]]

-- config ---------------------------------------------------------------------
local DEPOSIT_EVERY = 2 -- seconds between deposits while eggs are held; the game's own pad allows one per 2s
local CASH_EVERY = 2 -- seconds between cash collects
local SWEEP_EVERY = 1 -- re-scan workspace.Eggs for eggs the ChildAdded hook missed (dropped before start)
local SPEND_GAP = 0.25 -- between spend calls; the game's own buy pad repeats at 0.15s
local SPEND_IDLE = 0.5 -- nothing to buy: look again after this
local PROCESS_SHARE = 0.01 -- buy Process x10 while it costs under this share of cash. Raise to process faster
local SAVE_DEFAULT = 10 -- chicken buying stops once the rebirth is this many minutes of income away; 0 never stops
local INCOME_WINDOW = 60 -- seconds of Networth growth the income rate is measured over (spending does not lower Networth). 10 read 30 DDe/s off one backlog deposit and flipped buying to saving
local DEPOSIT_AT_DEFAULT = 1.5 -- the world multiplier tops out at 1.5x
local CLAIM_EVERY = 10 -- seconds between claim passes (obby, index, offline)
local PLAYTIME_EVERY = 30 -- the playtime list is a server call: ask this often
local INDEX_BACKOFF = 120 -- an index reward the server refused ("Discover 1 more") is asked again after this
local LUCKY_EVERY = 1
local GEM_EVERY = 2
local BUY_AMOUNTS = { 1000, 100, 25, 5, 1 } -- the pads' amounts; 1000 is the 100 pad's big mode
local GEM_DEFAULT = { -- ticked to start: the ones that raise egg income
	DepositMultiUpgrade = true,
	EggValueUpgrade = true,
	GoldenChanceUpgrade = true,
	DiamondChanceUpgrade = true,
	VoidChanceUpgrade = true,
}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().chickenFarmStop then
	getgenv().chickenFarmStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[chickenfarm]", ...)
end

-- The strip is drained from a Heartbeat: a loop thread that writes to the window throws
-- "lacking capability Plugin" after its first task.wait.
local pending, lastSaid = {}, nil
local function say(msg, quiet)
	pending.now = msg
	if not quiet and msg ~= lastSaid then
		lastSaid = msg
		log(msg)
	end
end

-- game -----------------------------------------------------------------------
local ok, Paper, Chickens, PlaytimeRewards, IndexRewards = pcall(function()
	return require(ReplicatedStorage.Paper),
		require(ReplicatedStorage.Modules.Shared.Chickens),
		require(ReplicatedStorage.Tables.PlaytimeRewards),
		require(ReplicatedStorage.Tables.IndexRewards)
end)
if not ok then
	warn("[chickenfarm] the game's modules did not load:", Paper)
	return
end
local Values = ReplicatedStorage:WaitForChild("Values", 15)
local EggMult = Values and Values:FindFirstChild("EggMultiplier")
local EggsFolder = workspace:WaitForChild("Eggs", 15)
if not EggsFolder then
	warn("[chickenfarm] workspace.Eggs never showed up")
	return
end

local function stat(key)
	local good, v = pcall(Paper.Stats.GetValue, key)
	return good and v or nil
end
local function num(key)
	return tonumber(stat(key)) or 0
end
-- (ok, message) as the game's dispatcher returns them; a throw reads as a refusal with its text
local function invoke(cmd, ...)
	local good, a, b = pcall(Paper.Network.InvokeServer, cmd, ...)
	if not good then
		return false, tostring(a)
	end
	return a, b
end
local function fire(cmd, ...)
	pcall(Paper.Network.FireServer, cmd, ...)
end
local function fmt(n)
	local good, s = pcall(Paper.Number.format, n)
	return good and s or tostring(n)
end

local function ticked(values)
	local set = {}
	for k, v in pairs(values) do
		if type(v) == "string" then
			set[v] = true -- list form
		elseif v then
			set[k] = true -- map form
		end
	end
	return set
end
assert(ticked({ "a", "b" }).b and ticked({ a = true }).a and not ticked({ a = false }).a, "ticked reads both shapes")

-- largest pad amount whose price fits the cash, or nil
local function bestAmount(cash, priceOf)
	for _, n in ipairs(BUY_AMOUNTS) do
		if priceOf(n) <= cash then
			return n
		end
	end
	return nil
end
assert(bestAmount(250, function(n)
	return n * 2
end) == 100, "bestAmount picks the largest that fits")
assert(bestAmount(1, function(n)
	return n * 2
end) == nil, "bestAmount nil when nothing fits")

local stats = { eggs = 0, deposits = 0, bought = 0, tiers = 0, process = 0, rebirths = 0, claims = 0, blocks = 0, gems = 0 }

-- loops ----------------------------------------------------------------------
-- One generation counter per loop: switching off bumps it, so a sleeping lap ends on its own and a quick
-- off/on never runs two copies.
local setters = {}
local function loop(name, every, body)
	local gen = 0
	local function set(on)
		gen += 1
		local mine = gen
		if not on then
			return
		end
		task.spawn(function()
			while gen == mine do
				local good, waitFor = pcall(body)
				if not good then
					warn("[chickenfarm]", name, waitFor)
				end
				task.wait(good and tonumber(waitFor) or every)
			end
		end)
	end
	setters[#setters + 1] = set
	return set
end

-- farm -----------------------------------------------------------------------
local depositAt = DEPOSIT_AT_DEFAULT

local function grabEgg(e)
	if e:GetAttribute("Tier") and not e:GetAttribute("LuckyBlock") then
		fire("Collect Egg", e.Name)
		stats.eggs += 1
		e:Destroy() -- what the game's own CollectEgg does; a leftover would be fired again by the sweep
	end
end

local sweep = loop("sweep", SWEEP_EVERY, function()
	for _, e in ipairs(EggsFolder:GetChildren()) do
		grabEgg(e)
	end
end)

local deposit = loop("deposit", DEPOSIT_EVERY, function()
	if num("Eggs") <= 0 then
		return
	end
	local m = EggMult and EggMult.Value or 1
	if m < depositAt - 0.001 then
		say(("holding %s eggs: multiplier %.2fx < %.2fx"):format(fmt(num("Eggs")), m, depositAt), true)
		return
	end
	local good, msg = invoke("Deposit Eggs")
	if good then
		stats.deposits += 1
		say(tostring(msg or "deposited"), stats.deposits % 20 ~= 1)
	else
		say("deposit refused: " .. tostring(msg))
	end
end)

local cash = loop("cash", CASH_EVERY, function()
	if num("CashCollect") > 0 then
		invoke("Collect Cash")
	end
end)

local eggCon
local function setEggs(on)
	if eggCon then
		eggCon:Disconnect()
		eggCon = nil
	end
	if on then
		eggCon = EggsFolder.ChildAdded:Connect(grabEgg) -- the game names and tags the egg before parenting it
	end
	sweep(on)
	say(on and "collecting eggs" or "egg collect off")
end

-- spend ----------------------------------------------------------------------
-- One loop for every cash spend, so the order holds: rebirth, then the buy tier, then process, then
-- chickens with whatever is left. Two loops would race for the same cash.
local buyOn, tierOn, processOn, rebirthOn, luckyOn = false, false, false, false, false
local Luckyblocks = require(ReplicatedStorage.Tables.Luckyblocks)

-- A tier-t chicken counts 3^(t-1) toward TotalChickens (probed: 1000 tier 36 = +1000 * 3^35, one lucky
-- tier 36 = +3^35), and TotalChickens is what the next buy tier asks for. So value = that count per cash.
local function chickenWorth(tier)
	return 3 ^ (tier - 1)
end
local function blockValue(block, cost)
	local b = Luckyblocks.Blocks[block]
	if not b or not cost or cost <= 0 then
		return 0
	end
	local worth = 0
	for tier, pct in pairs(b.Chances) do
		worth += chickenWorth(tier) * pct / 100
	end
	return worth / cost
end
assert(blockValue(-1, 5) == 0, "unknown block is worth nothing")
local saveMinutes = SAVE_DEFAULT
local saving = false -- last save decision, so the switch is logged once

-- income = Networth growth per second. Buying does not lower Networth, collecting raises it.
local rate, lastNw, lastNwAt = nil, nil, 0
local function sampleIncome()
	local now, nw = os.clock(), num("Networth")
	if now - lastNwAt < INCOME_WINDOW then
		return
	end
	if lastNw and nw >= lastNw then -- a rebirth can drop it: keep the old rate
		rate = (nw - lastNw) / (now - lastNwAt)
	end
	lastNw, lastNwAt = nw, now
end

-- save when the rebirth is within `minutes` of income, counting the cash already held
local function shouldSave(req, cashNow, income, minutes)
	if not req or minutes <= 0 or not income or income <= 0 then
		return false
	end
	return (req - cashNow) / income <= minutes * 60
end
assert(shouldSave(1000, 0, 2, 10) and not shouldSave(1000, 0, 1, 10), "within 10 min at 2/s, not at 1/s")
assert(not shouldSave(nil, 0, 2, 10) and not shouldSave(1000, 0, nil, 10) and not shouldSave(1000, 0, 2, 0), "no req/rate/off")

local function spendOnce()
	local cashNow, reb = num("Cash"), num("Rebirth")
	local req = Chickens.GetRebirthReq(reb + 1)
	if rebirthOn and req and cashNow >= req then
		local good, msg = invoke("Rebirth")
		if good then
			stats.rebirths += 1
			say(("rebirth %d -> %d"):format(reb, reb + 1))
		else
			say("rebirth refused: " .. tostring(msg))
		end
		return true
	end

	local tierWait = false
	if tierOn then
		local bt = num("BuyTierLevel")
		local cost = Chickens.GetUpgTierCost(bt)
		if cost and bt < Chickens.GetBuyTierCap(reb) and num("TotalChickens") >= Chickens.GetUpgTierReq(bt) then
			if cashNow >= cost then
				local good, msg = invoke("Upgrade Buy Tier Level")
				if good then
					stats.tiers += 1
					say(("buy tier %d -> %d for %s"):format(bt, bt + 1, fmt(cost)))
				else
					say("buy tier refused: " .. tostring(msg))
				end
				return true
			end
			tierWait = true -- the chickens are there, the cash is not: buying chickens would eat it
		end
	end

	-- an equipped lucky block that beats buying per cash is opened first, saved for if short;
	-- one that doesn't is left alone (opening it would only cost chickens)
	local blockWait = false
	local eq = luckyOn and num("EquippedLuckyBlock") or 0
	if eq ~= 0 and num("AwardedChicken") == 0 then
		local cost = Chickens.GetLuckyBlockCost(num("TotalChickens"), eq)
		local bt = num("BuyTierLevel")
		local buyValue = 1000 * chickenWorth(bt) / Chickens.GetBulkBuyCost(num("TotalChickens"), bt, 1000)
		if stat("IsCurrentLuckyBlockFree") or blockValue(eq, cost) >= buyValue then
			if stat("IsCurrentLuckyBlockFree") or cashNow >= cost then
				local good, msg = invoke("Open Lucky Block")
				if good then
					say(("opened lucky block %d for %s"):format(eq, fmt(cost)))
				else
					say("lucky block refused: " .. tostring(msg))
				end
				return true
			end
			blockWait = true
		end
	end

	if processOn then
		local pl = num("ProcessingLevel")
		if reb >= Chickens.ProcessBulkRebirth and Chickens.GetProcessBulkCost(pl, Chickens.ProcessBulkLevels) <= cashNow * PROCESS_SHARE then
			if invoke("Upgrade Process Level x10") then
				stats.process += Chickens.ProcessBulkLevels
				return true
			end
		elseif Chickens.GetProcessCost(pl) <= cashNow * PROCESS_SHARE then
			if invoke("Upgrade Process Level") then
				stats.process += 1
				return true
			end
		end
	end

	if buyOn and blockWait then
		say("saving for the lucky block", true)
	elseif buyOn and not tierWait then
		local save = rebirthOn and shouldSave(req, cashNow, rate, saveMinutes)
		if save ~= saving then
			saving = save
			log(save and ("saving for rebirth %s at %s/s"):format(fmt(req), fmt(rate or 0)) or "buying chickens")
		end
		if save then
			say(("saving for rebirth: %s / %s"):format(fmt(cashNow), fmt(req)), true)
			return false
		end
		local tc, bt = num("TotalChickens"), num("BuyTierLevel")
		local n = bestAmount(cashNow, function(k)
			return Chickens.GetBulkBuyCost(tc, bt, k)
		end)
		if n then
			local good, msg = invoke("Buy Chickens", n)
			if good then
				stats.bought += n
				return true
			end
			say("buy refused: " .. tostring(msg))
		end
	elseif buyOn and tierWait then
		say("saving for the next buy tier", true)
	end
	return false
end

local spend = loop("spend", SPEND_IDLE, function()
	return spendOnce() and SPEND_GAP or SPEND_IDLE
end)
local function refreshSpend()
	spend(buyOn or tierOn or processOn or rebirthOn or luckyOn)
end

-- gems -----------------------------------------------------------------------
local gemOn = {}
local gems = loop("gems", GEM_EVERY, function()
	local have = num("Gems")
	local best, bestCost
	for name in pairs(gemOn) do
		local cost = Chickens.GetUpgradeCost(name, num(name))
		if cost and cost <= have and (not bestCost or cost < bestCost) then
			best, bestCost = name, cost
		end
	end
	if best then
		local lv = num(best)
		local good, msg = invoke("Purchase Upgrade", best)
		if good then
			stats.gems += 1
			say(("gem upgrade %s -> %d"):format(best, lv + 1)) -- the stat replicates a beat after the reply
			return 0.3
		end
		say(("gem upgrade %s refused: %s"):format(best, tostring(msg)))
	end
	return GEM_EVERY
end)

-- lucky blocks ---------------------------------------------------------------
-- Collect and claim here; opening spends cash, so it lives in spendOnce.
local lucky = loop("lucky", LUCKY_EVERY, function()
	if num("AwardedChicken") ~= 0 then
		local tier = num("AwardedChicken")
		fire("Claim Opened Chicken")
		stats.blocks += 1
		say(("lucky block: claimed a tier %d chicken"):format(tier))
		return 1
	end
	if num("EquippedLuckyBlock") ~= 0 then
		return LUCKY_EVERY -- ponytail: unprobed whether a second Collect replaces the held block; wait for the open
	end
	for _, e in ipairs(EggsFolder:GetChildren()) do
		if e:GetAttribute("LuckyBlock") then
			if invoke("Collect Lucky Block", e.Name) then
				e:Destroy()
			end
			break
		end
	end
	return LUCKY_EVERY
end)

-- claims ---------------------------------------------------------------------
local obbyOn, playtimeOn, indexOn, offlineOn = false, false, false, false
local nextPlaytime, nextIndex = 0, 0

local function claimPlaytime()
	local good, v = invoke("Get Playtime Rewards")
	if not good or type(v) ~= "table" or type(v.Claimed) ~= "table" then
		return
	end
	local done = {}
	for _, i in ipairs(v.Claimed) do
		done[i] = true
	end
	for i, r in ipairs(PlaytimeRewards.Rewards) do
		if not done[i] and r.Time <= (v.Elapsed or 0) then
			local got, msg = invoke("Claim Playtime Reward", i)
			if got then
				stats.claims += 1
				say(("playtime %d: %s"):format(i, tostring(msg)))
			end
		end
	end
end

local claims = loop("claims", CLAIM_EVERY, function()
	if obbyOn and Paper.Misc.GetUnixTime() - num("LastObbyClaim") >= (Chickens.OBBY_COOLDOWN or 900) then
		local good, msg = invoke("Claim Obby")
		if good then
			stats.claims += 1
			say("obby: " .. tostring(msg))
		end
	end
	local now = os.clock()
	if playtimeOn and now >= nextPlaytime then
		nextPlaytime = now + PLAYTIME_EVERY
		claimPlaytime()
	end
	local nextReward = indexOn and IndexRewards.GetNext(stat("IndexRewardsClaimed") or {})
	if nextReward and now >= nextIndex then
		local good, msg = invoke("Claim Index Reward", nextReward)
		if good then
			stats.claims += 1
			say("index: " .. tostring(msg))
		else
			nextIndex = now + INDEX_BACKOFF -- "Discover N more chickens first!"
		end
	end
	if offlineOn and num("OfflineEarnings") > 0 then
		local good, amount = invoke("Claim Offline Earnings")
		if good then
			stats.claims += 1
			say("offline eggs: " .. fmt(tonumber(amount) or 0))
		end
	end
end)
local function refreshClaims()
	claims(obbyOn or playtimeOn or indexOn or offlineOn)
end

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Chicken Farm", statusBar = true })
if not Window then
	return
end

local Main = Window:AddTab("Farm", "egg")
local Farm = Main:AddLeftGroupbox("Eggs", "egg")
local Spend = Main:AddRightGroupbox("Spend", "coins")
local Extra = Window:AddTab("Extras", "gift")
local Claims = Extra:AddLeftGroupbox("Claims", "gift")
local Side = Extra:AddRightGroupbox("Lucky blocks and gems", "gem")

Farm:AddToggle("Eggs", {
	Text = "Auto Collect Eggs",
	Tooltip = "Collects every egg the moment it drops, by remote: you can stand anywhere on your plot",
	Default = false,
	Callback = setEggs,
})
Farm:AddToggle("Deposit", {
	Text = "Auto Deposit Eggs",
	Tooltip = "Deposits held eggs every few seconds once the world multiplier reaches the slider below",
	Default = false,
	Callback = deposit,
})
Farm:AddToggle("Cash", {
	Text = "Auto Collect Cash",
	Tooltip = "Empties the cash collector every few seconds",
	Default = false,
	Callback = cash,
})
Farm:AddSlider("DepositAt", {
	Text = "Deposit at multiplier",
	Tooltip = "Holds eggs until the world Egg Multiplier (the sign by the deposit, 0.5x to 1.5x) is at least this. Held eggs are kept. 0.5 deposits every time",
	Default = DEPOSIT_AT_DEFAULT,
	Min = 0.5,
	Max = 1.5,
	Rounding = 2,
	Suffix = "x",
	Callback = function(v)
		depositAt = tonumber(v) or DEPOSIT_AT_DEFAULT
	end,
})

Spend:AddToggle("Buy", {
	Text = "Auto Buy Chickens",
	Tooltip = "Buys the largest amount you can pay for (1000/100/25/5/1); the server merges them. Pauses while a Buy Tier upgrade waits on cash, and (with Auto Rebirth on) once the rebirth is within the save minutes of income",
	Default = false,
	Callback = function(state)
		buyOn = state
		refreshSpend()
	end,
})
Spend:AddInput("SaveMinutes", {
	Text = "Save for rebirth (minutes of income)",
	Tooltip = "With Auto Rebirth on, chicken buying stops once your income would pay the next rebirth within this many minutes, so the cash can pile up. Higher = rebirth sooner, fewer chickens first. 0 keeps buying",
	Default = tostring(SAVE_DEFAULT),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		saveMinutes = math.max(tonumber(text) or SAVE_DEFAULT, 0)
	end,
})
Spend:AddToggle("Tier", {
	Text = "Auto Buy Tier",
	Tooltip = "Upgrades the Buy Tier once you have the chickens and cash (capped by your rebirth). Chicken buying waits while the upgrade is short of cash",
	Default = false,
	Callback = function(state)
		tierOn = state
		refreshSpend()
	end,
})
Spend:AddToggle("Process", {
	Text = "Auto Process Upgrade",
	Tooltip = "Buys Process levels (x10 when unlocked) while they cost under 1% of your cash",
	Default = false,
	Callback = function(state)
		processOn = state
		refreshSpend()
	end,
})
Spend:AddToggle("Rebirth", {
	Text = "Auto Rebirth",
	Tooltip = "Rebirths the moment your cash covers the price, the same call as the Rebirth button",
	Default = false,
	Callback = function(state)
		rebirthOn = state
		refreshSpend()
	end,
})

Claims:AddToggle("Obby", {
	Text = "Auto Obby x2 Eggs",
	Tooltip = "Claims the obby reward without running it: x2 eggs for 5 minutes, every 15 minutes",
	Default = false,
	Callback = function(state)
		obbyOn = state
		refreshClaims()
	end,
})
Claims:AddToggle("Playtime", {
	Text = "Auto Playtime Rewards",
	Tooltip = "Claims each playtime reward (eggs, cash, chickens, lucky blocks) as it comes due",
	Default = false,
	Callback = function(state)
		playtimeOn = state
		refreshClaims()
	end,
})
Claims:AddToggle("Index", {
	Text = "Auto Index Rewards",
	Tooltip = "Claims the next index reward once you have discovered enough chickens",
	Default = false,
	Callback = function(state)
		indexOn = state
		refreshClaims()
	end,
})
Claims:AddToggle("Offline", {
	Text = "Auto Offline Earnings",
	Tooltip = "Claims offline earnings when the game has some waiting",
	Default = false,
	Callback = function(state)
		offlineOn = state
		refreshClaims()
	end,
})

Side:AddToggle("Lucky", {
	Text = "Auto Lucky Blocks",
	Tooltip = "Collects lucky blocks that drop on your plot, opens them and claims the chicken. A block that gives more chickens per cash than buying is opened first (chicken buying waits for it); a worse one is left closed",
	Default = false,
	Callback = function(state)
		luckyOn = state
		lucky(state)
		refreshSpend()
	end,
})
Side:AddToggle("Gems", {
	Text = "Auto Gem Upgrades",
	Tooltip = "Buys the cheapest ticked upgrade your gems cover, one at a time",
	Default = false,
	Callback = gems,
})
local gemValues, gemDefault = {}, {}
for _, name in ipairs(Chickens.GetUpgradeNames()) do
	gemValues[#gemValues + 1] = name
	if GEM_DEFAULT[name] then
		gemDefault[#gemDefault + 1] = name
		gemOn[name] = true -- Default does not fire the callback, so arm by hand
	end
end
table.sort(gemValues)
Side:AddDropdown("GemUpgrades", {
	Text = "Gem upgrades to buy",
	Tooltip = "Cheapest ticked first. The defaults are the ones that raise egg income",
	Values = gemValues,
	Default = gemDefault,
	Multi = true,
	Callback = function(picked)
		table.clear(gemOn)
		for name in pairs(ticked(picked)) do
			gemOn[name] = true
		end
	end,
})

-- status strip ---------------------------------------------------------------
local conns = {}
local note = "idle"
local nextStrip = 0
table.insert(
	conns,
	RunService.Heartbeat:Connect(function()
		if pending.now then
			note, pending.now = pending.now, nil
		end
		local now = os.clock()
		if now < nextStrip then
			return
		end
		nextStrip = now + 0.5
		sampleIncome()
		local reb = num("Rebirth")
		local req = Chickens.GetRebirthReq(reb + 1)
		pcall(Window.SetStatus, Window, {
			{ "Cash", fmt(num("Cash")) },
			{ "Income", rate and (fmt(rate) .. "/s") or "-" },
			{ "Eggs", ("%s @ %.2fx"):format(fmt(num("Eggs")), EggMult and EggMult.Value or 1) },
			{ "Rebirth", req and ("%d, %d%%"):format(reb, math.floor(math.min(num("Cash") / req, 1) * 100)) or (reb .. " max") },
			{ "Tier", ("%d/%d"):format(num("BuyTierLevel"), Chickens.GetBuyTierCap(reb)) },
			{ "Eggs got", stats.eggs },
			{ "Bought", fmt(stats.bought) },
			{ "Now", note },
		})
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("ChickenFarm", {})

local VirtualUser = game:GetService("VirtualUser")
table.insert(
	conns,
	player.Idled:Connect(function()
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end)
)

-- close ----------------------------------------------------------------------
local function stopAll()
	if eggCon then
		eggCon:Disconnect()
		eggCon = nil
	end
	buyOn, tierOn, processOn, rebirthOn, luckyOn = false, false, false, false, false
	obbyOn, playtimeOn, indexOn, offlineOn = false, false, false, false
	for _, set in ipairs(setters) do
		set(false)
	end
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().chickenFarmStop = nil
end)

getgenv().chickenFarmStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().chickenFarmStop = nil
end
