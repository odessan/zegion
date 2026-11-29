--[[ Throw Egg to Space -- perfect throws, curl training, equip best, index, auto buy, sell (128516664027669)

     THROW   : Act("start", CFrame) then Act("throw", { t, lucky = false, frame }) exactly Config.meterHalf()
               (1.086s) later: PERFECT (rating 1) every time. The server times the meter itself from the two
               arrivals: a throw 0.05s after start, with t = meterHalf, came back rating 4 / BAD at a quarter of
               the height. The pet is in the save (data.Bag, already hatched) 0.3s after the throw; the server then
               keeps Tossing set for the flight and reveal (~12-14s, ~20s on a new mutated species) and refuses
               ("Fx end") a start before it clears. Works from wherever you stand (on the ground), no movement.
               No game camera, meter or reveal runs: the game's own Toss controller never sees our run.
     TRAIN   : Act("bench", true) from anywhere: the server moves you onto your curl bar and reps by itself
               (2.0 kg/s at Steel Bar, 2026-11-30). The x2 bubble is the player attribute CurlBubble (an id);
               curlBoost(id) claims it, 1.5s of x2 every 4-6s, +15% measured. Strength (kg) sets the perfect
               height, and height picks the egg (Config.eggIndexForHeight): the tier steps at each zone.
               A throw and the bench share the body: bench is refused while Tossing, a start while Benching,
               so with both on it alternates blocks (N throws, then T seconds).
     SMART   : with Throw and Train on, trains until Config.tossHeight(data, 1) (the game's perfect height)
               reaches the next egg tier, throws N there, trains again. The ~15s run can't be skipped
               (probed and dead below) and Strength grew x1.5 per 5s on the bar (Strength 4e14, 2026-11-30), so a
               throw inside a tier you already threw at is mostly lost training. tossHeight is the level's
               start, so it reads low (predicted 1Dc, thrown 2.59Dc): a tier is thrown a little late, never early.
               2026-11-30 run: 2 throws at Void, ~40s training, 2 at Glitch (both new species), all perfect.
     PETS    : equipBest (the game's button, from anywhere) whenever the bag changed. SELL sells what equipBest
               left in the bag (sellMany { ids }), only once every pen slot is full and never a favourite.
               indexClaim "all" whenever a species is in Index but not in IndexPaid: Strength and cash per
               species (+32 kg, 2.4M for two). The game itself already collects pen cash every 1s (collectAll).
     BUY     : one cash buy per pass, the cheapest affordable among those on: the next curl bar
               (upgrade "Bench", x3-x10 Strength per rep each), the best trail you can afford above your
               current one (trail { id }, a Strength multiplier, equips itself), +1 pen slot (unlock, priced
               Config.slotCost(Slots + 1); up to Config.SLOTS).
     FREE    : daily, offline "claim", advent, and the group gift (gift true, once) every CLAIM_EVERY.

     Movement: none. Every action is a remote from where you stand; the server moves you to the bar itself.

     Probed and dead (do not re-probe):
       throw sooner than meterHalf after start   rating 4 (BAD), the server's clock decides the meter
       a second start while Tossing             Fx "end"; cancel after the toss does not end the run either
       reset the character mid-run               the run survives the respawn (Tossing stays set)
       bench during a run                        Benching never set (refused)
       a start while on the bar                  Fx "end refused"
       a lower throw power for a shorter flight  flight is 5-9s of the ~15s; capping saves ~1s and risks the tier
       upgrade Size / Boost / Luck / Grip       silently ignored: the game hides its own Upgrades button
                                                 (upgradesButton.Visible = false); only upgrade "Bench" works
       rebirth                                   Config.REBIRTHS = false
     Not wired (Robux): Triple Toss (the DoubleLuck pass), Lucky / Super Toss, Strength tiers (StrengthBoost),
       BenchRobux, trail { robux = true }, Grow All, hatch Skip, offline x10, Mecha / Frost eggs.
     Not wired (not needed): hatch (thrown pets come hatched; no egg item seen), collectAll (the game does it),
       power (the "lands in" slider only lowers a throw), codes (none known), fuse, gifting, trading.
     Checklist remotes: wired Act("curlBoost"), Act("equipBest"), Act("indexClaim"), Act("sellMany"),
       Act("unlock"), Act("upgrade") (Bench only, see above). Act("equip") / Act("unequip") / Act("sell") are the
       one-pet forms equipBest and sellMany cover. Act("hatch") / Act("hatched"): no egg items. Act("rebirth"):
       disabled. Act("fuse"): not asked. Act("giftBuy"), Act("mechaHatch"), Act("adBoost"): Robux or an ad.
       Act("Level ") / Act("Upgraded to "): toast text the recon read as commands, not remotes.

     RightControl opens / closes the panel (so does the Zegion logo). Stop: getgenv().throwEggStop() ]]

-- config ---------------------------------------------------------------------
local FRAME = 1 / 60 -- the frame time the throw reports; the server's "frame perfect" window is frame * 0.6, at least 0.01s
local TOSS_WAIT = 4 -- no Fx "toss" this long after the throw: count it as lost
local RUN_WAIT = 30 -- the longest a run (Tossing) is waited on before the farm goes on anyway
local BENCH_WAIT = 3 -- after bench true / false, wait this long for Benching to change
local AFTER_BENCH = 0.4 -- after leaving the bar, before the next start (the server stands you back up)
local BUBBLE_DELAY = 0.2 -- claim an x2 bubble this long after it appears
local PETS_EVERY = 2
local EQUIP_GAP = 5 -- the game's own Equip Best button waits 5s between presses
local SETTLE = 1.5 -- after equipBest, before the bag is judged (the save is re-sent, not edited)
local INDEX_EVERY = 15
local SHOP_EVERY = 2
local SHOP_BACKOFF = 15 -- a buy the save did not reflect is not retried for this long
local CLAIM_EVERY = 300
local WATCHDOG = 45 -- a loop whose breadcrumb has not moved in this long is reported

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().throwEggStop then
	getgenv().throwEggStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[throwegg]", ...)
end

-- The strip is drained from a Heartbeat: a loop thread that writes to the window throws
-- "lacking capability Plugin" after its first task.wait.
local pending, lastSaid = nil, nil
local function say(msg, quiet)
	pending = msg
	if not quiet and msg ~= lastSaid then
		lastSaid = msg
		log(msg)
	end
end

local firsts = {}
local function first(name, ...) -- one console line the first time an unproven branch runs
	if not firsts[name] then
		firsts[name] = true
		log("first " .. name, ...)
	end
end

local marks = {}
local function step(loop, what)
	marks[loop] = { what, os.clock() }
end

-- game -----------------------------------------------------------------------
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 15)
local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
local TossClient = player:WaitForChild("PlayerScripts"):WaitForChild("TossClient", 15)
if not (Remotes and Shared and TossClient) then
	warn("[throwegg] Remotes / Shared / TossClient not found: not Throw Egg to Space, or the game changed")
	return
end
local Act, Fx = Remotes:WaitForChild("Act", 10), Remotes:WaitForChild("Fx", 10)
local C = require(Shared.Config)
local Trails = require(Shared.Trails)
local State = require(TossClient:WaitForChild("State"))
local Fmt = require(Shared.Fmt)
local okHud, Hud = pcall(require, TossClient:WaitForChild("Hud", 5))

local HALF = C.meterHalf()
local MAX_SLOTS = tonumber(C.SLOTS) or 26

local function fmt(n)
	local ok, s = pcall(Fmt.cash, n or 0)
	return ok and tostring(s) or tostring(math.floor(n or 0))
end
local function short(n)
	local ok, s = pcall(Fmt.n, n or 0)
	return ok and tostring(s) or tostring(math.floor(n or 0))
end

-- State.data is replaced on every Data push, never edited: read it fresh, never keep a copy
local function data()
	return State.data
end
local function tossing()
	return player:GetAttribute("Tossing") == true
end
local function benching()
	return player:GetAttribute("Benching") == true
end
local function root()
	local ch = player.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end
local function waitUntil(pred, secs)
	local t0 = os.clock()
	while not pred() and os.clock() - t0 < secs do
		task.wait(0.1)
	end
	return pred()
end

local function petName(egg, kind)
	local e = C.Eggs[egg]
	local p = e and e.pets and e.pets[kind]
	return p and (p.petName or p.pet) or ("pet " .. tostring(kind))
end
local function eggName(egg)
	local e = C.Eggs[egg]
	return e and e.name or ("egg " .. tostring(egg))
end
local function nextEggHeight(h)
	local cur = C.eggIndexForHeight(h or 0)
	for i = cur + 1, #C.Eggs do
		local e = C.Eggs[i]
		if not e.paid then
			return e.height, e.name
		end
	end
	return nil
end

local function toast(msg, color)
	if okHud and type(Hud) == "table" and Hud.toast then
		pcall(Hud.toast, msg, color)
	end
end

local stats = { throws = 0, perfect = 0, lost = 0, gapSum = 0, gapN = 0, lastToss = nil, bubbles = 0, sold = 0, bought = 0, indexed = 0 }
local best = { h = 0, text = "-" }

-- throw ----------------------------------------------------------------------
-- One run at a time; the Fx listener fills `cur` for our own UserId only.
local cur = nil
local conns = {}
table.insert(
	conns,
	Fx.OnClientEvent:Connect(function(kind, uid, payload)
		if uid ~= player.UserId or not cur then
			return
		end
		if kind == "start" then
			cur.started = true
		elseif kind == "toss" then
			cur.toss = type(payload) == "table" and payload or {}
		elseif kind == "end" and not cur.toss then
			cur.refused = tostring(payload)
		end
	end)
)

local function stopBench()
	if benching() then
		Act:FireServer("bench", false)
		waitUntil(function()
			return not benching()
		end, BENCH_WAIT)
		task.wait(AFTER_BENCH)
	end
end

local function bagFull()
	local d = data()
	local ok, full = pcall(C.bagFull, d)
	return ok and full
end

local function throwOnce(alive)
	step("farm", "waiting for the last run")
	if tossing() and not waitUntil(function()
		return not tossing() or not alive()
	end, RUN_WAIT) then
		first("run outlived RUN_WAIT")
	end
	if not alive() then
		return false
	end
	stopBench()
	if bagFull() then
		say("bag full: turn on Sell, or sell by hand")
		task.wait(3)
		return false
	end
	local hrp = root()
	if not hrp then
		task.wait(1)
		return false
	end
	local look = hrp.CFrame.LookVector
	look = Vector3.new(look.X, 0, look.Z)
	if look.Magnitude < 0.1 then
		look = Vector3.new(0, 0, -1)
	end
	cur = {}
	local mine = cur
	step("farm", "start")
	local t0 = os.clock()
	Act:FireServer("start", CFrame.lookAt(hrp.Position, hrp.Position + look.Unit))
	-- the server's meter runs from the start's arrival: the throw must follow by exactly HALF
	while os.clock() - t0 < HALF do
		RunService.Heartbeat:Wait()
	end
	if mine.refused then
		cur = nil
		first("start refused", mine.refused)
		say("start refused (" .. mine.refused .. ")")
		task.wait(1)
		return false
	end
	Act:FireServer("throw", { t = HALF, lucky = false, frame = FRAME })
	step("farm", "waiting for the toss")
	waitUntil(function()
		return mine.toss ~= nil or mine.refused ~= nil
	end, TOSS_WAIT)
	cur = nil
	local p = mine.toss
	if not p then
		stats.lost += 1
		say(("throw lost (%s)"):format(mine.refused or (mine.started and "no toss" or "no start")))
		return false
	end
	stats.throws += 1
	local now = os.clock()
	if stats.lastToss then
		stats.gapSum += now - stats.lastToss
		stats.gapN += 1
	end
	stats.lastToss = now
	if p.rating == 1 then
		stats.perfect += 1
	else
		first("throw not perfect", tostring(p.rating))
	end
	local h = tonumber(p.h) or 0
	if h > best.h then
		best.h = h
		best.text = short(h)
	end
	local okMut, mut = pcall(C.mutationMoment, p.mut)
	local mutName = okMut and type(mut) == "table" and mut.name or nil
	local msg = ("%s %s: %s%s from %s%s"):format(
		p.rating == 1 and "PERFECT" or ("rating " .. tostring(p.rating)),
		short(h),
		mutName and (mutName .. " ") or "",
		petName(p.egg, p.kind),
		eggName(p.egg),
		p.isNew and " (NEW)" or ""
	)
	say(msg)
	toast(msg, p.isNew and Color3.fromRGB(255, 216, 58) or nil)
	return true, p
end

-- the game's own perfect-throw height for your Strength (Config.tossHeight with the meter at 1)
local function perfectReach()
	local ok, h = pcall(C.tossHeight, data(), 1)
	return ok and tonumber(h) or 0
end

-- train ----------------------------------------------------------------------
local function trainFor(secs, alive, untilFn)
	step("farm", "waiting for the last run")
	waitUntil(function()
		return not tossing() or not alive()
	end, RUN_WAIT)
	if not alive() then
		return
	end
	if not benching() then
		Act:FireServer("bench", true)
		waitUntil(benching, BENCH_WAIT)
	end
	if not benching() then
		say("the bar refused you (bench)")
		task.wait(2)
		return
	end
	local t0, k0 = os.clock(), (data().Strength or 0)
	if not untilFn then -- Smart already said what it trains toward
		say(secs and ("training %ds"):format(secs) or "training")
	end
	while alive() and benching() and (not secs or os.clock() - t0 < secs) and not (untilFn and untilFn()) do
		step("farm", "training")
		task.wait(0.5)
	end
	local dt = os.clock() - t0
	if dt > 5 then
		say(("trained %ds: +%.1f kg (%.2f kg/s)"):format(dt, (data().Strength or 0) - k0, ((data().Strength or 0) - k0) / dt), true)
	end
	if secs or untilFn or not alive() then
		stopBench()
	end
end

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
				local okPass, err = pcall(pass, alive)
				if not okPass then
					warn("[throwegg]", name, "pass threw:", err)
					task.wait(1)
				end
				step(name, "idle")
				task.wait(every)
			end
		end)
	end
	loops[name] = L
	return L
