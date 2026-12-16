--[[ Cast a Net for Sea Animals -- casts, trains, buys, sells and claims by itself (114009598009632)

     CAST    : perfect throws at your full distance from the dock, one catch every ~8s, no cutscene.
               Each catch shows as the game's own toast.
     TRAIN   : lifts on your own mat and pops the 2x bubbles. Levels are Power, Power is distance.
     BALANCE : with both on, does whichever grows income faster right now (the game's own odds against
               the time training needs to reach the next zone). Off = a minute of each.
     LUCKY   : spends lucky throws (100x luck) as they come. Off keeps them for richer zones.
     FISH    : equip best, aquarium slots, sell what is not in the tank.
     BUY     : next training bar (hops to the pad), best net the next bar can spare the cash for.
     REBIRTH : when both goals are met and the lost levels come back within the minutes you set.
     CLAIMS  : playtime gifts, daily quests and their chests, December calendar, free wheel spins, free animal.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().castNetStop()

     MECHANICS (probed live 2026-12-16, v1045)
     - SeaRemotes: MeterStart() -> t0; Throw(t0 + 1, false) sent on the peak -> PERFECT; ReelStart(reelId) is nil
       until the net lands (FlightTime); ReelDone(reelId) blocks until the server's own auto reel wins (~4.3s).
       The next MeterStart opens ~1.05s after that. Nothing of it can overlap. A throw that is never reeled in
       blocks MeterStart and BuyBar for ~85s.
     - MeterStart needs the body on the dock: refused at z = 20, accepted at z = 14. The game's own aim screen
       only opens at z 0.5-8, so z = 14 casts with no meter, camera or cutscene.
     - TrainRequest "Start" needs the body on your mat (refused 25 studs off) and the server pins you there until
       "Stop". One rep per ~0.63s = the bar's Xp. A catch pays 6 reps (9 when spaced out) x CatchMult(level).
       Standing on the mat makes the game's controller start again, so Stop and stepping off go together.
     - BuyBar needs the body on the pad (refused 12 studs off). NetRequest, BagRequest (Best, BuySlot, Sell),
       DailyHubRequest, WheelRequest, ItemRequest, SeaSettings work from anywhere. BagRequest says "Slow" to a burst.
     - A sale that lowers income answers with a token to confirm. The script never confirms one.
     - Movement: 80-stud hops kept, glide held to 3000 studs/s (Z.moves).

     PROBED AND DEAD
     - Throw with a peak from before the meter opened (counts as now: OK band), Throw(now, true) at once (refused),
       a second meter during a reel, training and casting together, World2Shortcut below the Power for it,
       ThrowLimit above your Power, IndexRequest "Claim" (answers "Nothing").

     NOT USED
     - Robux: CommerceRequest, PremiumRequest, GamePassRequest, GiftRequest, ExclusiveRequest, the LimitedStand prompt.
     - FuseRequest: five of one species for one size step (+20%), worth less than selling the spares.
     - RewardsRequest "Redeem" (codes), EggRequest (eggs stay in the bag), TradeRequest, AdminRequest.
     UNVERIFIED: EnterWorld2 (needs ~7200 Power). ]]

-- config ---------------------------------------------------------------------
local DOCK_Z = 14 -- where casts are accepted and the game's aim screen stays shut (it opens at 8 and under)
local FLOOR_Y = 3.91 -- root height on the lobby floor
local JUMP = 75 -- studs per hop; 80 was kept, lower it if trips start snapping back
local HOP_SETTLE = 0.15 -- seconds before a hop is judged; raise on a bad ping
local FAR = 1500 -- never travel further than this: World 2 is 16384 studs away and only the server takes you there
local METER_GAP = 0.9 -- seconds after a catch before asking for the next meter (the server opens it at ~1.05)
local METER_TRY = 12 -- give up on a meter after this long; a re-paste waits here for the old copy's last reel (~8s)
local CYCLE = 7.9 -- seconds per catch, measured; only the balance reads it
local REPS = 1.6 -- training reps per second, measured; only the balance reads it
local CATCH_REPS = 6 -- reps' worth of XP per catch before the zone multiplier
local MIN_CASTS, MIN_TRAIN = 3, 25 -- stay this many casts / seconds on one before switching, a trip costs ~1.5s
local TAKE_TURNS = 60 -- seconds of each with Smart balance off
local SAVE_FOR_BAR = 60 -- other buys may delay the next bar by at most this many seconds of income
local SPARE = 0.1 -- ... unless they cost less than this share of your cash
local BUY_EVERY, CLAIM_EVERY = 3, 20 -- seconds between passes
local REFUSED_WAIT = 60 -- leave a refused purchase or claim alone for this long
local BAG_GAP = 0.6 -- seconds between BagRequest calls; raise if "Slow" shows up in F9
local AFK_EVERY = 90 -- the game marks you AFK after 120s without input and rejoins you at 1080
local BIG_TIER = { Huge = true, Colossal = true, Gigantic = true, Titanic = true, Monstrous = true, Cosmic = true, Infinite = true }
local RARE_TIER = { Secret = true, Divine = true, Celestial = true, Cosmic = true, Primordial = true, Godly = true, Eternal = true }

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local RS = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().castNetStop then
	getgenv().castNetStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local Sea = RS:WaitForChild("SeaRemotes", 10)
