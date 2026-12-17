--[[ Snipe for Fish -- charter boat, best fish in range, rapid training, cubes, equip, sell, buy, claim (96465089454093)

     BOAT    : every 600s. CharterBoard() works from anywhere in the last 45s before departure; the server puts you
               aboard. CharterPlan.jumps(trip, userId, zone, opens, tier) is the whole frenzy, known in advance:
               CharterShot(jumpId, serverTime, position on its arc) every 0.27s, then CharterShot(0, t, pos) is the
               kraken (24 HP alone). CharterPick({ids}) keeps 3, CharterDone() sells the rest at half.
               2026-12-17: 108 of 108 shots, kraken dead in 6.5s, income 77K/s -> 20.2M/s, +$947M.
     SNIPE   : Snipe(fishId, lucky, serverTime) from the snipe line. Every fish is on a fixed schedule
               (Animal.schedFish), so the best one in range is computed, not scanned. One use per fish, 1.2s apart.
               The server caches your range at ScopeOpen (itself refused off the line): without a new one, shots past the OLD range answer
               "Past max range!" however much power you gained (140 misses in a row).
     TRAIN   : Rep(false) on your own dummy's pad, spammed (the server caps it at ~2.5/s), plus Rep(true) every 0.5s,
               which keeps "rapid" on for good: ~4.6 reps/s. With Snipe on, each shot is a 0.24s teleport to the line
               and back; the reps carry on. 60s of both: power 1985 -> 5838, 29 fish.
     CUBES   : Deep Freeze event (until Jan 4): the first fish from each frozen zone drops a Cryo Cube;
               DeepFreezeInsert() within 26 studs of the Cryo Chamber. Frozen zones change every 30 min.
     LUCKY   : Snipe(id, true, t) spends one lucky throw you own (15K/s fish against ~600/s). Never buys any.
     SELL    : PlaceBest() then SellMany({uid, ...}), from anywhere. A loose fish better than your worst placed one,
               or of a ticked rarity, is never sold. Price = income x 20. Bag is 60.
     BUY     : BuyBar(), BuyRing(next), ExpandPlot(), from anywhere. Tiers cannot be skipped (BuyRing(12) from 6: no reply).
               Buying also keeps the game's "Sniper Upgrade!" box away: it shows while you can afford the next one.
     CLAIMS  : ClaimIndexAll, QuestClaim, SeasonQuestClaim, SeasonClaimAll, ForeverClaim (free steps), ClaimFree,
               DailyClaim, OfflineClaim, from anywhere.

     SCOPE   : touching the line or the dummy opens the game's scope / training view through ThrowController.Enter /
               TrainController.Begin. Both are no-ops while the farm runs and are put back on stop.
     Movement: teleport, in steps of HOP studs (340 held once). Z.moves 2026-12-17: hop 150, glide 3000, no pull-back.

     Probed and dead (do not re-probe):
       Snipe off the line / past the range / a fish not departed   refused by the server
       ScopeOpen(1e9)                    range follows your real Power, the argument is ignored
       line dwell under 0.24s            "Stand on the snipe line!"
       DeepFreezeInsert from far         "Go to the Cryo Chamber!"
       SetWorld(2)                       "Coming soon!"
       minigames                         max 1 rep/s, worse than training, and they post to a public leaderboard
     Not wired: every Robux product, FreeGiftClaim (no reply), PlaceEgg / OpenEgg (none owned, untested),
       RedeemCode (no codes known), FrozenTide presents (admin event).

     RightControl opens / closes the panel (so does the Zegion logo). Stop: getgenv().snipeFishStop() ]]

-- config ---------------------------------------------------------------------
local SHOT_GAP = 1.22 -- seconds between snipes; 1.1 drew "Too fast!" on half the shots
local LINE_DWELL = 0.24 -- on the line before the shot; 0.2 was refused once in three
local REP_GAP = 0.06 -- rep spam; the server caps the rate itself, a slower beat loses reps to jitter
local BONUS_GAP = 0.5 -- the bonus rep that keeps "rapid" on
local SCOPE_EVERY = 20 -- refresh the server's copy of your range this often (and on any "Past max range!")
local RANGE_MARGIN = 2 -- studs inside the server's range a target must be
local FROZEN_WEIGHT = 4.5 -- a frozen zone's fish: 25% chance of the x15 DEEP FROZEN mutation
local BOARD_LEAD = 15 -- board this many seconds before departure; raise it if the boat fills up (5 seats)
local BOAT_GAP = 0.27 -- between boat shots; the server's own gap is 0.26
local HOP = 140 -- studs per teleport step
local ARRIVE = 4 -- studs from a spot that count as being there
local FISH_EVERY = 3 -- equip / sell pass
local BUY_EVERY = 1
local BUY_BACKOFF = 10 -- a buy the server did not reflect is not retried for this long
local CLAIM_EVERY = 60
local AFK_EVERY = 60
local WATCHDOG = 45

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local player = Players.LocalPlayer

