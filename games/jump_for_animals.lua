--[[ Jump for Animals -- jumps, trains, upgrades and claims on its own (72019867952763)

     JUMP     : a perfect jump with no cutscene, one catch about every 7.5s
     TRAIN    : works the leg press while the next jump recharges, and takes the x2
     WORKSHOP : aims a jump at the biome where a Santa part you need just dropped, builds the toy
     BUY      : leg press first, then the best shoes you can pay, pen slots. Cash only.
     ANIMALS  : equip best, fuse spares, sell the weakest above a bag size you set
     CLAIMS   : playtime, first week, advent, starter missions, bounties, season pass

     Teleports between your leg press and the jump ledge (~50 studs), and to a stand when it has
     business there. Trips over 96 studs are cut into hops; 100 held, longer was not tried.
     Every stop keeps clear of the stands' own pads: stepping on one opens its window.

     How it works (probed through zbridge, 2026-12-19, v1156). Remotes are named "Walk.Start" etc:
       Walk.Start   near the ledge only ("far" otherwise). The server allows 6 studs of slack, the client
                    none, so z -59 starts a jump without the game's own cutscene starting too
       Walk.Begin -> Walk.End(20) -> Walk.Result   the animal is yours at the Result, 1.3s after Begin at
                    the earliest; End works from anywhere
       UseLucky     arms a Lucky Jump you own, only between Begin and End
       Walk.Done    frees you; the next Start is refused "cooldown", <seconds left>, ~6s after the Result
       distance     55.5 x power^0.14, capped by the dial: Settings.Power(n) (0 = all your power)
       Beams.Mount  at your press; refused while a jump is open and while you hold an animal (each catch
                    lands in your hand: Backpack.Hold(0) first). Beams.Tap during a tip = x2
       WorkshopWave (ReplicatedStorage attribute, JSON): what dropped where. Waves come every 300s and last 60s
       from anywhere: EquipBest, Pens.Upgrade("Panel"), playtime, missions, pass, first week, build
       at the stand : Beams.Upgrade, Poles.Buy(tier) (skipping tiers is allowed), Sell, Fuse, Bounty, Advent
     PROBED AND DEAD: a score over 20 (clamped) and a second End (one result), training during a jump,
       mounting from the ledge, shoes / press / sell / bounty from afar.
     NOT WIRED: anything for Robux (Lucky Jump packs, Call Santa, double build, passes, ads), the sleigh
       minigame, codes.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().jumpAnimalsStop() ]]

-- config ---------------------------------------------------------------------
local COOLDOWN = 6.05 -- first guess, Result -> next Start; every refusal corrects it
local LAUNCH = 0.25 -- seconds from Begin to End; the server answers at 1.3s whatever this is
local HOP = 96 -- longest single teleport; a longer trip is cut into hops of this
local HOP_SETTLE = 0.22 -- after a hop, for the server to see it; raise if the log shows many "far"
local PART_SETS = 3 -- stop jumping for a Santa part once you hold this many of it (the recipe changes daily)
local PIG_ROOM = 23 -- keep this far from the walking starter pack pig: 13 opens the shop, it walks 7 a second
local STAND_WAIT = 0.35 -- extra wait at a stand before using it; raise if one says "far"
local TAP_DELAY = 0.5 -- seconds into a tip before the x2 tap (the window is 1.5)
local SHOE_SHARE = 0.5 -- shoes may cost this share of your cash ...
local PAYBACK = 60 -- ... and shoes or pen slots anything you earn back in this many seconds
local FUSE_EVERY = 120 -- seconds between trips to the fusion machine
local FUSE_CHANCE = 0.6 -- fuse only at this chance or better; the spares are used up either way
local FUSE_MAX = 6 -- fusions per trip
local BAG_KEEP = 40 -- sell the weakest above this many animals in the bag; the panel changes it
local SELL_BATCH = 15 -- but only make the trip for at least this many
local REFUSED_WAIT = 45 -- leave a refused purchase or claim alone for this long
local PASS_EVERY = 2 -- seconds between animals / claims passes
local CALL_TIMEOUT = 5 -- a remote that has not answered by now counts as refused
local AFK_EVERY = 240 -- seconds between fake key presses

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local RS = game:GetService("ReplicatedStorage")
local VirtualInput = game:GetService("VirtualInputManager")
local player = Players.LocalPlayer

if getgenv and getgenv().jumpAnimalsStop then
	getgenv().jumpAnimalsStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local R = RS:WaitForChild("Remotes", 10)
local F = RS:WaitForChild("Foundation", 10)
if not R or not F or not R:FindFirstChild("Walk.Start") then
	warn("[jump] this is not Jump for Animals, or it has not loaded: no Walk.Start remote")
	return
end
local Config = require(RS.Config)
local Catalog = require(F.Catalog)
local ClientData = require(F.ClientData)
local Events = require(F.Events)
local Format = require(F.Format)
local Fusion = require(RS.Fusion)
local Workshop = require(RS.Workshop)
local Advent = require(RS.Advent)
local Scripts = player:WaitForChild("PlayerScripts")
local Playtime = require(Scripts.Playtime.State)
local Week = require(Scripts.FirstWeek.Week)
local Missions = require(Scripts.Missions.State)
local Pass = require(Scripts.SeasonPass.State)

