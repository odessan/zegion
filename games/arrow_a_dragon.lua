--[[ Arrow a Dragon -- catch, train, sell, upgrade and claim on their own (103805722276790)

     CATCH    : flies up, shoots the best-earning birds in range, solves the ring, lands when the bag is full
     TRAIN    : sits at your burner for heat and presses the boost in its window
     PLACE    : equip best after every landing; SELL walks the leftovers of the ticked rarities to your stall
     UPGRADE  : burner and aviary, the cheaper of the two ticked ones first. Cash only.
     GROW     : starts the next growth stage of every bird in your aviary
     CLAIMS   : quests, missions, stars, achievements, daily, playtime gifts, index, offline cash
     CRATES   : opens crates with keys, equips the arrow with the widest catch zone
     POTIONS  : drinks one whenever that kind is not already running

     Moves you only to sell: one hop to your own stall (~45 studs). The balloon is flown the way the
     game flies it; everything else is a remote that works from anywhere.

     How it works (probed through zbridge, 2026-12-21, v884). All under ReplicatedStorage.HSD:
       Balloons["Balloon_"..UserId]   attributes: State Parked/Boarding/Flying/Landing, Training, TrainRate,
                                      BoostAt/BoostUntil (server time), Burner, BurnerSub, PadCF, Nest
       Balloon:FireServer("fly"|"land"|"boost"|"aviary") or ("upgrade","shop")
       altitude is the client's: the table behind Client.Balloon.debug whose .cfg is yours, field .target
       Fire:FireServer(birdId, from, dir, serverTime, false, "pc")   range 170, 0.75s apart
       Catch (event)  Start / State / Caught / Escaped / Lost / Reject / BagFull / Chance
       Click:FireServer(hitTime, seq)  judged on ARRIVAL, so wait until hitTime; ring maths in HSD.CatchRules
       Hold:FireServer("equipbest") / ("grow", slot)
       Sell:InvokeServer("list") / ("sell", kind, size, mutation, kg)   within 26 studs of the stall
       Chair:Sit(humanoid) from 50 studs. Boost = rate 2-3 for 6s, window every ~8s: 95 heat/s against 53
       Profile "claimAll" "daily" "gifts" "gift" "use"; Quest "claim" "dclaim" "wclaim" "dbonus" "wstar";
       Rewards "index" "code"; Harpoons "open" "equip"
     PROBED AND DEAD: a Click sent early with a future time (two hearts lost), boost outside its window,
       selling from the raft (44 studs: "far").
     Flies and shoots only in zones your heat has unlocked. Zones 1 to 3 were tested live, 4 and up were not.
     Hops of 20/45/70 studs and glides of 30/100 held; no ceiling found.
     Profile calls under ~2s apart answer "Slow down!".
     NOT WIRED: feeding birds (Hold "feedmany"), placing one by one (equip best covers it), Robux (reclaim, second chance, skip timer, passes), group chest, lucky eggs, fusion.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().arrowDragonStop() ]]

-- config ---------------------------------------------------------------------
local RANGE = 155 -- studs to a bird; the server allows 170, birds move while the shot travels
local FIRE_GAP = 0.8 -- seconds between shots; the server's cooldown is 0.75
local CLICK_GAP = 0.11 -- least seconds between two ring clicks; raise if clicks are ignored
local EDGE = 6 -- degrees inside the arc's leading edge to click at; raise if rings are missed early
local SKIP_BIRD = 20 -- seconds to leave a bird alone after the server refused it
local NO_BIRDS = 12 -- land with what is in the bag after this long without a bird in range
local FLIGHT_MAX = 180 -- and after this long in the air whatever happens
local HOP = 70 -- longest single teleport (what held live)
local HOP_SETTLE = 0.3 -- after a hop, for the server to see you; raise if selling says "far"
local PASS_GAP = 3 -- seconds between upgrade / grow / crate passes
local CLAIM_GAP = 30 -- seconds between claim passes
local REFUSED_WAIT = 60 -- leave a refused purchase or claim alone for this long
local PROFILE_GAP = 2 -- seconds between Profile calls; raise if the log says "Slow down!"
local CALL_TIMEOUT = 6-- a remote that has not answered by now counts as refused
local CODES = { "RELEASE", "ARROW", "DRAGON", "BIRDS", "HARPOON", "BLACKHOLE", "XMAS", "200K", "750K" }

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().arrowDragonStop then
	getgenv().arrowDragonStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local HSD = game:GetService("ReplicatedStorage"):WaitForChild("HSD", 10)