if getgenv and getgenv().snipeFishStop then
	getgenv().snipeFishStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[snipefish]", ...)
end

-- the strip is drained from a Heartbeat: a loop thread that writes to the window throws after its first wait
local pending, lastSaid = nil, nil
local function say(msg)
	pending = msg
	if msg ~= lastSaid then
		lastSaid = msg
		log(msg)
	end
end

local firsts = {}
local function first(name, ...) -- one console line the first time a branch runs
	if not firsts[name] then
		firsts[name] = true
		log("first " .. name, ...)
	end
end

local marks = {}
local function step(loop, what)
	marks[loop] = { what, os.clock() }
end

-- world ----------------------------------------------------------------------
local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
if not (Shared and Shared:FindFirstChild("Client") and Shared.Client:FindFirstChild("CharterState")) then
	warn("[snipefish] Shared.Client.CharterState not found: not Snipe for Fish, or the game changed")
	return
end
local peek = require(ReplicatedStorage:WaitForChild("Fusion")).peek
local State = require(Shared.Client.State)
local FishSchool = require(Shared.Client.FishSchool)
local CharterState = require(Shared.Client.CharterState)
local CharterBoat = require(Shared.Client.CharterBoat)
local FreezeState = require(Shared.Client.DeepFreezeState)
local Animal = require(Shared.Lib.Animal)
local Net = require(Shared.Lib.Net)
local ClientRegistry = require(Shared.Lib.ClientRegistry)
local CharterPlan = require(Shared.Lib.CharterPlan)
local GameConfig = require(Shared.Configs.GameConfig)
local Charter = require(Shared.Configs.Charter)

local stats = { caught = 0, missed = 0, sold = 0, bought = 0, lucky = 0, cubes = 0, trips = 0, best = "-" }

local function now()
	return workspace:GetServerTimeNow()
end

local function fmt(n)
	n = tonumber(n) or 0
	local units = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }
	local i = 1
	while math.abs(n) >= 1000 and i < #units do
		n /= 1000
		i += 1
	end
	return (i == 1 and "%d%s" or "%.2f%s"):format(n, units[i])
end
assert(fmt(999) == "999" and fmt(1500) == "1.50K" and fmt(2.5e9) == "2.50B", "fmt")

