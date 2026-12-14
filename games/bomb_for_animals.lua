--[[ Bomb for Animals -- perfect throws, training, upgrades and claims on their own (71238998467828)

     SMART    : trains while the next level is quick to get, throws the rest of the time
     THROW    : perfect throws with the cutscene hidden, ~3.4s each (a plain loop is ~5.4s)
     TRAIN    : pull-ups at your own bar at the server's top rate, popping the 2x bubbles
     SAVE     : holds your 100x luck throws until the next biome is far away
     BUY      : bar, plot level and best affordable bomb, cheapest first. Cash only.
     ANIMALS  : equip best, sell weak, merge three of a kind, eggs, Pet All
     CLAIMS   : gifts, quests, spin, daily, the daily stash; codes are a button
     EXTRAS   : rebirth + perks, minigame stations, phone game cash

     Teleports between the throw strip and your bar, and to the stash, stations and merge machine when
     those are on. Everything else is a remote that works from anywhere.

     How it works (probed through zbridge, 2026-12-15, v893). One remote, Lab.Act:FireServer(cmd, ...):
       "Meter", 0.8s, "Throw", claim, Vector2(x, dist)   on the strip only. The server clocks the meter and
                       clamps the claim to it; dist = -2 - z. No Vector2 = unaimed: full meter reach (x1.15 power)
                       but a 2.9s flight instead of 1.6s
       "Resolve", "again"   skips the reveal. The next Meter may start before the animal is delivered
       a building (workspace.TargetRange, attribute Down = false) hit by an aimed throw gives 2x luck.
                       The client parks buildings away from the camera in nil; they still update there
       "Train" starts at your own bar only; "Rep" then counts from anywhere; "TrainBoost", id pops a bubble
       "PhoneOpen" while training, "PhoneGameStart", "PhoneScore": pays minutes of income, 15 a day. The
                       game's own phone script closes it again at once, so its listener is muted meanwhile.
                       The 2x training it can also give is switched off by the game at the moment (boost 0)
       station prompt (hold 0) -> Fx MiniStart, "MiniTap", "MiniDone", id, score. Every 2h a station
     PROBED AND DEAD: throwing while training and training while a throw is open (both refused), throwing
       from the plot, aiming past your reach, bombs of a biome you have not reached.
     "Merge", name, size, id   on the MergePad only, needs ~0.4s there. Eggs are refused while training, 6 at most
     "Rebirth", times   refused while a meter runs ("Finish your throw first!"). Resets cash, power, level, cash
                       bombs and plot; keeps animals, index, bar and perks
     NOT PROVEN YET: the codes button, the daily reward, quest chest and calendar door.
     NOT WIRED: Robux bombs, launchers, passes, rebirth skips, rerolls, ads; trades and clans; ascension.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().bombAnimalsStop() ]]

-- config ---------------------------------------------------------------------
local METER_WAIT = 0.8 -- seconds from Meter to Throw; 0.77-0.93 is the perfect zone (Period 0.85)
local METER_STALE = 1.05 -- a meter older than this has swung back: start it again
local DELIVER = 1.65 -- first guess: seconds from launch to backpack on top of the flight; each throw corrects it (big bombs take ~2)
local LEVEL_SECS = 60 -- Smart trains while the next level takes less than this; one level is +22% power a throw
local TRAIN_CHUNK = 60 -- seconds of training before throwing gets its turn, and the same for throwing
local REP_GAP = 0.1 -- seconds between Rep calls; the server counts ~2/s however fast you fire
local REPS_PER_S = 1.9 -- that cap, to estimate a level
local SAVE_SECS = 1800 -- luck throws are spent once the next biome is further than this
local HOP = 75 -- longest single teleport; longer trips are cut into hops of this
local HOP_SETTLE = 0.15 -- after a hop, for the server to see it; raise if throws are refused after a trip
local GLIDE = 30 -- studs per second when a hop is undone (the way up to the stash)
local BUY_EVERY = 2 -- seconds between shop / plot passes
local SELL_AT = 30 -- sell weak animals once the backpack holds this many (the cap is 60); leaves sets time to form
local EGG_MAX = 6 -- eggs growing at once (the game: "Your plot has 6 eggs growing!")
local REFUSED_WAIT = 60 -- leave a refused purchase or claim alone for this long
local UNLOCK_SHARE = 0.5 -- unlock a station once it costs less than this share of your cash
local PHONE_SCORE, PHONE_SECS = 150, 42 -- top payout tier (150) at a human pace; the board's top scores are ~300
local STRIP = CFrame.new(-10, 39.1, 3) -- the throw strip (X -56..56, Z -2..8)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local RS = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().bombAnimalsStop then
	getgenv().bombAnimalsStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local Lab = RS:WaitForChild("Lab", 10)
local Act = Lab and Lab:WaitForChild("Act", 10)
if not Act then
	warn("[bomb] this is not Bomb for Animals, or it has not loaded: no Lab.Act")
	return
end
local C = require(Lab.Config)
local fmt = C.fmt

local running = true
local on = {} -- every toggle's state, by its Idx
local keep = {} -- rarities Sell weak never touches
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end

