--[[ Drop An Egg To The Core -- perfect drops, lifting, smart buying, rebirth, pets, free claims (126736795799098)

     DROP    : Drop:InvokeServer(1, hole). The first argument is the meter score and the server takes it as sent:
               1 = PERFECT (quality 1) every time, 0.2 landed at 0.6x the depth. The pet is in the save with the
               reply; no meter, fall or hatch is waited on. The server accepts one drop per ~3.5s
               (3.47-3.67 over 13). Works from anywhere, on the mat too, while lifting.
               depth = power x 2 x (0.55 + 0.45 x score) x (0.92..1.08 at random) x the egg's depth bonus.
               Lucky drops are spent by the server on the next drop, no call for it. With "Use Lucky Drops"
               off, dropping pauses while you have any: that is the only way to keep them.
     LIFT    : Lift:FireServer(). The server pays at most ~2.9 a second (the game's own loop does 1.55) and only
               within ~12 studs of your mat (paid at 12, nothing at 16). liftBubble is the x2 bubble: 12s of x2,
               accepted again every 20.2s, no bubble on screen needed. Together 4.2 lifts/s.
     BUY     : the next bar, trail, egg or pen slot, ranked by growth per dollar from the game's config. It saves
               up to SAVE_MAX seconds for a better one instead of spending on a worse one.
     REBIRTH : one more candidate in the same ranking. Resets cash, power and bar; keeps pets, eggs, trail, pen
               slots and index (seen live), so it only runs when the bars and power come back inside the seconds
               you set. Live: from power 316 and bar 1 back past the old depth in 20s.
     PETS    : equipBest when a better pet is waiting; craftOne on 5 identical spare pets (x3 gold, or the bigger
               size when that multiplies more). SELL takes spares of the rarities you tick, never one of the
               "keep" kinds (gold, big, ...), never a pen pet, never one that earns more than your worst pen pet.
               With Craft on it also leaves spares whose Gold version would beat that pet. Gold and big spares
               pile up at ~12 a minute (2026-12-20), so an overnight run needs some of them unticked under Keep.
     MYSTERY : Action "mystery" the moment its timer is up (5, 10, 20, 30, 120 min ladder).
     FREE    : daily, advent door, the free reward track (stops at a Robux step), finished index zones, codes.
               A finished index zone gave 5 Super Lucky (zone 15, 2026-12-20).
               The rewards give lucky drops (x10 luck), and the server spends one on every drop it can, so they
               are claimed only inside the x2 luck event (3 min in every 20) and at full depth.

     Movement: only to the mat, in hops of 28 studs (held on every try, no longer hop was tested), then a walk.

     Probed and dead (do not re-probe):
       drop sooner than ~3.5s                    nil reply; polling does not extend the wait
       lift from 16 studs or more                0 power
       lift faster than ~0.35s                   dropped, no extra power (tried 0.2 and 0.05)
       liftBubble inside 20s                     false
       Quests                                    the config has them, no client code shows or claims one
     Not probed on purpose: a meter score above 1 (a depth the game cannot produce could damage the save).
     Not wired (Robux): AutoDrop, AutoLift, TripleDrop, Lucky, BigPen, DoubleCash, luck and power packs, Frost and
       Core eggs, MysteryNow, GoldenAdvent / adventGold, the paid reward-track steps.
     Not wired: groupChest (asks you to join their group: do it by hand for a free Frost Egg).
     Checklist remotes: wired Action("buyBar"), Action("buySlot"), Action("claimIndex"), Action("equipBest"),
       Action("rebirth"), Action("sellMany"), Action2("craftOne") (the same Action remote).
       Action("buy"): Robux. Action("buyBarMax"): one bar at a time keeps the ranking. Action("craftAll") and
       Action("sellUnequipped"): would take pets the rules keep. Action("equip") / Action("sell"): one-pet forms.
       Action("craft"): a tutorial tip name, not a call. Action("feedback"): no use. Show("place"): only a visual.

     RightControl opens / closes the panel (so does the Zegion logo). Stop: getgenv().dropEggStop() ]]

-- config ---------------------------------------------------------------------
local DROP_GAP = 3.5 -- the server's floor between drops; raise if "drop refused" climbs
local DROP_RETRY = 0.2 -- a drop sent too early is retried this soon
local LIFT_GAP = 0.36 -- one lift this often; the server pays ~2.9/s at most
local LIFTS_PER_SEC = 4.2 -- measured with the x2 bubble; only used to estimate rebirth recovery
local BUBBLE_GAP = 20.4 -- the x2 bubble's cooldown is 20.2s
local MAT_REACH = 11 -- further than this from the mat, go back (paid at 12, not at 16)
local HOP = 28 -- longest hop tested, and it held
local HOP_SETTLE = 0.15 -- after each hop, before it is judged
local BUY_EVERY = 0.6
local BUY_BACKOFF = 5 -- a refused buy is not retried for this long
local SAVE_MAX = 60 -- seconds worth waiting for a better purchase before buying a worse one
local CHEAP_SECS = 3 -- while saving, still buy anything that costs under this many seconds of income
local GROWTH_POW = 1.5 -- income grows about depth^1.5 (the game's own INCOME_POW)
local LUCK_POW = 0.3 -- how much a luck multiplier is worth next to a depth one; a guess, raise to favour eggs
local PETS_EVERY = 3
local SELL_EVERY = 30
local GOLD_MULT = 3 -- with Craft on, a spare is kept when this times its income beats your worst pen pet
local CLAIM_POLL = 10 -- how often the claim loop looks for the x2 luck event (it lasts 180s)
local CLAIM_AFTER = 2700 -- claim anyway after this long without an event at full depth
local WATCHDOG = 45

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().dropEggStop then
	getgenv().dropEggStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[dropegg]", ...)
end

-- The strip is drained from a Heartbeat: a loop thread that writes to the window throws
-- "lacking capability Plugin" after its first task.wait.
local pending, lastSaid = nil, nil
local function say(msg)
	pending = msg
	if msg ~= lastSaid then
		lastSaid = msg
		log(msg)
	end
end

local firsts = {}
local function first(name, ...)
	if not firsts[name] then
		firsts[name] = true
		log("first " .. name, ...)
	end
end

local marks = {}
local function step(loop, what)
	marks[loop] = { what, os.clock() }
end

local function jitter(s, f)
	return s * (1 + (math.random() * 2 - 1) * (f or 0.15))
end

-- game -----------------------------------------------------------------------
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 15)
local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
local Client = player:WaitForChild("PlayerScripts"):WaitForChild("Client", 15)
if not (Remotes and Shared and Client) then
	warn("[dropegg] Remotes / Shared / Client not found: not Drop An Egg To The Core, or the game changed")
	return
end
local Drop, Action = Remotes:WaitForChild("Drop", 10), Remotes:WaitForChild("Action", 10)
local Lift, Show = Remotes:WaitForChild("Lift", 10), Remotes:WaitForChild("Show", 10)
local C = require(Shared:WaitForChild("Config"))
local Panels = require(Client:WaitForChild("Panels"))

-- The save is a local table in ClientMain, handed to Panels.init and edited in place: hold that table.
local function isSave(v)
	return type(v) == "table" and rawget(v, "pets") and rawget(v, "power") and rawget(v, "index") and rawget(v, "bar")
end
local S
pcall(function()
	for _, v in pairs(debug.getupvalues(Panels.init)) do
		if isSave(v) then
			S = v
		end
	end
end)
if not S and getgc then
	for _, v in pairs(getgc(true)) do
		if isSave(v) then
			S = v
			break
		end
	end
end
if not S then
	warn("[dropegg] could not find the save table: the game changed")
	return
end

local function fmt(n)
	local ok, s = pcall(C.short, n or 0)
	return ok and tostring(s) or tostring(math.floor(n or 0))
end
local function root()
	local ch = player.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end
local function toast(msg, color)
	pcall(Panels.toast, msg, color or Color3.fromRGB(120, 255, 130))
end
-- InvokeServer has no timeout: a call that never returns must not park the loop
local function call(remote, ...)
	local args, done, res = table.pack(...), false, nil
	task.spawn(function()
		res = table.pack(pcall(remote.InvokeServer, remote, table.unpack(args, 1, args.n)))
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < 8 do
		task.wait()
	end
	if not done then
		return nil, "no answer"
	elseif not res[1] then
		return nil, tostring(res[2])
	end
	return res[2], res[3]
end

local function perfectDepth(power)
	local egg = C.Eggs[S.egg or 1]
	return C.depthFor(power or S.power or 0, 1, 0.5) * (egg and egg.depth or 1)
end
-- "Full depth" = the best roll reaches your record zone again. The record was itself a lucky roll, so judging by
-- the average roll could stay one zone short long after the power is back.
local function atFullDepth()
	local egg = C.Eggs[S.egg or 1]
	local best = C.depthFor(S.power or 0, 1, 1) * (egg and egg.depth or 1)
	return C.zoneForDepth(best) >= C.zoneForDepth(S.bestDepth or 0)
end
local function zoneName(z)
	return C.Zones[z] and C.Zones[z].name or ("zone " .. tostring(z))
end

local stats = { drops = 0, perfect = 0, refused = 0, bought = 0, rebirths = 0, crafted = 0, sold = 0, started = os.clock() }

-- loops ----------------------------------------------------------------------
local loops = {}
local function makeLoop(name, every, pass)
	local L = { on = false, gen = 0 }
	function L.set(state)
		L.on = state
		L.gen += 1
		if not state then
			marks[name] = nil
			return
		end
		local mine = L.gen
		local function alive()
			return L.on and L.gen == mine
		end
		task.spawn(function()
			while alive() do
				step(name, "pass")
				local ok, err = pcall(pass, alive)
				if not ok then
					warn("[dropegg]", name, "pass threw:", err)
					task.wait(1)
				end
				if alive() then
					step(name, "idle")
				end
				task.wait(jitter(every))
			end
		end)
	end
	loops[name] = L
	return L
end

-- drop -----------------------------------------------------------------------
local function charges()
	return (S.luckyDrops or 0) + (S.superLucky or 0) + (S.miniLucky or 0) + (S.megaLucky or 0)
end
-- The server spends a lucky drop on the next drop whatever we do, so the only way to keep one is not to drop.
local useLucky = true
makeLoop("drop", 0, function(alive)
	local hrp = root()
	if not hrp then
		task.wait(1)
		return
	end
	if not useLucky and charges() > 0 then
		step("drop", "idle")
		say("Auto Drop paused: keeping your lucky drops (Use Lucky Drops is off)")
		task.wait(0.3)
		return
	end
	local look = hrp.CFrame.LookVector * Vector3.new(1, 0, 1)
	look = look.Magnitude > 0.1 and look.Unit or Vector3.new(0, 0, -1)
	local p = hrp.Position + look * 7
	step("drop", "drop")
	local r, err = call(Drop, 1, Vector3.new(p.X, hrp.Position.Y - 3, p.Z))
	if type(r) ~= "table" then
		stats.refused += 1
		if err then
			first("drop error", err)
		end
		task.wait(jitter(DROP_RETRY))
		return
	end
	stats.drops += 1
	if r.quality == 1 then
		stats.perfect += 1
	else
		first("drop not perfect", tostring(r.quality))
	end
	local ids = {}
	for _, pet in ipairs(r.pets or {}) do
		if pet.equipped and pet.id then
			ids[#ids + 1] = pet.id
		end
		local ok, label = pcall(Panels.petLabel, pet)
		label = ok and tostring(label) or tostring(pet.species)
		local new = r.newSpecies and r.newSpecies[pet.species]
		say(("%s in %s: %s (1 in %s, luck x%s)%s"):format(r.quality == 1 and "PERFECT" or ("score " .. tostring(r.quality)), zoneName(r.zone), label, fmt(pet.oneIn), fmt(r.luck), new and " NEW" or ""))
		if r.newZone or new or (pet.oneIn or 0) >= 1000 then
			toast((r.newZone and ("NEW ZONE " .. zoneName(r.zone) .. "! ") or "") .. label .. " (1 in " .. fmt(pet.oneIn) .. ")")
		end
	end
	Show:FireServer("done", ids) -- what the game sends when its own cutscene ends
	local t0, gap = os.clock(), DROP_GAP + math.random() * 0.5
	step("drop", "idle")
	while alive() and os.clock() - t0 < gap do
		task.wait(0.05)
	end
end)

-- lift -----------------------------------------------------------------------
local function myMat()
	local plots = workspace:FindFirstChild("Plots")
	local plot = plots and plots:FindFirstChild(tostring(player:GetAttribute("Plot")))
	local bar = plot and plot:FindFirstChild("BarStation")
	return bar and bar:FindFirstChild("Mat")
end
local function flat(a, b)
	return ((a - b) * Vector3.new(1, 0, 1)).Magnitude
end
local function goToMat(mat, alive)
	local hrp = root()
	if not hrp then
		return false
	end
	local target = Vector3.new(mat.Position.X, mat.Position.Y + 3.2, mat.Position.Z)
	for _ = 1, 40 do
		hrp = root()
		if not (hrp and alive()) then
			return false
		end
		local d = target - hrp.Position
		if d.Magnitude <= 4 then
			return true
		end
		local before = hrp.Position
		local to = d.Magnitude <= HOP and target or before + d.Unit * HOP
		hrp.CFrame = CFrame.new(to) * hrp.CFrame.Rotation
		hrp.AssemblyLinearVelocity = Vector3.zero
		task.wait(HOP_SETTLE)
		if (hrp.Position - to).Magnitude > 8 then
			first("hop undone", "walking instead")
			local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			local t0 = os.clock()
			while hum and alive() and os.clock() - t0 < 20 and flat(hrp.Position, target) > 4 do
				hum:MoveTo(target)
				task.wait(0.5)
			end
			return flat(hrp.Position, target) <= MAT_REACH
		end
	end
	return false
end

local nextBubble = 0
makeLoop("lift", LIFT_GAP, function(alive)
	local mat, hrp = myMat(), root()
	if not (mat and hrp) then
		task.wait(1)
		return
	end
	if flat(hrp.Position, mat.Position) > MAT_REACH then
		step("lift", "going to the mat")
		if not goToMat(mat, alive) then
			say("could not reach the lifting mat")
			task.wait(2)
			return
		end
	end
	Lift:FireServer()
	if os.clock() >= nextBubble then
		nextBubble = os.clock() + 2 -- until the reply says otherwise
		task.spawn(function()
			nextBubble = os.clock() + (call(Action, "liftBubble") == true and BUBBLE_GAP + math.random() * 1.5 or 2)
		end)
	end
end)

-- buy ------------------------------------------------------------------------
-- Score = long-run income growth (log scale) per dollar.
local function worth(depthRatio, luckRatio)
	return GROWTH_POW * math.log(depthRatio) + LUCK_POW * math.log(luckRatio or 1)
end

-- Best score first. Something better but out of reach is saved for, unless the wait is too long.
local function pick(list, cash, income)
	table.sort(list, function(a, b)
		return a.value / a.price > b.value / b.price
	end)
	local saving
	for _, c in ipairs(list) do
		if c.cost <= cash then
			if not saving or c.cost <= income * CHEAP_SECS then
				return c
			end
		elseif not saving and (c.cost - cash) / math.max(income, 1e-9) <= SAVE_MAX then
			saving = c
		end
	end
	return nil, saving
end
do
	local a = { key = "a", cost = 100, price = 100, value = 10 }
	local b = { key = "b", cost = 50, price = 50, value = 1 }
	assert(pick({ b, a }, 100, 1) == a) -- the better one first
	local none, saving = pick({ b, a }, 60, 1)
	assert(none == nil and saving == a) -- 40s away: save, do not spend on b
	assert(pick({ b, a }, 60, 0.1) == b) -- 400s away: buy b meanwhile
	assert(pick({ b, a }, 60, 20) == b) -- b is pocket money: buy it anyway
end

local want = { buy = false, rebirth = false }
local maxRecover = 180

local function rebirthRecovery()
	local bars = 0
	for i = 2, S.bar or 1 do
		bars += C.Bars[i].cost
	end
	local gain = C.liftGain(S.bar, S.power2x, (S.rebirths or 0) + 1, S.trail)
	return bars / math.max(S.income or 0, 1) + (S.power or 0) / (gain * LIFTS_PER_SEC)
end

local function candidates()
	local list = {}
	local function add(key, what, cost, value, price)
		list[#list + 1] = { key = key, what = what, cost = cost, value = value, price = price or cost }
	end
	local bar, nextBar = C.Bars[S.bar or 1], C.Bars[(S.bar or 1) + 1]
	if nextBar then
		add("buyBar", nextBar.name, nextBar.cost, worth(nextBar.power / bar.power))
	end
	local trail, nextTrail = C.Trails[S.trail or 0], C.Trails[(S.trail or 0) + 1]
	if nextTrail then
		add("buyTrail", nextTrail.name, nextTrail.cost, worth(nextTrail.mult / (trail and trail.mult or 1)))
	end
	local egg, nextEgg = C.Eggs[S.egg or 1], C.Eggs[(S.egg or 1) + 1]
	if nextEgg then
		add("buyEgg", nextEgg.name, nextEgg.cost, worth(nextEgg.depth / egg.depth, nextEgg.luck / egg.luck))
	end
	local slots = S.baseSlots or C.START_PEN_SLOTS
	if slots < C.MAX_PEN_SLOTS then
		add("buySlot", "pen slot " .. (slots + 1), C.slotCost(slots + 1), math.log((slots + 1) / slots))
	end
	if want.rebirth then
		local r = S.rebirths or 0
		local recover = rebirthRecovery()
		if recover <= maxRecover then
			local cost = C.rebirthCost(r)
			-- it wipes the whole wallet, so the real price is all your cash plus the income lost while recovering
			add(
				"rebirth",
				"rebirth " .. (r + 1),
				cost,
				worth(C.rebirthPower(r + 1) / C.rebirthPower(r), C.rebirthLuck(r + 1) / C.rebirthLuck(r)),
				math.max(cost, S.cash or 0) + recover * (S.income or 0)
			)
		end
	end
	return list
end

local backoff = {}
makeLoop("buy", BUY_EVERY, function()
	local list = {}
	for _, c in ipairs(candidates()) do
		if os.clock() >= (backoff[c.key] or 0) then
			list[#list + 1] = c
		end
	end
	local c, saving = pick(list, S.cash or 0, S.income or 0)
	if not c then
		if saving then
			step("buy", "idle")
			first("saving for " .. saving.what, fmt(saving.cost))
		end
		return
	end
	step("buy", c.key)
	local p0, recover = S.power, c.key == "rebirth" and rebirthRecovery() or nil
	local ok, why = call(Action, c.key)
	if ok then
		stats.bought += 1
		if c.key == "rebirth" then
			stats.rebirths += 1
			say(("REBIRTH %d: power %s reset, expected back in %ds"):format(S.rebirths or 0, fmt(p0), recover))
			toast("REBIRTH! +power and luck forever")
		else
			say(("bought %s for $%s"):format(c.what, fmt(c.cost)))
		end
		task.wait(0.4) -- the save must show it before the next ranking
	else
		backoff[c.key] = os.clock() + BUY_BACKOFF
		first("buy refused " .. c.key, c.what, fmt(c.cost), tostring(why))
	end
end)

-- pets -----------------------------------------------------------------------
local petWant = { equip = false, craft = false, sell = false }
local lastSig, nextSell = nil, 0

-- ponytail: ranks by petIncome; the per-species PEN_BOOST (up to +25%) is left to the server's equipBest
local function penCheck()
	local spare, worst, equipped = 0, math.huge, 0
	for _, p in ipairs(S.pets) do
		local inc = C.petIncome(p)
		if p.equipped then
			equipped += 1
			worst = math.min(worst, inc)
		else
			spare = math.max(spare, inc)
		end
	end
	return spare, worst, equipped
end

local function craftMode(p)
	local v, s = C.Variants[p.variant or 1], C.Sizes[p.size or 1]
	local nv, ns = C.Variants[(p.variant or 1) + 1], C.Sizes[(p.size or 1) + 1]
	local byVariant = nv and nv.mult / v.mult or 0
	local bySize = ns and ns.mult / s.mult or 0
	if byVariant == 0 and bySize == 0 then
		return nil
	end
	return byVariant >= bySize and "variant" or "size"
end
assert(craftMode({ variant = 1, size = 1 }) == "variant") -- gold x3 beats big x2

local function craftPass()
	local groups = {}
	for _, p in ipairs(S.pets) do
		if not p.equipped and not p.limited then
			local key = p.species .. "|" .. (p.size or 1) .. "|" .. (p.variant or 1)
			groups[key] = groups[key] or { n = 0, p = p }
			groups[key].n += 1
		end
	end
	for key, g in pairs(groups) do
		local mode = g.n >= C.CRAFT_COUNT and craftMode(g.p)
		if mode then
			step("pets", "craft " .. key)
			local ok, msg = call(Action, "craftOne", { key = key, mode = mode })
			if ok then
				stats.crafted += 1
				say("crafted " .. tostring(msg))
			else
				first("craft refused " .. key, tostring(msg))
			end
			return -- one a pass: the save has to catch up
		end
	end
end

-- what the two Sell dropdowns hold, by name
local sellRarity, keepKind = {}, {}
local kinds = {} -- "Gold", "Diamond", ... "Big", "Huge", ...: everything that is not plain
for _, list in ipairs({ C.Variants, C.Sizes }) do
	for i, k in ipairs(list) do
		if i > 1 then
			kinds[#kinds + 1] = k.name
			keepKind[k.name] = true -- Default does not fire the Callback, so arm it here
		end
	end
end

-- a Multi dropdown hands over its own map (or a list): copy it, the loops hold our table
local function ticked(set, picked)
	table.clear(set)
	for k, v in pairs(picked or {}) do
		if type(k) == "number" then
			set[v] = true
		elseif v then
			set[k] = true
		end
	end
	return set
end
assert(ticked({}, { Gold = true, Big = false }).Big == nil and ticked({}, { "Gold" }).Gold)

local function sellable(p, worst)
	local sp = C.SpeciesByName[p.species]
	local v, s = C.Variants[p.variant or 1], C.Sizes[p.size or 1]
	if p.equipped or p.limited or not (sp and v and s and C.Rarities[sp.rarity]) then
		return false
	end
	if not sellRarity[C.Rarities[sp.rarity].name] or keepKind[v.name] or keepKind[s.name] then
		return false
	end
	return C.petIncome(p) * (petWant.craft and GOLD_MULT or 1) < worst
end
do
	local mole = C.Rarities[C.SpeciesByName.Mole.rarity].name
	assert(not sellable({ species = "Mole" }, math.huge)) -- nothing ticked sells nothing
	sellRarity[mole] = true
	assert(sellable({ species = "Mole" }, math.huge))
	assert(not sellable({ species = "Mole", variant = 2 }, math.huge)) -- gold is kept by default
	assert(not sellable({ species = "Mole", size = 2 }, math.huge)) -- so is big
	assert(not sellable({ species = "Mole", equipped = true }, math.huge))
	assert(not sellable({ species = "Mole" }, 0)) -- better than the worst pen pet
	sellRarity[mole] = nil
end

local pets = makeLoop("pets", PETS_EVERY, function()
	if petWant.craft then
		craftPass()
	end
	local spare, worst, equipped = penCheck()
	if petWant.equip then
		local sig = #S.pets .. "|" .. spare .. "|" .. worst .. "|" .. (S.penSlots or 0)
		if sig ~= lastSig and spare > 0 and (spare > worst or equipped < (S.penSlots or 0)) then
			step("pets", "equipBest")
			local i0 = S.income or 0
			local ok, why = call(Action, "equipBest")
			lastSig = sig
			task.wait(0.4)
			if ok then
				if (S.income or 0) ~= i0 then
					say(("equip best: $%s/s -> $%s/s"):format(fmt(i0), fmt(S.income)))
				end
			else
				first("equipBest refused", tostring(why))
			end
			_, worst, equipped = penCheck()
		end
	end
	if petWant.sell and os.clock() >= nextSell and equipped >= (S.penSlots or math.huge) then
		nextSell = os.clock() + SELL_EVERY
		local ids = {}
		for _, p in ipairs(S.pets) do
			if sellable(p, worst) then
				ids[#ids + 1] = p.id
			end
		end
		if #ids > 0 then
			step("pets", "sellMany")
			local ok, why = call(Action, "sellMany", ids)
			if ok then
				stats.sold += #ids
				say(("sold %d pets"):format(#ids))
			else
				first("sell refused", tostring(why))
			end
		end
	end
	if #S.pets >= C.MAX_INVENTORY - 50 then
		say("pet bag nearly full (" .. #S.pets .. "): turn on Sell or Craft")
	end
end)
local function setPets()
	local any = petWant.equip or petWant.craft or petWant.sell
	if any ~= pets.on then
		pets.set(any)
	end
end

local mystery = makeLoop("mystery", 2, function()
	local m = S.mystery
	if type(m) ~= "table" or not m.at or workspace:GetServerTimeNow() < m.at + 0.5 then
		step("mystery", "idle")
		return
	end
	local ok, r = call(Action, "mystery")
	if ok and type(r) == "table" and r.pet then
		local okL, label = pcall(Panels.petLabel, r.pet)
		local msg = ("MYSTERY EGG: %s ($%s/s)"):format(okL and tostring(label) or r.pet.species, fmt(C.petIncome(r.pet)))
		say(msg)
		toast(msg)
	else
		first("mystery refused", tostring(r))
		task.wait(8)
	end
end)

-- free -----------------------------------------------------------------------
local claimedWindow, waitingSince = nil, nil
local claims = makeLoop("claims", CLAIM_POLL, function()
	local now = workspace:GetServerTimeNow()
	local window = math.floor(now / C.LUCK_EVENT.every)
	waitingSince = waitingSince or os.clock()
	local lucky = C.luckEvent(now) > 1 and atFullDepth()
	if window == claimedWindow or not (lucky or os.clock() - waitingSince > CLAIM_AFTER) then
		step("claims", "idle")
		return
	end
	claimedWindow, waitingSince = window, os.clock()
	log(lucky and "x2 luck is on: checking the free rewards" or "no luck event at full depth for a while: checking the free rewards")
	local _, info = call(Action, "dailyInfo")
	if type(info) == "table" and info.can then
		local ok, msg = call(Action, "daily")
		say("daily: " .. tostring(ok and msg or ("refused " .. tostring(msg))))
	end
	local _, adv = call(Action, "adventInfo")
	if type(adv) == "table" and (adv.day or 0) > 0 and not table.find(adv.opened or {}, adv.day) then
		local ok, msg = call(Action, "advent", adv.day)
		say("advent door " .. adv.day .. ": " .. tostring(ok and (msg or "opened") or ("refused " .. tostring(msg))))
	end
	for _ = 1, #C.FOREVER do
		local n = (S.forever or 0) + 1
		local item = C.FOREVER[n]
		if not item or item.paid then -- a paid step opens a Robux prompt: never call it
			break
		end
		local ok, msg = call(Action, "forever")
		task.wait(0.5)
		if not ok or (S.forever or 0) < n then
			break
		end
		say("reward track " .. n .. ": " .. tostring(msg))
	end
end)

local function zoneDone(z)
	for _, sp in ipairs(C.SpeciesByZone[z] or {}) do
		if not S.index[sp.name] then
			return false
		end
	end
	return C.SpeciesByZone[z] ~= nil
end
local zoneSeen = {} -- when a finished zone was first seen unclaimed
local index = makeLoop("index", CLAIM_POLL, function()
	local claimed = S.indexClaimed or {}
	local lucky = C.luckEvent(workspace:GetServerTimeNow()) > 1 and atFullDepth()
	for z in ipairs(C.SpeciesByZone) do
		if zoneDone(z) and not claimed[z] and not claimed[tostring(z)] and os.clock() >= (backoff["index" .. z] or 0) then
			zoneSeen[z] = zoneSeen[z] or os.clock()
			if not lucky and os.clock() - zoneSeen[z] < CLAIM_AFTER then
				first("finished zone " .. zoneName(z), "its gift waits for the x2 luck event")
				continue
			end
			local ok, msg = call(Action, "claimIndex", z)
			backoff["index" .. z] = os.clock() + 60
			say(("index %s: %s"):format(zoneName(z), tostring(ok and (msg or "claimed") or ("refused " .. tostring(msg)))))
		end
	end
end)

-- watchdog -------------------------------------------------------------------
local watching = true
task.spawn(function()
	while watching do
		task.wait(5)
		for name, m in pairs(marks) do
			if loops[name] and loops[name].on and m[1] ~= "idle" and os.clock() - m[2] > WATCHDOG then
				warn(("[dropegg] %s stuck %ds at: %s"):format(name, os.clock() - m[2], m[1]))
				m[2] = os.clock()
			end
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Drop An Egg To The Core", statusBar = true })
if not Window then
	watching = false
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "egg")
local Farm = Tab:AddLeftGroupbox("Farm", "pickaxe")
local Pets = Tab:AddLeftGroupbox("Pets", "paw-print")
local Shop = Tab:AddRightGroupbox("Spend", "shopping-cart")
local Free = Tab:AddRightGroupbox("Free stuff", "gift")

local function row(box, idx, text, tip, fn)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = function(state)
			local ok, err = pcall(fn, state)
			if not ok then
				warn("[dropegg] toggle failed:", err)
			end
		end,
	})
end

row(Farm, "Drop", "Auto Drop (perfect)", "PERFECT every time, one drop every ~3.5s, from anywhere", loops.drop.set)
Farm:AddToggle("UseLucky", {
	Text = "Use Lucky Drops",
	Tooltip = "On: Auto Drop spends them, one per drop. Off: keeps them, and Auto Drop pauses while you have any, because the game spends one on every drop",
	Default = true, -- useLucky starts true to match: Default does not fire the Callback
	Callback = function(state)
		useLucky = state
	end,
})
row(Farm, "Lift", "Auto Lift + x2", "Takes you to your mat and lifts as fast as the server pays, with every x2 bubble. Runs together with Auto Drop", loops.lift.set)
row(Farm, "Mystery", "Auto Mystery Egg", "Opens it the moment its timer is up", mystery.set)

row(Pets, "Equip", "Auto Equip Best", "The game's own Equip Best, when a better pet is waiting", function(state)
	petWant.equip = state
	lastSig = nil
	setPets()
end)
row(Pets, "Craft", "Auto Craft (5 identical)", "5 identical spare pets become 1 better one. Never uses pets on your pen", function(state)
	petWant.craft = state
	setPets()
end)
row(Pets, "Sell", "Auto Sell", "Sells spare pets of the rarities ticked below. Never a pet on your pen or one that earns more than your worst pen pet", function(state)
	petWant.sell = state
	nextSell = 0 -- switching it on sells now; a new tick waits for the next pass, so a misclick can be undone
	setPets()
end)

local rarityNames = {}
for i, rar in ipairs(C.Rarities) do
	rarityNames[i] = rar.name
end
Pets:AddDropdown("SellRarity", {
	Text = "Rarities to sell",
	Tooltip = "Nothing ticked = nothing sold",
	Values = rarityNames,
	Default = {},
	Multi = true,
	Callback = function(picked)
		ticked(sellRarity, picked)
	end,
})
Pets:AddDropdown("SellKeep", {
	Text = "Never sell these kinds",
	Tooltip = "Untick Gold or Big to sell those too. They pile up fast on a long run",
	Values = kinds,
	Default = kinds,
	Multi = true,
	Callback = function(picked)
		ticked(keepKind, picked)
	end,
})

row(Shop, "Buy", "Smart Buy", "Next bar, trail, egg or pen slot, whichever grows you most per dollar. Cash only, never Robux", function(state)
	want.buy = state
	loops.buy.set(state)
end)
row(Shop, "Rebirth", "Auto Rebirth (needs Smart Buy)", "Resets cash, power and bar; keeps pets, eggs and index. Only when bars and power come back within the seconds below", function(state)
	want.rebirth = state
	if state and not want.buy then
		say("Auto Rebirth waits for Smart Buy: without it your bars would not come back")
	end
end)
Shop:AddInput("Recover", {
	Text = "Rebirth if back within (seconds)",
	Default = tostring(maxRecover),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		maxRecover = math.max(10, tonumber(text) or maxRecover)
	end,
})

row(Free, "Claims", "Auto daily / advent / free track", "Waits for the x2 luck event (every 20 min) and full depth, so the lucky drops land then. Stops at any step that costs Robux", claims.set)
row(Free, "Index", "Auto claim index zones", "Claims a zone's gift once you have every pet in it, during the x2 luck event (it gives Super Lucky drops)", index.set)
Free:AddButton({
	Text = "Redeem codes",
	Tooltip = "Codes can give lucky drops: best pressed during the x2 luck event",
	Func = function()
		task.spawn(function()
			for code in pairs(C.Codes) do
				local ok, msg = call(Action, "code", code)
				log("code", code, ok, tostring(msg))
				task.wait(jitter(0.6))
			end
			say("codes tried, see F9 for each reply")
		end)
	end,
})

local conns = {}
local note, nextStrip = "idle", 0
table.insert(
	conns,
	RunService.Heartbeat:Connect(function()
		if pending then
			note, pending = pending, nil
		end
		local now = os.clock()
		if now < nextStrip then
			return
		end
		nextStrip = now + 0.5
		pcall(Window.SetStatus, Window, {
			{ "Cash", "$" .. fmt(S.cash) .. " (+" .. fmt(S.income) .. "/s)" },
			{ "Power", fmt(S.power) },
			{ "Reach", fmt(perfectDepth()) .. "m " .. zoneName((C.zoneForDepth(perfectDepth()))) },
			{ "Drops", ("%d (%d perfect)"):format(stats.drops, stats.perfect) },
			{ "Lucky", tostring(charges()) },
			{ "Rebirths", tostring(S.rebirths or 0) },
			{ "Now", note },
		})
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("DropAnEgg", {})

-- one line a minute, so a long run can be read back
task.spawn(function()
	local p0, t0 = S.power or 0, os.clock()
	while watching do
		task.wait(30)
		if watching then
			local dt = os.clock() - t0
			log(("summary %ds: drops %d perfect %d early %d | power %s (%s/s) bar %d trail %d egg %d | income $%s/s | bought %d rebirths %d crafted %d sold %d pets %d"):format(
				os.clock() - stats.started, stats.drops, stats.perfect, stats.refused, fmt(S.power), fmt(((S.power or 0) - p0) / dt),
				S.bar or 1, S.trail or 0, S.egg or 1, fmt(S.income), stats.bought, stats.rebirths, stats.crafted, stats.sold, #S.pets
			))
			p0, t0 = S.power or 0, os.clock()
		end
	end
end)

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
	petWant.equip, petWant.craft, petWant.sell = false, false, false
	want.buy, want.rebirth = false, false
	for _, L in pairs(loops) do
		L.set(false)
	end
	watching = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().dropEggStop = nil
end)

getgenv().dropEggStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().dropEggStop = nil
end