-- an InvokeServer has no timeout and some of these never reply: give up on a clock, the parked thread is harmless
local function invoke(name, ...)
	local args = table.pack(...)
	local done, ok, reply = false, false, nil
	task.spawn(function()
		ok, reply = pcall(function()
			return Net:InvokeServer(name, table.unpack(args, 1, args.n))
		end)
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < 5 do
		task.wait()
	end
	if ok then
		return reply
	end
	return nil
end
local function accepted(reply)
	return reply == true or (type(reply) == "table" and reply.ok == true)
end
local function reason(reply)
	return type(reply) == "table" and tostring(reply.err) or "no reply"
end

local function root()
	local ch = player.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
	if hum and hrp and hum.Health > 0 then
		return hrp
	end
	return nil
end

-- returns whether we are there; teleports in steps so no single jump is longer than HOP
local function tp(pos)
	for _ = 1, 30 do
		local hrp = root()
		if not hrp then
			return false
		end
		local d = pos - hrp.Position
		local last = d.Magnitude <= HOP
		hrp.CFrame = CFrame.new(last and pos or hrp.Position + d.Unit * HOP)
		hrp.AssemblyLinearVelocity = Vector3.zero
		if last then
			return true
		end
		task.wait(0.05)
	end
	first("teleport never arrived", tostring(pos))
	return false
end
local function at(pos)
	local hrp = root()
	return hrp ~= nil and (hrp.Position - pos).Magnitude < ARRIVE
end

-- the spots are read from the game's tagged pads once, then kept: streaming can drop the parts later
local spots = {}
local function findSpots()
	if spots.pad and spots.line and spots.plot == player:GetAttribute("Plot") then
		return true
	end
	local zone
	for _, p in CollectionService:GetTagged("Pad") do
		if p:IsA("BasePart") and p:IsDescendantOf(workspace) then
			local kind = p:GetAttribute("PadType")
			if kind == "Bar" and p:GetAttribute("PlotIndex") == player:GetAttribute("Plot") then
				spots.pad = p.Position + Vector3.new(0, 3.5, 0)
				spots.plot = player:GetAttribute("Plot")
			elseif kind == "Throw" then
				zone = p
			end
		end
	end
	if spots.pad and zone then
		local half = zone.Size.X / 2 - 6
		local x0, z = zone.Position.X, zone.Position.Z - 4
		spots.line = Vector3.new(math.clamp(spots.pad.X, x0 - half, x0 + half), spots.pad.Y, z)
		-- the end of the line nearest the chamber is inside its 26 studs: insert without leaving the line
		spots.chamberLine = function(chamber)
			return Vector3.new(math.clamp(chamber.X, x0 - half, x0 + half), spots.pad.Y, z)
		end
	end
	return spots.pad ~= nil and spots.line ~= nil
end

-- one owner of the character at a time. The farm re-takes the body the moment it frees it, so it stands aside
-- while an errand (the boat) waits
local bodyBusy, errandsWaiting = false, 0
local function withBody(fn, low)
	if not low then
		errandsWaiting += 1
	end
	while bodyBusy or (low and errandsWaiting > 0) do
		task.wait(0.05)
	end
	if not low then
		errandsWaiting -= 1
	end
	bodyBusy = true
	local ok, a = pcall(fn)
	bodyBusy = false
	if not ok then
		warn("[snipefish] errand threw:", a)
		return nil
	end
	return a
end

-- loops ----------------------------------------------------------------------
local loops = {}
local function makeLoop(name, every, pass)
	local L = { on = false, gen = 0 }
	function L.set(state)
		if state == L.on then
			return
		end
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
					warn("[snipefish]", name, "pass threw:", err)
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

-- snipe ----------------------------------------------------------------------
local want = { hunt = false, train = false, cubes = false }
local useLucky = false
local used = {} -- fish ids already shot: each is good once
local range, rangeAt = 0, -math.huge
local nextShot = 0
local bagFullUntil = 0
local insertAt = 0

local function refreshRange()
	local r = invoke("ScopeOpen", player:GetAttribute("Power"))
	if type(r) == "table" and r.ok and tonumber(r.range) then
		if r.range > range + 1 then
			say(("range %d studs (zone %s)"):format(r.range, tostring(GameConfig.Tunnels[r.tunnel] and GameConfig.Tunnels[r.tunnel].Zone)))
		end
		range = r.range
		rangeAt = os.clock()
	end
end

local function frozenZones()
	local set = {}
	if ReplicatedStorage:GetAttribute("DeepFreezeOn") and (ReplicatedStorage:GetAttribute("DeepFreezeEnds") or 0) > now() then
		for z in tostring(ReplicatedStorage:GetAttribute("DeepFreezeZones") or ""):gmatch("%d+") do
			set[tonumber(z)] = true
		end
	end
	return set
end
local function cubeNeeded(zone)
	local got = peek(FreezeState.Got) or {}
	return got[tostring(zone)] == nil and got[zone] == nil
end

-- the best live fish in range; a frozen zone that still owes a cube beats everything. Second return: it is for a cube
local function bestFish()
	local t = now()
	local ring, wall = peek(State.Ring), Animal.scopeRange(player:GetAttribute("Power"))
	local econ = GameConfig.econOf(player)
	local frozen = frozenZones()
	local best, bestScore, bestCube = nil, 0, false
	for ti, T in GameConfig.Tunnels do
		if T.D <= range - RANGE_MARGIN then
			local cube = want.cubes and frozen[T.Zone] and cubeNeeded(T.Zone) or false
			if want.hunt or cube then
				local a, b = Animal.schedRange(ti, t - 32, t)
				for i = a, b do
					local id = Animal.schedId(ti, i)
					local age = t - Animal.schedDepart(ti, i)
					if not used[id] and age > 0.6 then
						local _, sp = Animal.schedFish(ti, i, ring, wall, FishSchool.halfWidth)
						if sp and Animal.crossPlan(sp).total - age > 1.2 then
							local score = Animal.income({ k = sp.k, s = 1, m = 1 }, econ) * (frozen[T.Zone] and FROZEN_WEIGHT or 1)
							if (cube and not bestCube) or (cube == bestCube and score > bestScore) then
								best, bestScore, bestCube = id, score, cube
							end
						end
					end
				end
			end
		end
	end
	return best, bestCube
end

local function toLine()
	step("farm", "to line")
	if at(spots.line) then
		return true
	end
	if not tp(spots.line) then
		return false
	end
	task.wait(math.max(LINE_DWELL, nextShot - os.clock()))
	return true
end

local function shoot(id, cube)
	if not toLine() then
		return
	end
	if os.clock() - rangeAt > SCOPE_EVERY then
		refreshRange()
	end
	local lucky = useLucky and not cube and (peek(State.LuckyThrows) or 0) > 0
	local r
	for _ = 1, 5 do
		step("farm", "snipe")
		r = invoke("Snipe", id, lucky, now())
		if reason(r) ~= "Stand on the snipe line!" then
			break
		end
		task.wait(0.06)
	end
	if accepted(r) then
		used[id] = true
		nextShot = os.clock() + SHOT_GAP
		stats.caught += 1
		if lucky then
			stats.lucky += 1
		end
		local def = GameConfig.Animals[r.k]
		stats.best = ("%s $%s/s"):format(def and def.Name or tostring(r.k), fmt(r.income))
		if cube then
			stats.cubes += 1
			log("cube shot: zone", r.zone)
		end
		say((lucky and "lucky: " or "caught ") .. stats.best)
		return
	end
	local why = reason(r)
	stats.missed += 1
	first("refused: " .. why, id)
	nextShot = os.clock() + 0.3
	if why:find("range") then
		rangeAt = -math.huge
	elseif why:find("Backpack") then
		bagFullUntil = os.clock() + 5
		say("bag full: turn on Sell weak fish")
	elseif why ~= "Too fast!" then
		used[id] = true
	end
end

local function insertCubes()
	local held = peek(FreezeState.Held) or 0
	if held <= 0 or os.clock() < insertAt then
		return
	end
	local lobby = workspace:FindFirstChild("LobbyAssets")
	local chamber = lobby and lobby:FindFirstChild("CryoChamber")
	if not chamber then
		return
	end
	step("farm", "insert cubes")
	insertAt = os.clock() + 10
	if tp(spots.chamberLine(chamber:GetPivot().Position)) then
		task.wait(0.4)
		local r = invoke("DeepFreezeInsert")
		if accepted(r) then
			say(("inserted %d cryo cube(s)"):format(held))
		else
			first("insert refused", reason(r))
		end
	end
end

-- controllers the game opens when you touch the line / the dummy: muted while the farm runs, restored on stop
local muted = {}
local function mute(on)
	for name, method in { ThrowController = "Enter", TrainController = "Begin" } do
		local c = ClientRegistry.TryGet(name)
		if c and on and not muted[name] then
			muted[name] = c[method]
			c[method] = function() end
		elseif c and not on and muted[name] then
			c[method] = muted[name]
			muted[name] = nil
		end
	end
end

local reps = makeLoop("reps", REP_GAP, function(alive)
	local bonusAt = 0
	while alive() do
		step("reps", "idle")
		if not bodyBusy or loops.farm.holding then
			Net:FireServer("Rep", false)
			if os.clock() >= bonusAt then
				bonusAt = os.clock() + BONUS_GAP
				Net:FireServer("Rep", true)
			end
		end
		task.wait(REP_GAP)
	end
end)

local farm
farm = makeLoop("farm", 0.03, function()
	if not findSpots() then
		say("can't find your training pad or the snipe line yet")
		task.wait(1)
		return
	end
	local waited = false
	step("farm", "idle") -- the boat can hold the body for two minutes: that wait is not a stall
	withBody(function()
		farm.holding = true
		local ok, err = pcall(function()
			-- the dwell on the line overlaps the cooldown: leave the pad that much early
			local lead = at(spots.line) and 0 or LINE_DWELL
			if os.clock() >= nextShot - lead and os.clock() >= bagFullUntil and (want.hunt or want.cubes) then
				if range == 0 and toLine() then
					refreshRange()
					if range == 0 then
						nextShot = os.clock() + 1 -- asking faster than that only draws "Too fast!"
						say("waiting for the server to give a range")
					end
				end
				local id, cube = bestFish()
				if id then
					shoot(id, cube)
				else
					nextShot = os.clock() + 0.5
				end
			end
			if want.cubes then
				insertCubes()
			end
			local home = want.train and spots.pad or spots.line
			if not at(home) then
				step("farm", "home")
				tp(home)
			elseif want.train and not want.hunt then
				say("training")
			end
		end)
		farm.holding = false
		if not ok then
			error(err, 0)
		end
		waited = true
	end, true)
	if not waited then
		task.wait(0.5)
	end
end)
local function setFarm()
	local on = want.hunt or want.train or want.cubes
	mute(on)
	farm.set(on)
	reps.set(want.train)
	if not on then
		say("idle")
	end
end

-- boat -----------------------------------------------------------------------
local function departure()
	local dep = ReplicatedStorage:GetAttribute("CharterDep")
	if type(dep) == "number" and now() < dep + Charter.T.End then
		return dep -- a skipped wait moves this one earlier than the schedule
	end
	return Charter.scheduledDep(now())
end
local function aboard()
	local trip = player:GetAttribute("CharterTrip")
	return type(trip) == "number" and trip == ReplicatedStorage:GetAttribute("CharterId")
end

local function finishHaul()
	local haul = peek(CharterState.Haul)
	if type(haul) ~= "table" or type(haul.list) ~= "table" then
		return false
	end
	local list = table.clone(haul.list)
	table.sort(list, function(a, b)
		return (a.value or 0) > (b.value or 0)
	end)
	local ids = {}
	for i = 1, math.min(#list, (haul.picks or Charter.Keep) - (haul.used or 0)) do
		ids[i] = list[i].id
	end
	step("boat", "pick")
	local r = #ids > 0 and invoke("CharterPick", ids) or nil
	if #ids > 0 and not accepted(r) then
		warn("[snipefish] CharterPick refused:", reason(r))
		return false -- never sell the haul before the picks are safe
	end
	local sold = invoke("CharterDone")
	CharterState.Haul:set(false) -- the game's own pick screen stays up otherwise
	stats.trips += 1
	say(("boat: kept %d of %d (best $%s/s), sold the rest for $%s"):format(
		#ids,
		#list,
		fmt(list[1] and list[1].value),
		fmt(type(sold) == "table" and sold.cash or 0)
	))
	return true
end

local function ride(dep, alive)
	local opens, zone, tier = player:GetAttribute("CharterOpens"), player:GetAttribute("CharterZone"), player:GetAttribute("CharterTier")
	if not (opens and zone and tier) then
		first("aboard without a plan")
		return
	end
	local origin, sea = CharterBoat.seaSpot(1), CharterBoat.sea()
	local start = dep + Charter.T.Frenzy
	local plan = CharterPlan.jumps(ReplicatedStorage:GetAttribute("CharterId"), player.UserId, zone, opens, tier)
	say(("boat: zone %d, %d jumps"):format(zone, #plan))
	local econ = GameConfig.econOf(player)

	-- the same arc the game draws (CharterFish place())
	local function position(j, t)
		local look = (origin * CFrame.Angles(0, -j.ang, 0)).LookVector
		local out = Vector3.new(look.X, 0, look.Z).Unit
		local mid = Vector3.new(origin.X, sea.Position.Y, origin.Z) + out * j.dist
		local half = (Vector3.new(-look.Z, 0, look.X) * math.cos(j.dir) + out * math.sin(j.dir) * 0.4).Unit * (j.travel / 2)
		local a = math.clamp((t - start - j.t) / j.air, 0, 1)
		return (mid - half):Lerp(mid + half, a) + Vector3.new(0, 4 * j.peak * a * (1 - a), 0)
	end

	local shot, hits, misses, lastShot = {}, 0, 0, 0
	while alive() and aboard() and now() < dep + Charter.T.BigOne do
		step("boat", "frenzy")
		if os.clock() - lastShot >= BOAT_GAP then
			local best, bestScore = nil, 0
			local t = now()
			for _, j in plan do
				local age = t - start - j.t
				if j.ring <= opens and not shot[j.id] and age > 0.05 and age < j.air - 0.1 then
					-- golden first, then whatever is about to dive, then value
					local score = (j.gold and 1e60 or 0)
						+ (j.air - age < 0.4 and 1e50 or 0)
						+ Animal.income({ k = j.k, s = 1, m = 1 }, econ)
					if score > bestScore then
						best, bestScore = j, score
					end
				end
			end
			if best then
				shot[best.id] = true
				lastShot = os.clock()
				local pos = position(best, t)
				task.spawn(function()
					local r = invoke("CharterShot", best.id, t, pos)
					if accepted(r) then
						hits += 1
					else
						misses += 1
						first("boat shot refused: " .. reason(r))
					end
				end)
			end
		end
		task.wait()
	end
	local kraken = (sea * CFrame.new(Charter.Boss.Dist, 6, 0)).Position
	while alive() and aboard() and now() < dep + Charter.T.Haul and peek(CharterState.BossDead) ~= true and peek(CharterState.Haul) == false do
		step("boat", "kraken")
		invoke("CharterShot", 0, now(), kraken)
		task.wait(BOAT_GAP)
	end
	log(("boat: %d hits, %d misses, kraken %s"):format(hits, misses, tostring(peek(CharterState.BossDead))))
	while alive() and type(peek(CharterState.Haul)) ~= "table" and now() < dep + Charter.T.End + 5 do
		step("boat", "wait for the haul")
		task.wait(0.1)
	end
	for _ = 1, 5 do
		if finishHaul() then
			return
		end
		task.wait(1)
	end
	first("no haul after the trip")
end

local riddenDep -- CharterTrip outlives the haul by a moment: without this the same trip is ridden twice
local boat = makeLoop("boat", 0.5, function(alive)
	if type(peek(CharterState.Haul)) == "table" then
		finishHaul() -- left over from a trip that ended before the script started
	end
	local dep = departure()
	local left = dep - now()
	if dep == riddenDep or (not aboard() and (left > BOARD_LEAD or left < 0.5)) then
		return
	end
	withBody(function()
		while alive() and not aboard() and now() < dep + 3 do
			step("boat", "board")
			if now() < dep and not peek(CharterState.Aboard) then
				local r = invoke("CharterBoard")
				if accepted(r) then
					say("boat: aboard, waiting to leave")
				else
					say("boat: " .. reason(r))
				end
			end
			task.wait(1)
		end
		if alive() and aboard() then
			ride(dep, alive)
			if alive() then
				riddenDep = dep -- switched off mid-trip stays unset, so switching back on resumes it
			end
		elseif alive() then
			say("boat: missed this trip")
		end
	end)
end)

-- fish -----------------------------------------------------------------------
local fishWant = { equip = false, sell = false }
local keepRarity = { Exclusive = true }

-- a dropdown value is a list on Default and a map in the Callback: read both
local function ticked(v)
	local out = {}
	for k, x in pairs(v or {}) do
		if type(k) == "number" then
			out[x] = true
		elseif x then
			out[k] = true
		end
	end
	return out
end
assert(ticked({ "Rare" }).Rare and ticked({ Epic = true, Rare = false }).Epic and not ticked({ Rare = false }).Rare, "ticked")

-- uids safe to sell: loose, not a kept rarity, and no better than the worst placed fish on a FULL plot
local function sellable(inv, placed, slots, income, kept)
	local on, floor = {}, math.huge
	for _, uid in placed do
		on[uid] = true
		if inv[uid] then
			floor = math.min(floor, income(inv[uid]))
		end
	end
	local out = {}
	if #placed < slots then
		return out
	end
	for uid, f in inv do
		if not on[uid] and not kept(f) and income(f) <= floor then
			table.insert(out, uid)
		end
	end
	return out
end
do
	local inv = { a = { v = 5 }, b = { v = 9 }, c = { v = 1 }, d = { v = 2, keep = true } }
	local inc = function(f)
		return f.v
	end
	local keep = function(f)
		return f.keep
	end
	local out = sellable(inv, { "a" }, 1, inc, keep)
	assert(#out == 1 and out[1] == "c" and #sellable(inv, { "a" }, 2, inc, keep) == 0, "sellable")
end

local lastBag = ""
local function bagSig()
	local ids = {}
	for uid in peek(State.Inv) do
		table.insert(ids, uid)
	end
	table.sort(ids)
	return table.concat(ids, ",") .. "/" .. tostring(peek(State.Slots))
end
local fish = makeLoop("fish", FISH_EVERY, function()
	local sig = bagSig()
	if sig == lastBag then
		return
	end
	if fishWant.equip then
		step("fish", "equip best")
		invoke("PlaceBest")
		task.wait(0.4)
	end
	if fishWant.sell then
		local econ = GameConfig.econOf(player)
		local list = sellable(peek(State.Inv), peek(State.Placed), peek(State.Slots), function(f)
			return Animal.income(f, econ)
		end, function(f)
			local def = GameConfig.Animals[f.k]
			return def == nil or keepRarity[def.Rarity] == true
		end)
		if #list > 0 then
			step("fish", "sell")
			invoke("SellMany", list)
			task.wait(0.4)
			local inv, gone = peek(State.Inv), 0
			for _, uid in list do
				if not inv[uid] then
					gone += 1
				end
			end
			stats.sold += gone
			if gone > 0 then
				bagFullUntil = 0
			end
			log(("sold %d of %d loose fish"):format(gone, #list))
		end
	end
	lastBag = bagSig()
end)
local function setFish()
	lastBag = ""
	fish.set(fishWant.equip or fishWant.sell)
end

-- shop -----------------------------------------------------------------------
local shopWant = { bar = false, ring = false, slots = false }
local backoff = {}
local SHOP = {
	{
		key = "bar",
		label = "training dummy",
		level = function()
			return peek(State.Bar)
		end,
		price = function(econ, level)
			return econ.Bars[level + 1]
		end,
		buy = function()
			return invoke("BuyBar")
		end,
	},
	{
		key = "ring",
		label = "harpoon",
		level = function()
			return peek(State.Ring)
		end,
		price = function(econ, level)
			return econ.Rings[level + 1]
		end,
		buy = function(level)
			return invoke("BuyRing", level + 1)
		end,
	},
	{
		key = "slots",
		label = "plot slots",
		level = function()
			return peek(State.Slots)
		end,
		price = function(econ, level)
			return econ.Slots[(level - (GameConfig.StartSlots or 10)) / 2 + 1] -- two slots per upgrade
		end,
		buy = function()
			return invoke("ExpandPlot")
		end,
	},
}
local shop = makeLoop("shop", BUY_EVERY, function(alive)
	for _, row in SHOP do
		if alive() and shopWant[row.key] and os.clock() >= (backoff[row.key] or 0) then
			local level = row.level()
			local price = row.price(GameConfig.Econ[GameConfig.econOf(player)], level)
			if type(price) == "number" and price <= (peek(State.Money) or 0) then
				step("shop", "buy " .. row.label)
				local r = row.buy(level)
				local t0 = os.clock()
				while row.level() <= level and os.clock() - t0 < 1.5 do
					task.wait(0.05)
				end
				if row.level() > level then
					stats.bought += 1
					say(("bought %s %d for $%s"):format(row.label, row.level(), fmt(price)))
				else
					backoff[row.key] = os.clock() + BUY_BACKOFF
					first("buy not reflected: " .. row.label, reason(r))
				end
			end
		end
	end
end)
local function setShop()
	shop.set(shopWant.bar or shopWant.ring or shopWant.slots)
end

-- claims ---------------------------------------------------------------------
-- cash-only remotes; a refusal is a plain { ok = false } with nothing on screen, so none needs a gate
local CLAIMS = {
	{ "ClaimIndexAll" },
	{ "QuestClaim", 1 },
	{ "QuestClaim", 2 },
	{ "QuestClaim", 3 },
	{ "SeasonQuestClaim", 1 },
	{ "SeasonQuestClaim", 2 },
	{ "SeasonQuestClaim", 3 },
	{ "SeasonQuestClaim", 4 },
	{ "SeasonQuestClaim", 5 },
	{ "SeasonClaimAll" },
	{ "ForeverClaim" },
	{ "ClaimFree" },
	{ "DailyClaim" },
	{ "OfflineClaim" },
}
local claims = makeLoop("claims", CLAIM_EVERY, function(alive)
	for _, c in CLAIMS do
		if not alive() then
			return
		end
		step("claims", c[1])
		local r = invoke(c[1], c[2])
		if accepted(r) and (type(r) ~= "table" or r.n ~= 0) then
			log("claimed", c[1], c[2] or "")
		end
		task.wait(0.2)
	end
end)

-- background -----------------------------------------------------------------
local running = true
-- the game rejoins you after 15 min without input and ignores the right-click VirtualUser sends: press an unbound key
task.spawn(function()
	local VirtualInput = game:GetService("VirtualInputManager")
	while running do
		local ok, err = pcall(function()
			VirtualInput:SendKeyEvent(true, Enum.KeyCode.F13, false, game)
			task.wait(0.1)
			VirtualInput:SendKeyEvent(false, Enum.KeyCode.F13, false, game)
		end)
		if not ok then
			first("anti-AFK key failed", err)
		end
		local t0 = os.clock()
		while running and os.clock() - t0 < AFK_EVERY do
			task.wait(1)
		end
	end
end)
task.spawn(function()
	while running do
		task.wait(5)
		for name, m in pairs(marks) do
			if loops[name] and loops[name].on and m[1] ~= "idle" and os.clock() - m[2] > WATCHDOG then
				warn(("[snipefish] %s stuck %ds at: %s"):format(name, os.clock() - m[2], m[1]))
				m[2] = os.clock()
			end
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Snipe for Fish", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "crosshair")
local BoatBox = Tab:AddLeftGroupbox("Charter boat", "ship")
local FarmBox = Tab:AddLeftGroupbox("Snipe and train", "crosshair")
local FishBox = Tab:AddRightGroupbox("Fish", "fish")
local ShopBox = Tab:AddRightGroupbox("Auto buy", "shopping-cart")
local ClaimBox = Tab:AddRightGroupbox("Claims", "gift")

local function guarded(fn)
	return function(state)
		local okCb, err = pcall(fn, state)
		if not okCb then
			warn("[snipefish] toggle failed:", err)
		end
	end
end
local function flag(box, idx, set, key, apply, text, tip)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = guarded(function(state)
			set[key] = state
			apply()
		end),
	})
end

BoatBox:AddToggle("Boat", {
	Text = "Auto Boat",
	Tooltip = "Every 10 minutes: boards from anywhere, shoots every fish and the kraken, keeps the best picks and sells the rest. Takes about 2 minutes and pauses the farm",
	Default = false,
	Callback = guarded(boat.set),
})
BoatBox:AddLabel("The best income in the game. More power = a better boat zone, so train between trips.", true)

flag(FarmBox, "Hunt", want, "hunt", setFarm, "Auto Snipe (best in range)", "Shoots the best-paying fish your range reaches every 1.2s, with no scope and no cutscene")
flag(FarmBox, "Train", want, "train", setFarm, "Auto Train (rapid)", "Rapid reps on your own dummy. With Auto Snipe on it only leaves for a quarter second per shot")
flag(FarmBox, "Cubes", want, "cubes", setFarm, "Deep Freeze cubes", "One fish from each frozen zone in range, then inserts the cubes at the Cryo Chamber. Event ends January 4")
FarmBox:AddToggle("Lucky", {
	Text = "Use lucky throws",
	Tooltip = "Spends the lucky throws you own on the best fish in range (needs Auto Snipe). Never buys any",
	Default = false,
	Callback = function(state)
		useLucky = state
	end,
})

flag(FishBox, "Equip", fishWant, "equip", setFish, "Auto Equip Best", "Places your best fish whenever your bag changes, from anywhere")
flag(FishBox, "Sell", fishWant, "sell", setFish, "Sell weak fish", "Sells loose fish that are no better than your worst placed one, once the plot is full. Keeps the 60-fish bag from filling")
local rarities = {}
for name in GameConfig.Rarities do
	table.insert(rarities, name)
end
table.sort(rarities, function(a, b)
	return GameConfig.Rarities[a].Order < GameConfig.Rarities[b].Order
end)
FishBox:AddDropdown("Keep", {
	Text = "Never sell",
	Tooltip = "Fish of these rarities are never sold. They take bag space",
	Values = rarities,
	Default = { "Exclusive" },
	Multi = true,
	Callback = function(picked)
		table.clear(keepRarity)
		for name in ticked(picked) do
			keepRarity[name] = true
		end
		lastBag = ""
	end,
})

flag(ShopBox, "BuyBar", shopWant, "bar", setShop, "Training dummy", "The next dummy as soon as you can afford it: more power per rep")
flag(ShopBox, "BuyRing", shopWant, "ring", setShop, "Harpoon", "The next harpoon as soon as you can afford it: more luck. Also keeps the Sniper Upgrade popup away")
flag(ShopBox, "BuySlots", shopWant, "slots", setShop, "Plot slots", "Two more fish on your plot as soon as you can afford it")
ShopBox:AddLabel("Cash only, never Robux.", true)

ClaimBox:AddToggle("Claims", {
	Text = "Auto claim everything free",
	Tooltip = "Index, quests, season quests and tiers, free forever steps, daily, offline cash and the free fish, once a minute",
	Default = false,
	Callback = guarded(claims.set),
})
ClaimBox:AddLabel("Anti-AFK is always on while this runs.", true)

local note, nextStrip = "idle", 0
local strip = RunService.Heartbeat:Connect(function()
	if pending then
		note, pending = pending, nil
	end
	if os.clock() < nextStrip then
		return
	end
	nextStrip = os.clock() + 0.5
	local left = departure() - now()
	pcall(Window.SetStatus, Window, {
		{ "Cash", ("$%s (+%s/s)"):format(fmt(peek(State.Money)), fmt(peek(State.Income))) },
		{ "Power", fmt(player:GetAttribute("Power")) },
		{ "Boat", left > 0 and ("%d:%02d"):format(left // 60, left % 60) or "at sea" },
		{ "Trips", tostring(stats.trips) },
		{ "Caught", ("%d (%d missed)"):format(stats.caught, stats.missed) },
		{ "Sold", tostring(stats.sold) },
		{ "Now", note },
	})
end)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("SnipeForFish", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	running = false
	for _, set in { want, fishWant, shopWant } do
		for k in set do
			set[k] = false
		end
	end
	for _, L in pairs(loops) do
		L.set(false)
	end
	mute(false)
	strip:Disconnect()
end

Library:OnUnload(function()
	stopAll()
	getgenv().snipeFishStop = nil
end)

getgenv().snipeFishStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().snipeFishStop = nil
end
