--[[ Golf for Animals -- perfect shots, practice, upgrades and claims on their own (83797409483112)

     SMART    : each cycle does whichever grows your income faster, shooting or practising
     SHOOT    : perfect shot, skips the reveal at landing, puts the animal on your plot (~8s a shot)
     PRACTISE : swings at your own net at the server's top rate
     BOSS     : shoots while a boss is up, whatever else is on
     INDEX    : aims some shots at lower zones that still miss animals; never interrupts PRACTISE on its own
     BUY      : clubs and nets (cheapest first), plot slots, food. Cash only.
     PLOT     : equip best, missions and daily, sell weak animals

     Teleports between your net and the runway (56-122 studs by plot). Everything else is a
     remote that works from anywhere.

     How it works (probed through zbridge, 2026-12-12, v1496):
       Address:InvokeServer(false)   on the runway (Z 0..8, |X| <= 40): a table = ok, else "runway" / "holding" / nil
       Hit:FireServer(secs, false)   the server clocks the meter itself: ~1.0s after Address is perfect
       Shot (event)                  samples (12 bytes each, 1/30s), at, zone, animal ...
       Skip:FireServer()             only counts at landing; the reveal ends in 0.05s instead of ~12s
       PlaceHeld:FireServer(x, z)    places the held animal from anywhere
       Practice:FireServer()         at your net only, server cap ~2.2/s. XP is 2 x club x net a swing, 14 x a shot
       Stalls.practice() (client)    the game's practice mode: the club animation, and it fires Practice itself
       Buy* / EquipBest / Sell / Claim* / SetDial   from anywhere
     PROBED AND DEAD: Hit early with a claimed perfect time (the server clock wins), Practice away from
       the net, Practice while the ball flies (character is anchored), Skip before landing.
     SetDial accepts any zone, but a zone past your reach is only a full power shot.
     NOT WIRED: Robux clubs, foods and passes; group reward; promo codes.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().golfAnimalsStop() ]]