end

-- the farm owns the character: throwing and training
local farmWant = { throw = false, train = false, smart = false }
local throwsPerBlock, trainSecs = 4, 60
local blockThrows = 0
-- SMART: a throw is worth its ~15s off the bar only at a new egg tier, so train until a perfect throw
-- reaches the next tier, throw `throwsPerBlock` there (new species pay index Strength), train again
local tierThrown, tierThrows = 0, 0
local function newTierInReach()
	return C.eggIndexForHeight(perfectReach()) > tierThrown
end
local function smartPass(alive)
	if newTierInReach() or tierThrows < throwsPerBlock then
		local predicted = perfectReach()
		local ok, p = throwOnce(alive)
		if ok then
			first("reach check", ("predicted %s, thrown %s"):format(short(predicted), short(p.h)))
			local egg = tonumber(p.egg) or 0
			if egg > tierThrown then
				tierThrown, tierThrows = egg, 1
			else
				tierThrows += 1
			end
		end
	else
		local nh, nname = nextEggHeight(perfectReach())
		say(nh and ("training until %s (%s)"):format(tostring(nname), short(nh)) or "top egg tier: training")
		trainFor(nil, alive, newTierInReach)
	end
end
local farm = makeLoop("farm", 0, function(alive)
	if farmWant.smart and farmWant.throw and farmWant.train then
		smartPass(alive)
	elseif farmWant.throw and (not farmWant.train or blockThrows < throwsPerBlock) then
		if throwOnce(alive) then
			blockThrows += 1
		end
	elseif farmWant.train then
		trainFor(farmWant.throw and trainSecs or nil, alive)
		blockThrows = 0
	else
		task.wait(0.5)
	end
end)
local function setFarm()
	local on = farmWant.throw or farmWant.train
	if on ~= farm.on then
		farm.set(on)
	end
	if not farmWant.train then
		task.spawn(stopBench)
	end
	if not on then
		say("idle")
	end