local function attr(name, default)
	local v = player:GetAttribute(name)
	if v == nil then
		return default
	end
	return v
end
local function num(name)
	return tonumber(attr(name, 0)) or 0
end
local function json(name)
	local ok, t = pcall(HttpService.JSONDecode, HttpService, attr(name, "[]"))
	return ok and type(t) == "table" and t or {}
end
local function serverNow()
	return workspace:GetServerTimeNow()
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

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

local function glideTo(target)
	local t0 = os.clock()
	while running and os.clock() - t0 < 20 do
		local root = rootPart()
		local dt = RunService.Heartbeat:Wait()
		if not root then
			return false
		end
		local d = target - root.Position
		if d.Magnitude < 2 then
			return true
		end
		root.CFrame = CFrame.new(root.Position + d.Unit * math.min(d.Magnitude, GLIDE * dt))
		root.AssemblyLinearVelocity = Vector3.zero
	end
	return false
end

local function hopTo(cf)
	for _ = 1, 12 do
		local root = rootPart()
		if not root or not running then
			return false
		end
		local d = cf.Position - root.Position
		local last = d.Magnitude <= HOP
		local aim = last and cf or CFrame.new(root.Position + d.Unit * HOP)
		root.CFrame = aim
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(HOP_SETTLE)
		if not root.Parent or (root.Position - aim.Position).Magnitude > 12 then
			return glideTo(cf.Position) -- a wall or the server undid the hop
		end
		if last then
			return true
		end
	end
	return false
end

-- The game's own listeners for an event, switched off while we drive it ourselves.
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

-- Standing on the strip opens the game's own aim view, whose marker waits at 60% of your range for the
-- mouse. Our throws carry their own aim, so it only misleads: keep it shut while we throw.
local aimModule, aimUpdate = nil, nil
local function hideAimView(state)
	if state and not aimUpdate then
		pcall(function()
			aimModule = require(Lab.TargetAim)
			local original = aimModule.update
			aimModule.update = function(dt)
				return original(dt, false)
			end
			aimUpdate = original
		end)
	elseif not state and aimUpdate then
		aimModule.update = aimUpdate
		aimUpdate = nil
	end
end

-- events ---------------------------------------------------------------------
local conns = {}
local stats = { throws = 0, perfect = 0, houses = 0 }
local launched, delivered = nil, 0
local repXp, reps = nil, 0
local miniStarted, miniReward

table.insert(conns, Lab.Launched.OnClientEvent:Connect(function(p)
	if type(p) == "table" and tonumber(p.uid) == player.UserId then
		launched = p
	end
end))
table.insert(conns, Lab.Notice.OnClientEvent:Connect(function(text, color)
	text = tostring(text)
	if text:find("backpack", 1, true) then
		delivered += 1
	end
	if color == "red" or color == "orange" then
		note(text)
		print("[bomb] game says: " .. text)
	end
end))
table.insert(conns, Lab.Fx.OnClientEvent:Connect(function(name, d)
	if name == "Rep" then
		reps += 1
		repXp = type(d) == "table" and tonumber(d.xp) or repXp
	elseif name == "TrainBubble" and type(d) == "table" then
		if mark == "training" then
			Act:FireServer("TrainBoost", d.id)
		end
	elseif name == "MiniStart" and type(d) == "table" then
		miniStarted = d.id
	elseif name == "MiniReward" and type(d) == "table" then
		miniReward = d
	end
end))

-- train ----------------------------------------------------------------------
local function isTraining()
	return player.Character ~= nil and player.Character:GetAttribute("PullUp") == true
end

local function stopTraining()
	if isTraining() then
		Act:FireServer("TrainStop")
		waitFor(1.5, function()
			return not isTraining()
		end)
	end
end

