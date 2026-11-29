--[[ Cast for Sea Monster -- remote casts from the ledge, bar training, best fish on display, upgrades (92217196997060)

     CAST     : glides you to 6 studs behind the lobby ledge (where the game's LEAVE button drops you), then
                Throw(20) + CatchFish(true) 1.05s later, every 2.55s, straight through the remotes. The server
                rolls the fish on Throw; CatchFish banks it. No meter, no reel minigame, no flight. Standing ON
                the ledge opens the game's throw meter (camera locked, and a granted Secret Cast pops its slot
                machine and throws by itself, racing ours); behind it, the server still takes the throw and
                the client opens nothing. A catch under ~1.0s after the throw LOSES the fish (the server
                answers "time 0" and drops the pending one), so the delay is a floor, not a tuning knob.
                Casting pays no Power: only the fish (income on display, cash on sale).
     SECRET   : when the server grants a Secret Cast (SecretCastReady), SecretCastRoll() first: the server
                rolls rarity / size / mutation (the slots are only the reveal) and the next Throw lands it
                (2026-11-29: roll {3, 5, 5, "Mythic"} -> Gigantic Rainbow Mythic Lionfish, Secret = true).
                A free grant is always rolled. "Use Secret Casts" also spends your 777 baits
                (SecretCastBaits): ArmSecret(true) -> SecretCastReady, the bait goes on the throw
                (3 -> 2; {4, 3, 2, "Secret"} -> Huge Emerald Secret, 1 in 5128).
     LUCKY    : "Use Lucky Casts" spends your rainbow carrots (LuckBoostThrows): ArmLuck(true), then
                Throw(20, true); the reply says Boosted, and the server disarms after one throw
                (2026-11-29: 1 in 2857 Large Ruby, control throw 1 in 1). Both toggles off = kept, and an
                arm the script made is given back (ArmLuck / ArmSecret false) when they switch off.
     TRAIN    : glides to your base's pull-up bar. Standing there is the whole protocol (the server starts
                Training by itself), plus TrainTap for the x2 rep the server allows about every 2s.
                Measured 2026-11-29 at bar 3: 18 Power/s. Training anchors you to the bar, so with CAST on
                too the two take turns: "Train for" seconds at the bar, "Cast for" seconds on the ledge.
     ZONE     : Power alone picks the zone (FishConfig.ZoneRequirement, x rod Mult). Zone 3 opened before any
                zone-2 species was caught, so the 5-species unlock is not enforced. Remotes.ThrowPower(n) is
                the game's "Lands in" slider: it caps the Power a throw uses (nil = all), so any zone from 1
                up to your reach can be aimed at (2026-11-29: cap 2.0e9 of 2.0e21 -> zone 13.8). The throw
                bar barely moves it (22.30 at bar 0, 22.65 at bar 20); a lower owned rod does (Rod N <=
                RodMax is a free equip) but only down to ~18.8. The client's ZoneFloat reads ~1.07 high.
     TITAN    : Titan Event (every 40 min for 10, FishRainConfig): titans spawn in workspace TitanZone_<Id>,
                RainEvtNowCap_<Id> of them, RainEvtNow_<Id> already caught server-wide. A titan is a roll on
                a normal throw that lands in its zone (OneIn 2500..40000 x TitanRamp, which is 0 for the
                first 15% of the event). The toggle aims at the highest titan zone you reach with titans
                left, calibrating the cap from the server's ZoneFloat replies, and puts the cap back after.
                No 777 is armed on a titan throw (its roll would replace the titan's); a free Secret Cast
                grant is still taken, and lands at full power whatever the cap.
                2026-11-29 run: first capped throw 21.77, then 21.50 every throw (target Spineshell, zone 21).
     SELL     : EquipBest fills the aquarium with your best fish, then SellAll sells the rest of the bag
                (limit 200). Both work from anywhere. Displayed fish are never sold.
     BUY      : four toggles, one buy per pass, the cheapest affordable among those on: next bar level
                (ShopUpgradeBar, more Power per rep), the best rod you can afford (Rod N, tiers can be
                skipped, x Power), the best food (BuyFood, tiers can be skipped; food decides which fish
                rank a zone can give you), +1 aquarium slot (UpgradeBase, the aquarium's NextCost).
                All from anywhere.
     INDEX    : ClaimIndexAll every minute, and the one-time free fish.

     Movement (measured 2026-11-29): hops kept to 40 studs (80 reverted), glide held to 3000 studs/s, so
     the one trip (bar <-> cast spot, ~70 studs) is a glide at 600. At higher bar levels the server moves
     you into the bar's stance as training starts (10 studs off TrainBarPos), so arrival is judged by the
     Training attribute, not distance.

     Probed and dead (do not re-probe):
       Throw from the bar / the plot  "far" (the cast spot 6 studs behind the ledge is accepted)
       Throw bar above 20             clamped server-side, the reply says Bar = 20
       Throw 1.1s after a catch       "wait" (cooldown 2.5s from the throw, FishConfig.Throw.COOLDOWN)
       CatchFish before ~1.0s         "time 0", and the fish is gone ("no pending" after)
       Throw while training           "far": training holds you at the bar, a glide is pulled back
       TrainTap spam                  one x2 per ~2s however fast it is sent (12 vs 10 XP/s)
       SecretCastRoll called again    same roll every time (3 calls, one armed cast): no free re-roll
     Not wired: buying carrots / 777s and the slot re-roll upgrades (Robux), eggs (Robux / events),
       AutoCatch (gamepass), group reward (needs group 826958107 joined), codes (none in the
       client), Admin / FishSide / EventAdmin remotes (server checks IsAdmin), treadmill and barn shop cards
       (a reskinned kit's leftovers, no live state), hotbar / hold / gift.

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().castSeaStop() ]]

-- config ---------------------------------------------------------------------
local BAR = 20 -- the server clamps the throw bar to 20 (perfect)
local CATCH_DELAY = 1.05 -- throw -> CatchFish; under ~1.0 loses the fish, so keep the margin
local THROW_GAP = 2.55 -- throw to throw (server cooldown 2.5); raise if "wait" refusals show up
local WAIT_RETRY = 0.3 -- after a "wait" refusal, before the next try
local LEDGE_X = 0 -- X of the cast spot (the ledge's centre line)
local LEDGE_UP = 3 -- root height above the ledge top at the cast spot (standing on the floor behind it)
local LEDGE_BACK = 6 -- studs behind the throw zone, where LEAVE drops you; the server took throws there
local BAR_OFFSET = Vector3.new(0, -4, 1) -- root offset from TrainBarPos that started training
local GLIDE_SPEED = 600 -- studs/s (3000 held when measured); lower if the glide gets pulled back
local SETTLE = 0.4 -- after a glide, before the first call
local CAST_FOR = 30 -- default seconds of casting per cycle when Train is on too (panel box)
local TRAIN_FOR = 45 -- default seconds of training per cycle when Cast is on too (panel box)
local TAP_EVERY = 0.5 -- TrainTap while training; the server pays one x2 per ~2s
local TRAIN_START = 4 -- seconds at the bar without Training = true before gliding there again
local STOP_WAIT = 2 -- after StopTrain, how long to wait for the anchor to let go
local ARM_WAIT = 1.5 -- after ArmLuck / ArmSecret, how long to wait for the server's attribute
local MANAGE_EVERY = 5 -- casts between Equip Best + Sell All
local BAG_HIGH = 150 -- manage at once when the bag reaches this (limit 200)
local SPEND_EVERY = 2 -- seconds between buy passes (one buy per pass)
local SPEND_BACKOFF = 30 -- a buy that did not land is not retried for this long
local CLAIM_EVERY = 60
local INVOKE_TIMEOUT = 8 -- an InvokeServer that has not answered by now is abandoned
local STUCK_AFTER = 90 -- the watchdog prints a loop whose breadcrumb has not moved for this long

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().castSeaStop then
	getgenv().castSeaStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[castsea]", ...)
end

-- The strip is drained from a Heartbeat: a loop thread writing to the window throws after a task.wait.
local pending, lastSaid = {}, nil
local function say(msg)
	pending.now = msg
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

local crumbs = {}
local function step(loop, mark)
	crumbs[loop] = { mark = mark, at = os.clock() }
end

-- game -----------------------------------------------------------------------
local Remotes = ReplicatedStorage:WaitForChild("Remotes", 15)
local okC, Cfg = pcall(function()
	return require(ReplicatedStorage:WaitForChild("FishConfig", 15))
end)
if not Remotes or not okC or type(Cfg) ~= "table" then
	warn("[castsea] the game's config did not load:", Cfg)
	return
end
local R = {}
for _, n in ipairs({ "Throw", "CatchFish", "Action", "TrainFx", "ShopUpgradeBar", "UpgradeBase", "ClaimIndexAll", "FreeItemRF", "SecretCastRoll", "ArmLuck", "ArmSecret", "ThrowPower" }) do
	R[n] = Remotes:WaitForChild(n, 15)
	if not R[n] then
		warn("[castsea] remote missing (game update?):", n)
		return
	end
end

local okRain, Rain = pcall(function()
	return require(ReplicatedStorage:WaitForChild("FishRainConfig", 15))
end)
if not okRain or type(Rain) ~= "table" then
	warn("[castsea] FishRainConfig did not load, titans off:", Rain)
	Rain = nil
end

local fishById = {}
for _, z in ipairs(Cfg.Zones or {}) do
	for _, f in ipairs(z.fish or {}) do
		fishById[f.Id] = f
	end
end

local SUFFIX = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc", "Ud", "Dd", "Td", "Qad", "Qid", "Sxd", "Spd", "Ocd", "Nod", "Vg" }
local function fmt(n)
	n = tonumber(n) or 0
	local i = 1
	while math.abs(n) >= 1000 and i < #SUFFIX do
		n /= 1000
		i += 1
	end
	return ("%.3g"):format(n) .. SUFFIX[i]
end
assert(fmt(25000) == "25K" and fmt(1500) == "1.5K" and fmt(100) == "100", "fmt")

-- InvokeServer has no timeout; a handler that never answers would park the loop forever.
local function invoke(r, ...)
	local args, done, ok, a, b = table.pack(...), false, false, nil, nil
	task.spawn(function()
		ok, a, b = pcall(function()
			return r:InvokeServer(table.unpack(args, 1, args.n))
		end)
		done = true
	end)
	local dl = os.clock() + INVOKE_TIMEOUT
	while not done and os.clock() < dl do
		task.wait()
	end
	if not done then
		return nil, "no answer"
	end
	if not ok then
		return nil, tostring(a)
	end
	return a, b
end

local function attr(k)
	return player:GetAttribute(k)
end
local function num(k)
	return tonumber(attr(k)) or 0
end
local function waitAttr(k, v, secs)
	local dl = os.clock() + secs
	while attr(k) ~= v and os.clock() < dl do
		task.wait(0.05)
	end
	return attr(k) == v
end

-- Off: give back an arm the script made but no throw used (ArmLuck / ArmSecret are server-kept toggles).
local function disarm()
	if attr("LuckArmed") == true then
		pcall(R.ArmLuck.FireServer, R.ArmLuck, false)
	end
	if attr("SecretCastArmed") == true then
		pcall(R.ArmSecret.FireServer, R.ArmSecret, false)
	end
end

local stats = { casts = 0, lost = 0, refused = 0, sold = 0, bought = 0, reps = 0, x2 = 0, last = "-", zone = "-", titans = 0, titan = "-" }

-- world ----------------------------------------------------------------------
local function root()
	local c = player.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if r and h and h.Health > 0 then
		return r
	end
	return nil
end

local function ledge()
	local lobby = workspace:FindFirstChild("FishMap") and workspace.FishMap:FindFirstChild("Lobby")
	return lobby and lobby:FindFirstChild("ThrowLedge")
end
-- Where the game's own LEAVE puts you: LEDGE_BACK studs behind the throw zone, off the ledge. The server
-- takes throws from here, and the client never opens its meter (or the Secret Cast slots) off the ledge.
local function castSpot()
	local L = ledge()
	local lobby = L and L.Parent
	local zone = lobby and lobby:FindFirstChild("ThrowZone") or L
	if not L or not zone then
		return nil
	end
	return Vector3.new(L.Position.X + LEDGE_X, L.Position.Y + L.Size.Y / 2 + LEDGE_UP, zone.Position.Z - zone.Size.Z / 2 - LEDGE_BACK)
end
local function barPos()
	local b = attr("TrainBarPos")
	return typeof(b) == "Vector3" and b + BAR_OFFSET or nil
end

-- A CFrame jump over 40 studs is reverted; a glide is not. Velocity zeroed so gravity can't drag the line.
local function glideTo(pos)
	local r = root()
	if not r then
		return false
	end
	r.Anchored = false
	local from = r.Position
	local total = (pos - from).Magnitude
	local done = 0
	while done < total do
		local dt = RunService.Heartbeat:Wait()
		r = root()
		if not r then
			return false
		end
		done = math.min(total, done + GLIDE_SPEED * dt)
		r.CFrame = CFrame.new(from:Lerp(pos, total > 0 and done / total or 1))
		r.AssemblyLinearVelocity = Vector3.zero
	end
	task.wait(SETTLE)
	r = root()
	return r ~= nil and (r.Position - pos).Magnitude < 6
end

-- Standing on the ledge opens the game's own throw meter (camera locked, WalkSpeed 0), and our remote
-- throws never close it. While it is up, a granted Secret Cast also opens its slot machine and makes the
-- client throw by itself, racing ours. The LEAVE button's own handler is the client-only way out.
local function closeMeter()
	local gui = player:FindFirstChild("PlayerGui")
	local ft = gui and gui:FindFirstChild("FishThrow")
	local btn = ft and ft:FindFirstChild("LeaveBtn")
	local bar = ft and ft:FindFirstChild("Bar")
	if btn and ((btn:IsA("GuiObject") and btn.Visible) or (bar and bar:IsA("GuiObject") and bar.Visible)) then
		local ok = pcall(firesignal, btn.Activated)
		first("meter closed", ok)
		return true
	end
	return false
end

-- Training anchors you to the bar; nothing else can move you until the server lets go.
local function stopTraining()
	if attr("Training") ~= true then
		return
	end
	pcall(R.Action.FireServer, R.Action, "StopTrain")
	local dl = os.clock() + STOP_WAIT
	while attr("Training") == true and os.clock() < dl do
		task.wait(0.1)
	end
	if attr("Training") == true then
		first("training did not stop", STOP_WAIT)
	end
end

-- fish -----------------------------------------------------------------------
local on = {}
local conns = {}
local running = true

local function manage()
	step("fish", "equip best")
	R.Action:FireServer("EquipBest")
	task.wait(0.6)
	local n, before = num("FishCount"), num("Cash")
	step("fish", "sell all")
	R.Action:FireServer("SellAll")
	task.wait(0.6)
	local left = num("FishCount")
	if left < n then
		stats.sold += n - left
		say(("sold %d fish (+%s), %d on display"):format(n - left, fmt(num("Cash") - before), left))
	else
		first("sell all sold nothing", n, left)
	end
end

-- titan ----------------------------------------------------------------------
-- Remotes.ThrowPower(n) caps the Power a throw uses (nil = all of it), the game's own "Lands in" slider;
-- the zone follows the cap. The client's ZoneFloat reads ~1.07 zones high, so the aim is calibrated from
-- the server's ZoneFloat replies: points {log cap, zone}, interpolated, cleared when the rod changes.
local pts, ptsRod = {}, nil
local full = nil -- {ls, zf} of the last uncapped throw; floor(zf) is the farthest zone you reach
local aimed = false -- we set ThrowPowerSel, so we owe the reset to nil

local function samePts()
	if ptsRod ~= num("RodMult") then
		table.clear(pts)
		ptsRod, full = num("RodMult"), nil
	end
end

local function remember(sel, zf)
	samePts()
	if sel == nil then
		full = { ls = math.log(math.max(num("Power"), 2)), zf = zf }
		return
	end
	table.insert(pts, { ls = math.log(sel), zf = zf, sel = sel })
	if #pts > 40 then
		table.remove(pts, 1)
	end
end

-- The cap that should land in the middle of `zone`: the two known points either side, linear in log cap.
local function capFor(zone)
	samePts()
	local want = zone + 0.5
	-- a cap that already landed near the middle is reused as is: the replies repeat to 0.01, and
	-- interpolating between two hits either side of want would be a zero-width bracket
	local hit = nil
	for _, p in ipairs(pts) do
		if math.abs(p.zf - want) < 0.3 and (not hit or math.abs(p.zf - want) < math.abs(hit.zf - want)) then
			hit = p
		end
	end
	if hit then
		return hit.sel
	end
	local lo, hi = { ls = 0, zf = 1 }, full
	for _, p in ipairs(pts) do
		if p.zf <= want and p.zf > lo.zf then
			lo = p
		elseif p.zf > want and (not hi or p.zf < hi.zf) then
			hi = p
		end
	end
	if not hi or hi.zf <= want or hi.zf - lo.zf < 1e-6 then
		return nil
	end
	local ls = lo.ls + (want - lo.zf) * (hi.ls - lo.ls) / (hi.zf - lo.zf)
	return math.clamp(math.floor(math.exp(ls)), 1, math.max(math.floor(num("Power")), 1))
end

local function setCap(sel)
	if sel == nil and not aimed then
		return -- the user's own slider setting stays put
	end
	aimed = sel ~= nil
	if attr("ThrowPowerSel") ~= sel then
		R.ThrowPower:FireServer(sel)
		waitAttr("ThrowPowerSel", sel, ARM_WAIT)
	end
end

local function eventLive()
	return workspace:GetAttribute("EventActive") == true and workspace:GetServerTimeNow() < (tonumber(workspace:GetAttribute("EventEnd")) or 0)
end

local function clock(secs)
	secs = math.max(0, math.floor(secs))
	return ("%d:%02d"):format(secs // 60, secs % 60)
end

-- The highest zone you reach that still has a titan left this event; zone = nil while your reach is unknown
-- (one uncapped throw measures it). nil outside the event and in its quiet start (TitanRamp = 0: no rolls).
local function titanTarget()
	if not Rain then
		return nil
	end
	local now = workspace:GetServerTimeNow()
	if not eventLive() then
		stats.titan = "next in " .. clock((tonumber(workspace:GetAttribute("EventNextStart")) or now) - now)
		return nil
	end
	local okRamp, ramp = pcall(Rain.TitanRamp)
	if okRamp and ramp == 0 then
		stats.titan = "quiet start (no titans roll yet)"
		return nil
	end
	samePts()
	if not full then
		stats.titan = "measuring your reach"
		return { name = "reach" }
	end
	local reach, best = math.floor(full.zf), nil
	for _, f in ipairs(Rain.EventFish or {}) do
		local z = tonumber(workspace:GetAttribute("TitanZone_" .. f.Id))
		local left = (tonumber(workspace:GetAttribute("RainEvtNowCap_" .. f.Id)) or 0) - (tonumber(workspace:GetAttribute("RainEvtNow_" .. f.Id)) or 0)
		if z and left > 0 and z <= reach and (not best or z > best.zone) then
			best = { zone = z, name = f.Name, left = left }
		end
	end
	stats.titan = best and ("%s, zone %d (%d left)"):format(best.name, best.zone, best.left) or ("none left in zones 1-%d"):format(reach)
	return best
end

local sinceManage = 0
local function castOnce(aim)
	local r = root()
	if not r then
		step("fish", "no character")
		task.wait(1)
		return
	end
	local spot = castSpot()
	if not spot then
		step("fish", "no ledge")
		say("the throw ledge is not loaded")
		task.wait(2)
		return
	end
	if (r.Position - spot).Magnitude > 6 then
		stopTraining() -- training holds you at the bar (a script restart, or the user trained by hand)
		step("fish", "glide to cast spot")
		say("gliding to the cast spot")
		if not glideTo(spot) then
			say("glide did not land at the cast spot (at " .. tostring(root() and root().Position) .. ")")
			task.wait(2)
			return
		end
	end
	closeMeter() -- only if you walked onto the ledge yourself; LEAVE drops you on the cast spot
	-- 777 baits: ArmSecret(true) makes the server grant SecretCastReady; the bait goes on the throw
	-- not on a titan throw: the roll fixes the fish, so the 777 would spend the titan chance too
	if on.secret and not aim and attr("SecretCastReady") ~= true and num("SecretCastBaits") > 0 then
		step("fish", "arm secret")
		R.ArmSecret:FireServer(true)
		waitAttr("SecretCastReady", true, ARM_WAIT)
	end
	-- rainbow carrots: ArmLuck(true), then Throw(bar, true); the server disarms itself after one throw.
	-- Never on a secret throw: the roll already fixed that fish, so the carrot would likely be wasted.
	local secretThrow = attr("SecretCastReady") == true
	if on.lucky and not secretThrow and num("LuckBoostThrows") > 0 and attr("LuckArmed") ~= true then
		step("fish", "arm luck")
		R.ArmLuck:FireServer(true)
		waitAttr("LuckArmed", true, ARM_WAIT)
	end
	local useLucky = on.lucky and not secretThrow and attr("LuckArmed") == true
	if attr("SecretCastReady") == true then
		-- the game's slot machine calls this, then throws; the roll is server-side, the slots are a reveal
		step("fish", "secret roll")
		local roll, rErr = invoke(R.SecretCastRoll)
		say("SECRET CAST rolled: " .. (type(roll) == "table" and tostring(roll.Rarity or roll.rarity or roll[1] or "?") or tostring(rErr or roll)))
		first("secret roll reply", roll, rErr)
	end
	local cap = aim and capFor(aim) or nil
	step("fish", "set throw power")
	setCap(cap)
	local t0 = os.clock()
	step("fish", "throw")
	local res, err = invoke(R.Throw, BAR, useLucky)
	-- a secret throw lands at full power whatever the cap (2026-11-29: capped for 21.50, landed 22.52)
	if type(res) == "table" and tonumber(res.ZoneFloat) and not res.Secret then
		remember(cap, tonumber(res.ZoneFloat))
	end
	local titan = type(res) == "table" and Rain and Rain.EventById and Rain.EventById[res.Fish]
	if titan then
		say("TITAN on the line: " .. tostring(titan.Name))
	end
	if type(res) == "table" and res.Secret then
		first("secret throw reply", res.Fish, res.Zone, res.Size, res.Mutation)
	end
	local tag = type(res) == "table" and ((res.Secret and "SECRET " or "") .. (res.Boosted and "LUCKY " or "")) or ""
	if type(res) ~= "table" then
		stats.refused += 1
		local w = tostring(err or res)
		if w == "wait" then
			task.wait(WAIT_RETRY)
		elseif w == "far" then
			say("throw refused: too far from the ledge (at " .. tostring(r.Position) .. ")")
			task.wait(1)
		else
			say("throw refused: " .. w)
			if num("FishCount") >= (Cfg.INV_MAX or 200) and on.sell then
				manage()
			end
			task.wait(1)
		end
		return
	end
	stats.zone = ("%s (%.2f)"):format(tostring(res.Zone or "?"), tonumber(res.ZoneFloat) or 0)
	local def = fishById[res.Fish]
	local name = ("%s%s%s"):format(
		res.Size and (tostring(res.Size) .. " ") or "",
		type(res.Mutation) == "string" and res.Mutation ~= "" and (res.Mutation .. " ") or "",
		def and def.Name or tostring(res.Fish)
	)
	step("fish", "flight")
	task.wait(math.max(0, CATCH_DELAY - (os.clock() - t0)))
	step("fish", "catch")
	local c, cErr = invoke(R.CatchFish, true)
	if type(c) == "table" and c.Uid then
		stats.casts += 1
		if titan then
			stats.titans += 1
			name = "TITAN " .. tostring(titan.Name)
		end
		stats.last = ("%s %s"):format(def and def.Rarity or "?", name)
		say(("%s%s%s, zone %s"):format(tag, c.New and "NEW " or "", stats.last, stats.zone))
		sinceManage += 1
		if on.sell and (sinceManage >= MANAGE_EVERY or num("FishCount") >= BAG_HIGH) then
			sinceManage = 0
			manage()
		end
	else
		stats.lost += 1
		say(("catch refused (%s): lost %s"):format(tostring(type(c) == "table" and c.Err or cErr or c), name))
	end
	step("fish", "cooldown")
	task.wait(math.max(0, THROW_GAP - (os.clock() - t0)))
end

-- train ----------------------------------------------------------------------
local atBarSince = 0
local lastTap = 0
local function trainTick()
	local b = barPos()
	local r = root()
	if not b or not r then
		step("fish", "no bar / character")
		task.wait(1)
		return
	end
	if attr("Training") == true then
		atBarSince = 0
		if os.clock() - lastTap >= TAP_EVERY then
			lastTap = os.clock()
			R.Action:FireServer("TrainTap")
		end
		step("fish", "training")
		task.wait(0.1)
		return
	end
	if (r.Position - b).Magnitude > 4 or (atBarSince > 0 and os.clock() - atBarSince > TRAIN_START) then
		step("fish", "glide to bar")
		say("gliding to the pull-up bar")
		-- judged by Training, not distance: the server moves you into the bar's stance as it starts
		glideTo(b)
		if attr("Training") ~= true and atBarSince > 0 then
			say("no training after " .. TRAIN_START .. "s at the bar (at " .. tostring(root() and root().Position) .. "), retrying")
		end
		atBarSince = os.clock()
	elseif atBarSince == 0 then
		atBarSince = os.clock()
	end
	step("fish", "waiting for training")
	task.wait(0.2)
end

table.insert(
	conns,
	R.TrainFx.OnClientEvent:Connect(function(kind, _, doubled)
		if kind == "Rep" then
			stats.reps += 1
			if doubled then
				stats.x2 += 1
			end
		end
	end)
)

-- worker ---------------------------------------------------------------------
-- One thread owns the character. Both on: trainFor seconds at the bar, then castFor on the ledge.
local castFor, trainFor = CAST_FOR, TRAIN_FOR
local phase, phaseEnds = "cast", 0 -- flips to "train" on the first pass
local mode = "off"
local target = nil

local function pickMode(now)
	target = on.titan and titanTarget() or nil
	if target then
		return "titan" -- overrides the cast / train turns until the titans you reach are gone
	end
	if on.cast and on.train then
		if now >= phaseEnds then
			phase = phase == "cast" and "train" or "cast"
			phaseEnds = now + (phase == "cast" and castFor or trainFor)
		end
		return phase
	end
	return on.cast and "cast" or on.train and "train" or "off"
end

task.spawn(function()
	while running do
		local m = pickMode(os.clock())
		if m ~= mode then
			if mode == "train" then
				step("fish", "stop training")
				stopTraining()
			end
			if mode == "titan" then
				step("fish", "throw power back to max")
				setCap(nil)
			end
			if m == "cast" and on.sell and sinceManage > 0 then
				sinceManage = 0
				manage()
			end
			mode = m
			if m ~= "off" then
				say("now " .. (m == "cast" and "casting" or m == "titan" and "hunting titans" or "training"))
			end
		end
		if m == "titan" then
			castOnce(target.zone)
		elseif m == "cast" then
			castOnce()
		elseif m == "train" then
			trainTick()
		else
			step("fish", "off")
			task.wait(0.3)
		end
	end
	stopTraining()
end)

-- spend ----------------------------------------------------------------------
local parked = {} -- kind -> os.clock() before which a buy that did not land is not retried

local function myAquarium()
	local bases = workspace:FindFirstChild("FishMap") and workspace.FishMap:FindFirstChild("Bases")
	local a = bases and bases:FindFirstChild("Aquarium" .. tostring(attr("BaseIndex")))
	if a and a:GetAttribute("Owner") == player.UserId then
		return a
	end
	for _, x in ipairs(bases and bases:GetChildren() or {}) do
		if x:GetAttribute("Owner") == player.UserId then
			return x
		end
	end
	return nil
end

local function barCost()
	local props = workspace:FindFirstChild("FishMap") and workspace.FishMap:FindFirstChild("BaseProps")
	local base = props and props:FindFirstChild("Base" .. tostring(attr("BaseIndex")))
	local pad = base and base:FindFirstChild("PullUpBar") and base.PullUpBar:FindFirstChild("UpgradePad")
	local c = pad and tonumber(pad:GetAttribute("Cost"))
	if c then
		return c
	end
	first("bar cost from config")
	return Cfg.BAR_PRICE and tonumber(Cfg.BAR_PRICE[num("BarLevel") + 1])
end

-- The best tier above `current` in `list` that is affordable or already owned (index <= owned).
local function bestTier(list, current, owned, money, priceOf)
	local best
	for i, d in ipairs(list) do
		if i > current and (i <= owned or (priceOf(d) or math.huge) <= money) then
			best = i
		end
	end
	return best
end
do
	local L = { { p = 10 }, { p = 100 }, { p = 1000 }, { p = 5 } }
	local p = function(d)
		return d.p
	end
	assert(bestTier(L, 1, 1, 150, p) == 4, "bestTier skips to the last affordable")
	assert(bestTier(L, 1, 3, 0, p) == 3, "bestTier owned")
	assert(bestTier(L, 4, 1, 1e9, p) == nil, "bestTier none above")
end

local function foodIndex(id)
	for i, f in ipairs(Cfg.Foods or {}) do
		if f.Id == id then
			return i
		end
	end
	return 0
end

-- Candidates this pass: {kind, label, price, fire, landed}
local function candidates(money)
	local list = {}
	local lvl = num("BarLevel")
	local bc = barCost()
	if bc and lvl < (Cfg.BAR_COUNT or math.huge) then
		table.insert(list, {
			kind = "bar",
			label = ("bar level %d"):format(lvl + 1),
			price = bc,
			fire = function()
				R.ShopUpgradeBar:FireServer()
			end,
			landed = function()
				return num("BarLevel") > lvl
			end,
		})
	end
	local rodTier = num("RodTier")
	local rod = bestTier(Cfg.Rods or {}, rodTier, num("RodMax"), money, function(d)
		return tonumber(d.Price)
	end)
	if rod then
		local d = Cfg.Rods[rod]
		table.insert(list, {
			kind = "rod",
			label = tostring(d.Name),
			price = rod <= num("RodMax") and 0 or tonumber(d.Price),
			fire = function()
				R.Action:FireServer("Rod", rod)
			end,
			landed = function()
				return num("RodTier") == rod
			end,
		})
	end
	local foodTier = foodIndex(attr("Food"))
	local food = bestTier(Cfg.Foods or {}, foodTier, 0, money, function(d)
		return tonumber(d.Price)
	end)
	if food then
		local d = Cfg.Foods[food]
		table.insert(list, {
			kind = "food",
			label = tostring(d.Name),
			price = tonumber(d.Price),
			fire = function()
				R.Action:FireServer("BuyFood", d.Id)
			end,
			landed = function()
				return attr("Food") == d.Id
			end,
		})
	end
	local aq = myAquarium()
	local nc = aq and tonumber(aq:GetAttribute("NextCost"))
	if nc and nc >= 0 then
		local slots = num("EquipSlots")
		table.insert(list, {
			kind = "slot",
			label = ("aquarium slot %d"):format(slots + 1),
			price = nc,
			fire = function()
				R.UpgradeBase:FireServer(attr("BaseIndex"))
			end,
			landed = function()
				return num("EquipSlots") > slots
			end,
		})
	end
	return list
end

local function spendPass()
	local money = num("Cash")
	local pick
	for _, c in ipairs(candidates(money)) do
		local wanted = on["buy_" .. c.kind] and (parked[c.kind] or 0) <= os.clock()
		if wanted and c.price and c.price <= money and (not pick or c.price < pick.price) then
			pick = c
		end
	end
	if not pick then
		return
	end
	step("light", "buy " .. pick.kind)
	pick.fire()
	local dl = os.clock() + 2
	while not pick.landed() and os.clock() < dl do
		task.wait(0.1)
	end
	if pick.landed() then
		stats.bought += 1
		say(("bought %s (%s)"):format(pick.label, fmt(pick.price)))
		if pick.kind == "slot" then
			R.Action:FireServer("EquipBest")
		end
	else
		parked[pick.kind] = os.clock() + SPEND_BACKOFF
		say(("%s (%s) did not land: waiting %ds"):format(pick.label, fmt(pick.price), SPEND_BACKOFF))
	end
end

-- claims ---------------------------------------------------------------------
local function claimPass()
	step("light", "index")
	local res, err = invoke(R.ClaimIndexAll)
	if res == nil then
		first("index claim failed", err)
	end
	if attr("FreeItemClaimed") == false then
		step("light", "free fish")
		local f = invoke(R.FreeItemRF, "claim")
		say("free fish: " .. (type(f) == "table" and f.claimed and tostring(f.name) or "not given"))
	end
end

-- light ----------------------------------------------------------------------
-- Things the server takes from anywhere: no character, so they run beside the cast loop.
task.spawn(function()
	local nextSpend, nextClaim = 0, 0
	while running do
		local now = os.clock()
		step("light", "tick")
		if (on.buy_bar or on.buy_rod or on.buy_food or on.buy_slot) and now >= nextSpend then
			nextSpend = now + SPEND_EVERY
			local ok, e = pcall(spendPass)
			if not ok then
				warn("[castsea] buy pass:", e)
			end
		end
		if on.claims and now >= nextClaim then
			nextClaim = now + CLAIM_EVERY
			claimPass()
		end
		task.wait(0.5)
	end
end)

-- watchdog -------------------------------------------------------------------
task.spawn(function()
	local told = {}
	while running do
		for loop, c in pairs(crumbs) do
			local age = os.clock() - c.at
			if age > STUCK_AFTER and told[loop] ~= c.at and c.mark ~= "off" then
				told[loop] = c.at
				warn(("[castsea] %s stuck %ds at: %s"):format(loop, math.floor(age), c.mark))
			end
		end
		task.wait(5)
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Cast for Sea Monster", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "fish")
local Core = Tab:AddLeftGroupbox("Fishing", "anchor")
local Spend = Tab:AddRightGroupbox("Spending", "trending-up")

local function flag(key)
	return function(state)
		on[key] = state == true
	end
end

Core:AddToggle("Cast", {
	Text = "Auto Cast",
	Tooltip = "Glides you onto the ledge, then a perfect throw + catch every 2.55s through the remotes (no minigame)",
	Default = false,
	Callback = flag("cast"),
})
Core:AddToggle("Train", {
	Text = "Auto Train",
	Tooltip = "Trains at your pull-up bar and taps for the x2 reps. With Auto Cast on too, the two take turns",
	Default = false,
	Callback = flag("train"),
})
local function seconds(apply)
	return function(text)
		local v = tonumber(text)
		if v and v >= 5 then
			apply(v)
		end
	end
end
Core:AddInput("CastFor", {
	Text = "Cast for (s, when both on)",
	Default = tostring(CAST_FOR),
	Numeric = true,
	Finished = true,
	Callback = seconds(function(v)
		castFor = v
	end),
})
Core:AddInput("TrainFor", {
	Text = "Train for (s, when both on)",
	Default = tostring(TRAIN_FOR),
	Numeric = true,
	Finished = true,
	Callback = seconds(function(v)
		trainFor = v
	end),
})
Core:AddToggle("Titans", {
	Text = "Auto Titan Event",
	Tooltip = "During a Titan Event: lowers your throw power to land in the farthest titan zone you reach that still has titans, then the next one down. Back to max power after",
	Default = false,
	Callback = flag("titan"),
})
Core:AddToggle("Sell", {
	Text = "Equip Best + Sell Rest",
	Tooltip = "Every 5 casts: Equip Best fills your aquarium with the best fish, then Sell All sells the rest of the bag",
	Default = false,
	Callback = flag("sell"),
})
local function useToggle(key)
	return function(state)
		on[key] = state == true
		if not on[key] then
			task.spawn(disarm) -- a carrot / 777 armed for a throw that will not come
		end
	end
end
Core:AddToggle("Lucky", {
	Text = "Use Lucky Casts (rainbow carrot)",
	Tooltip = "Arms one carrot per throw (100x luck) while you have any. Off keeps them saved",
	Default = false,
	Callback = useToggle("lucky"),
})
Core:AddToggle("Secret", {
	Text = "Use Secret Casts (777)",
	Tooltip = "Arms one 777 per throw: the server rolls rarity, size and mutation, the throw lands it. Off keeps them saved",
	Default = false,
	Callback = useToggle("secret"),
})
-- One buy per pass, the cheapest affordable among the switched-on kinds.
Spend:AddToggle("BuyBar", {
	Text = "Auto Upgrade Bar",
	Tooltip = "Next pull-up bar level the moment cash covers it: more Power per training rep",
	Default = false,
	Callback = flag("buy_bar"),
})
Spend:AddToggle("BuyRod", {
	Text = "Auto Buy Rod",
	Tooltip = "The best rod you can afford (skips tiers, equips it): multiplies your Power",
	Default = false,
	Callback = flag("buy_rod"),
})
Spend:AddToggle("BuyFood", {
	Text = "Auto Buy Food (bait)",
	Tooltip = "The best food you can afford (skips tiers): decides which fish rank each zone can give you",
	Default = false,
	Callback = flag("buy_food"),
})
Spend:AddToggle("BuySlot", {
	Text = "Auto Upgrade Aquarium",
	Tooltip = "+1 aquarium slot (base upgrade) the moment cash covers it, then Equip Best fills it",
	Default = false,
	Callback = flag("buy_slot"),
})
Spend:AddToggle("Claims", {
	Text = "Auto Claim Index",
	Tooltip = "Claims every index reward each minute, and the free fish once",
	Default = false,
	Callback = flag("claims"),
})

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
		local rod = Cfg.Rods and Cfg.Rods[num("RodTier")]
		local food = Cfg.Foods and Cfg.Foods[foodIndex(attr("Food"))]
		pcall(Window.SetStatus, Window, {
			{ "Cash", fmt(num("Cash")) },
			{ "Income", fmt(num("IncomePerSecond")) .. "/s" },
			{ "Power", fmt(num("Power")) },
			{ "Zone", stats.zone },
			{ "Mode", mode == "off" and "off" or mode .. (on.cast and on.train and (" %ds"):format(math.max(0, phaseEnds - now)) or "") },
			{ "Casts", ("%d (%d lost)"):format(stats.casts, stats.lost) },
			{ "Titans", ("%d caught, %s"):format(stats.titans, on.titan and stats.titan or "off") },
			{ "Reps", ("%d (%d x2)"):format(stats.reps, stats.x2) },
			{ "Bar", tostring(num("BarLevel")) },
			{ "Rod", rod and tostring(rod.Name) or "-" },
			{ "Food", food and tostring(food.Name) or "-" },
			{ "Slots", tostring(num("EquipSlots")) },
			{ "Bag", ("%d/%d"):format(num("FishCount"), Cfg.INV_MAX or 200) },
			{ "Carrots", tostring(num("LuckBoostThrows")) },
			{ "777", tostring(num("SecretCastBaits")) },
			{ "Now", note },
		})
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

Window:AddSettingsTab("CastForSeaMonster", {})

-- The game asks the server to rejoin you when idle (AfkRejoin); a click on Idled resets the clock.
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
	local armed = on.lucky or on.secret
	for k in pairs(on) do
		on[k] = false
	end
	if armed then
		task.spawn(disarm)
	end
	running = false
	if aimed then
		pcall(R.ThrowPower.FireServer, R.ThrowPower, nil) -- leave the throw at full power
	end
	task.spawn(stopTraining)
	pcall(closeMeter)
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().castSeaStop = nil
end)

getgenv().castSeaStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().castSeaStop = nil
end