local R = HSD and HSD:WaitForChild("Remotes", 10)
if not R then
	warn("[arrow] this is not Arrow a Dragon, or it has not loaded: no HSD.Remotes")
	return
end
local cfg = HSD:WaitForChild("Balloons"):WaitForChild("Balloon_" .. player.UserId, 20)
if not cfg then
	warn("[arrow] your balloon has not loaded yet; run this again in a moment")
	return
end
local Config = require(HSD.Config)
local CatchRules = require(HSD.CatchRules)
local Missions = require(HSD.Missions)
local IndexData = require(HSD.IndexData)
local BirdView = require(HSD.Client.BirdView)
local BalloonClient = require(HSD.Client.Balloon)
local Store = require(HSD.Client.UI.Store)

local running = true
local on = {} -- toggle idx -> state
local sellRarity = {} -- rarity -> true
local zonePick = 0 -- 0 = the highest one unlocked
local trainSeconds = 60
local stats = { caught = 0, lost = 0, sold = 0, earned = 0 }
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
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
local function attr(name, default)
	local v = player:GetAttribute(name)
	return v == nil and default or v
end

local function fmt(n)
	local units = { "", "K", "M", "B", "T", "Qd", "Qn", "Sx", "Sp", "Oc", "No" }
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
local function call(name, ...)
	local args, reply = table.pack(...), nil
	task.spawn(function()
		reply = table.pack(pcall(R[name].InvokeServer, R[name], table.unpack(args, 1, args.n)))
	end)
	local t0 = os.clock()
	while not reply and os.clock() - t0 < CALL_TIMEOUT do
		task.wait()
	end
	if reply and reply[1] then
		return table.unpack(reply, 2, reply.n)
	end
	return nil
end

-- The server answers "Slow down!" to Profile calls that follow each other closely. Only the shop
-- thread makes them, so a clock is enough.
local profileAt = 0
local function profile(...)
	task.wait(math.max(0, jitter(PROFILE_GAP, 0.15) - (os.clock() - profileAt)))
	profileAt = os.clock()
	return call("Profile", ...)
end

local function waitFor(secs, fn)
	local t0 = os.clock()
	while running and os.clock() - t0 < secs do
		if fn() then
			return true
		end
		task.wait()
	end
	return false
end

local function state()
	return cfg:GetAttribute("State")
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart")
	return root or nil, hum
end

local function hopTo(cf)
	for _ = 1, 8 do
		local root, hum = rootPart()
		if not root then
			return false
		end
		if hum.Sit then
			hum.Sit = false
			task.wait(0.15)
		end
		local d = cf.Position - root.Position
		local last = d.Magnitude <= HOP
		player.Character:PivotTo(last and cf or CFrame.new(root.Position + d.Unit * HOP) * cf.Rotation)
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(HOP_SETTLE)
		if last then
			return (root.Position - cf.Position).Magnitude < 12
		end
	end
	return false
end

-- Your own chair: the nearest one to your pad, because base numbers are not stable across rejoins.
local function chair()
	local pads, pad = workspace:FindFirstChild("HSD_Pads"), cfg:GetAttribute("PadCF")
	local best, bestD = nil, 60
	for _, base in pads and pad and pads:GetChildren() or {} do
		local seat = base:FindFirstChild("Chair")
		if seat and seat:IsA("Seat") and (seat.Position - pad.Position).Magnitude < bestD then
			best, bestD = seat, (seat.Position - pad.Position).Magnitude
		end
	end
	return best