end

-- pets -----------------------------------------------------------------------
local petWant = { equip = false, sell = false }
local lastEquip, equippedSig = 0, nil

local function bagPets(d)
	local list = {}
	for _, it in ipairs(d.Bag or {}) do
		if it.t == "pet" then
			list[#list + 1] = it
		end
	end
	return list
end
local function bagSig(list)
	local ids = {}
	for _, it in ipairs(list) do
		ids[#ids + 1] = tostring(it.id)
	end
	table.sort(ids)
	return table.concat(ids, ",")
end
assert(bagSig({ { id = 3 }, { id = 1 } }) == "1,3")
local function emptySlots(d)
	local n = 0
	for i = 1, tonumber(d.Slots) or 0 do
		if (d.Eggs[i] or 0) == 0 then
			n += 1
		end
	end
	return n
end

local pets = makeLoop("pets", PETS_EVERY, function()
	local d = data()
	if not d then
		return
	end
	local list = bagPets(d)
	if #list == 0 then
		return
	end
	local sig = bagSig(list)
	if petWant.equip and sig ~= equippedSig and os.clock() - lastEquip >= EQUIP_GAP then
		step("pets", "equipBest")
		lastEquip = os.clock()
		Act:FireServer("equipBest")
		task.wait(SETTLE)
		d = data()
		list = bagPets(d)
		equippedSig = bagSig(list)
	end
	-- sell only what equipBest has already judged: a bag it has not seen may hold a better pet
	if petWant.sell and emptySlots(d) == 0 and (not petWant.equip or bagSig(list) == equippedSig) then
		local ids = {}
		for _, it in ipairs(list) do
			if it.f ~= 1 then
				ids[#ids + 1] = it.id
			end
		end
		if #ids > 0 then
			step("pets", "sellMany")
			local c0 = d.Cash or 0
			Act:FireServer("sellMany", { ids = ids })
			task.wait(SETTLE)
			stats.sold += #ids
			say(("sold %d bag pets (cash %s -> %s)"):format(#ids, fmt(c0), fmt(data().Cash)), true)
		end
	end
end)
local function setPets()
	local any = petWant.equip or petWant.sell
	if any ~= pets.on then
		pets.set(any)
	end
end

local function unclaimedIndex(d)
	local n = 0
	for name in pairs(d.Index or {}) do
		if not (d.IndexPaid or {})[name] then
			n += 1
		end
	end
	return n
end
local index = makeLoop("index", INDEX_EVERY, function()
	local d = data()
	local n = d and unclaimedIndex(d) or 0
	if n > 0 then
		local k0 = d.Strength or 0
		Act:FireServer("indexClaim", "all")
		task.wait(SETTLE)
		stats.indexed += n
		say(("index: %d new species, +%.1f kg"):format(n, (data().Strength or 0) - k0))
	end
end)

-- shop -----------------------------------------------------------------------
local shopWant = { bench = false, trail = false, slot = false }
local backoff = {}

local function candidates(d)
	local list = {}
	if shopWant.bench then
		local nb = C.Benches[(d.Bench or 0) + 2]
		if nb then
			list[#list + 1] = { key = "bench", cost = nb.cost, what = nb.name, fire = function()
				Act:FireServer("upgrade", "Bench")
			end, done = function(after)
				return (after.Bench or 0) > (d.Bench or 0)
			end }
		end
	end
	if shopWant.trail then
		local curMult = 0
		for _, t in ipairs(Trails.List) do
			if t.id == d.Trail then
				curMult = t.mult or 0
			end
		end
		local pick
		for _, t in ipairs(Trails.List) do
			local owned = d.Trails and d.Trails[t.id]
			if not owned and (t.mult or 0) > curMult and type(t.cost) == "number" and t.cost <= (d.Cash or 0) then
				if not pick or t.mult > pick.mult then
					pick = t
				end
			end
		end
		if pick then
			list[#list + 1] = { key = "trail", cost = pick.cost, what = tostring(pick.id) .. " trail (x" .. tostring(pick.mult) .. ")", fire = function()
				Act:FireServer("trail", { id = pick.id })
			end, done = function(after)
				return after.Trails and after.Trails[pick.id] == true
			end }
		end
	end
	if shopWant.slot and (d.Slots or 0) < MAX_SLOTS then
		local okC, cost = pcall(C.slotCost, (d.Slots or 0) + 1)
		if okC and type(cost) == "number" then
			list[#list + 1] = { key = "slot", cost = cost, what = "pen slot " .. ((d.Slots or 0) + 1), fire = function()
				Act:FireServer("unlock")
			end, done = function(after)
				return (after.Slots or 0) > (d.Slots or 0)
			end }
		end
	end
	table.sort(list, function(a, b)
		return a.cost < b.cost
	end)
	return list
end

local shop = makeLoop("shop", SHOP_EVERY, function()
	local d = data()
	if not d then
		return
	end
	for _, c in ipairs(candidates(d)) do
		if c.cost <= (d.Cash or 0) and os.clock() >= (backoff[c.key] or 0) then
			step("shop", "buy " .. c.key)
			c.fire()
			task.wait(SETTLE)
			if c.done(data()) then
				stats.bought += 1
				say(("bought %s for %s"):format(c.what, fmt(c.cost)))
			else
				backoff[c.key] = os.clock() + SHOP_BACKOFF
				first("buy refused " .. c.key, c.what, fmt(c.cost))
			end
			return -- one buy a pass; the next pass re-reads cash
		end
	end
end)
local function setShop()
	local any = shopWant.bench or shopWant.trail or shopWant.slot
	if any ~= shop.on then
		shop.set(any)
	end
end

-- free -----------------------------------------------------------------------
local claims = makeLoop("claims", CLAIM_EVERY, function()
	local d = data()
	if not d then
		return
	end
	local c0, at0 = d.Cash or 0, d.Daily and d.Daily.At
	Act:FireServer("daily")
	Act:FireServer("offline", "claim")
	Act:FireServer("advent")
	if d.GroupGift == false then
		Act:FireServer("gift", true)
	end
	task.wait(SETTLE)
	local after = data()
	if after.Daily and after.Daily.At ~= at0 then
		say(("daily reward claimed (cash %s -> %s)"):format(fmt(c0), fmt(after.Cash)))
	end
end)

-- watchdog -------------------------------------------------------------------
local watching = true
task.spawn(function()
	while watching do
		task.wait(5)
		for name, m in pairs(marks) do
			if loops[name] and loops[name].on and m[1] ~= "training" and m[1] ~= "idle" and os.clock() - m[2] > WATCHDOG then
				warn(("[throwegg] %s stuck %ds at: %s"):format(name, os.clock() - m[2], m[1]))
				m[2] = os.clock()
			end
		end
	end
end)

-- x2 bubble while training: the server puts an id in CurlBubble, curlBoost(id) claims it
table.insert(
	conns,
	player:GetAttributeChangedSignal("CurlBubble"):Connect(function()
		local id = player:GetAttribute("CurlBubble") or 0
		if id == 0 or not farmWant.train or not benching() then
			return
		end
		task.delay(BUBBLE_DELAY, function()
			if benching() then
				Act:FireServer("curlBoost", id)
				stats.bubbles += 1
			end
		end)
	end)
)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Throw Egg to Space", statusBar = true })
if not Window then
	watching = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "egg")
local Farm = Tab:AddLeftGroupbox("Throw and train", "rocket")
local Pets = Tab:AddLeftGroupbox("Pets", "paw-print")
local Shop = Tab:AddRightGroupbox("Auto buy", "shopping-cart")
local Free = Tab:AddRightGroupbox("Free stuff", "gift")

local function guarded(fn)
	return function(state)
		local okCb, err = pcall(fn, state)
		if not okCb then
			warn("[throwegg] toggle failed:", err)
		end
	end
end

Farm:AddToggle("Throw", {
	Text = "Auto Throw (perfect)",
	Tooltip = "Throws from where you stand at the meter's exact peak: PERFECT every throw, one per ~13s (the server's flight + reveal)",
	Default = false,
	Callback = guarded(function(state)
		farmWant.throw = state
		setFarm()
	end),
})
Farm:AddToggle("Train", {
	Text = "Auto Train (curl bar)",
	Tooltip = "The server puts you on your curl bar; claims every x2 bubble. With Auto Throw on too it alternates: the throws below, then the seconds below",
	Default = false,
	Callback = guarded(function(state)
		farmWant.train = state
		setFarm()
	end),
})
Farm:AddToggle("Smart", {
	Text = "Smart: throw only at a new egg tier",
	Tooltip = "Needs Auto Throw and Auto Train on. Trains until a perfect throw reaches the next egg, throws the number below there, then trains again. Ignores the seconds box",
	Default = false,
	Callback = guarded(function(state)
		farmWant.smart = state
		tierThrows = throwsPerBlock -- a fresh switch-on waits for the next tier unless this one has not been thrown at all
	end),
})
Farm:AddInput("ThrowsPerBlock", {
	Text = "Throws, then train (Smart: per tier)",
	Default = tostring(throwsPerBlock),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		throwsPerBlock = math.max(1, math.floor(tonumber(text) or throwsPerBlock))
	end,
})
Farm:AddInput("TrainSecs", {
	Text = "Seconds of training",
	Default = tostring(trainSecs),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		trainSecs = math.max(10, math.floor(tonumber(text) or trainSecs))
	end,
})

Pets:AddToggle("Equip", {
	Text = "Auto Equip Best",
	Tooltip = "The game's Equip Best, from anywhere, whenever your bag changes",
	Default = false,
	Callback = guarded(function(state)
		petWant.equip = state
		setPets()
	end),
})
Pets:AddToggle("Sell", {
	Text = "Auto Sell leftovers",
	Tooltip = "Sells the bag pets Equip Best left out, once every pen slot is full. Never a favourite, never a pet on your pen",
	Default = false,
	Callback = guarded(function(state)
		petWant.sell = state
		setPets()
	end),
})
Pets:AddToggle("Index", {
	Text = "Auto claim index",
	Tooltip = "indexClaim all whenever a new species is waiting: Strength and cash per species",
	Default = false,
	Callback = guarded(index.set),
})

local function shopToggle(idx, key, text, tip)
	Shop:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = guarded(function(state)
			shopWant[key] = state
			setShop()
		end),
	})
end
shopToggle("BuyBench", "bench", "Curl bars", "The next curl bar as soon as you can afford it: x3-x10 Strength per rep")
shopToggle("BuyTrail", "trail", "Trails", "The best cash trail you can afford above yours (a Strength multiplier); it equips itself")
shopToggle("BuySlot", "slot", "Pen slots", "+1 EQUIP: one more pet on your pen")
Shop:AddLabel("One buy per pass, the cheapest affordable first. Cash only, never Robux.", true)

Free:AddToggle("Claims", {
	Text = "Auto claim daily / offline / advent / gift",
	Tooltip = "Every 5 minutes; the server ignores the ones not ready",
	Default = false,
	Callback = guarded(claims.set),
})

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
		local d = data()
		if not d then
			return
		end
		local ls = player:FindFirstChild("leaderstats")
		local mps = ls and ls:FindFirstChild("Money/s")
		local h = best.h > 0 and best.h or (d.Best or 0)
		local nh, nname = nextEggHeight(h)
		local bench = C.Benches[(d.Bench or 0) + 1]
		pcall(Window.SetStatus, Window, {
			{ "Cash", fmt(d.Cash) .. (mps and (" (" .. tostring(mps.Value) .. ")") or "") },
			{ "Strength", ("%.1f kg"):format(d.Strength or 0) },
			{ "Height", short(h) .. (nh and (" / " .. short(nh) .. " " .. tostring(nname)) or "") },
			{ "Bar", bench and bench.name or "-" },
			{ "Pen", ("%d/%d"):format((d.Slots or 0) - emptySlots(d), d.Slots or 0) },
			{ "Throws", ("%d (%d perfect)"):format(stats.throws, stats.perfect) .. (stats.gapN > 0 and (" %.1fs each"):format(stats.gapSum / stats.gapN) or "") },
			{ "x2", tostring(stats.bubbles) },
			{ "Now", note },
		})
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("ThrowEggToSpace", {})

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
	farmWant.throw, farmWant.train, farmWant.smart = false, false, false
	petWant.equip, petWant.sell = false, false
	shopWant.bench, shopWant.trail, shopWant.slot = false, false, false
	for _, L in pairs(loops) do
		L.set(false)
	end
	task.spawn(stopBench)
	watching = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().throwEggStop = nil
end)

getgenv().throwEggStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().throwEggStop = nil
end
