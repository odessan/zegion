--[[ Snipe for Animals -- hunt the best animal in range, train range between shots, equip best, sell, auto buy (134649509355224)

     HUNT    : Remotes.HerdShoot(herdId, false), standing on the shooting line. Game version 1085 added the
               second argument (LuckySnipeSwitch.isOn(): true spends a Robux Lucky Snipe charge); the old
               one-argument shot gets no reply at all, not even a refusal (2026-12-05). The line is
               the ScopeZone part at Spawn, Z=24.
               Off the line the server answers HerdRefused(id, "Line"). Past your scope edge it answers "Far":
               the edge is ScopeReach.edge(ScopeZoom), and ScopeZoom grows with ScopePoints. Targets come from
               HerdList(stage) (every herd of a stage, rendered or not) and Herd.pose; lanes sit at a fixed Z,
               so "in range" is entry Z < edge. The pick is the best Eggs.petCash in range, x UNSEEN_WEIGHT for a
               species not in UnlockedAnimals yet (index trails pay a % per finished stage). Cash per pet is
               the whole value curve: Horse 6/s (stage 1), Giraffe 410 (stage 3), Cobra 6800 (stage 5).
               RARITY  : only the tiers ticked (Eggs.TierOrder, Eggs.tierOf) are shot; "Pick by Rarest" takes
               the highest Eggs.TierRank in range first, cash breaking ties. Nothing ticked in range: it trains.
               2026-12-05, Epic + Legendary, Rarest: 8 catches in 66s, all Legendary unless none was in range.
               After a catch the server refuses every shot ("Wait") for Herd.killLockFor(...) = 4-12s (12s
               after a size-10 Silver Sheep, measured 2026-12-05). A fired HerdShoot skips the game's cutscene
               and the trip home: the client only plays them for shots its own fire() made.
     TRAIN   : stand on your AfkStation (workspace.AfkStations[UserId].Origin): the server sets AfkTraining
               itself after ~1.2s and pays Gain ScopePoints every 0.5s from ~3s in. Leaving ends it. With both
               on, the hunt trains through each kill lock (a lock shorter than TRAIN_MIN waits on the line).
               Points needed per stage (start of its lane band): 3: 607, 4: 2.6K, 5: 12.6K, 6: 43K, 7: 170K.
               x2: the server puts the next tap bubble's time in PlayerGui.Private.AfkTapAt (every 4-5.5s);
               AfkBoost() at or after it sets AfkBoostUntil and points tick every 0.25s for ~1.3s (4 of 4),
               before it nothing (about +30% points). Taken every training tick: 7 boosts in 45s live.
     LUCKY   : off by default. HerdShoot(id, true) spends one Lucky Snipe you own (a Robux product: Gold /
               Ruby / Rainbow, size 5-30) when the game's own switch is on (LuckySnipeOff unset). Sent only
               with charges > 0; true with 0 charges caught a normal Silver BoneDragon. A real spend is
               UNTESTED (0 charges owned on 2026-12-05): the first one prints "first Lucky Snipe charge".
     PETS    : EggAction("EquipBest") from anywhere ($31/s -> $78/s on the first try). SELL: EggAction("SellAll")
               sells every pet not equipped and not NoSell, only once the pen (MaxEquipped) is full.
     BUY     : one buy per pass, the cheapest affordable of those on. Training target: AfkUpgrade() from
               anywhere (Wood -> Straw, $1.5K, 2x points). Guns: GunShopBuy(id) only standing on
               GunShopPad ("Walk up to the shop!" otherwise); a bought gun equips itself; guns are luck dice.
               Farm: FarmUpgrade() (more pen slots, Eggs.penHolds).
     INDEX   : ClaimTrail(stageName) for every AnimalIndex.claimable stage (a finished stage's % boost).

     SCOPE   : landing on the line makes the game's ScopeZone turn its scope on ~1-2s later, and only its own
               catch / travel flow turns it off: leaving by teleport kept the scope camera up at the station
               (Scriptable, WalkSpeed 0, "SHOOT AN ANIMAL!" aimed at the gun shop). Scope.exit() every training
               tick and on stop: 40 of 107 station samples scoped before, 0 of 128 after (2026-12-05).
               Hunt alone keeps you on the line, so the scope stays up and looks frozen (no reveal plays for a
               fired shot): every catch shows in the game's own Toast instead. The server never checks the
               scope, only the line, so "Hide the scope view" (on by default) closes it on Scope.Changed:
               hunt only 30s, scope 0/117 samples, 3 catches; hunt + train 40s, 0/158, 4 catches.

     Movement: teleport (PivotTo, like the game's own Travel.stand) between the line, the station and the
     gun pad, glide fallback. Z.moves 2026-12-05: glide held to 3000 studs/s, hop kept to 40.

     Probed and dead (do not re-probe):
       HerdShoot off the line            "Line"
       HerdShoot past the edge           "Far" (server-side, not just the client's tooFar)
       a second shot inside the lock     "Wait", every 0.35s for 12s
       AfkBoost before AfkTapAt          no attribute change (the bubble is not due yet; see TRAIN x2)
       GunShopBuy off the pad            "Walk up to the shop!"
     Not wired: buying Lucky Snipes (Robux) or LuckySnipeSwitch (the game's own switch), FreeChestClaim (asks to join a
       group), OfflineEarnings (the game claims it itself), Bounty (ReachStage 5+, untested), RedeemCode (no
       codes known), EquipTrail (the boost sums every claimed trail; equipping is cosmetic), every Dev* remote.
     Checklist remotes: ClaimTrail2 / EquipTrail2 / GunShopBuy2 / GunShopEquip2 are decompiler aliases of
       ClaimTrail / EquipTrail / GunShopBuy / GunShopEquip (a buy equips itself). ScopeUse("EquipBest" /
       "Sell" / "SellAll") are the recon misreading Inventory.send, which is EggAction. Bounty("Reroll"),
       OfflineEarnings("claim"), Dev*: see Not wired.

     RightControl opens / closes the panel (so does the Zegion logo). Stop: getgenv().snipeAnimalsStop() ]]

-- config ---------------------------------------------------------------------
local EDGE_MARGIN = 4 -- studs inside the edge a target must be; 2 drew one "Far" at 3 inside (pose vs server Z)
local UNSEEN_WEIGHT = 4 -- a new species counts this many times its cash when picking a target
local SHOT_REPLY = 3 -- seconds to wait for HerdKill / HerdRefused after a shot
local LOCK_PAD = 0.3 -- added to the computed kill lock before the next shot; grows by itself on a "Wait"
local LOCK_PAD_MAX = 4
local TRAIN_MIN = 4 -- a lock shorter than this is waited on the line (a station visit costs ~3s of intro)
local IDLE_TRAIN = 6 -- no target in range: train this long before looking again
local ARRIVE = 6 -- studs from a target position that count as arrived
local GLIDE_SPEED = 1500 -- studs/s for the glide fallback (3000 held in the measurement)
local PETS_EVERY = 2
local SHOP_EVERY = 2
local SHOP_BACKOFF = 10 -- a buy the server did not reflect is not retried for this long
local INDEX_EVERY = 20
local WATCHDOG = 45

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local player = Players.LocalPlayer

if getgenv and getgenv().snipeAnimalsStop then
	getgenv().snipeAnimalsStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[snipe]", ...)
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

-- world ----------------------------------------------------------------------
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 15)
local Shared = ReplicatedStorage:WaitForChild("Shared", 15)
local Client = player:WaitForChild("PlayerScripts"):WaitForChild("Client", 15)
if not (Remotes and Shared and Client and Remotes:FindFirstChild("HerdShoot")) then
	warn("[snipe] Remotes.HerdShoot not found: not Snipe for Animals, or the game changed")
	return
end
local R = {
	shoot = Remotes.HerdShoot,
	list = Remotes:WaitForChild("HerdList"),
	kill = Remotes:WaitForChild("HerdKill"),
	refused = Remotes:WaitForChild("HerdRefused"),
	egg = Remotes:WaitForChild("EggAction"),
	afkUp = Remotes:WaitForChild("AfkUpgrade"),
	afkBoost = Remotes:WaitForChild("AfkBoost"),
	gunBuy = Remotes:WaitForChild("GunShopBuy"),
	farmUp = Remotes:WaitForChild("FarmUpgrade"),
	scopeUse = Remotes:WaitForChild("ScopeUse"),
	claimTrail = Remotes:WaitForChild("ClaimTrail"),
}
local ScopeReach = require(Shared.ScopeReach)
local Herd = require(Shared.Herd)
local Eggs = require(Shared.Eggs)
local Clock = require(Shared.Clock)
local AfkStation = require(Shared.AfkStation)
local GunShop = require(Shared.GunShop)
local Farm = require(Shared.Farm)
local AnimalIndex = require(Shared.AnimalIndex)
local LuckySnipe = require(Shared.LuckySnipe)
local useLucky = false -- the panel's "Use Lucky Snipe charges"; charges are Robux-bought, never bought here
local Inventory = require(Client:WaitForChild("Inventory"))
local Scope = require(Client:WaitForChild("Scope"))
-- a fired HerdShoot skips the game's catch reveal, so the screen never changes: show each catch in its own toast
local okToast, Toast = pcall(require, Client:WaitForChild("Toast", 5))
local function toast(msg)
	if okToast and type(Toast) == "table" and Toast.show then
		pcall(Toast.show, msg, Toast.Good)
	end
end

-- the game turns its scope on when you land on the line and only turns it off in its own catch / travel
-- flow; a teleport away leaves the scope camera up (Scriptable, WalkSpeed 0) aimed from wherever you are
local function leaveScope()
	if Scope.isActive() then
		pcall(Scope.exit)
	end
end

local function money()
	return player:GetAttribute("Money") or 0
end
local function fmt(n)
	n = tonumber(n) or 0
	local units = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc" }
	local i = 1
	while math.abs(n) >= 1000 and i < #units do
		n /= 1000
		i += 1
	end
	return (i == 1 and "%d%s" or "%.2f%s"):format(n, units[i])
end
assert(fmt(999) == "999" and fmt(1500) == "1.50K" and fmt(2.5e9) == "2.50B", "fmt")

local function root()
	local ch = player.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
	if hum and hrp and hum.Health > 0 then
		return hrp, hum, ch
	end
	return nil, nil, nil
end

-- the game's own Travel.stand lifts the pivot by HipHeight + half the root
local function standOn(pos)
	local hrp, hum = root()
	if not hrp then
		return nil
	end
	return pos + Vector3.new(0, hum.HipHeight + hrp.Size.Y / 2, 0)
end

local function glide(target)
	local hrp = root()
	if not hrp then
		return false
	end
	local t0 = os.clock()
	while os.clock() - t0 < 5 do
		hrp = root()
		if not hrp then
			return false
		end
		local d = target - hrp.Position
		if d.Magnitude < 1 then
			break
		end
		local dt = RunService.Heartbeat:Wait()
		local stepLen = math.min(d.Magnitude, GLIDE_SPEED * dt)
		hrp.CFrame = CFrame.new(hrp.Position + d.Unit * stepLen) * hrp.CFrame.Rotation
		hrp.AssemblyLinearVelocity = Vector3.zero
	end
	return true
end

-- teleport first (the game PivotTo's you onto the line itself), glide when the server pulls it back
local function moveTo(groundPos)
	local target = standOn(groundPos)
	if not target then
		return false
	end
	local hrp, _, ch = root()
	if (hrp.Position - target).Magnitude < ARRIVE then
		return true
	end
	ch:PivotTo(CFrame.new(target) * hrp.CFrame.Rotation)
	hrp.AssemblyLinearVelocity = Vector3.zero
	task.wait(0.3)
	hrp = root()
	if hrp and (hrp.Position - target).Magnitude < ARRIVE then
		return true
	end
	first("teleport pulled back: gliding", hrp and tostring(hrp.Position))
	glide(target)
	task.wait(0.2)
	hrp = root()
	return hrp ~= nil and (hrp.Position - target).Magnitude < ARRIVE
end

-- one owner of the character at a time: the farm, or a shop errand. The farm re-takes the body the moment it
-- frees it, so it also stands aside while an errand waits (`low`), or the errand never gets a turn
local bodyBusy, errandsWaiting = false, 0
local function withBody(fn, low)
	if not low then
		errandsWaiting += 1
	end
	while bodyBusy or (low and errandsWaiting > 0) do
		task.wait(0.1)
	end
	if not low then
		errandsWaiting -= 1
	end
	bodyBusy = true
	local ok, a, b = pcall(fn)
	bodyBusy = false
	if not ok then
		warn("[snipe] errand threw:", a)
		return nil
	end
	return a, b
end

local function linePart()
	return ScopeReach.lines()[1]
end
local function onLine()
	local part, hrp = linePart(), root()
	if not (part and hrp) then
		return false
	end
	local p = part.CFrame:PointToObjectSpace(hrp.Position)
	return math.abs(p.X) <= part.Size.X / 2 - 1 and math.abs(p.Z) <= part.Size.Z / 2 - 1
end
local function toLine()
	if onLine() then
		return true
	end
	local part = linePart()
	if not part then
		return false
	end
	return moveTo((ScopeReach.lineOf(part)))
end

local function myStation()
	local folder = workspace:FindFirstChild("AfkStations")
	return folder and folder:FindFirstChild(tostring(player.UserId))
end
local stats = { shots = 0, caught = 0, refused = 0, sold = 0, bought = 0, trails = 0, boosts = 0, lucky = 0, best = "-" }

local function training()
	return player:GetAttribute("AfkTraining") == true
end

-- the x2 bubble: the server writes the next bubble's time into PlayerGui.Private.AfkTapAt; AfkBoost at or after it
-- sets AfkBoostUntil (+~1.3s of points every 0.25s), before it does nothing. One per AfkTapAt value
local lastTapAt = nil
local function tapBoost()
	local priv = player.PlayerGui:FindFirstChild("Private")
	local at = priv and priv:GetAttribute("AfkTapAt")
	if type(at) == "number" and at ~= lastTapAt and Clock.now() >= at + 0.1 then
		lastTapAt = at
		R.afkBoost:FireServer()
		stats.boosts += 1
	end
end

-- the server only checks that you stand on the line, never the scope (2 catches with it closed, 2026-12-05)
local hideScope = true
local function toStation()
	leaveScope()
	local st = myStation()
	local origin = st and st:GetAttribute("Origin")
	if typeof(origin) ~= "CFrame" then
		first("no AfkStation origin")
		return false
	end
	return moveTo(origin.Position)
end

local function reach()
	return ScopeReach.edge(ScopeReach.zoomOf(player)) or 0
end
local function stageCount()
	local n = 0
	local stages = workspace:FindFirstChild("Stages")
	for _, s in stages and stages:GetChildren() or {} do
		local i = tonumber(s.Name:match("^Stage(%d+)$"))
		if i and i > n then
			n = i
		end
	end
	return n
end

local function unlocked()
	local set = {}
	for name in string.gmatch(tostring(player:GetAttribute("UnlockedAnimals") or ""), "[^,]+") do
		set[name] = true
	end
	return set
end

-- hunt -----------------------------------------------------------------------
local dead = {} -- herd ids the server refused for good (Far / Gone / Yours)
local lockUntil = 0
-- killLockFor's second argument is not on the wire: the computed lock ran ~1.5s short on a size-1 catch,
-- so the pad learns from each early "Wait"
local lockPad, lastLockAt = LOCK_PAD, 0
local replies = {} -- herdId -> { kind, ... } from the server events
local conns = {}

table.insert(
	conns,
	R.kill.OnClientEvent:Connect(function(id, uid, animal, size, mutation, mystery, _pet, _faces, _snipe, seen)
		if uid ~= player.UserId then
			return
		end
		replies[id] = { "kill", animal, tonumber(size) or 1, mutation, mystery == true, seen == true }
	end)
)
table.insert(
	conns,
	R.refused.OnClientEvent:Connect(function(id, why)
		replies[id] = { "refused", tostring(why) }
	end)
)

-- the Rarities dropdown's picks, copied (never aliased: the dropdown mutates its own table in place)
local rarityOn = {}
for _, t in Eggs.TierOrder do
	rarityOn[t] = true
end
local pickRarest = false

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

local function bestTarget()
	local edge = reach() - EDGE_MARGIN
	local seen = unlocked()
	local now = Clock.now()
	local best, bestRank, bestScore, bestZ = nil, -1, -1, 0
	for i = 1, stageCount() do
		local st = workspace.Stages:FindFirstChild("Stage" .. i)
		local startZ = st and st:GetAttribute("StartZ")
		if typeof(startZ) == "number" and startZ < edge then
			local ok, list = pcall(R.list.InvokeServer, R.list, i)
			if ok and type(list) == "table" then
				for _, e in list do
					if type(e) == "table" and e.Id and not dead[e.Id] and Eggs.isAnimal(e.Name) then
						local okPose, cf = pcall(Herd.pose, e, now)
						local z = (okPose and typeof(cf) == "CFrame") and cf.Position.Z or e.Z
						local tier = Eggs.tierOf(e.Name)
						if typeof(z) == "number" and z < edge and rarityOn[tier] then
							-- Rarest: tier first, cash breaks ties; Cash: tier ignored
							local rank = pickRarest and (Eggs.TierRank[tier] or 0) or 0
							local score = (Eggs.petCash(e.Name) or 0) * (seen[e.Name] and 1 or UNSEEN_WEIGHT)
							if rank > bestRank or (rank == bestRank and score > bestScore) then
								best, bestRank, bestScore, bestZ = e, rank, score, z
							end
						end
					end
				end
			end
		end
	end
	return best, bestZ
end

-- one shot from the line; returns "kill" / "wait" / "none" / "retry"
local function shootOnce(alive)
	step("farm", "to line")
	if not toLine() then
		say("can't reach the shooting line")
		task.wait(1)
		return "retry"
	end
	step("farm", "pick")
	local target, z = bestTarget()
	if not target then
		return "none"
	end
	if not alive() then
		return "retry"
	end
	replies[target.Id] = nil
	stats.shots += 1
	step("farm", "shoot")
	-- second arg is the Lucky Snipe switch (game 1085+): true spends a charge you own (true with 0 charges is a
	-- normal shot, 2026-12-05); without the argument the server stays silent
	local charges = LuckySnipe.owned(player)
	local lucky = useLucky and charges > 0 and LuckySnipe.isOn(player)
	R.shoot:FireServer(target.Id, lucky)
	local t0 = os.clock()
	while not replies[target.Id] and os.clock() - t0 < SHOT_REPLY do
		task.wait(0.05)
	end
	local r = replies[target.Id]
	replies[target.Id] = nil
	if not r then
		first("no reply to a shot", target.Name, target.Id)
		return "retry"
	end
	if r[1] == "kill" then
		stats.caught += 1
		if lucky then
			task.wait(0.3)
			if LuckySnipe.owned(player) < charges then
				stats.lucky += 1
				first("Lucky Snipe charge spent", charges, "->", LuckySnipe.owned(player))
			else
				first("Lucky shot sent but no charge left the count", charges)
			end
		end
		local animal, size, mutation, mystery, seenBefore = r[2], r[3], r[4], r[5], r[6]
		local okLock, lock = pcall(Herd.killLockFor, false, 0, mystery, size, mutation, seenBefore)
		lock = (okLock and tonumber(lock)) or Herd.KillLock or 6
		lockUntil = os.clock() + lock + lockPad
		lastLockAt = os.clock()
		stats.best = ("%s%s x%s"):format(mutation and (tostring(mutation) .. " ") or "", tostring(animal), tostring(size))
		say(("caught %s [%s] ($%s/s) at Z %d, lock %.1fs"):format(stats.best, Eggs.tierOf(animal), fmt(Eggs.petCash(animal)), z, lock))
		toast(("Caught %s [%s] $%s/s"):format(stats.best, Eggs.tierOf(animal), fmt(Eggs.petCash(animal))))
		return "kill"
	end
	local why = r[2]
	stats.refused += 1
	if why == "Far" or why == "Gone" or why == "Yours" or why == "Tutorial" then
		dead[target.Id] = true
		first("refused " .. why, target.Name, ("z %.0f edge %.0f"):format(z, reach()))
		return "retry"
	elseif why == "Wait" then
		if os.clock() - lastLockAt < 15 then
			lockPad = math.min(LOCK_PAD_MAX, lockPad + 0.5)
			first("lock ran short: pad now", lockPad)
		end
		lockUntil = os.clock() + 1
		return "wait"
	elseif why == "Line" then
		first("refused Line while on the line", tostring((root() or {}).Position))
		task.wait(0.5)
		return "retry"
	elseif why == "Event" then
		say("world event: no catches, waiting")
		lockUntil = os.clock() + 5
		return "wait"
	end
	first("refused " .. why, target.Name)
	task.wait(1)
	return "retry"
end

local function trainUntil(t, alive)
	step("farm", "to station")
	if not training() and not toStation() then
		say("can't reach the training station")
		task.wait(1)
		return
	end
	step("farm", "training")
	while alive() and os.clock() < t and errandsWaiting == 0 do
		leaveScope() -- the line's scope intro lands ~1-2s after we touched it, often once we are here
		if training() then
			tapBoost()
		end
		task.wait(0.2)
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
					warn("[snipe]", name, "pass threw:", err)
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

local farmWant = { hunt = false, train = false }
local farm = makeLoop("farm", 0, function(alive)
	if farmWant.hunt and os.clock() >= lockUntil then
		local res = withBody(function()
			return shootOnce(alive)
		end, true)
		if res == "none" then
			if farmWant.train then
				say(("no ticked rarity in range (edge Z %.0f): training"):format(reach()))
				withBody(function()
					trainUntil(os.clock() + IDLE_TRAIN, alive)
				end, true)
			else
				say(("no ticked rarity in range (edge Z %.0f)"):format(reach()))
				task.wait(1)
			end
		end
	elseif farmWant.hunt and farmWant.train and lockUntil - os.clock() >= TRAIN_MIN then
		withBody(function()
			trainUntil(lockUntil, alive)
		end, true)
	elseif farmWant.hunt then
		step("farm", "lock")
		task.wait(math.max(0.05, math.min(1, lockUntil - os.clock())))
	elseif farmWant.train then
		say(("training: %s points, edge Z %.0f"):format(fmt(player:GetAttribute("ScopePoints")), reach()))
		withBody(function()
			trainUntil(os.clock() + 5, alive)
		end, true)
	else
		task.wait(0.5)
	end
end)
local function setFarm()
	local on = farmWant.hunt or farmWant.train
	if on ~= farm.on then
		farm.set(on)
	end
	if not on then
		say("idle")
	end
end

-- the line's ScopeZone opens the scope ~1-2s after each landing; with the farm on, close it as it opens
table.insert(
	conns,
	Scope.Changed:Connect(function(active)
		if active and hideScope and farm.on then
			task.defer(leaveScope)
		end
	end)
)

-- pets -----------------------------------------------------------------------
local petWant = { equip = false, sell = false }
local lastBag = ""
local function bagSig(s)
	local ids = {}
	for _, p in s.Pets or {} do
		table.insert(ids, tostring(p.Id) .. (p.Equipped and "e" or ""))
	end
	table.sort(ids)
	return table.concat(ids, ",")
end
local pets = makeLoop("pets", PETS_EVERY, function()
	local s = Inventory.state
	if not s then
		return
	end
	local sig = bagSig(s)
	if petWant.equip and sig ~= lastBag then
		R.egg:FireServer("EquipBest")
		task.wait(1)
		s = Inventory.state
		sig = bagSig(s)
	end
	lastBag = sig
	if petWant.sell then
		local equipped, spare = 0, 0
		for _, p in s.Pets or {} do
			if p.Equipped then
				equipped += 1
			elseif not p.NoSell then
				spare += 1
			end
		end
		if spare > 0 and equipped >= (s.MaxEquipped or math.huge) then
			R.egg:FireServer("SellAll")
			task.wait(1)
			local left = 0
			for _, p in Inventory.state.Pets or {} do
				if not p.Equipped and not p.NoSell then
					left += 1
				end
			end
			if left < spare then
				stats.sold += spare - left
				first("SellAll from where you stand", spare - left)
			else
				first("SellAll refused (needs the sell pad?)")
			end
		end
	end
end)
local function setPets()
	local on = petWant.equip or petWant.sell
	if on ~= pets.on then
		pets.set(on)
	end
end

-- shop -----------------------------------------------------------------------
local shopWant = { train = false, gun = false, farm = false }
local backoff = {}

local function nextTraining()
	local after = AfkStation.after(AfkStation.level(player))
	return after and after.Price, after and after.Name
end
local function nextGun()
	local owned = GunShop.owned(player)
	local best = GunShop.best(player)
	local pick
	for _, g in GunShop.Guns do
		local gun = GunShop.ById[g[1]] or g
		local id = gun.Id or g[1]
		local order = gun.Order or id
		if not owned[id] and order > (best and best.Order or 0) and (not pick or order < pick.order) then
			pick = { id = id, order = order, price = GunShop.price(player, gun), name = gun.Name or g[2] }
		end
	end
	return pick
end
local function farmPlot()
	return Farm.plotOf(player.UserId)
end
local function nextFarm()
	local level = player:GetAttribute("FarmLevel") or 1
	return Farm.Prices[level + 1], level
end

local function buyTraining(price, name)
	local before = AfkStation.level(player)
	R.afkUp:FireServer()
	task.wait(1)
	if AfkStation.level(player) > before then
		stats.bought += 1
		say(("bought training %s for $%s"):format(tostring(name), fmt(price)))
		return true
	end
	return false
end
local function buyGun(g)
	local pad
	for _, p in CollectionService:GetTagged(GunShop.PadTag) do
		if p:IsA("BasePart") and p:IsDescendantOf(workspace) then
			pad = p
		end
	end
	if not pad then
		first("no gun pad")
		return false
	end
	return withBody(function()
		-- the errand may have queued behind the farm for a while: a stop since then cancels it
		if not shopWant.gun then
			return false
		end
		leaveScope()
		if not moveTo(pad.Position) then
			return false
		end
		task.wait(0.2)
		R.gunBuy:FireServer(g.id)
		task.wait(1)
		if GunShop.owned(player)[g.id] then
			stats.bought += 1
			say(("bought gun %s for $%s"):format(tostring(g.name), fmt(g.price)))
			return true
		end
		return false
	end)
end
local function buyFarm(price)
	local level = player:GetAttribute("FarmLevel") or 1
	R.farmUp:FireServer()
	task.wait(1)
	if (player:GetAttribute("FarmLevel") or 1) > level then
		first("FarmUpgrade from where you stand")
		stats.bought += 1
		say(("upgraded the farm for $%s"):format(fmt(price)))
		return true
	end
	-- the game's button sits on a board in your plot: stand at it and try once more
	local plot = farmPlot()
	local board = plot and plot:FindFirstChild("Upgrade", true)
	local screen = board and board:FindFirstChild("Screen")
	if not (screen and screen:IsA("BasePart")) then
		first("FarmUpgrade refused and no board found")
		return false
	end
	return withBody(function()
		if not shopWant.farm then
			return false
		end
		leaveScope()
		moveTo(screen.Position - screen.CFrame.LookVector * 4 - Vector3.new(0, screen.Size.Y / 2, 0))
		task.wait(0.3)
		R.farmUp:FireServer()
		task.wait(1)
		if (player:GetAttribute("FarmLevel") or 1) > level then
			first("FarmUpgrade at the board")
			stats.bought += 1
			say(("upgraded the farm for $%s"):format(fmt(price)))
			return true
		end
		first("FarmUpgrade refused at the board too")
		return false
	end)
end

local shop = makeLoop("shop", SHOP_EVERY, function()
	local cash = money()
	local options = {}
	local now = os.clock()
	if shopWant.train and now >= (backoff.train or 0) then
		local price, name = nextTraining()
		if price and price <= cash then
			table.insert(options, { price, "train", name })
		end
	end
	if shopWant.gun and now >= (backoff.gun or 0) then
		local g = nextGun()
		if g and g.price <= cash then
			table.insert(options, { g.price, "gun", g })
		end
	end
	if shopWant.farm and now >= (backoff.farm or 0) then
		local price = nextFarm()
		if price and price <= cash then
			table.insert(options, { price, "farm" })
		end
	end
	table.sort(options, function(a, b)
		return a[1] < b[1]
	end)
	local o = options[1]
	if not o then
		return
	end
	step("shop", "buy " .. o[2])
	local ok
	if o[2] == "train" then
		ok = buyTraining(o[1], o[3])
	elseif o[2] == "gun" then
		ok = buyGun(o[3])
	else
		ok = buyFarm(o[1])
	end
	if not ok then
		backoff[o[2]] = os.clock() + SHOP_BACKOFF
		first("buy not reflected: " .. o[2])
	end
end)
local function setShop()
	local on = shopWant.train or shopWant.gun or shopWant.farm
	if on ~= shop.on then
		shop.set(on)
	end
end

-- index ----------------------------------------------------------------------
local index = makeLoop("index", INDEX_EVERY, function()
	local okC, claimable = pcall(AnimalIndex.claimable, player)
	if not (okC and type(claimable) == "table") then
		return
	end
	for name in claimable do
		R.claimTrail:FireServer(name)
		task.wait(1)
		if AnimalIndex.claimed(player)[name] then
			stats.trails += 1
			say("claimed the " .. tostring(name) .. " index trail")
		else
			first("ClaimTrail not reflected", name)
		end
	end
end)

-- watchdog -------------------------------------------------------------------
local watching = true
task.spawn(function()
	while watching do
		task.wait(5)
		for name, m in pairs(marks) do
			if loops[name] and loops[name].on and m[1] ~= "training" and m[1] ~= "idle" and os.clock() - m[2] > WATCHDOG then
				warn(("[snipe] %s stuck %ds at: %s"):format(name, os.clock() - m[2], m[1]))
				m[2] = os.clock()
			end
		end
	end
end)

-- the scope slider is how much of your points go into zoom: all of them
if (player:GetAttribute("ScopeUse") or 1) < 1 then
	R.scopeUse:FireServer(1)
end

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Snipe for Animals", statusBar = true })
if not Window then
	watching = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "crosshair")
local FarmBox = Tab:AddLeftGroupbox("Hunt and train", "crosshair")
local PetBox = Tab:AddLeftGroupbox("Pets", "paw-print")
local ShopBox = Tab:AddRightGroupbox("Auto buy", "shopping-cart")
local IndexBox = Tab:AddRightGroupbox("Index", "book-open")

local function guarded(fn)
	return function(state)
		local okCb, err = pcall(fn, state)
		if not okCb then
			warn("[snipe] toggle failed:", err)
		end
	end
end

FarmBox:AddToggle("Hunt", {
	Text = "Auto Hunt (best in range)",
	Tooltip = "Stands on the shooting line and shoots the highest-paying animal your scope reaches, one per kill lock (4-12s). New species count x4",
	Default = false,
	Callback = guarded(function(state)
		farmWant.hunt = state
		setFarm()
	end),
})
FarmBox:AddDropdown("Rarities", {
	Text = "Rarities to hunt",
	Tooltip = "Only these tiers are shot. With Auto Train on, the time with nothing ticked in range goes to training",
	Values = Eggs.TierOrder,
	Default = Eggs.TierOrder,
	Multi = true,
	Callback = function(picked)
		table.clear(rarityOn)
		for t in ticked(picked) do
			rarityOn[t] = true
		end
	end,
})
FarmBox:AddDropdown("PickBy", {
	Text = "Pick by",
	Tooltip = "Cash: the best-paying ticked animal in range. Rarest: the highest tier in range, cash breaks ties",
	Values = { "Cash", "Rarest" },
	Default = "Cash",
	Multi = false,
	Callback = function(v)
		pickRarest = v == "Rarest"
	end,
})
FarmBox:AddToggle("HideScope", {
	Text = "Hide the scope view",
	Tooltip = "Closes the game's sniper scope whenever it opens while the farm runs: normal camera, catches unchanged",
	Default = true,
	Callback = function(state)
		hideScope = state
		if state and farm.on then
			leaveScope()
		end
	end,
})
FarmBox:AddToggle("Lucky", {
	Text = "Use Lucky Snipe charges",
	Tooltip = "Each shot spends one Lucky Snipe you own (guaranteed Gold / Ruby / Rainbow, size 5x-30x) on the target picked above. Needs the game's own Lucky switch on. Never buys charges",
	Default = false,
	Callback = function(state)
		useLucky = state
	end,
})
FarmBox:AddToggle("Train", {
	Text = "Auto Train (scope range)",
	Tooltip = "Stands on your training target for scope points (range) and takes every x2 bubble. With Auto Hunt on it trains through every kill lock",
	Default = false,
	Callback = guarded(function(state)
		farmWant.train = state
		setFarm()
	end),
})

PetBox:AddToggle("Equip", {
	Text = "Auto Equip Best",
	Tooltip = "The game's Equip Best, from anywhere, whenever your bag changes",
	Default = false,
	Callback = guarded(function(state)
		petWant.equip = state
		setPets()
	end),
})
PetBox:AddToggle("Sell", {
	Text = "Auto Sell spares",
	Tooltip = "Sell All once your pen is full: sells every pet not equipped and not locked",
	Default = false,
	Callback = guarded(function(state)
		petWant.sell = state
		setPets()
	end),
})

local function shopToggle(idx, key, text, tip)
	ShopBox:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = guarded(function(state)
			shopWant[key] = state
			setShop()
		end),
	})