end

-- catch ----------------------------------------------------------------------
local events = {}
local conns = {}
table.insert(conns, R.Catch.OnClientEvent:Connect(function(kind, data)
	table.insert(events, { kind, data })
end))

local readAt = 0
local function nextEvent(secs)
	waitFor(secs, function()
		return #events > readAt
	end)
	if #events > readAt then
		readAt += 1
		return events[readAt][1], events[readAt][2]
	end
	return nil
end

local function solve(start)
	local animal = Config.Animals[start.kind]
	local rules = animal and animal.Catch or (Config.Lucky and Config.Lucky.Catch)
	local tolerance = rules and rules.Tolerance or 6
	local ring: any = table.clone(start)
	ring.Index = 1
	local seq, last, t0 = 0, 0, os.clock()
	while running and os.clock() - t0 < 30 do
		local edge = math.max(0, ring.Arc / 2 + tolerance - EDGE)
		local gap = ((CatchRules.target(ring) - CatchRules.angle(ring, ring.TStart)) * (ring.Spin or 1)) % 360
		local hit = math.max(ring.TStart + math.max(0, gap - edge) / ring.Speed, last + CLICK_GAP)
		while now() < hit do
			task.wait()
		end
		seq, last = seq + 1, hit
		R.Click:FireServer(hit, seq)
		local reply
		while not reply do
			local kind, data = nextEvent(2)
			if kind == "Caught" or kind == "Escaped" or kind == "Lost" then
				return kind, data
			elseif kind == "Chance" then
				R.SecondChance:FireServer("decline") -- a Robux offer that pauses the ring
			elseif kind == "State" and data.Seq == seq then
				reply = data
			elseif not kind then
				return "no answer to click " .. seq
			end
		end
		for _, field in { "Phase0", "TStart", "Speed", "Index", "Arc", "Spin", "Target" } do
			if reply[field] ~= nil then
				ring[field] = reply[field]
			end
		end
	end
	return "timed out"
end

local skipUntil = {} -- bird id -> clock
local function bestBird(from)
	local best, bestValue, bestD
	for _, bird in BirdView.flying() do
		local animal = Config.Animals[bird.kind]
		local d = (bird.rootCF.Position - from).Magnitude
		local zone = Config.Zones[bird.zone or 1]
		local unlocked = not zone or (attr("Heat", 0) >= (zone.Heat or 0))
		if d < RANGE and unlocked and os.clock() > (skipUntil[bird.id] or 0) then
			-- a bird with IncomeBestMul lists a price it never pays: it earns what your best bird earns
			local value = animal and (animal.IncomeBestMul and (animal.IncomeFloor or 0) or animal.Income) or 0
			if not best or value > bestValue or (value == bestValue and d < bestD) then
				best, bestValue, bestD = bird, value, d
			end
		end
	end
	return best
end

local lastShot = 0
local function shoot(bird)
	waitFor(jitter(FIRE_GAP, 0.1) - (os.clock() - lastShot), function()
		return false
	end)
	local cam = workspace.CurrentCamera.CFrame.Position
	table.clear(events)
	readAt = 0
	lastShot = os.clock()
	step("shot at " .. bird.kind)
	R.Fire:FireServer(bird.id, cam, (bird.rootCF.Position - cam).Unit, now(), false, "pc")
	local kind, data
	repeat
		kind, data = nextEvent(2)
	until not kind or kind == "Start" or kind == "Reject" or kind == "Locked" or kind == "Hop" or kind == "BagFull"
	if kind ~= "Start" then
		skipUntil[bird.id] = os.clock() + SKIP_BIRD
		return kind or "no answer"
	end
	step("ring for " .. data.kind)
	local result, got = solve(data)
	if not running then
		return "stopped"
	end
	if result == "Caught" then
		stats.caught += 1
		local name = type(got) == "table" and got.name or data.kind
		note("caught " .. name)
		print(("[arrow] caught %s (%s)"):format(name, type(got) == "table" and tostring(got.size) or "?"))
	else
		stats.lost += 1
		skipUntil[bird.id] = os.clock() + SKIP_BIRD
		note(data.kind .. ": " .. result)
		print(("[arrow] lost %s: %s"):format(data.kind, tostring(result)))
	end
	return result