local running = true
local on = {} -- every toggle's state, by its Idx
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local stats = { caught = 0, best = 0, bestName = "-", parts = 0 }
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end
local function attr(name)
	return player:GetAttribute(name)
end
local function jitter(s, f)
	return s * (1 + (math.random() * 2 - 1) * (f or 0.25))
end
local function save()
	return ClientData.get()
end
local function income()
	return attr("CashPerSecond") or 0
end
local function money(n)
	return Format.money(n)
end

local function waitFor(test, seconds)
	local t0 = os.clock()
	while not test() do
		if os.clock() - t0 > seconds then
			return false
		end
		task.wait()
	end
	return true
end

-- InvokeServer with a deadline: a call the server never answers must not park a loop.
local function call(name, ...)
	local args, reply = table.pack(...), nil
	task.spawn(function()
		reply = table.pack(pcall(R[name].InvokeServer, R[name], table.unpack(args, 1, args.n)))
	end)
	waitFor(function()
		return reply
	end, CALL_TIMEOUT)
	if reply and reply[1] then
		return reply[2], reply[3]
	end
	return nil, reply and reply[2] or "no answer"
end

local retryAt = {} -- key -> when to try it again
local function due(key, wait)
	if os.clock() < (retryAt[key] or 0) then
		return false
	end
	retryAt[key] = os.clock() + wait
	return true
end
local function ready(key)
	return os.clock() >= (retryAt[key] or 0)
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

local function hopTo(pos)
	for _ = 1, 10 do
		local root = rootPart()
		if not root then
			return false
		end
		local d = pos - root.Position
		if d.Magnitude < 3 then
			return true
		end
		local last = d.Magnitude <= HOP
		root.Anchored = false -- the press seat holds you in place
		player.Character:PivotTo(CFrame.new(last and pos or root.Position + d.Unit * HOP) * root.CFrame.Rotation)
		root.AssemblyLinearVelocity = Vector3.zero
		task.wait(jitter(HOP_SETTLE, 0.15))
	end
	return false
end

-- The stands check where you are, and the server sees a hop late: "far" without the second wait.
local function visit(pos)
	hopTo(pos)
	task.wait(jitter(STAND_WAIT, 0.15))
end

-- The hub stands never move, so a position is kept once seen: streaming can drop the part later.
-- Every spot is inside the server's reach and outside the pad's own ring, which would open its window.
local seen = {}
local function partAt(key, find, fallback)
	if not seen[key] then
		local ok, part = pcall(find)
		seen[key] = ok and part and part.Position or nil
	end
	return seen[key] or fallback
end
local function pressSpot() -- the middle of the press
	local plot = attr("Plot")
	local p = plot and partAt("press" .. plot, function()
		return workspace.Beams.Stations[plot].Ring
	end)
	return p and Vector3.new(p.X, 3.5, p.Z) or nil
end
-- Sits you on the press the way the game does (its own maths: the model's Hip point, facing its right
-- side, held in place), or the training pose plays in mid air beside it. Its window opens when you step
-- into the ring, but not when you arrive from over 12 studs away in one move, so always arrive like that.
local function sit()
	local spot, root = pressSpot(), rootPart()
	if not spot or not root then
		return false
	end
	local hum = root.Parent:FindFirstChildOfClass("Humanoid")
	local at = CFrame.lookAt(spot, spot + Vector3.xAxis)
	local station = workspace.Beams.Stations:FindFirstChild(attr("Plot"))
	local beam = station and station:FindFirstChild("Beam")
	local hip, pad = beam and beam:GetAttribute("Hip"), beam and beam.PrimaryPart
	if typeof(hip) == "Vector3" and pad then
		local pivot = beam:GetPivot()
		local p = pivot * Vector3.new(hip.X, 0, hip.Z)
		local legs = hum.RigType == Enum.HumanoidRigType.R15 and hum.HipHeight + root.Size.Y / 2 or 3
		p = Vector3.new(p.X, pad.Position.Y + pad.Size.Y / 2 + legs, p.Z)
		at = CFrame.lookAt(p, p + pivot.RightVector)
	end
	local away = (root.Position - at.Position).Magnitude
	if root.Anchored and away < 1 then
		return true
	end
	if away < 16 or away > HOP then
		if not hopTo(spot + Vector3.new(0, 0, 20)) then
			return false
		end
	end
	root.Anchored = false
	player.Character:PivotTo(at)
	root.AssemblyLinearVelocity = Vector3.zero
	task.wait(jitter(HOP_SETTLE, 0.15))
	-- held only after the wait: an anchored body stops reporting where it is, and the press then refuses you
	player.Character:PivotTo(at)
	root.Anchored = true
	return true