end
shopToggle("BuyTrain", "train", "Training target", "The next training target as soon as you can afford it: more scope points per shot")
shopToggle("BuyGun", "gun", "Guns", "The next gun in the shop (better luck dice); hops to the shop pad to buy, it equips itself")
shopToggle("BuyFarm", "farm", "Farm upgrade", "The next farm level: more pets on your pen")
ShopBox:AddLabel("One buy per pass, the cheapest affordable first. Cash only, never Robux.", true)

IndexBox:AddToggle("Trails", {
	Text = "Auto claim index trails",
	Tooltip = "Claims a finished stage's index trail (a % cash or scope boost)",
	Default = false,
	Callback = guarded(index.set),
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
		local ls = player:FindFirstChild("leaderstats")
		local earning = ls and ls:FindFirstChild("Earning")
		local edge = reach()
		local _, stageN = ScopeReach.stageAt(edge - 0.01)
		local tp, tname = nextTraining()
		pcall(Window.SetStatus, Window, {
			{ "Cash", "$" .. fmt(money()) .. (earning and (" (" .. tostring(earning.Value) .. ")") or "") },
			{ "Points", fmt(player:GetAttribute("ScopePoints")) },
			{ "Range", ("Z %d (stage %s)"):format(edge, tostring(stageN or "-")) },
			{ "Target", tname and ("next %s $%s"):format(tname, fmt(tp)) or "max" },
			{ "Caught", ("%d (%d shots)"):format(stats.caught, stats.shots) },
			{ "Lucky", ("%d left, %d used"):format(LuckySnipe.owned(player), stats.lucky) },
			{ "x2", tostring(stats.boosts) },
			{ "Best", stats.best },
			{ "Now", note },
		})
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("SnipeForAnimals", {})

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
	farmWant.hunt, farmWant.train = false, false
	petWant.equip, petWant.sell = false, false
	shopWant.train, shopWant.gun, shopWant.farm = false, false, false
	for _, L in pairs(loops) do
		L.set(false)
	end
	watching = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
	if not onLine() then
		leaveScope()
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().snipeAnimalsStop = nil
end)

getgenv().snipeAnimalsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().snipeAnimalsStop = nil
end