local Train = RS:WaitForChild("TrainRemotes", 10)
if not (Sea and Train and Sea:FindFirstChild("MeterStart")) then
	warn("[castnet] this is not Cast a Net for Sea Animals, or it has not loaded: no SeaRemotes.MeterStart")
	return
end
local TrainRequest, TrainEvent = Train:WaitForChild("TrainRequest"), Train:WaitForChild("TrainEvent")
local SeaConfig = require(RS.SeaConfig)
local TrainConfig = require(RS.TrainConfig)
local NetConfig = require(RS.NetConfig)
local HubConfig = require(RS.DailyHubConfig)
local Benefits = require(RS.CommerceBenefits)
local RebirthConfig = require(RS.RebirthConfig)

local running = true
local on = {} -- every toggle's state, by its Idx
local keep = {} -- what Sell never touches, by the label in the dropdown
local rebirthMinutes = 10
local conns = {}
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local stats = { caught = 0, sold = 0 }
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end
local function fmt(n)
	return SeaConfig.Short(n)
end
local function num(name)
	return tonumber(player:GetAttribute(name)) or 0
end
local function decoded(name)
	local ok, t = pcall(HttpService.JSONDecode, HttpService, player:GetAttribute(name) or "")
	return ok and type(t) == "table" and t or {}
end

local refused = {} -- key -> when to try it again
local function ready(key)
	return os.clock() >= (refused[key] or 0)
end
local function rest(key, seconds)
	refused[key] = os.clock() + (seconds or REFUSED_WAIT)
end