end
-- Off the machine and out of its ring, for when the farm goes idle.
local function getUp()
	local spot, root = pressSpot(), rootPart()
	if root and root.Anchored then
		root.Anchored = false
		if spot and (root.Position - spot).Magnitude < 6 then
			player.Character:PivotTo(CFrame.new(spot + Vector3.new(0, 0, 9)))
		end
	end
end
-- The starter pack pig patrols x -36..36 beside the ledge and opens the Robux shop within 13 studs of it.
local function pigNear(x)
	local pig = workspace.Map.Hub:FindFirstChild("StarterPig")
	local pad = pig and pig:FindFirstChild("Pad")
	return pad ~= nil and math.abs(pad.Position.X - x) < PIG_ROOM
end
-- The nearest of three places on the ledge that the pig is not at; the last is outside its patrol.
local LEDGE_X = { 40, -20, -56 }
local function ledgeSpot()
	local p, map = pressSpot(), Config.Map
	local from, best = p and p.X or 0, -56
	for _, x in LEDGE_X do
		if not pigNear(x) and math.abs(x - from) < math.abs(best - from) then
			best = x
		end
	end
	return Vector3.new(best, 3.5, map.EdgeLineZ + map.EdgeDepth + 5)
end
local function shoeSpot()
	local plot = attr("Plot")
	local p = plot
		and partAt("shoes" .. plot, function()
			return workspace.PoleShop[plot].Pad
		end)
	return p and Vector3.new(p.X, 3.5, p.Z - 8) or nil
end
local function sellSpot()
	local p = partAt("sell", function()
		return workspace.Sell.Stand.Pad
	end, Vector3.new(73, 2, -54.5))
	return Vector3.new(p.X - 11, 3.5, p.Z + 8.5)
end
local function fuseSpot()
	local p = partAt("fuse", function()
		return workspace.Fusion.Machine.Pad
	end, Vector3.new(-130.4, 0, -57.5))
	return Vector3.new(p.X + 8.4, 3.5, p.Z + 7.5)
end
local function adventSpot()
	local p = partAt("advent", function()
		return workspace.AdventCalendar.Pad
	end, Vector3.new(102, 0, -49.5))
	return Vector3.new(p.X - 2, 3.5, p.Z + 9)
end
local BOUNTY_SPOT = Config.Bounty.At + Vector3.new(10, 3.5, 4.5) -- straight in front is the Robux shop's pad

-- the jump -------------------------------------------------------------------
local answer = {} -- latest payload per Walk event
local conns = {}
for _, name in { "Begin", "Refused", "Result" } do
	table.insert(
		conns,
		R["Walk." .. name].OnClientEvent:Connect(function(a, b)
			answer[name] = { a, b }
		end)
	)
end

local cooldown, nextAt = COOLDOWN, 0
local resultAt = 0

-- The game's own jump (you walked onto the ledge) holds your body and the camera. Tap it through.
local function clearGameJump()
	local gui = player:FindFirstChild("PlayerGui")
	local function busy()
		return gui and gui:FindFirstChild("Walk") ~= nil
	end
	if busy() then
		step("finishing the game's own jump")
		note("finishing the jump you started")
		print("[jump] a jump of the game's own is open, tapping it through")
		for _ = 1, 4 do
			VirtualInput:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
			task.wait(0.1)
			VirtualInput:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
			if
				waitFor(function()
					return not busy()
				end, 9)
			then
				hopTo(ledgeSpot()) -- it lands you back on the strip, which starts the next one
				break
			end
		end
	end
	if attr("Walking") and not busy() then
		R["Walk.End"]:FireServer(20)
		task.wait(1.5)
		R["Walk.Done"]:FireServer()
		waitFor(function()
			return not attr("Walking")
		end, 3)
	end
	return not busy()
end

local function offPress()
	if attr("OnBeam") then
		R["Beams.Dismount"]:FireServer()
	end
end

local function dial(want)
	local s = save().settings
	if s.power == want then
		return true
	end
	R["Settings.Power"]:FireServer(want)
	return waitFor(function()
		return save().settings.power == want
	end, 2)
end