local function levelSecs()
	local xp = repXp or C.Bars[math.clamp(num("Bar"), 1, #C.Bars)].xp
	return (C.xpFor(num("Level")) - num("XP")) / (xp * REPS_PER_S)
end

local function phoneDue()
	return on.Phone and num("PhoneMinsLeft") > 0 and ready("phone")
end

local function train(seconds, keepGoing)
	step("to the bar")
	local plot = workspace:FindFirstChild("Plots") and workspace.Plots:FindFirstChild("Plot" .. tostring(attr("Plot", "")))
	local bar = plot and plot:FindFirstChild("PullUpBar") and plot.PullUpBar:FindFirstChild("Bar")
	if not bar then
		note("your pull-up bar was not found")
		task.wait(2)
		return
	end
	if not isTraining() then
		hopTo(CFrame.new(bar.Position.X, STRIP.Y, bar.Position.Z))
		Act:FireServer("Train")
		if not waitFor(2, isTraining) then
			note("the bar refused, trying again")
			task.wait(1)
			return
		end
	end

	local phone = phoneDue()
	local phoneAt
	if phone then
		mute(Lab.PhoneEvent, true, "Phone")
		Act:FireServer("PhoneOpen")
		if waitFor(2, function()
			return attr("PhoneOpen") == true
		end) then
			Act:FireServer("PhoneGameStart", "Slice")
			phoneAt = os.clock()
		else
			rest("phone")
		end
	end

	local t0, r0, l0 = os.clock(), reps, num("Level")
	while running and isTraining() and (phoneAt or (keepGoing() and os.clock() - t0 < seconds)) do
		step("training")
		Act:FireServer("Rep")
		if phoneAt and os.clock() - phoneAt > PHONE_SECS then
			phoneAt = nil
			local left = num("PhoneMinsLeft")
			Act:FireServer("PhoneScore", "Slice", PHONE_SCORE + math.random(0, 12))
			local paid = waitFor(2, function()
				return num("PhoneMinsLeft") < left
			end)
			if not paid then
				rest("phone", 600)
			end
			note(paid and "phone game paid out" or "the phone score was refused")
			print(("[bomb] phone game: %s, %d min left today"):format(paid and "paid" or "refused", num("PhoneMinsLeft")))
		end
		pending.now = phoneAt and "training, phone game running" or ("training: level %d"):format(num("Level"))
		task.wait(REP_GAP)
	end
	if phone then
		Act:FireServer("PhoneClose")
		mute(Lab.PhoneEvent, false)
	end
	local took = os.clock() - t0
	print(("[bomb] trained %.0fs, %.2f reps/s, level %d -> %d, power %s"):format(took, (reps - r0) / took, l0, num("Level"), fmt(num("Power"))))
end

-- throw ----------------------------------------------------------------------
local function zoneOf(dist)
	return math.clamp(math.floor(C.zoneProgress(dist)) + 1, 1, #C.Zones)
end
assert(zoneOf(0) == 1 and zoneOf(-C.Zones[2].z + 1) == 2)

-- The client parks every building away from the camera in nil, where its attributes still update. So the
-- models are collected once, from both places, and kept.
local houses = {}
local function findHouses()
	if #houses > 0 and ready("houses") then
		table.clear(houses)
	end
	if #houses == 0 then
		rest("houses", 120)
		local seen = {}
		local function add(m)
			if m:IsA("Model") and not seen[m] and m:GetAttribute("Biome") and m:GetAttribute("Down") ~= nil then
				seen[m] = true
				local p = m:GetPivot()
				table.insert(houses, { model = m, x = p.X, dist = -2 - p.Z })
			end
		end
		local range = workspace:FindFirstChild("TargetRange")
		for _, m in range and range:GetChildren() or {} do
			add(m)
		end
		pcall(function()
			for _, m in getnilinstances() do
				add(m)
			end
		end)
	end
	return houses
end

-- Where to throw: at the farthest standing building of your best biome (2x luck), else at full aimed reach
-- (short flight). nil = unaimed, when only its extra power gets you into the next biome: a biome beats 2x luck.
local function pickAim()
	local power, launcher = num("Power"), attr("Launcher", "")
	local reach = C.targetReach(power, launcher)
	local zone = zoneOf(reach)
	if zoneOf(C.throwDistance(C.throwPower(power * C.launcherRange(launcher), 100) * 1.15)) > zone then
		return nil, nil
	end
	local best
	for _, h in on.Aim and findHouses() or {} do
		if
			h.dist <= reach
			and (not best or h.dist > best.dist)
			and h.model:GetAttribute("Biome") == zone
			and h.model:GetAttribute("Down") == false
		then
			best = h
		end
	end
	if best then
		return Vector2.new(best.x, best.dist), best.model
	end
	return Vector2.new(0, reach), nil
end

local function rebirthDue()
	return on.Rebirth and ready("rebirth") and C.rebirthReady(C.rbGate(num("Rebirths"), attr("RbVar")), num("Power"), num("Bar"))
end

local meterAt -- when the running meter was started; a running meter makes the server refuse a rebirth
local misses = 0
local deliver = DELIVER

local function throwOnce()
	step("throw")
	stopTraining()
	local root = rootPart()
	if not root then
		task.wait(0.5)
		return
	end
	local p = root.Position
	if math.abs(p.X) > 54 or p.Z < -2 or p.Z > 8 then
		hopTo(STRIP)
		meterAt = nil
	end
	if not meterAt or os.clock() - meterAt > METER_STALE then
		Act:FireServer("Meter")
		meterAt = os.clock()
	end
	task.wait(math.max(0, meterAt + METER_WAIT - os.clock()))
	meterAt = nil

	local aim, house = pickAim()
	launched = nil
	local before = delivered
	if aim then
		Act:FireServer("Throw", 1, aim)
	else
		Act:FireServer("Throw", 1)
	end
	if not waitFor(0.8, function()
		return launched ~= nil
	end) then
		misses += 1
		if misses >= 3 then
			misses = 0
			note(#json("Backpack") >= C.BackpackMax and "backpack full: turn on Sell weak" or "throws are refused, stepping back on the strip")
			hopTo(STRIP)
			task.wait(1)
		end
		return
	end
	misses = 0
	local s, at = launched, os.clock()
	Act:FireServer("Resolve", "again")
	stats.throws += 1
	stats.perfect += s.perfect and 1 or 0
	stats.houses += house and 1 or 0

	local flight = tonumber(s.flight) or 1.6
	local lands = at + flight + deliver
	while running and delivered == before and os.clock() < lands + 1.5 do
		if not meterAt and os.clock() >= lands - METER_WAIT and not rebirthDue() then
			Act:FireServer("Meter")
			meterAt = os.clock()
		end
		task.wait()
	end
	if delivered > before then
		deliver = math.clamp(os.clock() - at - flight, 1, 4)
	end
	local got = ("%s%s%s"):format((s.mut or "") ~= "" and s.mut .. " " or "", (s.size or "") ~= "" and s.size .. " " or "", tostring(s.animal))
	note("caught " .. got)
	print(("[bomb] throw %d %s dist %.0f flight %.1f perfect=%s house=%s power +%s $%s/s cycle %.2f%s"):format(
		stats.throws, got, tonumber(s.dist) or 0, tonumber(s.flight) or 0, tostring(s.perfect), tostring(house ~= nil),
		fmt(tonumber(s.gain) or 0), fmt(tonumber(s.cash) or 0), os.clock() - at + 0.02, delivered == before and " (no delivery seen)" or ""))
end

-- luck throws ----------------------------------------------------------------
local boostBefore -- what the pause switch was before we touched it
local samples = {} -- { time, power }, one a pass, to measure how fast power grows
local function nextBiomeSecs()
	local zone = C.powerZone(num("Power"))
	if not C.Zones[zone + 1] then
		return math.huge
	end
	local first, last = samples[1], samples[#samples]
	if not first or last.t - first.t < 60 or last.p <= first.p then
		return 0 -- not measured yet: keep holding
	end
	return (C.powerForBiome(zone + 1) - last.p) / ((last.p - first.p) / (last.t - first.t))
end

local luckText = "-"
local function setPause(want)
	if attr("BoostOff", false) ~= want and ready("boost") then
		if boostBefore == nil then
			boostBefore = attr("BoostOff", false)
		end
		rest("boost", 3)
		Act:FireServer("BoostToggle")
	end
end
local function luckPass()
	local power = num("Power")
	if samples[1] and power < samples[#samples].p then
		table.clear(samples) -- a rebirth
	end
	table.insert(samples, { t = os.clock(), p = power })
	if #samples > 150 then
		table.remove(samples, 1)
	end
	if on.Save then
		local secs = nextBiomeSecs()
		local hold = secs < SAVE_SECS
		luckText = ("Luck throws: %s. Next biome %s."):format(
			hold and "holding" or "spending",
			secs == 0 and "not measured yet" or secs == math.huge and "is the last" or ("in about %d min"):format(math.ceil(secs / 60))
		)
		setPause(hold)
	elseif boostBefore ~= nil then
		setPause(boostBefore)
		if attr("BoostOff", false) == boostBefore then
			boostBefore = nil
		end
		luckText = "-"
	end
end

-- trips ----------------------------------------------------------------------
local function prompt(p, confirm)
	for _ = 1, 4 do
		pcall(fireproximityprompt, p)
		if waitFor(1.5, confirm) then
			return true
		end
	end
	return false
end

local function stashTrip()
	step("stash")
	local map = workspace:FindFirstChild("Map")
	local stash = map and map:FindFirstChild("SecretStash")
	local anchor = stash and stash:FindFirstChild("PromptAnchor")
	local p = anchor and anchor:FindFirstChildWhichIsA("ProximityPrompt", true)
	rest("stash", 600)
	if not p then
		return
	end
	note("to the daily stash")
	local before = num("Boost")
	hopTo(CFrame.new(anchor.Position + Vector3.new(0, 0, -3)))
	local got = prompt(p, function()
		return num("Boost") > before
	end)
	print("[bomb] daily stash:", got and "+3 luck throws" or "nothing came")
	note(got and "stash: 3 luck throws" or "the stash gave nothing")
	hopTo(STRIP)
end

-- score, seconds between taps. Under each maximum on purpose.
local MINI = { Dumbbell = { 140, 0.1 }, PunchBag = { 36, 0.4 }, BombToss = { 78, 0.65 } }
local function miniDue()
	for _, st in C.Stations do
		if MINI[st.id] and ready("mini" .. st.id) then
			if attr("MiniOwned_" .. st.id) == true then
				if num("MiniAt_" .. st.id) <= os.time() then
					return st
				end
			elseif st.price <= num("Cash") * UNLOCK_SHARE then
				return st
			end
		end
	end
	return nil
end

local function miniTrip(st)
	step("minigame")
	rest("mini" .. st.id, 300)
	local map = workspace:FindFirstChild("Map")
	local stations = map and map:FindFirstChild("LobbyStations")
	local model = stations and stations:FindFirstChild("Station_" .. st.id)
	local p = model and model:FindFirstChildWhichIsA("ProximityPrompt", true)
	if not p then
		return
	end
	note("to " .. st.game)
	local spot = model:GetPivot().Position
	hopTo(CFrame.new(spot.X + 5.5, STRIP.Y, spot.Z))
	mute(Lab.Fx, true, "LabClient") -- it would take the camera and play its own round
	miniStarted, miniReward = nil, nil
	if attr("MiniOwned_" .. st.id) ~= true then
		local bought = prompt(p, function()
			return attr("MiniOwned_" .. st.id) == true
		end)
		print(("[bomb] unlock %s: %s"):format(st.game, tostring(bought)))
	end
	local started = miniStarted == st.id or prompt(p, function()
		return miniStarted == st.id
	end)
	if started then
		note("playing " .. st.game)
		task.wait(4) -- the title card and the countdown
		local t0, play = os.clock(), MINI[st.id]
		local taps = 0
		while running and os.clock() - t0 < st.secs do
			step("minigame")
			if taps < play[1] then
				taps += 1
				Act:FireServer("MiniTap", st.id)
			end
			task.wait(play[2])
		end
		Act:FireServer("MiniDone", st.id, play[1])
		waitFor(3, function()
			return miniReward ~= nil
		end)
	else
		Act:FireServer("MiniQuit")
	end
	mute(Lab.Fx, false)
	local text = miniReward and tostring(miniReward.text) or "no reward"
	note(st.game .. ": " .. text)
	print(("[bomb] %s: %s"):format(st.game, text))
	hopTo(STRIP)
end

-- What your weakest pen animal earns; 0 while a slot is free, since anything improves that.
local function penFloor(pen)
	local floor = math.huge
	for _, r in pen do
		floor = math.min(floor, tonumber(r.cash) or 0)
	end
	return #pen < num("Slots") and 0 or floor
end

local function sizeMult(id)
	for _, s in C.Sizes do
		if s.id == (id or "") then
			return s.mult
		end
	end
	return 1
end

-- The first animal you hold three identical unlocked copies of whose merge would earn a pen slot.
-- A merge trip costs a whole throw, so a set that stays weak is left for Sell weak.
local function mergeSet(bag, pen)
	local floor = penFloor(pen)
	for _, r in bag do
		local nextSize = not r.locked and C.mergeNext(r.size)
		if nextSize and (tonumber(r.cash) or 0) * nextSize.mult / sizeMult(r.size) > floor then
			local pick, hasLocked = C.mergePick(bag, pen, r, C.Merge.Need)
			if #pick >= C.Merge.Need and not hasLocked then
				return r
			end
		end
	end
	return nil
end

local function mergeTrip(r)
	step("merge")
	rest("merge", 5)
	note("merging " .. tostring(r.name))
	local map = workspace:FindFirstChild("Map")
	local machine = map and map:FindFirstChild("MergeMachine")
	local pad = machine and machine:FindFirstChild("MergePad")
	if not pad then
		rest("merge", 300)
		return
	end
	hopTo(CFrame.new(pad.Position.X, STRIP.Y, pad.Position.Z))
	task.wait(0.3) -- the server still saw the strip 0.15s after the hop ("Walk to the Merge Machine first!")
	-- Count the set itself: a catch arriving meanwhile also changes the backpack.
	local function count()
		return #C.mergePick(json("Backpack"), json("Pen"), r, 99)
	end
	local before = count()
	Act:FireServer("Merge", r.name, r.size or "", r.id)
	local done = waitFor(3, function()
		return count() < before
	end)
	if not done then
		rest("merge", 300)
	end
	print(("[bomb] merge 3x %s %s %s: %s"):format(tostring(r.mut), tostring(r.size), tostring(r.name), done and "done" or "refused"))
	task.wait(C.Merge.Cooldown or 2)
end

-- farm -----------------------------------------------------------------------
local turn, turnAt = "train", 0 -- Smart alternates: a chunk of training, then a chunk of throwing
local function wantTrain()
	local both = on.Smart or (on.Throw and on.Train)
	if not both then
		return on.Train == true
	end
	if levelSecs() > LEVEL_SECS then
		return false
	end
	if os.clock() - turnAt > TRAIN_CHUNK then
		turn, turnAt = turn == "train" and "throw" or "train", os.clock()
	end
	return turn == "train"
end

local function rebirth()
	step("rebirth")
	rest("rebirth", 20)
	stopTraining()
	local times = num("Rebirths")
	Act:FireServer("Rebirth", times)
	local done = waitFor(4, function()
		return num("Rebirths") > times
	end)
	note(done and "rebirth " .. times + 1 or "rebirth refused")
	print(("[bomb] rebirth %d: %s, tokens %d"):format(times + 1, done and "done" or "refused", num("RebirthTokens")))
	task.wait(1)
end

local function farmCycle()
	local farming = on.Smart or on.Throw or on.Train
	if not rootPart() then
		step("idle")
		note("waiting for your character")
		task.wait(1)
		return
	end
	mute(Lab.Launched, farming and true or false, "LabClient")
	hideAimView(farming and true or false)
	if rebirthDue() then
		if meterAt and farming then
			return throwOnce() -- use up the running meter first
		end
		return rebirth()
	end
	if on.Stash and ready("stash") and num("StashDay") ~= math.floor(serverNow() / 86400) then
		stopTraining()
		return stashTrip()
	end
	local station = on.Mini and miniDue()
	if station then
		stopTraining()
		return miniTrip(station)
	end
	if on.Merge and ready("merge") then
		local set = mergeSet(json("Backpack"), json("Pen"))
		if set then
			stopTraining()
			return mergeTrip(set)
		end
	end
	if phoneDue() then
		return train(0, function() -- the phone game keeps it going until its score is in
			return false
		end)
	end
	if not farming then
		step("idle")
		stopTraining()
		task.wait(0.5)
		return
	end
	if wantTrain() then
		return train(TRAIN_CHUNK, function()
			return wantTrain() and not rebirthDue()
		end)
	end
	return throwOnce()
end

task.spawn(function()
	while running do
		local ok, err = pcall(farmCycle)
		if not ok then
			warn("[bomb] farm cycle threw:", err)
			task.wait(2)
		end
	end
end)

-- shop -----------------------------------------------------------------------
local function buy(key, label, price, changed, ...)
	if not ready(key) then
		return false
	end
	local args = table.pack(...)
	Act:FireServer(table.unpack(args, 1, args.n))
	if waitFor(2, changed) then
		note("bought " .. label)
		print(("[bomb] bought %s for $%s"):format(label, fmt(price)))
		return true
	end
	rest(key)
	warn(("[bomb] %s was refused"):format(label))
	return false
end

local function nextBomb(cash)
	local owned, current = json("Bombs"), C.Bombs[attr("Equipped", "")]
	local luck = current and current.Luck or 0
	local best, cheapest
	for id, b in C.Bombs do
		if not b.Robux and not owned[id] and b.Price and (b.Luck or 0) > luck and not C.bombLock(b, num("Power"), num("Ascensions")) then
			local row = { id = id, price = b.Price, name = b.Name or id, luck = b.Luck }
			if b.Price <= cash and (not best or row.luck > best.luck) then
				best = row
			end
			if not cheapest or row.price < cheapest.price then
				cheapest = row
			end
		end
	end
	return best or cheapest
end

local function shopPass()
	local cash = num("Cash")
	local rows = {}
	if on.BuyBar then
		local i = num("Bar") + 1
		local bar = C.Bars[i]
		if bar and C.barOpen(bar, num("Rebirths"), attr("RbVar"), num("Ascensions")) then
			table.insert(rows, { "bar" .. i, bar.name, bar.price, function()
				return num("Bar") >= i
			end, "BuyBar", i })
		end
	end
	if on.BuyPlot then
		local level = num("PlotLevel")
		if level < C.Plot.MaxLevel then
			table.insert(rows, { "plot" .. level, "plot level " .. level + 1, C.plotPrice(level), function()
				return num("PlotLevel") > level
			end, "UpgradePlot" })
		end
	end
	if on.BuyBomb then
		local b = nextBomb(cash)
		if b then
			table.insert(rows, { "bomb" .. b.id, b.name, b.price, function()
				return json("Bombs")[b.id] == true
			end, "BuyBomb", b.id })
		end
	end
	table.sort(rows, function(a, b)
		return a[3] < b[3]
	end)
	for _, row in rows do
		if row[3] <= cash and buy(table.unpack(row)) then
			return
		end
	end
end

-- animals --------------------------------------------------------------------
local function plotPass()
	local bag, pen, eggs = json("Backpack"), json("Pen"), json("PlotEggs")
	for _, e in eggs do
		if on.Eggs and (tonumber(e.t1) or math.huge) <= serverNow() and ready("hatch" .. tostring(e.id)) then
			rest("hatch" .. tostring(e.id), 10)
			Lab.EggEvent:FireServer("Hatch", e.id)
			print("[bomb] hatching an egg")
			task.wait(0.5)
		end
	end
	if on.Eggs and #eggs < EGG_MAX and ready("egg") and not isTraining() then -- silently refused while training
		local egg = json("Eggs")[1]
		if egg then
			Lab.EggEvent:FireServer("Auto", egg.id)
			local placed = waitFor(2, function()
				return #json("PlotEggs") > #eggs
			end)
			print(("[bomb] %s egg: %s"):format(tostring(egg.k), placed and "placed" or "not placed"))
			rest("egg", placed and 2 or REFUSED_WAIT)
		end
	end
	if on.PetAll and num("PetAllNext") <= serverNow() and ready("pet") then
		rest("pet", 10)
		Act:FireServer("PetAll")
	end

	local floor, full = penFloor(pen), #pen >= num("Slots")
	local weak, better, pairsOf = {}, false, {}
	local function same(r)
		return ("%s|%s|%s"):format(r.name, r.size or "", r.mut or "")
	end
	for _, r in bag do
		pairsOf[same(r)] = (pairsOf[same(r)] or 0) + 1
	end
	for _, r in bag do
		if (tonumber(r.cash) or 0) > floor or not full then
			better = true
		elseif not (r.locked or r.grp or r.guard or r.egg or r.gift or r.robux) then
			local rarity, nextSize = C.Rarities[r.tier], C.mergeNext(r.size)
			local setForming = on.Merge
				and pairsOf[same(r)] > 1
				and nextSize
				and r.cash * nextSize.mult / sizeMult(r.size) > floor
				and #bag < C.BackpackMax - 5
			if rarity and not keep[rarity.id] and not setForming then
				table.insert(weak, r.id)
			end
		end
	end
	if on.Equip and better and ready("equip") then
		rest("equip", 10)
		local before = num("Income")
		Act:FireServer("EquipBest")
		task.wait(1)
		print(("[bomb] equip best: $%s/s -> $%s/s"):format(fmt(before), fmt(num("Income"))))
		return -- what counts as weak has just changed
	end
	if on.Sell and full and #bag >= SELL_AT and #weak > 0 and ready("sell") then
		Act:FireServer("SellMany", weak)
		local sold = waitFor(2, function() -- by id: a catch landing meanwhile keeps the count up
			for _, r in json("Backpack") do
				if r.id == weak[1] then
					return false
				end
			end
			return true
		end)
		if not sold then
			rest("sell")
		end
		note(sold and ("sold %d weak animals"):format(#weak) or "selling was refused")
		print(("[bomb] sold %d weak animals: %s, %d left"):format(#weak, tostring(sold), #json("Backpack")))
	end
end

-- claims ---------------------------------------------------------------------
local function claimPass()
	local now = serverNow()
	local played = now - num("GiftT0")
	for i, g in C.FreeGifts.Gifts do
		if not bit32.btest(num("GiftMask"), bit32.lshift(1, i - 1)) and played >= g.at and ready("gift" .. i) then
			rest("gift" .. i)
			Lab.GiftEvent:FireServer("Claim", i)
			print("[bomb] claimed playtime gift", i)
			task.wait(0.6)
		end
	end
	local quests = json("Quests")
	local open = 0
	for i, q in quests.list or {} do
		if not q.c then
			open += 1
			if (tonumber(q.p) or 0) >= (tonumber(q.n) or math.huge) and ready("quest" .. i) then
				rest("quest" .. i)
				Lab.QuestEvent:FireServer("Claim", i)
				print("[bomb] claimed quest", i, tostring(q.t))
				task.wait(0.6)
			end
		end
	end
	if quests.list and #quests.list > 0 and open == 0 and quests.chest == false and ready("chest") then
		rest("chest", 600)
		Lab.QuestEvent:FireServer("Chest")
		print("[bomb] claimed the quest chest")
	end
	if num("SpinNext") <= now and ready("spin") then
		rest("spin")
		Lab.DailyEvent:FireServer("Spin")
		print("[bomb] free spin")
	end
	if num("DailyLastDay") < math.floor((now + num("DailyTz") * 60) / 86400) and ready("daily") then
		rest("daily")
		Lab.DailyEvent:FireServer("Claim")
		print("[bomb] daily reward")
	end
	if attr("XmasReady") == true and ready("xmas") then
		rest("xmas")
		Lab.XmasAct:FireServer("Claim")
		print("[bomb] calendar door")
	end
end

local function perkPass()
	local tokens, levels = num("RebirthTokens"), json("RebirthPerks")
	local best, bestCost
	for _, perk in C.Rebirth.Perks do
		local level = C.perkLevel(levels, perk.id)
		if level < C.perkMax(perk) then
			local cost = C.perkCost(perk, level + 1)
			if cost <= tokens and (not best or cost < bestCost) then
				best, bestCost = { perk.id, level }, cost
			end
		end
	end
	if best and ready("perk") then
		rest("perk", 5)
		Act:FireServer("RebirthPerk", best[1], best[2])
		print(("[bomb] perk %s to level %d for %d tokens"):format(best[1], best[2] + 1, bestCost))
	end
end

local redeeming = false
local function redeemCodes()
	if redeeming then
		return
	end
	redeeming = true
	local today, good = os.date("!%Y-%m-%d"), 0
	for code, info in C.Codes do
		if not running then
			break
		end
		if not info.expires or info.expires >= today then
			local reply
			task.spawn(function() -- a call the server never answers must not park the button
				reply = table.pack(pcall(Lab.RedeemCode.InvokeServer, Lab.RedeemCode, code))
			end)
			waitFor(5, function()
				return reply ~= nil
			end)
			local ok = reply and reply[1] and reply[2]
			good += ok == true and 1 or 0
			print(("[bomb] code %s: %s %s"):format(code, tostring(ok), tostring(reply and reply[3])))
			task.wait(1.2)
		end
	end
	note(("codes: %d redeemed"):format(good))
	redeeming = false
end

task.spawn(function()
	local beat = 0
	while running do
		for _, pass in { shopPass, plotPass, luckPass } do
			local ok, err = pcall(pass)
			if not ok then
				warn("[bomb] pass threw:", err)
			end
		end
		if beat % 5 == 0 then
			local ok, err = pcall(function()
				if on.Claims then
					claimPass()
				end
				if on.Perks then
					perkPass()
				end
			end)
			if not ok then
				warn("[bomb] claim pass threw:", err)
			end
		end
		beat += 1
		task.wait(BUY_EVERY)
	end
end)

-- watchdog: a parked farm thread cannot report itself
task.spawn(function()
	while running do
		task.wait(5)
		if mark ~= "idle" and os.clock() - markAt > 25 then
			warn(("[bomb] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Bomb for Animals", statusBar = true })
if not Window then
	running = false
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

local Tab = Window:AddTab("Main", "bomb")
local Farm = Tab:AddLeftGroupbox("Farm", "bomb")
toggle(Farm, "Smart", "Smart balance", "Trains while the next level takes under a minute, throws the rest of the time. Overrides the two below.")
toggle(Farm, "Throw", "Auto throw", "Only perfect throws, about 3.4s each, with the cutscene hidden.")
toggle(Farm, "Train", "Auto train", "Only pull-ups at your own bar, popping the 2x bubbles.")
toggle(Farm, "Aim", "Aim at buildings", "Hits the farthest standing building of your best biome for 2x luck. On by default.", true)
toggle(Farm, "Save", "Save luck throws", "Pauses your 100x luck throws until the next biome is more than 30 minutes away, then spends them.")
local luckLine = Farm:AddLabel("-", true)

local Claims = Tab:AddLeftGroupbox("Claims", "gift")
toggle(Claims, "Claims", "Gifts, quests, spin, daily", "Playtime gifts, finished quests and their chest, the free 4-hour spin, the daily reward and the calendar door.")
toggle(Claims, "Stash", "Daily stash", "3 free luck throws a day. Teleports there and back.")
Claims:AddButton({
	Text = "Redeem all codes",
	Tooltip = "Cash from codes grows with your income, so press this later rather than sooner.",
	Func = function()
		task.spawn(redeemCodes)
	end,
})

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
toggle(Buy, "BuyBomb", "Bombs", "The best bomb you can pay for; cheaper ones are skipped.")
toggle(Buy, "BuyBar", "Pull-up bars", "The next bar as soon as you can pay.")
toggle(Buy, "BuyPlot", "Plot levels", "+5% income a level and a pen slot every second one.")

local Animals = Tab:AddRightGroupbox("Animals", "paw-print")
toggle(Animals, "Equip", "Equip best", "Puts your best earners in the pen whenever the backpack has a better one.")
toggle(
	Animals,
	"Sell",
	"Sell weak animals",
	"Once the backpack holds " .. SELL_AT .. ", sells the ones that earn less than your weakest pen animal. Never locked ones or the rarities below. Cannot be undone."
)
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
local rarities, keepDefault = {}, {}
for i, r in C.Rarities do
	rarities[i] = r.id
	if i >= 8 then -- Cosmic and up
		keep[r.id] = true
		table.insert(keepDefault, r.id)
	end
end
Animals:AddDropdown("Keep", {
	Text = "Never sell",
	Values = rarities,
	Default = keepDefault,
	Multi = true,
	Callback = function(picked)
		local set = ticked(picked)
		table.clear(keep)
		for id in set do
			keep[id] = true
		end
	end,
})
toggle(Animals, "Merge", "Merge three of a kind", "Three identical unlocked animals become one, three sizes bigger, when the result beats your weakest pen animal. Teleports to the merge machine.")
toggle(Animals, "Eggs", "Place and hatch eggs", "Puts your eggs on the plot and opens them when they are done.")
toggle(Animals, "PetAll", "Pet All", "1.5x income for 3 minutes, whenever it is ready.")

local Extras = Tab:AddRightGroupbox("Extras", "sparkles")
toggle(Extras, "Rebirth", "Auto rebirth", "Rebirths as soon as you can. Resets cash, power, cash bombs and plot; keeps animals, index, bar and perks. +50% cash and +30% power each.")
toggle(Extras, "Perks", "Spend rebirth tokens", "Buys the cheapest rebirth upgrade.")
toggle(Extras, "Mini", "Minigame stations", "Unlocks a station at under half your cash, then plays each one every 2 hours. Sends a made-up score: riskier than the rest.")
toggle(Extras, "Phone", "Phone game cash", "Up to 15 minutes of income a day, played while training. Sends a made-up score that shows on a public board: riskier than the rest.")

local nowNote, nextStrip, shownLuck = "idle", 0, "-"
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
		{ "Level", tostring(num("Level")) },
		{ "Power", fmt(num("Power")) },
		{ "Income", "$" .. fmt(num("Income")) .. "/s" },
		{ "Throws", ("%d (%d perfect)"):format(stats.throws, stats.perfect) },
		{ "Luck", tostring(num("Boost")) },
		{ "Now", nowNote },
	})
	if luckText ~= shownLuck then
		shownLuck = luckText
		pcall(luckLine.SetText, luckLine, luckText)
	end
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
Window:AddSettingsTab("BombForAnimals", {})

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
	if attr("PhoneOpen") == true then
		Act:FireServer("PhoneClose")
	end
	if isTraining() then
		Act:FireServer("TrainStop")
	end
	if boostBefore ~= nil and attr("BoostOff", false) ~= boostBefore then
		Act:FireServer("BoostToggle")
	end
	for _, event in { Lab.Launched, Lab.PhoneEvent, Lab.Fx } do
		mute(event, false)
	end
	hideAimView(false)
end

Library:OnUnload(function()
	stopAll()
	getgenv().bombAnimalsStop = nil
end)

getgenv().bombAnimalsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().bombAnimalsStop = nil
end