end

local upvalues = debug.getupvalues or getupvalues
local function flightTable()
	for _, v in upvalues(BalloonClient.debug) do
		if type(v) == "table" and rawget(v, "cfg") == cfg then
			return v
		end
	end
	return nil
end

-- Middle of the wanted zone, never above what your heat allows.
local function aimHeight()
	local heat, zone = attr("Heat", 0), Config.Zones[1]
	for _, z in Config.ZoneOrder do
		if Config.Zones[z].Heat <= heat then
			zone = Config.Zones[z]
			if z == zonePick then
				break
			end
		end
	end
	return math.min((zone.Bottom + zone.Top) / 2, Config.flightMax(heat, player) - 3), zone
end

local function bagFull()
	return attr("Bag", 0) >= Config.bagCap(player)
end

local function land()
	if not running or state() ~= "Flying" then
		return true -- stopAll lands it when the script is stopping
	end
	step("landing")
	note("landing")
	local bag = attr("Bag", 0)
	R.Balloon:FireServer("land", nil)
	local ok = waitFor(30, function()
		return state() == "Parked"
	end)
	if ok then
		print(("[arrow] landed with %d birds"):format(bag))
	else
		warn("[arrow] the balloon did not land within 30s")
	end
	task.wait(0.4)
	return ok
end

local function flight()
	if state() ~= "Flying" then
		step("boarding")
		note("taking off")
		waitFor(30, function()
			return state() == "Parked" or state() == "Flying" -- a restart mid-flight finds it still landing
		end)
		if state() == "Parked" then
			R.Balloon:FireServer("fly", nil)
		end
		local up = waitFor(8, function()
			return state() == "Flying"
		end)
		if not running then
			return false
		end
		if not up then
			warn("[arrow] the balloon did not take off, state " .. tostring(state()))
			return false
		end
		task.wait(0.6)
	end
	local own = flightTable()
	if not own then
		warn("[arrow] could not find the balloon's controls; landing")
		land()
		return false
	end
	local t0, seen = os.clock(), os.clock()
	while running and on.Catch and state() == "Flying" and not bagFull() and os.clock() - t0 < FLIGHT_MAX do
		local height, zone = aimHeight()
		own.target = height
		local bird = bestBird(workspace.CurrentCamera.CFrame.Position)
		if bird then
			seen = os.clock()
			if shoot(bird) == "BagFull" then
				break
			end
		else
			step("looking for birds")
			note("looking for birds in " .. zone.Name)
			local altitude = own.platPos and own.platPos.Y - (cfg:GetAttribute("Ground") or 0) or height
			if math.abs(altitude - height) > 20 then
				seen = os.clock() -- still climbing
			elseif os.clock() - seen > NO_BIRDS then
				break
			end
			task.wait(0.2)
		end
	end
	return land()
end