-- Opens, launches and closes one jump. Past Begin it always runs to the end, even when stopped: a jump
-- left open would refuse the next start.
local function jump(label)
	step("jump / to the ledge")
	offPress()
	if not hopTo(ledgeSpot()) then
		return nil
	end
	local far, silent = 0, 0
	repeat
		if not running then
			return nil
		end
		step("jump / start")
		table.clear(answer)
		R["Walk.Start"]:FireServer()
		waitFor(function()
			return answer.Begin or answer.Refused
		end, 1.5)
		local no = answer.Refused
		if answer.Begin then
			break
		elseif no and no[1] == "cooldown" then
			local left = tonumber(no[2]) or 0.5
			if resultAt > 0 and left < 12 then
				cooldown = os.clock() + left - resultAt
			end
			task.wait(left + 0.03 + math.random() * 0.2)
		elseif no and no[1] == "far" then
			far += 1
			task.wait(jitter(0.15))
			if far % 4 == 0 then
				hopTo(ledgeSpot())
			end
		else
			silent += 1
			print("[jump] start not taken:", no and no[1] or "no answer")
			if silent >= 3 then
				clearGameJump()
			end
			task.wait(jitter(1))
		end
		if far + silent > 12 then
			warn(("[jump] the server refuses to start a jump (%d far, %d silent)"):format(far, silent))
			nextAt = os.clock() + 5
			return nil
		end
	until answer.Begin
	if on.Lucky and not label and (save().luckyWalks or 0) > 0 then
		-- only taken while a jump is open. Spends one you own; buying is a Robux prompt, never wired
		label = call("Robux.UseLucky", true) and "lucky jump" or nil
		if not label then
			print("[jump] lucky jump refused")
		end
	end
	task.wait(jitter(LAUNCH, 0.4))
	R["Walk.End"]:FireServer(20)
	if on.Train then
		sit()
	end
	step("jump / result")
	waitFor(function()
		return answer.Result
	end, 5)
	local r = answer.Result and answer.Result[2]
	resultAt = os.clock()
	R["Walk.Done"]:FireServer()
	cooldown = math.max(1, cooldown - 0.04) -- a refusal puts it back; without this it could only grow
	nextAt = resultAt + cooldown + math.random() * 0.3
	waitFor(function()
		return not attr("Walking")
	end, 2)
	if type(r) ~= "table" then
		warn("[jump] no result for a jump")
		return nil
	end
	local record = { id = r.animal, mutation = r.mutation, size = r.size, grow = r.grow }
	local okWorth, worth = pcall(Catalog.incomeOf, record)
	local okName, name = pcall(Catalog.titleOf, record)
	worth, name = okWorth and worth or 0, okName and name or tostring(r.animal)
	stats.caught += 1
	if worth > stats.best then
		stats.best, stats.bestName = worth, name
	end
	if on.Toast then
		pending.toast = ("Caught <b>%s</b>! %s/s"):format(name, money(worth))
	end
	print(("[jump] caught %s in %s%s, %s/s (recharge %.1fs, far %d)"):format(name, tostring(r.biome), label and " (" .. label .. ")" or "", money(worth), cooldown, far))
	return r
end

-- Santa's Workshop -----------------------------------------------------------
-- WorkshopWave: {"recipe":"Day6","w":5992298,"parts":[{"id":"BouncySpring","n":1,"b":"Ocean"}]}
local function readWave()
	local raw = RS:GetAttribute("WorkshopWave")
	if type(raw) ~= "string" then
		return nil
	end
	local ok, wave = pcall(HttpService.JSONDecode, HttpService, raw)
	return ok and type(wave) == "table" and wave or nil
end

-- The biome's dial setting: its middle, or as far into it as your power goes. nil = out of reach.
local function aimAt(biomeId)
	local power = save().balance or 0
	local reach = Catalog.maxDistance(power)
	for i, b in Config.Biomes do
		if b.id == biomeId then
			if b.start * 1.001 >= reach then
				return nil
			end
			local after = Config.Biomes[i + 1]
			local middle = after and (b.start + after.start) / 2 or b.start * 1.5
			return middle >= reach and 0 or math.max(1, math.ceil(Catalog.powerFor(middle)))
		end
	end
	return nil
end

-- Of the parts lying around, the one you own fewest of. tried: part key -> jumps spent on it this wave.
local function pickPart(parts, placed, tried, inReach)
	local best, have
	for _, p in parts do
		local n = placed[p.id] or 0
		if (p.n or 0) > 0 and n < PART_SETS and (tried[p.id] or 0) < 2 and (not have or n < have) and inReach(p.b) then
			best, have = p, n
		end
	end
	return best
end
do
	local parts = { { id = "a", n = 1, b = "x" }, { id = "b", n = 1, b = "x" }, { id = "c", n = 0, b = "x" }, { id = "d", n = 1, b = "far" } }
	local function near(b)
		return b == "x"
	end
	assert(pickPart(parts, { a = 1 }, {}, near).id == "b")
	assert(pickPart(parts, { a = 1 }, { b = 2 }, near).id == "a")
	assert(pickPart(parts, {}, { a = 2, b = 2 }, near) == nil)
	assert(pickPart(parts, { a = PART_SETS, b = PART_SETS }, {}, near) == nil)
end

local triedWave, tried = nil, {}
local function placedNow()
	local _, state = Workshop.current(save().workshop.days, workspace:GetServerTimeNow())
	return state and state.placed or {}
end
local function partWanted()
	local wave = on.Workshop and readWave()
	if not wave or type(wave.parts) ~= "table" then
		return nil
	end
	if wave.w ~= Workshop.at(workspace:GetServerTimeNow()) then
		return nil -- last wave's leftovers
	end
	if wave.w ~= triedWave then
		triedWave = wave.w
		table.clear(tried)
	end
	return pickPart(wave.parts, placedNow(), tried, aimAt)