-- InvokeServer has no timeout, and a parked farm thread looks exactly like a dead one
local function call(remote, seconds, ...)
	local args, done, out = table.pack(...), false, nil
	task.spawn(function()
		out = table.pack(pcall(remote.InvokeServer, remote, table.unpack(args, 1, args.n)))
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < seconds do
		task.wait()
	end
	if not (done and out[1]) then
		return nil, done and tostring(out[2]) or "no answer"
	end
	return out[2], out[3], out[4]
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

local function toast(text)
	pcall(function()
		player.PlayerGui.HUD.ToastEvent:Fire(text)
	end)
end

local function body()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

-- JUMP-sized teleports, each judged. An undone one is tried again, then the trip is given up.
local function hopTo(goal)
	local misses = 0
	while running do
		local root = body()
		if not root then
			return false
		end
		local gap = goal - root.Position
		if gap.Magnitude < 4 then
			return true
		elseif gap.Magnitude > FAR then
			warn(("[castnet] not travelling %d studs"):format(gap.Magnitude))
			return false
		end
		local to = gap.Magnitude <= JUMP and goal or root.Position + gap.Unit * JUMP
		root.AssemblyLinearVelocity = Vector3.zero
		root.CFrame = CFrame.new(to) * root.CFrame.Rotation
		task.wait(HOP_SETTLE)
		if (root.Position - to).Magnitude > 8 then
			misses += 1
			if misses >= 4 then
				warn(("[castnet] hop undone %d times at %s"):format(misses, tostring(root.Position)))
				return false
			end
		end
	end
	return false
end

local function dock()
	return Vector3.new(SeaConfig.LaneX(), FLOOR_Y, DOCK_Z)
end

local plotCache = {} -- world -> plot; the mat and pad never move
local function plot()
	local world = player:GetAttribute("InWorld2") and "World2" or "Map"
	local name = player:GetAttribute("Plot")
	if plotCache[world] and plotCache[world].Parent then
		return plotCache[world]
	end
	local root = workspace:FindFirstChild(world)
	local plots = root and root:FindFirstChild("Plots", true)
	plotCache[world] = plots and name and plots:FindFirstChild(name) or nil
	return plotCache[world]
end

-- bag ------------------------------------------------------------------------
local bag -- the server's last answer: fish, slots, rate
local bagBusy, bagAt = false, 0
local function bagCall(...)
	while bagBusy or os.clock() - bagAt < BAG_GAP do
		task.wait()
	end
	bagBusy = true
	local ok, info = call(RS.BagRequest, 6, ...)
	bagAt, bagBusy = os.clock(), false
	if ok and type(info) == "table" and info.fish then
		bag = info
	elseif info == "Slow" then
		bagAt = os.clock() + 1
	end
	return ok, info
end

local MUTATED, BIG, RARE = "Mutated", "Huge and bigger", "Secret and rarer"
local function kept(f, set)
	local info = SeaConfig.Fish[f.n]
	return (set[MUTATED] and (f.m ~= nil or f.shiny == true))
		or (set[BIG] and BIG_TIER[f.size] == true)
		or (set[RARE] and (info == nil or RARE_TIER[info.Rarity] == true)) -- not in the list = an exclusive
		or false
end

-- The weakest earner in the tank (0 while a slot is free), whether a loose fish beats it, and what can go.
local function sortBag(b, set)
	local floor, tanked, better, weak = math.huge, 0, false, {}
	for _, f in b.fish do
		if f.t then
			tanked += 1
			floor = math.min(floor, f.income or 0)
		end
	end
	if tanked < b.slots then
		floor = 0
	end
	for _, f in b.fish do
		if not f.t then
			if (f.income or 0) > floor then
				better = true
			elseif not (f.l or f.supports or kept(f, set)) then
				table.insert(weak, f)
			end
		end
	end
	return floor, better, weak
end
do
	local a = { id = 1, income = 10, t = true, n = "x" }
	local b = { id = 2, income = 5, n = "x", size = "Normal" }
	local c = { id = 3, income = 5, n = "x", size = "Normal", m = "Frozen" }
	local floor, better, weak = sortBag({ slots = 1, fish = { a, b, c } }, { [MUTATED] = true })
	assert(floor == 10 and not better and #weak == 1 and weak[1] == b)
	floor, better, weak = sortBag({ slots = 2, fish = { a, b, c } }, {})
	assert(floor == 0 and better and #weak == 0) -- a free slot: nothing is weak yet
end

local function bagPass()
	if not (on.Equip or on.Sell) then
		return
	end
	if not bag then
		bagCall("Get")
	end
	if not bag then
		return
	end
	local _, better, weak = sortBag(bag, keep)
	if better and on.Equip then
		local before = bag.rate or 0
		local ok, why = bagCall("Best")
		if ok then
			if (bag.rate or 0) > before then
				print(("[castnet] equip best: $%s/s -> $%s/s"):format(fmt(before), fmt(bag.rate)))
			end
			_, better, weak = sortBag(bag, keep)
		elseif why ~= "Slow" then
			warn("[castnet] equip best was refused: " .. tostring(why))
		end
	end
	if not on.Sell then
		return
	end
	for _, f in weak do
		if not (running and on.Sell) then
			return
		end
		if ready("sell" .. f.id) then
			local ok, why = bagCall("Sell", f.id)
			if ok then
				stats.sold += 1
				print(("[castnet] sold %s %s for $%s"):format(f.size or "special", f.n, fmt(f.price or 0)))
			elseif why ~= "Slow" then
				rest("sell" .. f.id, 600) -- a table here is the income warning: leave that fish alone
				warn(("[castnet] selling %s was refused: %s"):format(f.n, type(why) == "table" and "it would lower your income" or tostring(why)))
			end
		end
	end
end

-- train ----------------------------------------------------------------------
local function isTraining()
	return player:GetAttribute("Training") == true
end
local weTrain = false -- a session you started by hand is yours to end

local function matSpot()
	local p = plot()
	local spot = p and p:FindFirstChild("BarSpot")
	return spot and spot.Position or nil
end

local function leaveMat()
	weTrain = false
	local mat = matSpot()
	if not isTraining() then
		return true
	end
	for _ = 1, 8 do
		call(TrainRequest, 3, "Stop")
		local root = body()
		if root and mat then
			-- off the mat in the same breath, or the game's controller starts the next session
			local out = (dock() - mat) * Vector3.new(1, 0, 1)
			root.CFrame = CFrame.new(Vector3.new(mat.X, FLOOR_Y, mat.Z) + out.Unit * 25)
		end
		task.wait(0.25)
		if not isTraining() then
			return true
		end
	end
	warn("[castnet] could not leave the mat")
	return false
end

table.insert(conns, TrainEvent.OnClientEvent:Connect(function(what)
	if what == "Bubble" and on.Train and weTrain then
		task.spawn(call, TrainRequest, 4, "Tap")
	end
end))

local function startTraining()
	local mat = matSpot()
	if not mat then
		note("your plot has not loaded")
		return false
	end
	step("starting training")
	if not hopTo(Vector3.new(mat.X, FLOOR_Y, mat.Z)) then
		return false
	end
	weTrain = true
	-- the game's own controller starts (and animates) it; ask ourselves only when it does not
	if waitFor(0.7, isTraining) then
		return true
	end
	for _ = 1, 5 do
		if type(call(TrainRequest, 3, "Start")) == "table" or waitFor(0.3, isTraining) then
			return true
		end
	end
	weTrain = false
	warn("[castnet] the mat refused to start training")
	return false
end

-- cast -----------------------------------------------------------------------
local luckyWas = player:GetAttribute("LuckyOn") == true
local reelWas = player:GetAttribute("AutoReelOn")
local doneAt = 0 -- when the last reel ended

local function prepareThrow()
	if player:GetAttribute("AutoReelOn") ~= true then
		call(RS.SeaSettings, 4, "AutoReel", true)
	end
	local want = on.Lucky == true and num("LuckyThrows") > 0
	if num("LuckyThrows") > 0 and (player:GetAttribute("LuckyOn") == true) ~= want then
		call(RS.SeaSettings, 4, "LuckyOn", want)
	end
end

local function openMeter()
	local wait = METER_GAP - (os.clock() - doneAt)
	if wait > 0 then
		task.wait(wait)
	end
	local t0 = os.clock()
	while running and os.clock() - t0 < METER_TRY do
		local m = call(Sea.MeterStart, 4)
		if type(m) == "number" then
			return m
		end
		task.wait(0.05)
	end
	return nil
end

local function castOnce()
	step("going to the dock")
	if not leaveMat() or not hopTo(dock()) then
		rest("cast", 3)
		return false
	end
	step("setting up the throw")
	prepareThrow()
	step("opening the meter")
	local m = openMeter()
	if not m then
		rest("cast", 3)
		note("the dock is not taking throws")
		warn("[castnet] no meter at " .. tostring(body() and body().Position))
		return false
	end
	step("aiming")
	while workspace:GetServerTimeNow() < m + 1 do
		task.wait()
	end
	local r, why = call(Sea.Throw, 6, m + 1, false)
	if type(r) ~= "table" or not r.reelId then
		doneAt = os.clock()
		rest("cast", 1)
		warn("[castnet] the throw was refused: " .. tostring(why))
		return false
	end
	if r.gate and on.World2 and not player:GetAttribute("InWorld2") then
		step("entering World 2")
		task.wait(SeaConfig.FlightTime(r.laneD or r.dist or 0))
		local entered, reason = call(Sea.EnterWorld2, 10, r.reelId)
		print(("[castnet] World 2 gate: %s %s"):format(tostring(entered), tostring(reason)))
		if entered and waitFor(15, function()
			return player:GetAttribute("InWorld2") == true
		end) then
			note("in World 2")
			task.wait(3) -- the server moves the body, let it land
			doneAt = os.clock()
			return true
		end
	end
	step("waiting for the net to land")
	task.wait(math.max(0, SeaConfig.FlightTime(r.laneD or r.dist or 0) - 0.4)) -- laneD: studs from this world's own dock
	-- From here on a stop is ignored until the fish is in: a net left out blocks every throw, training and
	-- bar purchase for ~85s, for you and for the next copy of this script.
	local at, auto, _
	local t0 = os.clock()
	repeat
		at, _, auto = call(Sea.ReelStart, 4, r.reelId)
		task.wait(at and 0 or 0.05)
	until at or os.clock() - t0 > 9
	if not at then
		doneAt = os.clock()
		warn("[castnet] the reel never opened")
		return false
	end
	if not auto then
		warn("[castnet] auto reel is off, this one may be lost")
	end
	step("reeling")
	local d, lost = call(Sea.ReelDone, 45, r.reelId)
	doneAt = os.clock()
	if type(d) ~= "table" then
		warn("[castnet] the catch was lost: " .. tostring(lost))
		return false
	end
	if not running then
		return true
	end
	stats.caught += 1
	local size = d.size and d.size ~= "Normal" and d.size .. " " or ""
	local line = ("%s%s%s: $%s/s"):format(d.new and "NEW " or "", size, tostring(d.name), fmt(d.worth or 0))
	note(line)
	toast(line)
	print(("[castnet] %s (%s, zone %s, %s studs, %s, %s XP%s)"):format(
		line,
		tostring(d.rarity),
		tostring(r.zone),
		tostring(r.dist),
		tostring(r.band),
		tostring(d.xp),
		r.lucky and ", LUCKY" or ""
	))
	step("sorting the catch")
	-- Best answers with the new bag too: one call less, so the sale still fits before the next meter opens
	if on.Equip and bag and (d.worth or 0) > sortBag(bag, keep) then
		local before = bag.rate or 0
		if bagCall("Best") then
			print(("[castnet] equip best: $%s/s -> $%s/s"):format(fmt(before), fmt(bag.rate or 0)))
		end
	else
		bagCall("Get")
	end
	bagPass()
	return true
end

-- balance --------------------------------------------------------------------
-- Income growth per second from one cast: the chance of each species times what it adds over the weakest
-- tank slot, as a log so one jackpot does not outweigh steady growth.
local function castGrowth(chances, values, floor, rate, seconds)
	local sum = 0
	for name, p in chances do
		sum += p * math.log(1 + math.max(0, (values[name] or 0) - floor) / math.max(rate, 1))
	end
	return sum / seconds
end
-- Sizes and mutations are left out, so casting is slightly underrated.
local function xpPerRep()
	local bar = TrainConfig.ById[player:GetAttribute("BarId") or ""]
	return (bar and bar.Xp or 1) * Benefits.XPMult(player)
end
local function xpBetween(from, to)
	local sum = 0
	for level = from, to - 1 do
		sum += TrainConfig.Need(level)
	end
	return sum
end
do
	local v = { a = 10, b = 100 }
	local early = castGrowth({ a = 0.5, b = 0.5 }, v, 0, 10, 8)
	local late = castGrowth({ a = 0.5, b = 0.5 }, v, 90, 1000, 8)
	assert(early > late and late > 0)
	assert(castGrowth({ a = 1 }, v, 10, 100, 8) == 0)
	assert(xpBetween(5, 5) == 0 and xpBetween(5, 7) == TrainConfig.Need(5) + TrainConfig.Need(6))
end

local function myZone()
	local zone = SeaConfig.ZoneFor(num("Power"))
	return player:GetAttribute("InWorld2") and zone or math.min(zone, SeaConfig.World1Zones)
end

local function rebirthGoals()
	local cash = num("RebirthNeedCash") > 0 and num("RebirthEarn") >= num("RebirthNeedCash")
	return cash, num("RebirthNeedCatch") > 0 and num("RebirthCatch") >= num("RebirthNeedCatch")
end
local function relevelMinutes()
	local rebirths = num("Rebirths")
	local faster = RebirthConfig.XPMult(rebirths + 1) / RebirthConfig.XPMult(rebirths)
	return xpBetween(1, num("Level")) / (xpPerRep() * faster * REPS) / 60
end

local function castingWins()
	local cash, catches = rebirthGoals()
	if on.Rebirth and cash and not catches and relevelMinutes() <= rebirthMinutes then
		return true, "catches for the rebirth"
	end
	local zone = myZone()
	local nextPower = SeaConfig.PowerFor(zone + 1)
	local top = player:GetAttribute("InWorld2") and SeaConfig.OpenZones() or SeaConfig.World1Zones
	if not nextPower or (zone >= top and not on.World2) then
		return true, "last zone"
	end
	if not bag then
		bagCall("Get")
	end
	if not bag then
		return true, "no bag yet"
	end
	local level = num("Level")
	local levels = math.max(1, math.ceil((nextPower - num("Power")) / TrainConfig.PowerFor(level)))
	local toNext = math.max(1, xpBetween(level, level + levels) - num("Xp"))
	local trainTime = toNext / (xpPerRep() * REPS)
	local Zones = SeaConfig.Zones
	local jump = Zones[zone + 1] and math.log(Zones[zone + 1].Fish[1].Value / Zones[zone].Fish[1].Value) or 2
	local train = jump / trainTime
	local share = CATCH_REPS * TrainConfig.CatchMult(level) / CYCLE / REPS -- of training's XP a cast also pays

	local net = NetConfig.Get(player:GetAttribute("EquippedNet") or NetConfig.Default)
	local power = num("Power")
	local dist = SeaConfig.CastPower(power, num("ThrowLimit"), 1, num("BestCastDistance"), SeaConfig.InWorld2())
	local luck = SeaConfig.LuckAt(dist) * (1 + (net and net.Luck or 0))
	local values = {}
	for _, f in Zones[zone].Fish do
		values[f.Name] = f.Value
	end
	local floor = sortBag(bag, keep)
	local cast = castGrowth(SeaConfig.SpeciesChances(zone, luck), values, floor, bag.rate or 0, CYCLE) + train * share
	return cast > train, ("casting grows income %.2fx as fast as training, next zone in %.1f min"):format(cast / train, trainTime / 60)
end

-- errands --------------------------------------------------------------------   things that need the body somewhere
local function nextBar()
	local bar = TrainConfig.Next(player:GetAttribute("BarId") or "")
	return bar and bar.Price and bar or nil
end

local function barErrand()
	local bar = nextBar()
	if not (on.BuyBar and bar and num("Cash") >= bar.Price and ready("bar")) then
		return
	end
	local p = plot()
	local decor = p and p:FindFirstChild("Decor")
	local pad = decor and decor:FindFirstChild("UpgradePad")
	if not pad then
		rest("bar", 10)
		return
	end
	step("buying a bar")
	local root = body()
	local from = root and root.Position
	if not leaveMat() or not hopTo(Vector3.new(pad.Position.X, FLOOR_Y, pad.Position.Z)) then
		rest("bar", 10)
		return
	end
	local tries = 0
	while running and bar and num("Cash") >= bar.Price and tries < 5 do
		local had = player:GetAttribute("BarId")
		call(TrainRequest, 4, "BuyBar", had or "")
		if waitFor(0.6, function()
			return player:GetAttribute("BarId") ~= had
		end) then
			print(("[castnet] bought %s for $%s"):format(bar.Name, fmt(bar.Price)))
			note("bought " .. bar.Name)
			bar, tries = nextBar(), 0
		else
			tries += 1
		end
	end
	if tries >= 5 then
		rest("bar")
		warn("[castnet] the next bar was refused")
	end
	if from and not (on.Cast or on.Train) then
		hopTo(from)
	end
end

local function rebirthErrand()
	local cash, catches = rebirthGoals()
	if not (on.Rebirth and cash and catches and ready("rebirth")) then
		return
	end
	local minutes = relevelMinutes()
	if minutes > rebirthMinutes then
		return
	end
	step("rebirthing")
	leaveMat()
	rest("rebirth", 30)
	local level, before = num("Level"), num("Rebirths")
	local ok, why = call(RS.RebirthRequest, 8, "Rebirth")
	if waitFor(3, function()
		return num("Rebirths") > before
	end) then
		note("rebirth " .. num("Rebirths"))
		print(("[castnet] rebirth %d at level %d, ~%.1f min to win back"):format(num("Rebirths"), level, minutes))
	else
		warn(("[castnet] rebirth was refused: %s %s"):format(tostring(ok), tostring(why)))
	end
end

-- farm -----------------------------------------------------------------------   one thread owns the body
local mode, modeAt, modeCasts = nil, 0, 0
local function pickMode()
	if not (on.Cast and on.Train) then
		return on.Cast and "cast" or on.Train and "train" or nil
	end
	local spent = os.clock() - modeAt
	if mode == "cast" and modeCasts < MIN_CASTS or mode == "train" and spent < MIN_TRAIN then
		return mode
	end
	if not on.Smart then
		return spent < TAKE_TURNS and mode or (mode == "cast" and "train" or "cast")
	end
	local wins, why = castingWins()
	local pick = wins and "cast" or "train"
	if pick ~= mode then
		print(("[castnet] %s at power %d, zone %d: %s"):format(pick == "cast" and "casting" or "training", num("Power"), myZone(), why))
	end
	return pick
end

local function farmCycle()
	if not body() then
		step("waiting for the character")
		task.wait(0.5)
		return
	end
	barErrand()
	rebirthErrand()
	local pick = pickMode()
	if pick ~= mode then
		mode, modeAt, modeCasts = pick, os.clock(), 0
	end
	if mode == "cast" then
		if ready("cast") then
			castOnce()
			modeCasts += 1
			return
		end
	elseif mode == "train" then
		if not isTraining() and ready("train") and not startTraining() then
			rest("train", 3)
		end
		note(("training, level %d"):format(num("Level")))
	elseif weTrain then
		leaveMat()
		note("idle")
	end
	step("idle")
	task.wait(0.2)
end

-- buy ------------------------------------------------------------------------
-- May this be bought without pushing the next bar back too far?
local function spare(price, cash, income, barPrice)
	if price > cash then
		return false
	end
	return not barPrice or price <= cash * SPARE or price / math.max(income, 1) <= SAVE_FOR_BAR
end
assert(spare(10, 100, 1, nil) and not spare(101, 100, 1, nil))
assert(not spare(70, 100, 1, 200) and spare(50, 100, 1, 1e9) and spare(5, 100, 0, 1e9))

local function moneyPass()
	local bar = on.BuyBar and nextBar()
	local barPrice = bar and bar.Price or nil
	if on.Slots and num("SlotPrice") > 0 and ready("slot") and spare(num("SlotPrice"), num("Cash"), num("Income"), barPrice) then
		local price, before = num("SlotPrice"), num("SpotsBought")
		bagCall("BuySlot")
		if waitFor(1.5, function()
			return num("SpotsBought") > before
		end) then
			print(("[castnet] bought tank slot %d for $%s"):format(num("SpotsBought"), fmt(price)))
			bagPass()
		else
			rest("slot")
		end
	end
	if on.BuyNet and ready("net") then
		local current = NetConfig.Get(player:GetAttribute("EquippedNet") or NetConfig.Default)
		local best
		for _, n in NetConfig.List do
			if not n.Pass and n.Price and NetConfig.IsOpen(n) and n.Luck > (best or current).Luck and spare(n.Price, num("Cash"), num("Income"), barPrice) then
				best = n
			end
		end
		if best then
			local ok, why = call(RS.NetRequest, 5, "Buy", best.Id)
			if ok then
				print(("[castnet] bought %s for $%s"):format(best.Name, fmt(best.Price)))
				waitFor(1.5, function()
					return player:GetAttribute("EquippedNet") == best.Id
				end)
			else
				rest("net")
				warn(("[castnet] %s was refused: %s"):format(best.Name, tostring(why)))
			end
		end
	end
end

-- claims ---------------------------------------------------------------------
local function claim(key, label, remote, ...)
	if not ready(key) then
		return
	end
	rest(key)
	local ok, why = call(remote, 8, ...)
	print(("[castnet] %s: %s"):format(label, ok and "claimed" or "refused, " .. tostring(why)))
	if ok then
		note("claimed " .. label)
	end
	task.wait(1.2) -- two claims in half a second and the second answers "Wait a moment!"
end

local function claimPass()
	if not on.Claims then
		return
	end
	local hub = decoded("DailyHub")
	if hub.day == HubConfig.Day() then
		local played = (tonumber(hub.played) or 0) + math.clamp(os.time() - (tonumber(hub.at) or 0), 0, 120)
		for i, gift in HubConfig.Gifts do
			if hub.taken and hub.taken[i] ~= true and played >= gift.At * 60 + 20 then -- the server counts a little behind
				claim("gift" .. i, "playtime gift " .. i, RS.DailyHubRequest, "Gift", i)
			end
		end
		for i, quest in hub.quests or {} do
			if not quest.R and (tonumber(quest.P) or 0) >= (tonumber(quest.N) or math.huge) then
				claim("quest" .. i, "daily quest " .. i, RS.DailyHubRequest, "Quest", i)
			end
		end
		if (tonumber(hub.chests) or 0) > 0 then
			claim("chest", "quest chest", RS.DailyHubRequest, "Open")
		end
	end
	local december = decoded("DecGifts")
	local day = HubConfig.DecemberDay(december.n, december.date)
	if day then
		claim("december", "December day " .. day, RS.DailyHubRequest, "Dec", day)
	end
	if num("WheelSpins") > 0 or num("WheelFreeAt") <= workspace:GetServerTimeNow() then
		claim("wheel", "wheel spin", RS.WheelRequest, "Spin")
	end
	if player:GetAttribute("FreeAnimalClaimed") == false and num("FreeAnimalIn") <= 0 then
		claim("animal", "free animal", RS.RewardsRequest, "FreeAnimal")
	end
end

local POTIONS = { XPPotion = "XPBoostSeconds", CashPotion = "CashBoostSeconds", LuckPotion = "LuckBoostSeconds" }
local function potionPass()
	if not on.Potions then
		return
	end
	local items = decoded("Items")
	for id, boost in POTIONS do
		if (tonumber(items[id]) or 0) > 0 and num(boost) <= 0 and ready(id) then
			rest(id, 10)
			local ok, why = call(RS.ItemRequest, 6, "Use", id)
			print(("[castnet] %s: %s"):format(id, ok and "used" or "refused, " .. tostring(why)))
			task.wait(0.5)
		end
	end
end

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Cast a Net for Sea Animals", statusBar = true })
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
		end,
	})
end

local Tab = Window:AddTab("Main", "fish")
local Farm = Tab:AddLeftGroupbox("Farm", "fish")
toggle(Farm, "Cast", "Auto cast", "Perfect throws at your full distance from the dock, about one catch every 8 seconds.")
toggle(Farm, "Train", "Auto train", "Lifts on your own mat and pops the 2x bubbles. More Power reaches richer zones.")
toggle(Farm, "Smart", "Smart balance", "With both on, does whichever grows your income faster right now. Off: a minute of each.", true)
toggle(Farm, "Lucky", "Use lucky throws", "Spends 100x luck throws as they come. They pay far more in later zones.")
toggle(Farm, "World2", "Enter World 2", "Goes through the gate when a throw reaches the end of zone 20. Not tested yet.")

local Claims = Tab:AddLeftGroupbox("Extras", "gift")
toggle(Claims, "Claims", "Claim free rewards", "Playtime gifts, daily quests and chests, December calendar, free wheel spins, free animal.")
toggle(Claims, "Potions", "Use potions", "Drinks a stored XP, cash or luck potion when that boost is not running.")

local Fish = Tab:AddRightGroupbox("Fish", "waves")
toggle(Fish, "Equip", "Equip best", "Keeps your top earners in the tank.")
toggle(Fish, "Slots", "Buy tank slots", "The next slot, unless it would hold up the next bar.")
toggle(Fish, "Sell", "Sell weak fish", "Sells fish that earn less than everything in a full tank. Locked ones stay. Cannot be undone.")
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
local KINDS = { MUTATED, BIG, RARE }
keep[RARE] = true
Fish:AddDropdown("Keep", {
	Text = "Never sell",
	Values = KINDS,
	Default = { RARE },
	Multi = true,
	Callback = function(picked)
		local set = ticked(picked)
		table.clear(keep)
		for kind in set do
			keep[kind] = true
		end
	end,
})

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
toggle(Buy, "BuyBar", "Training bars", "The next bar as soon as you can pay. More XP from training and catches. Teleports to your pad.")
toggle(Buy, "BuyNet", "Nets", "The best net that does not hold up the next bar. More luck.")
toggle(Buy, "Rebirth", "Auto rebirth", "Resets Level and Power for +25% XP each. Waits until both goals are met and the levels come back in time.")
Buy:AddInput("RebirthMinutes", {
	Text = "Rebirth if regained within (min)",
	Default = tostring(rebirthMinutes),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		rebirthMinutes = tonumber(text) or rebirthMinutes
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
	pcall(Window.SetStatus, Window, {
		{ "Power", fmt(num("Power")) },
		{ "Zone", tostring(myZone()) },
		{ "Income", "$" .. fmt(num("Income")) .. "/s" },
		{ "Caught", tostring(stats.caught) },
		{ "Sold", tostring(stats.sold) },
		{ "Now", nowNote },
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("CastANet", {})

-- loops ----------------------------------------------------------------------
task.spawn(function()
	while running do
		local ok, err = pcall(farmCycle)
		if not ok then
			warn("[castnet] farm cycle threw:", err)
			task.wait(2)
		end
	end
end)

task.spawn(function()
	local nextClaims = 0
	while running do
		local passes = { money = moneyPass, potion = potionPass }
		if mode ~= "cast" then
			passes.bag = bagPass -- while casting, every catch sorts itself
		end
		if os.clock() >= nextClaims then
			nextClaims = os.clock() + CLAIM_EVERY
			passes.claim = claimPass
		end
		for name, pass in passes do
			local ok, err = pcall(pass)
			if not ok then
				warn("[castnet] " .. name .. " pass threw:", err)
			end
		end
		task.wait(BUY_EVERY)
	end
end)

-- anti-AFK: the game listens for real input events, so press a key nothing is bound to
task.spawn(function()
	local VirtualInput = game:GetService("VirtualInputManager")
	while running do
		local ok, err = pcall(function()
			VirtualInput:SendKeyEvent(true, Enum.KeyCode.F13, false, game)
			task.wait(0.1)
			VirtualInput:SendKeyEvent(false, Enum.KeyCode.F13, false, game)
		end)
		if not ok then
			warn("[castnet] anti-AFK key failed:", err)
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
		if mark ~= "idle" and os.clock() - markAt > 50 then
			warn(("[castnet] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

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
	if weTrain and isTraining() then
		task.spawn(leaveMat)
	end
	-- both are saved on the server, so put your own settings back
	if (player:GetAttribute("LuckyOn") == true) ~= luckyWas then
		task.spawn(call, RS.SeaSettings, 4, "LuckyOn", luckyWas)
	end
	if reelWas == false and player:GetAttribute("AutoReelOn") == true then
		task.spawn(call, RS.SeaSettings, 4, "AutoReel", false)
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().castNetStop = nil
end)

getgenv().castNetStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().castNetStop = nil
end