-- ground ---------------------------------------------------------------------
local function sellPass()
	local list = call("Sell", "list")
	if type(list) ~= "table" then
		return
	end
	local rows = {}
	for _, bird in list do
		local animal = bird.k and Config.Animals[bird.k]
		if animal and not bird.e and sellRarity[animal.Rarity] then
			table.insert(rows, bird)
		end
	end
	if #rows == 0 then
		return
	end
	step("hop to the stall")
	note(("selling %d birds"):format(#rows))
	local pad = cfg:GetAttribute("PadCF")
	if not hopTo(pad * CFrame.new(Config.Sell.ShopLocal) * CFrame.new(0, 3, -8)) then
		warn("[arrow] did not reach the stall")
		return
	end
	for _, bird in rows do
		if not (running and on.Sell) then
			return
		end
		step("selling " .. bird.k)
		local ok, price = call("Sell", "sell", bird.k, bird.s or "", bird.m or "", bird.g)
		if ok == true then
			stats.sold += 1
			stats.earned += tonumber(price) or 0
			print(("[arrow] sold %s for $%s"):format(bird.k, fmt(tonumber(price) or 0)))
		else
			print(("[arrow] %s was not sold: %s"):format(bird.k, tostring(price or ok)))
		end
		task.wait(jitter(0.3))
	end
end

local function groundPass()
	if on.Place then
		step("equip best")
		R.Hold:FireServer("equipbest")
		task.wait(0.8) -- the leftovers are only known once the aviary has changed
	end
	if on.Sell then
		sellPass()
	end
end

-- train ----------------------------------------------------------------------
local boosted
local function trainFor(secs)
	local t0 = os.clock()
	while running and on.Train and os.clock() - t0 < secs and state() == "Parked" do
		step("training")
		if not cfg:GetAttribute("Training") then
			local seat, _, hum = chair(), rootPart()
			if not seat or not hum then
				note("no chair in sight")
				task.wait(1)
			else
				seat:Sit(hum)
				waitFor(1.5, function()
					return cfg:GetAttribute("Training")
				end)
			end
		else
			local opens, closes = cfg:GetAttribute("BoostAt"), cfg:GetAttribute("BoostUntil")
			if opens and closes and opens ~= boosted and now() >= opens and now() < closes - 0.3 then
				boosted = opens
				task.wait(math.random() * 0.5)
				R.Balloon:FireServer("boost")
			end
			note(("training, x%s"):format(tostring(cfg:GetAttribute("TrainRate") or 1)))
			task.wait(0.1)
		end
	end
end

-- farm -----------------------------------------------------------------------
-- One thread owns the character and the balloon, so nothing here can fight over either.
task.spawn(function()
	local groundAt, fails = 0, 0
	while running do
		local ok, err = pcall(function()
			if on.Catch then
				if rootPart() and flight() then
					fails = 0
				else
					fails += 1
					task.wait(math.min(30, 3 * fails))
				end
				groundPass()
				groundAt = os.clock()
				if on.Train and on.Catch then
					trainFor(trainSeconds)
				end
			elseif (on.Place or on.Sell) and state() == "Parked" and os.clock() - groundAt > 30 then
				groundPass()
				groundAt = os.clock()
			elseif on.Train and state() == "Parked" then
				trainFor(5)
			else
				step("idle")
			end
		end)
		if not ok then
			warn("[arrow] farm pass threw:", err)
			task.wait(2)
		end
		task.wait(0.1)
	end
end)

-- shop -----------------------------------------------------------------------
local refused = {} -- key -> when to try it again
local function ready(key, wait)
	if os.clock() < (refused[key] or 0) then
		return false
	end
	refused[key] = os.clock() + (wait or REFUSED_WAIT)
	return true
end

table.insert(conns, R.Balloon.OnClientEvent:Connect(function(what, ok, why, name)
	if what == "upgrade" or what == "aviary" then
		if ok == true then
			refused[what] = 0
			local text = what == "aviary" and "aviary level " .. tostring(name) or tostring(name)
			note("bought " .. text)
			print("[arrow] bought " .. text)
		elseif why ~= "money" then
			print(("[arrow] %s refused: %s"):format(what, tostring(why)))
		end
	end
end))

local function upgradePass()
	local offers = {}
	if on.Burner then
		local _, _, item = Config.burnerNext(cfg:GetAttribute("Burner"), cfg:GetAttribute("BurnerSub"))
		if item then
			table.insert(offers, { price = item.Price, key = "upgrade", arg = "shop" })
		end
	end
	if on.Aviary then
		local price = Config.Aviary.Price[attr("Aviary", 1) + 1]
		if price then
			table.insert(offers, { price = price, key = "aviary" })
		end
	end
	table.sort(offers, function(a, b)
		return a.price < b.price
	end)
	local pick = offers[1]
	if pick and attr("Money", 0) >= pick.price and ready(pick.key) then
		R.Balloon:FireServer(pick.key, pick.arg)
	end
end

local function growPass()
	local ends = string.split(attr("NestGrow", ""), ",")
	for slot, entry in string.split(cfg:GetAttribute("Nest") or "", ",") do
		local f = string.split(entry, "|")
		local busyUntil = tonumber(ends[slot]) or 0
		if f[1] ~= "" and busyUntil < now() and Config.growNext(f[1], tonumber(f[5])) and ready("grow" .. slot) then
			R.Hold:FireServer("grow", slot)
			print(("[arrow] growing %s in slot %d"):format(f[1], slot))
			task.wait(jitter(0.4))
		end
	end
end

local CHESTS = { "Wood", "Stone", "Gold", "Cloud", "Ice", "Galaxy" } -- in the order of the Keys attribute
local function cratePass()
	for i, n in string.split(attr("Keys", ""), ",") do
		local keys = tonumber(n) or 0
		if CHESTS[i] and keys > 0 and ready("chest" .. i, 2) then
			local ok, got = call("Harpoons", "open", CHESTS[i], math.min(3, keys))
			if ok ~= true then
				refused["chest" .. i] = os.clock() + REFUSED_WAIT
				print(("[arrow] %s crate refused: %s"):format(CHESTS[i], tostring(got)))
			else
				print(("[arrow] opened %d %s crate(s)"):format(math.min(3, keys), CHESTS[i]))
			end
			task.wait(jitter(0.6))
		end
	end
	local function score(id)
		local p = Config.harpoonPerks(id)
		return (p.instant and 1000 or 0) + p.clickLess * 50 + p.catchZone + (p.mutChance or 0) / 10
	end
	local worn = attr("HarpoonSkin", "")
	local best, bestScore = nil, worn ~= "" and score(worn) or 0
	for id, n in attr("Harpoons", ""):gmatch("([^,:]+):(%d+)") do
		if tonumber(n) > 0 and score(id) > bestScore then
			best, bestScore = id, score(id)
		end
	end
	if best and ready("equip" .. best) then
		local ok = call("Harpoons", "equip", best)
		print(("[arrow] arrow %s equipped: %s"):format(best, tostring(ok)))
	end
end

local function potionPass()
	for kind, secs in attr("Items", ""):gmatch("(%a+):(%d+):%d+") do
		if Config.Potions[kind] and not Config.potionOn(player, kind) and ready("potion" .. kind, 10) then
			local ok, text = profile("use", kind .. ":" .. secs)
			print(("[arrow] %s potion: %s"):format(kind, tostring(text or ok)))
		end
	end
end

-- claims ---------------------------------------------------------------------
-- "id|zone|rewardZone|p.c|p.c|p.c|x1[|x2]": p = progress, c = claimed
local function missionRow(text)
	local f = string.split(text or "", "|")
	if #f < 7 then
		return nil
	end
	local row = { id = tonumber(f[1]), z = tonumber(f[2]), rz = tonumber(f[3]), m = {}, x1 = tonumber(f[7]), x2 = tonumber(f[8]) or 0 }
	for i = 1, 3 do
		local p, c = f[i + 3]:match("^(%d+)%.(%d)$")
		row.m[i] = { p = tonumber(p) or 0, claimed = c == "1" }
	end
	return row
end
do
	local row = missionRow("2972|1|2|7.0|7.1|5.0|4|1")
	assert(row and row.m[2].claimed and row.m[1].p == 7 and row.x1 == 4 and row.x2 == 1)
end

local function quest(what, i)
	if ready(what .. i) then
		R.Quest:FireServer(what, i)
		print(("[arrow] claimed %s %d"):format(what, i))
		task.wait(jitter(0.6))
	end
end

local function claimPass()
	for i = 1, 3 do
		local id, progress = attr("Q" .. i, ""):match("^(%d+)|(%d+)$")
		local def = id and Config.questDef(tonumber(id))
		if def and tonumber(progress) >= def.need then
			quest("claim", i)
		end
	end
	local day, week = missionRow(attr("QD", "")), missionRow(attr("QW", ""))
	if day then
		local done = 0
		for i, def in Missions.daily(day.id, day.z, day.rz) do
			local m = day.m[i]
			done += m.claimed and 1 or 0
			if not m.claimed and m.p >= def.need then
				quest("dclaim", i)
			end
		end
		if done >= Missions.DAILY_N and day.x1 ~= 1 then
			quest("dbonus", 1)
		end
	end
	if week then
		for i, def in Missions.weekly(week.id, week.z, week.rz) do
			if not week.m[i].claimed and week.m[i].p >= def.need then
				quest("wclaim", i)
			end
		end
		local goal = Missions.STAR_GOALS[week.x2 + 1]
		if goal and week.x1 >= goal then
			quest("wstar", week.x2 + 1)
		end
	end
	if (tonumber(attr("ProfileAlert", 0)) or 0) > 0 and ready("claimAll") then
		print("[arrow] achievements:", tostring(profile("claimAll")))
	end
	if ready("daily", 600) then
		local ok, text = profile("daily")
		print("[arrow] daily:", tostring(text or ok))
	end
	local taken = {}
	for i in tostring(attr("GiftClaimed", "")):gmatch("%d+") do
		taken[tonumber(i)] = true
	end
	local info = profile("gifts")
	for i, gift in type(info) == "table" and info.gifts or {} do
		if not taken[i] and now() - attr("GiftT0", math.huge) >= gift.t and ready("gift" .. i) then
			local ok, text = profile("gift", i)
			print(("[arrow] gift %d: %s"):format(i, tostring(text or ok)))
		end
	end
	local claimed = {}
	for key in attr("IndexClaimed", ""):gmatch("[^,]+") do
		claimed[key] = true
	end
	for key, groups in { normal = IndexData.Zones, weather = IndexData.Weather } do
		for g, group in groups do
			local full = #group.Animals > 0
			for _, animal in group.Animals do
				full = full and Store.index[animal.Name] ~= nil
			end
			if full and not claimed[key .. ":" .. g] and ready("index" .. key .. g) then
				local ok, text = call("Rewards", "index", key, g)
				print(("[arrow] index %s %d: %s"):format(key, g, tostring(text or ok)))
			end
		end
	end
end

-- Nothing here touches the character, so it runs alongside the farm.
local offlineDone = false
task.spawn(function()
	local claimAt = 0
	while running do
		local passes = {
			{ on.Burner or on.Aviary, upgradePass },
			{ on.Grow, growPass },
			{ on.Crates, cratePass },
			{ on.Potions, potionPass },
		}
		if on.Claims and os.clock() >= claimAt then
			claimAt = os.clock() + CLAIM_GAP
			table.insert(passes, { true, claimPass })
			if not offlineDone then
				offlineDone = true
				R.OfflineCollect:FireServer()
			end
		end
		for _, pass in passes do
			if pass[1] and running then
				local ok, err = pcall(pass[2])
				if not ok then
					warn("[arrow] shop / claim pass threw:", err)
				end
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
			warn(("[arrow] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Arrow a Dragon", statusBar = true })
if not Window then
	running = false
	for _, c in ipairs(conns) do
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

local Tab = Window:AddTab("Main", "bird")
local Farm = Tab:AddLeftGroupbox("Farm", "target")
toggle(Farm, "Catch", "Auto catch", "Flies up, catches the best earners in range, lands when the bag is full. About 2 to 4s a bird.")
local zoneNames, zoneByName = { "Highest unlocked" }, { ["Highest unlocked"] = 0 }
for _, z in Config.ZoneOrder do
	local name = Config.Zones[z].Name
	table.insert(zoneNames, name)
	zoneByName[name] = z
end
Farm:AddDropdown("Zone", {
	Text = "Zone",
	Tooltip = "A zone your heat has not unlocked falls back to the highest one it has.",
	Values = zoneNames,
	Default = 1,
	Callback = function(name)
		zonePick = zoneByName[name] or 0
	end,
})
toggle(Farm, "Train", "Auto train", "Sits at your burner for heat and presses the boost. With Auto catch on, trains between flights.")
Farm:AddSlider("TrainSeconds", {
	Text = "Train between flights",
	Default = trainSeconds,
	Min = 10,
	Max = 600,
	Rounding = 0,
	Suffix = "s",
	Callback = function(value)
		trainSeconds = value
	end,
})

local Birds = Tab:AddLeftGroupbox("Birds", "feather")
toggle(Birds, "Place", "Equip best", "Puts your best earners in the aviary after every landing.")
toggle(Birds, "Grow", "Auto grow", "Starts the next growth stage of every bird in the aviary: up to 3x its income.")
toggle(Birds, "Sell", "Sell leftovers", "After landing, sells birds you are holding of the rarities below. Cannot be undone. Turn on Equip best too.")
local rarities = {}
for name in Config.RarityRank do
	table.insert(rarities, name)
end
table.sort(rarities, function(a, b)
	return Config.RarityRank[a] < Config.RarityRank[b]
end)
sellRarity.Common, sellRarity.Uncommon, sellRarity.Rare = true, true, true
Birds:AddDropdown("SellRarity", {
	Text = "Rarities to sell",
	Values = rarities,
	Default = { "Common", "Uncommon", "Rare" },
	Multi = true,
	Callback = function(picked)
		ticked(picked, sellRarity)
	end,
})

local Buy = Tab:AddRightGroupbox("Upgrade", "shopping-cart")
toggle(Buy, "Burner", "Burner", "More heat per second. With both on, the cheaper one is bought first.")
toggle(Buy, "Aviary", "Aviary", "One more bird earning per level. With both on, the cheaper one is bought first.")

local Extras = Tab:AddRightGroupbox("Extras", "gift")
toggle(Extras, "Claims", "Claim rewards", "Quests, missions, stars, achievements, daily, playtime gifts, index and offline cash.")
toggle(Extras, "Crates", "Open crates", "Spends every key, then equips the arrow with the widest catch zone.")
toggle(Extras, "Potions", "Use potions", "Drinks a heat or bag potion whenever that kind is not already running.")
local redeeming = false
Extras:AddButton({
	Text = "Redeem codes",
	Func = function()
		if redeeming then
			return
		end
		redeeming = true
		task.spawn(function()
			local good = 0
			for _, code in CODES do
				if not running then
					break
				end
				local ok, text = call("Rewards", "code", code)
				good += ok == true and 1 or 0
				print(("[arrow] code %s: %s"):format(code, tostring(text or ok)))
				task.wait(jitter(1))
			end
			note(("%d of %d codes redeemed"):format(good, #CODES))
			redeeming = false
		end)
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
		{ "Heat", fmt(attr("Heat", 0)) },
		{ "Cash", ("$%s (+%s/s)"):format(fmt(attr("Money", 0)), fmt(attr("Income", 0))) },
		{ "Bag", ("%d/%d"):format(attr("Bag", 0), Config.bagCap(player)) },
		{ "Caught", ("%d (%d lost)"):format(stats.caught, stats.lost) },
		{ "Sold", ("%d ($%s)"):format(stats.sold, fmt(stats.earned)) },
		{ "Now", mark == "idle" and "idle" or nowNote },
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
Window:AddSettingsTab("ArrowADragon", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	local flying = on.Catch and state() == "Flying"
	running = false
	table.clear(on)
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
	if flying then
		R.Balloon:FireServer("land", nil) -- do not leave the balloon hanging at our height
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().arrowDragonStop = nil
end)

getgenv().arrowDragonStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().arrowDragonStop = nil
end