end
local function getPart(part)
	local mine = save().settings.power or 0 -- your own dial, put back after
	local want = aimAt(part.b)
	tried[part.id] = (tried[part.id] or 0) + 1
	if not want or not dial(want) then
		warn("[jump] could not set the power dial for " .. tostring(part.b))
		return
	end
	note(("jumping to %s for a part"):format(part.b))
	local had = placedNow()[part.id] or 0
	local ok, r = pcall(jump, "for " .. part.id)
	if not dial(mine) then
		warn("[jump] the power dial did not go back to " .. tostring(mine))
	end
	if not ok then
		error(r, 0)
	end
	local got = waitFor(function()
		return (placedNow()[part.id] or 0) > had
	end, 1.5)
	stats.parts += got and 1 or 0
	print(("[jump] part %s in %s: %s"):format(part.id, part.b, got and "GOT IT" or "someone else was first"))
end
-- A jump started just before a wave would still be recharging when it lands: keep this one ready.
local function holdForWave()
	if not on.Workshop then
		return false
	end
	local cycle, left = Workshop.at(workspace:GetServerTimeNow())
	if not cycle then
		return false
	end
	if left < cooldown + 1 then
		return true
	end
	local wave = readWave()
	return left > Config.Workshop.CycleSeconds - 2 and not (wave and wave.w == cycle)
end

-- animals --------------------------------------------------------------------
local function isRoyal(a)
	local kind = Catalog.animal(a.id)
	return not kind or kind.royal ~= nil
end

-- Bag animals weakest first, and the weakest one in the pen (0 while a pen slot is empty).
local function split(list, capacity, worth)
	local bag, placed, floor = {}, 0, math.huge
	for _, a in list do
		local i = worth(a)
		if a.bag then
			table.insert(bag, { uid = a.uid, income = i, record = a })
		else
			placed += 1
			floor = math.min(floor, i)
		end
	end
	table.sort(bag, function(a, b)
		return a.income < b.income
	end)
	return bag, placed < capacity and 0 or floor
end
-- The uids to sell: weakest first, never one that beats the pen, never below `keep`, never a protected one.
local function sellable(bag, floor, keep, protected, cap)
	local out = {}
	for i = 1, #bag - keep do
		if bag[i].income >= floor or #out >= cap then
			break
		end
		if not protected(bag[i].record) then
			table.insert(out, bag[i].uid)
		end
	end
	return out