-- config ---------------------------------------------------------------------
local METER_WAIT = 1.0 -- seconds from Address to Hit; perfect 10/10 at this. Below ~0.98 it is not perfect
local SHOT_SECONDS = 8.5 -- one full shot cycle, measured in zone 6 (the ball's flight is 6.5-7 of it); only used to compare shooting with practising
local SWING_GAP = 0.45 -- seconds between practice swings; the server counts ~2.2/s however fast you fire
local SWINGS_PER_S = 2.2 -- that cap
local PRACTICE_CHUNK = 20 -- seconds of practice before the next decision
local INDEX_EVERY = 3 -- one cycle in this many goes to the index; raise it to lose less farm time
local HOP = 85 -- longest single teleport (what held live); a longer trip is cut into hops of this
local HOP_SETTLE = 0.15 -- after a hop, for the server to see the new position; raise if Address says "runway"
local SLOT_PAYBACK = 1800 -- buy a slot when an average animal earns its price back in this many seconds
local FOOD_SHARE = 0.15 -- buy food (and any slot) at under this share of the next club or net
local REFUSED_WAIT = 60 -- leave a refused purchase alone for this long
local CALL_TIMEOUT = 5 -- a remote that has not answered by now counts as refused

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().golfAnimalsStop then
	getgenv().golfAnimalsStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local R = RS:WaitForChild("Remotes", 10)
local Shared = RS:WaitForChild("Shared", 10)
if not R or not Shared then
	warn("[golf] this is not Golf for Animals, or it has not loaded: no Remotes / Shared")
	return
end
local Config = Shared.Config
local Economy = require(Config.Economy)
local Animals = require(Config.Animals)
local Foods = require(Config.Foods)
local Zones = require(Config.Zones)
local Odds = require(Config.Odds)
local Variants = require(Config.Variants)
local Rewards = require(Config.Rewards)
local ShotSim = require(Shared.Shot)
local Layout = require(Shared.World.Layout)
local Client = player:WaitForChild("PlayerScripts"):WaitForChild("Client")
local Store = require(Client.Store)
local Nets = require(Client.Nets)
local Swing = require(Client.Swing)
local Stalls = require(Client.Stalls)

local running = true
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end

local function fmt(n)
	local units = { "", "K", "M", "B", "T", "Qd", "Qn", "Sx", "Sp" }
	local i = 1
	while n >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return (i == 1 and "%.0f%s" or "%.2f%s"):format(n, units[i])
end
assert(fmt(999) == "999" and fmt(2600000) == "2.60M")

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
		return reply[2]
	end
	return nil
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

local function hopTo(cf)
	for _ = 1, 10 do
		local root = rootPart()
		if not root then
			return false
		end
		local d = cf.Position - root.Position
		local last = d.Magnitude <= HOP
		player.Character:PivotTo(last and cf or CFrame.new(root.Position + d.Unit * HOP) * cf.Rotation)
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(HOP_SETTLE)
		if last then
			return true
		end
	end
	return false
end

-- Where the game's own button stands you to practise.
local function netStance()
	local base = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("Base")
	local plot = base and base:FindFirstChild("Plot" .. tostring(player:GetAttribute("Plot")))
	local net = plot and plot:FindFirstChild("PracticeNet")
	if not net then
		return nil
	end
	local line = Nets.line(net)
	local p = Nets.ground(net) + line:VectorToWorldSpace(Layout.STANCE)
	return CFrame.lookAt(p, p + line.RightVector)
end

-- The runway spot closest to your net.
local function teeSpot()
	local net = netStance()
	return CFrame.new(math.clamp(net and net.X or 0, -36, 36), 3.8, 5)
end

local function placeHeld()
	if player:GetAttribute("Holding") then
		local roam = Layout.roam(player:GetAttribute("Plot"))
		R.PlaceHeld:FireServer(roam.X, roam.Z)
		task.wait(0.1)
	end
end

local function bossUp()
	return workspace:GetAttribute("BossState") == "up"
end

local function sealed(zone)
	return workspace:GetAttribute("SealedZone") == zone
end

-- Income of the weakest placed animal; 0 while a slot is empty, since anything improves that.
local function plotFloor(d)
	if #d.placed < Economy.capacity(d) then
		return 0
	end
	local low = math.huge
	for _, uid in d.placed do
		local a = d.animals[uid]
		low = math.min(low, a and Animals.incomeOf(a) or 0)
	end
	return low
end

-- odds -----------------------------------------------------------------------
-- The game's own ball physics and odds tables, so the numbers follow its updates.
local SAMPLES = 60 -- simulated shots per level (~3ms each); 24 put 12.5% of balls a zone further, the true rate was 9%
local MID = SAMPLES // 2
local reachCache = {}
local function reaches(level) -- landing distances of a perfect shot at this level, sorted; [MID] is the typical one
	if not reachCache[level] then
		local ball = ShotSim.ball(player:GetAttribute("Tee") or Vector3.new(-31.6, 0, 4))
		local speed = ShotSim.speed(Economy.power(level), 1)
		local t = {}
		for i = 1, SAMPLES do
			t[i] = ShotSim.past(ShotSim.simulate(ball.X, ball.Y, ball.Z, speed, i * 7919 + level * 31).z)
			if i % 4 == 0 then
				task.wait() -- keep the frame rate
			end
		end
		table.sort(t)
		reachCache[level] = t
	end
	return reachCache[level]
end

local zoneLevel = {}
local function levelForZone(zone, from) -- first level whose typical perfect shot lands in `zone`
	if not zoneLevel[zone] then
		local lo, hi = from, from + 80
		while hi - lo > 1 do
			local mid = (lo + hi) // 2
			if reaches(mid)[MID] >= Zones.starts[zone] + 20 then
				hi = mid
			else
				lo = mid
			end
		end
		zoneLevel[zone] = hi
	end
	return zoneLevel[zone]
end

-- Expected income a shot adds over `floor` (floor 0 = the plain average catch). With `income`, the
-- expected log growth of that income instead: a one-in-a-thousand jackpot then counts for what it does
-- to you, not for its full size, and the unit matches the practice side.
local function shotGain(d, dists, floor, lucky, income)
	local sum = 0
	for _, dist in dists do
		local odds = Odds.of({
			distance = dist,
			food = (Foods.byId[d.food] or Foods.list[1]).tier,
			data = d,
			lucky = lucky,
			server = workspace:GetAttribute("ServerLuck"),
			mutations = workspace:GetAttribute("ServerMutations"),
			sizes = workspace:GetAttribute("ServerSizes"),
		})
		local rolls = {}
		for _, m in odds.mutations do
			for _, s in odds.sizes do
				table.insert(rolls, { p = m.chance * s.chance, mult = Variants.multiplier(m.id, s.step) })
			end
		end
		local function add(id, chance)
			local base = Animals.byId[id].income
			for _, roll in rolls do
				local gain = math.max(0, base * roll.mult - floor)
				sum += chance * roll.p * (income and math.log(1 + gain / income) or gain)
			end
		end
		local secret = odds.secret and Odds.SECRET or 0
		for _, a in odds.animals do
			add(a.id, a.chance * (1 - secret))
		end
		if odds.secret then
			add(odds.secret, secret)
		end
	end
	return sum / #dists
end

-- Both rates are "income growth per second", as a fraction of current income. A shot also earns
-- XP (7 swings' worth), so shooting gets that share of the practice rate too.
local SHOT_XP_SHARE = Economy.SHOT_XP / Economy.SWING_XP / SHOT_SECONDS / SWINGS_PER_S
local function pickBy(shootRate, practiceRate)
	return practiceRate * (1 - SHOT_XP_SHARE) > shootRate and "practise" or "shoot"
end
assert(pickBy(0.002, 0.001) == "shoot" and pickBy(0.0001, 0.001) == "practise")

local planText = "-"
local function smartPick(d)
	local dists = reaches(d.level)
	local income = math.max(1, Animals.plotIncome(d.animals, d.placed))
	local shootRate = shotGain(d, dists, plotFloor(d), d.lucky > 0 and d.settings.luckyShots ~= false, income) / SHOT_SECONDS
	local zone = Zones.at(dists[MID])
	local nextZone = zone + 1
	if not Zones.list[nextZone] or sealed(nextZone) then
		planText = "Shooting: no further zone is open yet"
		return "shoot"
	end
	local target = levelForZone(nextZone, d.level)
	local need = -d.xp
	for l = d.level, target - 1 do
		need += Economy.xpToNext(l)
	end
	local seconds = math.max(1, need) / (Economy.swingXp(d) * SWINGS_PER_S * (player:GetAttribute("XpMultiplier") or 1))
	-- typical landing spot then against now: the average of all samples hangs on the odd long roll
	local jump = shotGain(d, { Zones.starts[nextZone] + 20 }, 0) / math.max(1, shotGain(d, { dists[MID] }, 0))
	local practiceRate = math.log(math.max(1, jump)) / seconds
	local pick = pickBy(shootRate, practiceRate)
	local before = planText
	planText = ("%s now. Shooting grows income %.1f%%/min, practising %.1f%%/min. %s at level %d, about %s of practice."):format(
		pick == "shoot" and "Shooting" or "Practising",
		(shootRate + practiceRate * SHOT_XP_SHARE) * 6000,
		practiceRate * 6000,
		Zones.list[nextZone].name,
		target,
		seconds < 5400 and ("%d min"):format(math.ceil(seconds / 60)) or ("%.1f h"):format(seconds / 3600)
	)
	if before:sub(1, 5) ~= planText:sub(1, 5) then
		print("[golf] plan: " .. planText) -- only when the choice flips
	end
	return pick
end

-- The first reached zone whose index row can still step up: 7 found pays cash, the 8th (secret) luck.
local function indexTarget(d)
	local top = Zones.at(d.stats.best or 0)
	for _, goal in { 7, 8 } do
		for z = 1, top - 1 do
			local found, total = Rewards.found(d, z)
			if found < math.min(goal, total) then
				return z
			end
		end
	end
	return nil
end

-- farm -----------------------------------------------------------------------
local on = {} -- every toggle's state, by its Idx
local stats = { shots = 0, perfect = 0 }
local shot -- the latest Shot event that is ours
local muted, shotConn = {}, nil
local dialBefore -- what the dial was before we touched it

-- The game's own Shot handlers take the camera for the flight and the reveal, and walk you home after.
-- They are disabled while the farm runs and put back when it stops.
local function quietShots(state)
	if state and not shotConn then
		pcall(function()
			for _, c in getconnections(R.Shot.OnClientEvent) do
				c:Disable()
				table.insert(muted, c)
			end
		end)
		shotConn = R.Shot.OnClientEvent:Connect(function(s)
			if type(s) == "table" and s.owner == player.UserId then
				shot = s
			end
		end)
	elseif not state and shotConn then
		shotConn:Disconnect()
		shotConn = nil
		pcall(Swing.stopPractice)
		for _, c in muted do
			pcall(c.Enable, c)
		end
		table.clear(muted)
	end
end

local function setDial(zone)
	local d = Store.data
	if d.dial ~= zone then
		dialBefore = dialBefore or d.dial
		call("SetDial", zone)
	end
end

local function shoot(zone) -- zone 0 = full power
	step("dial")
	pcall(Swing.stopPractice)
	setDial(zone)
	step("address")
	local reply
	for _ = 1, 20 do
		placeHeld()
		local root = rootPart()
		if root and not Layout.onRunway(root.Position, 0) then
			hopTo(teeSpot())
		end
		reply = call("Address", false)
		if type(reply) == "table" or not running then
			break
		end
		task.wait(0.3)
	end
	if type(reply) ~= "table" then
		note("the tee refused: " .. tostring(reply))
		return false
	end

	local t0 = os.clock()
	shot = nil
	task.wait(METER_WAIT)
	R.Hit:FireServer(os.clock() - t0, false)
	step("ball in the air")
	while not shot and os.clock() - t0 < 5 do
		task.wait()
	end
	local s = shot
	if not s then
		R.Cancel:FireServer()
		note("no shot came back, retrying")
		return false
	end
	local flight = (buffer.len(s.samples) // 12 - 1) / 30
	note(("ball in the air, %.0fs"):format(flight))
	markAt = os.clock() + flight -- a long flight is not a stuck loop
	task.wait(math.max(0, s.at - workspace:GetServerTimeNow()) + flight)

	step("reveal")
	local landed = os.clock()
	R.Skip:FireServer()
	local a = Animals.byId[s.animal or ""] -- nil when the boss ate the ball: no animal to wait for
	while a and not player:GetAttribute("Holding") and os.clock() - landed < 3 do
		task.wait()
		if os.clock() - landed > 0.6 and os.clock() - landed < 0.65 then
			R.Skip:FireServer() -- the first one beat the server's own landing
		end
	end
	placeHeld()

	stats.shots += 1
	stats.perfect += s.perfect and 1 or 0
	local got = "fed the boss"
	if a then
		local row = { s = s.animal, m = s.mutation or "", z = s.size or 0 }
		got = ("caught %s ($%s/s)"):format(Animals.title(row), fmt(Animals.incomeOf(row)))
	end
	note(got)
	print(("[golf] shot %d zone %s aim %d perfect=%s flight %.1fs %s"):format(stats.shots, tostring(s.zone), zone, tostring(s.perfect), flight, got))
	return true
end

local function practise(seconds, keepGoing)
	step("to the net")
	placeHeld()
	local stance = netStance()
	if not stance then
		note("no practice net found on your plot")
		task.wait(2)
		return
	end
	local before, t0 = Store.data.stats.swings or 0, os.clock()
	while running and keepGoing() and os.clock() - t0 < seconds do
		step("practise")
		local root = rootPart()
		if root and (root.Position - stance.Position).Magnitude > 6 then
			hopTo(stance)
		end
		-- The game's own practice mode swings the club and sends each swing itself (~2/s). Ours is the
		-- backup for when it will not start: same XP, no animation.
		if not Swing.practising() then
			pcall(Stalls.practice)
		end
		if not Swing.practising() then
			R.Practice:FireServer()
		end
		task.wait(SWING_GAP)
	end
	local took, counted = os.clock() - t0, (Store.data.stats.swings or 0) - before
	note(("practised: %d swings"):format(counted))
	print(("[golf] practised %.0fs, %d swings counted (%.2f/s), level %d"):format(took, counted, counted / took, Store.data.level))
	if took > 5 and counted == 0 then
		warn("[golf] practice swings are not counting: not at the net?")
	end
end

-- What to do next: "shoot", "practise" or nil, plus the zone to aim at.
local sinceIndex = 0
local function nextMove()
	local d = Store.data
	if on.Boss and bossUp() then
		return "shoot", 0
	end
	local shooting = on.Smart or on.Shoot
	local practiceOnly = on.Practise and not shooting -- the index never pulls you off the net then
	if on.Index and not practiceOnly and (sinceIndex >= INDEX_EVERY - 1 or not shooting) then
		local zone = indexTarget(d)
		if zone then
			sinceIndex = 0
			-- A stored Lucky Shot goes off on the next shot whatever the aim: spend it at full power.
			return "shoot", d.lucky > 0 and d.settings.luckyShots ~= false and 0 or zone
		end
	end
	sinceIndex += 1
	if on.Smart or (on.Shoot and on.Practise) then
		return smartPick(d), 0
	end
	return on.Shoot and "shoot" or on.Practise and "practise" or nil, 0
end

task.spawn(function()
	while running do
		local ok, err = pcall(function()
			local move, zone = nextMove()
			if not move then
				step("idle")
				quietShots(false)
				task.wait(0.5)
				return
			end
			quietShots(true)
			if not rootPart() then
				step("idle")
				note("waiting for your character")
				task.wait(1)
			elseif move == "shoot" then
				if not shoot(zone) then
					task.wait(1)
				end
			else
				practise(PRACTICE_CHUNK, function()
					return (on.Smart or on.Practise) and not (on.Boss and bossUp())
				end)
			end
		end)
		if not ok then
			warn("[golf] farm cycle threw:", err)
			task.wait(2)
		end
	end
	quietShots(false)
end)

-- shop -----------------------------------------------------------------------
local refused = {} -- "BuyNet 6" -> when to try it again
local function buy(remote, what, price, label)
	local key = remote .. " " .. tostring(what)
	if os.clock() < (refused[key] or 0) then
		return false
	end
	local got = call(remote, what)
	if got == true then
		note("bought " .. label)
		print(("[golf] bought %s for $%s"):format(label, fmt(price)))
		return true
	end
	refused[key] = os.clock() + REFUSED_WAIT
	note(label .. " was refused")
	warn(("[golf] %s refused: %s"):format(key, tostring(got)))
	return false
end

local function shopPass(d)
	local kit = {}
	for _, row in { { "BuyClub", Economy.clubs, d.club }, { "BuyNet", Economy.nets, d.net } } do
		local tier = row[3] + 1
		local item = row[2][tier]
		if item and not sealed(tier) then
			table.insert(kit, { remote = row[1], tier = tier, price = item.price, name = item.name })
		end
	end
	table.sort(kit, function(a, b)
		return a.price < b.price
	end)
	local kitPrice = kit[1] and kit[1].price or math.huge

	if on.BuyKit and kit[1] and d.money >= kitPrice then
		if buy(kit[1].remote, kit[1].tier, kitPrice, kit[1].name) then
			return
		end
	end
	if on.BuySlots then
		local price, zone = Economy.nextSlot(d.slots)
		local perSlot = Animals.plotIncome(d.animals, d.placed) / math.max(1, #d.placed)
		if price and not sealed(zone) and d.money >= price and (price <= perSlot * SLOT_PAYBACK or price <= kitPrice * FOOD_SHARE) then
			if buy("BuySlot", d.slots + 1, price, "plot slot " .. d.slots + 1) then
				return
			end
		end
	end
	if on.BuyFood then
		local food = Foods.list[Foods.best(d.foods).tier + 1]
		if food and not sealed(food.tier) and d.money >= food.price and food.price <= kitPrice * FOOD_SHARE then
			buy("BuyFood", food.id, food.price, food.name)
		end
	end
end

-- plot -----------------------------------------------------------------------
local function plotPass(d)
	local placed, held = {}, player:GetAttribute("Holding")
	for _, uid in d.placed do
		placed[uid] = true
	end
	local floor, full = plotFloor(d), #d.placed >= Economy.capacity(d)
	local better, weak = false, {}
	for uid, a in d.animals do
		if not placed[uid] and uid ~= held then
			local income = Animals.incomeOf(a)
			if income > floor then
				better = true
			elseif full and not Economy.protected(a) then
				table.insert(weak, uid)
			end
		end
	end
	if on.EquipBest and better then
		call("EquipBest")
		return -- what counts as weak has just changed
	end
	if on.SellWeak then
		local sold = 0
		for i = 1, math.min(10, #weak) do
			if not (running and on.SellWeak) then
				break
			end
			sold += call("Sell", weak[i]) and 1 or 0
			task.wait(0.25)
		end
		if sold > 0 then
			note(("sold %d weak animals"):format(sold))
			print(("[golf] sold %d weak animals, %d left"):format(sold, #weak - sold))
		end
	end
end

local function claimPass(d)
	local today = Rewards.day(workspace:GetServerTimeNow())
	if Rewards.dailyReady(d, today) and os.clock() > (refused.daily or 0) then
		local got = call("ClaimDaily")
		refused.daily = os.clock() + REFUSED_WAIT
		print("[golf] daily reward:", tostring(got))
	end
	if d.missions.day == today then
		for i in d.missions.list do
			if Rewards.missionDone(d, i) then
				local got = call("ClaimMission", i)
				print(("[golf] mission %d: %s"):format(i, tostring(got)))
				task.wait(0.6)
			end
		end
	end
end

task.spawn(function()
	local beat = 0
	while running do
		local ok, err = pcall(function()
			local d = Store.data
			if d then
				shopPass(d)
				if beat % 2 == 0 then
					plotPass(d)
				end
				if on.Claims and beat % 5 == 0 then
					claimPass(d)
				end
			end
		end)
		if not ok then
			warn("[golf] shop / plot pass threw:", err)
		end
		beat += 1
		task.wait(2)
	end
end)

-- watchdog: a parked farm thread cannot report itself
task.spawn(function()
	while running do
		task.wait(5)
		if mark ~= "idle" and os.clock() - markAt > 25 then
			warn(("[golf] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Golf for Animals", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local function toggle(box, idx, text, tip)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = function(state)
			on[idx] = state
		end,
	})
end

local Tab = Window:AddTab("Main", "goal")
local Farm = Tab:AddLeftGroupbox("Farm", "goal")
toggle(Farm, "Smart", "Smart balance", "Shoots or practises, whichever grows your income faster right now. Overrides the two below.")
toggle(Farm, "Shoot", "Auto shoot", "Only perfect shots, about 8s each. The animal goes straight to your plot.")
toggle(Farm, "Practise", "Auto practise", "Only practice swings at your net: about 2.5x the XP of shooting, no animals.")
toggle(Farm, "Boss", "Feed the boss", "While a boss is up, shoots at it whatever else is on. One comes every 15 to 20 minutes.")
toggle(Farm, "Index", "Fill the index", "Aims 1 cycle in " .. INDEX_EVERY .. " at a lower zone that still misses animals: +5% cash and +5% luck per zone. Waits while only Auto practise is on.")
local planLine = Farm:AddLabel("-", true)

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
toggle(Buy, "BuyKit", "Clubs and nets", "The cheaper of the two next tiers as soon as you can pay. 4x XP each.")
toggle(Buy, "BuySlots", "Plot slots", "Buys when an average animal of yours earns the price back within 30 minutes.")
toggle(Buy, "BuyFood", "Food", "Only when it costs under 15% of the next club or net.")

local Plot = Tab:AddRightGroupbox("Plot", "paw-print")
toggle(Plot, "EquipBest", "Equip best", "Puts your best earners on the plot whenever a better one is in the backpack.")
toggle(Plot, "Claims", "Missions and daily", "Claims finished missions and the daily reward.")
toggle(
	Plot,
	"SellWeak",
	"Sell weak animals",
	"Sells backpack animals that earn less than your weakest placed one. Keeps epic and up, secrets, and ruby or better. Cannot be undone."
)

local conns = {}
local function mmss(s)
	s = math.max(0, math.floor(s))
	return ("%d:%02d"):format(s // 60, s % 60)
end
local function bossText()
	local state, now = workspace:GetAttribute("BossState"), workspace:GetServerTimeNow()
	if state == "up" then
		return "UP " .. mmss((workspace:GetAttribute("BossEnds") or now) - now)
	elseif state == "coming" then
		return "in " .. mmss((workspace:GetAttribute("BossAt") or now) - now)
	end
	return "-"
end

local nowNote, nextStrip, shownPlan = "idle", 0, "-"
table.insert(conns, RunService.Heartbeat:Connect(function()
	if pending.now then
		nowNote, pending.now = pending.now, nil
	end
	local t = os.clock()
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	local d = Store.data
	if not d then
		return
	end
	pcall(Window.SetStatus, Window, {
		{ "Level", tostring(d.level) },
		{ "Plot", "$" .. fmt(Animals.plotIncome(d.animals, d.placed)) .. "/s" },
		{ "Shots", ("%d (%d perfect)"):format(stats.shots, stats.perfect) },
		{ "Boss", bossText() },
		{ "Now", nowNote },
	})
	local plan = on.Smart and planText or "-"
	if plan ~= shownPlan then
		shownPlan = plan
		pcall(planLine.SetText, planLine, plan)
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
Window:AddSettingsTab("GolfForAnimals", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	running = false
	table.clear(on)
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
	quietShots(false)
	if dialBefore then
		local zone = dialBefore
		dialBefore = nil
		task.spawn(call, "SetDial", zone)
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().golfAnimalsStop = nil
end)

getgenv().golfAnimalsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().golfAnimalsStop = nil
end