end
do
	local list = { { uid = 1, i = 5 }, { uid = 2, i = 1, bag = true }, { uid = 3, i = 9, bag = true }, { uid = 4, i = 2, bag = true, keep = true } }
	local function inc(x)
		return x.i
	end
	local function kept(x)
		return x.keep
	end
	local bag, floor = split(list, 1, inc)
	assert(floor == 5 and bag[1].uid == 2 and bag[3].uid == 3)
	assert(#sellable(bag, floor, 0, kept, 9) == 1 and #sellable(bag, floor, 3, kept, 9) == 0)
	assert(#sellable(bag, select(2, split(list, 2, inc)), 0, kept, 9) == 0) -- a pen slot is free: sell nothing
end
local function herd()
	return split(save().animals, Catalog.capacityFor(save().penLevel or 0, player:GetAttributes()), Catalog.incomeOf)
end
local function toSell()
	local bag, floor = herd()
	return sellable(bag, floor, BAG_KEEP, function(a)
		return isRoyal(a) or Catalog.starsOf(a) > 0
	end, Config.Sell.MaxPerSale)
end

local equipAt, equippedFor = 0, nil
local function equipPass()
	local bag, floor = herd()
	local top = bag[#bag]
	if not on.EquipBest or not top or top.income <= floor or os.clock() < equipAt then
		return
	end
	-- the same animal still waiting after an equip means the game will not place it: slow down
	equipAt = os.clock() + (equippedFor == top.uid and 60 or 5)
	equippedFor = top.uid
	local before = income()
	local ok, why = call("Backpack.EquipBest")
	task.wait(0.6)
	if ok then
		print(("[jump] equipped best: %s/s -> %s/s"):format(money(before), money(income())))
	else
		print("[jump] equip best refused:", tostring(why))
	end
end

local function fusePick()
	for _, s in Fusion.species(save().animals) do
		if s.ready then
			local fodder = Fusion.autoFill(s.best, {}, Fusion.sparesFor(s.copies, s.best), false)
			if #fodder > 0 then
				local odds = Fusion.odds(s.best, fodder)
				if odds.chance >= FUSE_CHANCE then
					return s.best, fodder, odds.chance
				end
			end
		end
	end
	return nil
end

-- buying ---------------------------------------------------------------------
local function buyPress() -- called at the press
	local up = Catalog.nextUpgrade("beam", save())
	if not on.BuyPress or not up or up.price > save().cash or not ready(up.key) then
		return
	end
	offPress() -- refused or not while training, this way it never matters
	R["Beams.Upgrade"]:FireServer()
	local got = waitFor(function()
		return save().beamTier >= up.tier
	end, 1.5)
	if got then
		note("bought leg press " .. up.tier)
		print(("[jump] bought leg press %d for %s"):format(up.tier, money(up.price)))
	else
		due(up.key, REFUSED_WAIT)
		warn(("[jump] leg press %d was refused"):format(up.tier))
	end
	task.wait(jitter(0.6)) -- the server takes 2 a second
end

local function spendable(price, share)
	local cash = save().cash
	return price <= cash and (price <= cash * share or price <= income() * PAYBACK)
end
local function shoeToBuy() -- the best pair you can pay: skipping the ones between is allowed
	local owned = 1
	for _, tier in save().poles do
		owned = math.max(owned, tier)
	end
	for tier = #Config.Poles.Tiers, owned + 1, -1 do
		if spendable(Config.Poles.Tiers[tier].price, SHOE_SHARE) then
			return tier
		end
	end
	return nil
end
local function penPass()
	local level = save().penLevel or 0
	local price = Config.Pens.UpgradePrices[level + 1]
	if not on.BuyPen or not price or not spendable(price, SHOE_SHARE) or not ready("pen" .. level) then
		return
	end
	R["Pens.Upgrade"]:FireServer("Panel")
	if waitFor(function()
		return (save().penLevel or 0) > level
	end, 2) then
		note("bought pen slots")
		print(("[jump] bought pen level %d for %s"):format(level + 1, money(price)))
	else
		due("pen" .. level, REFUSED_WAIT)
		warn(("[jump] pen level %d was refused"):format(level + 1))
	end
end

-- errands: everything that needs you at a stand, one per jump cooldown ---------
local function today()
	return (Advent.at(workspace:GetServerTimeNow()))
end
local function bountyReady()
	local b = save().bounties
	for i, poster in b and b.list or {} do
		if poster.state == 1 and ready("bounty" .. i) then
			return i
		end
	end
	return nil
end
local ERRANDS = {
	{
		name = "bounty",
		want = function()
			return on.Bounties and not pigNear(BOUNTY_SPOT.X) and bountyReady()
		end,
		run = function(i)
			visit(BOUNTY_SPOT)
			due("bounty" .. i, 60)
			local ok, pay = call("Bounty.Claim", i)
			print(("[jump] bounty %d: %s"):format(i, ok and "claimed " .. money(type(pay) == "table" and pay.cash or 0) or tostring(pay)))
		end,
	},
	{
		name = "advent door",
		want = function()
			local day = today()
			return on.Gifts and Advent.door(day) and not Advent.opened(save(), day) and ready("advent") and day
		end,
		run = function(day)
			visit(adventSpot())
			due("advent", 600)
			local ok, why = call("Advent.Claim", day)
			print(("[jump] advent door %d: %s"):format(day, ok and "opened" or tostring(why)))
		end,
	},
	{
		name = "shoes",
		want = function()
			return on.BuyShoes and shoeSpot() and ready("shoes") and shoeToBuy()
		end,
		run = function(tier)
			visit(shoeSpot())
			local ok, why = call("Poles.Buy", tier)
			due("shoes", ok and 5 or REFUSED_WAIT)
			if ok then
				note("bought " .. Config.Poles.Tiers[tier].name)
				print(("[jump] bought shoes %d (%s) for %s"):format(tier, Config.Poles.Tiers[tier].name, money(Config.Poles.Tiers[tier].price)))
			else
				warn(("[jump] shoes %d refused: %s"):format(tier, tostring(why)))
			end
		end,
	},
	{
		name = "fuse",
		want = function()
			return on.Fuse and ready("fuse") and fusePick()
		end,
		run = function()
			due("fuse", FUSE_EVERY)
			visit(fuseSpot())
			for _ = 1, FUSE_MAX do
				local best, fodder, chance = fusePick()
				if not best or not running then
					break
				end
				local uids = {}
				for i, a in fodder do
					uids[i] = a.uid
				end
				local ok, got = call("Fusion.Fuse", best.uid, uids)
				if not ok then
					print("[jump] fuse refused:", tostring(got))
					break
				end
				local won = type(got) == "table" and got.ok
				print(("[jump] fused %s with %d spares at %d%%: %s"):format(best.id, #uids, chance * 100, won and "+" .. tostring(got.gain) .. " star" or "no star"))
				task.wait(jitter(0.5))
			end
		end,
	},
	{
		name = "sell",
		want = function()
			if not on.SellWeak or not ready("sell") then
				return nil
			end
			local uids = toSell()
			return #uids >= SELL_BATCH and uids or nil
		end,
		run = function(uids)
			due("sell", 10)
			visit(sellSpot())
			local ok, why = call("Sell.Sell", uids)
			print(("[jump] sell %d: %s"):format(#uids, ok and tostring(why) or "refused, " .. tostring(why)))
			note(ok and ("sold %d weak animals"):format(#uids) or "the sell stand refused")
		end,
	},
}
local function errand()
	for _, e in ERRANDS do
		local ok, what = pcall(e.want)
		if not ok then
			if due("warn " .. e.name, 60) then
				warn(("[jump] %s check threw: %s"):format(e.name, tostring(what)))
			end
		elseif what then
			step("errand " .. e.name)
			note(e.name)
			offPress()
			e.run(what)
			return true
		end
	end
	return false
end

-- claims: from anywhere, refused only while a jump is open -----------------------
local function claim(label, key, name, ...)
	if attr("Walking") or not due(key, 30) then
		return false
	end
	local ok, what = call(name, ...)
	print(("[jump] %s: %s"):format(label, ok and "claimed" or "refused " .. tostring(what)))
	if ok then
		note("claimed " .. label)
	end
	task.wait(jitter(0.8))
	return ok
end
local function claimPass()
	if on.Gifts then
		for i in Config.PlaytimeRewards.Rewards do
			if Playtime.look(i) == "ready" then
				claim("playtime gift " .. i, "gift" .. i, "Playtime.Claim", i)
			end
		end
		if Week.ready() then
			claim("first week day", "week", "FirstWeek.Claim")
		end
		if Missions.phase() == "ready" then
			claim("starter missions", "missions", "Missions.Claim")
		end
		if (attr("AwayPay") or 0) > 0 and due("away", 30) then
			R["Pens.Collect"]:FireServer()
			print("[jump] collected the away cash")
		end
	end
	if on.Pass then
		for _, kind in { "Hourly", "Daily" } do
			for _, q in Pass.quests(kind) do
				if q.done and not q.claimed then
					claim(kind .. " quest " .. q.stat, kind .. q.index, "SeasonPass.ClaimQuest", kind, q.index)
				end
			end
		end
		if Pass.tierClaim() then
			claim("pass rewards", "pass", "SeasonPass.ClaimAll")
		end
	end
	if on.Workshop then
		local recipe, state = Workshop.current(save().workshop.days, workspace:GetServerTimeNow())
		if recipe and state and Workshop.sets(recipe, state) >= 1 then
			claim("the " .. recipe.name, "build", "Workshop.Build")
		end
	end
end

-- farm -----------------------------------------------------------------------
local mountFails, tipSeen = 0, nil
local function train(untilAt)
	if Catalog.atMax(save().balance) then
		note("MAX power, nothing left to train")
		task.wait(0.5)
		return
	end
	if not sit() then
		note("waiting for your plot")
		task.wait(0.5)
		return
	end
	buyPress()
	step("training")
	if not attr("OnBeam") then
		if (attr("Holding") or 0) > 0 then
			call("Backpack.Hold", 0)
		end
		if call("Beams.Mount") then
			mountFails = 0
			waitFor(function()
				return attr("OnBeam")
			end, 1)
		else
			mountFails += 1
			if mountFails == 12 then
				warn("[jump] the leg press does not take us, holding:", tostring(attr("Holding")))
			end
			task.wait(jitter(0.6)) -- the server takes 2 a second
			return
		end
	end
	local delay = jitter(TAP_DELAY, 0.3)
	repeat
		local tip = attr("BalanceTip")
		if tip and tip ~= tipSeen and workspace:GetServerTimeNow() - tip >= delay then
			tipSeen = tip
			delay = jitter(TAP_DELAY, 0.3)
			R["Beams.Tap"]:FireServer()
		end
		task.wait(0.05)
	until os.clock() >= untilAt or not running or not on.Train or not attr("OnBeam")
end

local BODY = { "Jump", "Train", "Workshop", "BuyPress", "BuyShoes", "Fuse", "SellWeak", "Bounties", "Gifts" }
local function bodyWanted()
	for _, k in BODY do
		if on[k] then
			return true
		end
	end
	return false
end
local function farmStep()
	if not bodyWanted() then
		if mark ~= "idle" then
			offPress()
			getUp()
			note("idle")
		end
		step("idle")
		task.wait(0.3)
		return
	end
	if not rootPart() then
		step("no character")
		note("waiting for your character")
		task.wait(0.5)
		return
	end
	local gui = player:FindFirstChild("PlayerGui")
	if attr("Walking") or gui and gui:FindFirstChild("Walk") then
		if not clearGameJump() then
			task.wait(1)
			return
		end
	end
	if os.clock() >= nextAt - 0.25 then
		local part = partWanted()
		if part then
			getPart(part)
			return
		elseif on.Jump and not holdForWave() then
			note("jumping")
			jump()
			return
		end
	end
	local left = nextAt - os.clock()
	if (left > 2 or not on.Jump) and errand() then
		return
	end
	if on.Train then
		if not on.Jump or left > 0.6 then
			note(on.Jump and "training until the next jump" or "training")
		end
		train(left > 0.6 and nextAt - 0.3 or os.clock() + 0.7)
	elseif on.BuyPress and not on.Train and Catalog.nextUpgrade("beam", save()) then
		local up = Catalog.nextUpgrade("beam", save())
		if up.price <= save().cash and ready(up.key) and (left > 1.5 or not on.Jump) and sit() then
			buyPress()
			getUp()
		end
		task.wait(0.2)
	else
		step("waiting")
		task.wait(0.1)
	end
end

task.spawn(function()
	while running do
		local ok, err = pcall(farmStep)
		if not ok then
			warn("[jump] farm step threw:", err)
			task.wait(2)
		end
	end
end)

-- equip, pen and claims: none of these move the character
task.spawn(function()
	while running do
		for _, row in { { "equip", equipPass }, { "pen", penPass }, { "claims", claimPass } } do
			if running then
				local ok, err = pcall(row[2])
				if not ok and due("warn " .. row[1], 60) then
					warn(("[jump] %s pass threw:"):format(row[1]), err)
				end
			end
		end
		task.wait(jitter(PASS_EVERY))
	end
end)

-- anti-AFK: press a key nothing is bound to
task.spawn(function()
	while running do
		pcall(function()
			VirtualInput:SendKeyEvent(true, Enum.KeyCode.F13, false, game)
			task.wait(0.1)
			VirtualInput:SendKeyEvent(false, Enum.KeyCode.F13, false, game)
		end)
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
		if mark ~= "idle" and os.clock() - markAt > 40 then
			warn(("[jump] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
			task.wait(15)
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Jump for Animals", statusBar = true })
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
		Callback = function(state)
			on[idx] = state
		end,
	})
end

local Tab = Window:AddTab("Main", "rabbit")
local Farm = Tab:AddLeftGroupbox("Farm", "rabbit")
toggle(Farm, "Jump", "Auto jump", "A perfect jump with no cutscene, one catch about every 7.5s.")
toggle(Farm, "Train", "Auto train", "Trains on your leg press and takes the x2. With Auto jump on it trains between the jumps.")
toggle(Farm, "Workshop", "Santa's Workshop parts", "Every 5 minutes: jumps to the biome where a part dropped, if your power reaches it, and builds the toy when you have all five.")
toggle(Farm, "Lucky", "Use Lucky Jumps", "Uses the Lucky Jumps you already own, one per jump. Never buys any.")
on.Toast = true -- Default = true does not fire the callback
Farm:AddToggle("Toast", {
	Text = "Show what I caught",
	Tooltip = "A message for each catch: animal and income.",
	Default = true,
	Callback = function(state)
		on.Toast = state
	end,
})

local Buy = Tab:AddRightGroupbox("Buy", "shopping-cart")
toggle(Buy, "BuyPress", "Leg press", "The next one as soon as you can pay: power decides how far you jump. Cash only.")
toggle(Buy, "BuyShoes", "Shoes", "The best pair for up to half your cash; skips the pairs between. Better odds of rare animals.")
toggle(Buy, "BuyPen", "Pen slots", "Two more animals earning per level, for up to half your cash.")

local Pets = Tab:AddRightGroupbox("Animals", "paw-print")
toggle(Pets, "EquipBest", "Equip best", "Puts your best earners in the pen whenever the bag holds a better one.")
toggle(Pets, "Fuse", "Fuse spares", "Feeds bag duplicates to the best one of the same animal, at 60% chance or better. A star doubles its income. The spares are used up either way.")
toggle(Pets, "SellWeak", "Sell the weakest", "Sells bag animals that earn less than the weakest in your full pen. Never ones with stars or event pets. Cannot be undone.")
Pets:AddInput("BagKeep", {
	Text = "Keep in the bag",
	Tooltip = "Sells only above this many animals.",
	Default = tostring(BAG_KEEP),
	Numeric = true,
	Finished = true,
	Callback = function(value)
		BAG_KEEP = math.floor(math.clamp(tonumber(value) or 40, 0, 1000))
	end,
})

local Claims = Tab:AddLeftGroupbox("Claims", "gift")
toggle(Claims, "Gifts", "Gifts and dailies", "Playtime gifts, first week, today's advent door, starter missions, away cash.")
toggle(Claims, "Bounties", "Bounties", "Collects from the Bounty Hunter once you caught the animal.")
toggle(Claims, "Pass", "Season pass", "Claims finished quests and the rewards they unlock.")

local nowNote, nextStrip = "idle", 0
table.insert(
	conns,
	RunService.Heartbeat:Connect(function()
		if pending.now then
			nowNote, pending.now = pending.now, nil
		end
		if pending.toast then
			local text = pending.toast
			pending.toast = nil
			pcall(function()
				Events.Toast:Fire(text, "Reward")
			end)
		end
		local t = os.clock()
		if t < nextStrip then
			return
		end
		nextStrip = t + 0.5
		local d = save()
		pcall(Window.SetStatus, Window, {
			{ "Power", Format.number(d and d.balance or 0) },
			{ "Income", money(income()) .. "/s" },
			{ "Caught", ("%d (best %s, %s/s)"):format(stats.caught, stats.bestName, money(stats.best)) },
			{ "Parts", tostring(stats.parts) },
			{ "Now", nowNote },
		})
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("JumpForAnimals", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running = false
	table.clear(on)
	-- a jump past its start still closes itself, and needs these for up to 5s
	task.delay(7, function()
		for _, c in conns do
			c:Disconnect()
		end
	end)
	offPress()
	getUp()
end

Library:OnUnload(function()
	stopAll()
	getgenv().jumpAnimalsStop = nil
end)

getgenv().jumpAnimalsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().jumpAnimalsStop = nil
end
