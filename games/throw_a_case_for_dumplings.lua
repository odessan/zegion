--[[ Throw a Case for Dumplings -- perfect throws, training with the x2 tap, place best, sell weak, bars, cases, plot, claims, Santa gifts (107503891174296)

     THROW  : Throw(meter, cap, lucky) is the whole protocol, and the server takes the client's meter as
              told: meter 1 is a PERFECT throw (2x power), anything above is clamped to 1. cap is the game's
              "lands in" slider: it never raises power but does lower it, so
              Squishy.powerForDistance(zone middle) lands in any zone you can already reach (aimed at
              zones 5 / 8 / 11 / 13, 4 of 4 landed there, 2026-12-18); -1 = full power. One throw per ~2.6s (Throw.Cooldown
              2.5 + latency); sooner answers "Too fast!", so the loop asks again every THROW_RETRY.
              The server wants you on the throw line ("Stand on the throw line!" from the plot). 8 studs
              behind the line's centre is still accepted and the game's own aim mode does not start there
              (on the line it locks the camera), so that is where the script stands. No cutscene, no
              meter: each catch shows as the game's own toast.
     LUCKY  : "Use lucky throws" passes lucky = true while you own LuckyThrows (x100 luck, from Santa
              gifts and rewards). Never buys any.
     TRAIN  : standing on your bar pad IS training: the game's TrainController starts it on touch and the
              server pays ~2 reps/s by itself (Iron Bar 3/rep: +30 Power in 5s idle). Rep(true), the x2
              bubble's rep, sent every TAP_GAP adds ~20% (+37 vs +30 in 5s); Rep spam faster adds nothing.
              The bubble's badge (x1 / x1.2 / x1.5 / x2 / x3, weights 50/25/14/8/3) is the server's own
              BonusMult attribute, re-rolled every ~4s; the server pays ONE bonus per roll, PerRep x
              BonusMult (+19K at x1, +22.8K at x1.2, +28.5K at x1.5, probed 2026-12-18). Waiting for a high
              roll only forfeits the low ones, so tapping every beat is already the maximum. The bubble
              on screen is popped too, through the game's own TrainController.TapBonus, and the tap runs
              whenever you are training, Auto train on or not.
              Training holds you at the bar with an AlignPosition, so the script calls the game's own
              TrainController.Stop() before every move away (a teleport without it is pulled back).
     BOTH   : Throw + Train on together take turns: "Throws per turn" throws, then "Train seconds".
     PLACE  : PlaceBest, from anywhere, whenever an unplaced squishy beats the weakest placed one or a
              slot is free. SELL: Sell(uid), from anywhere (proven 76 studs from the sell pad), sells
              unplaced squishies that earn less than your weakest placed one, never a kept rarity or a
              kept mutation (Ruby x10 and Rainbow x20 by default). Keeping every mutation filled the
              60-slot bag (60/60 mutated, 2026-12-18) and a full bag refuses every throw ("Backpack
              full!"). SellAll is never used: it ignores those protections.
     BUY    : BuyBar, BuyCrate(next), ExpandPlot, all from anywhere and strictly in order (BuyCrate(5) while
              owning 3 answered false, no charge). Cheapest affordable first, one per pass.
     CLAIM  : ClaimIndexAll, ClaimFree, OfflineClaim, ClaimDaily (when DailyNext passes), ClaimQuest(i) for
              each finished quest in the Quests attribute (proven: +20 stars, +$170K), ClaimTiers for the
              free season track (refused below 50 stars; UNPROVEN past it).
     SANTA  : the SantaFly event (or SantaState) gives a drop's id, t0, seed, count; SantaDrop.plan() lays
              out every gift. The script teleports to each landed gift and sends SantaClaim(id, i).
              SantaState returns a LIST of live drops. 4 gifts claimed live (2026-12-18). Arrival is
              judged flat: aiming 3 studs over the first raycast hit and requiring 3 studs in 3D made
              the trip re-jump in place forever after the last gift, and throwing waited behind it.

     ICE    : the Winter event (the code still calls it Cupid / hearts). A Blizzard runs 5 min of every 30
              (CupidEvent.now(), same clock on every server) and freezes 6 zones, always including 18. A
              throw landing in a frozen zone comes out frozen 25% of the time (reply.cupid), and only a FROZEN
              catch rolls for that zone's ONE Ice Block (25% in zones 1-7, 12% 8-12, 6% 13-17, 2.5% in 18,
              certain on the 4th / 8th / 16th / 40th). Live 17:00 Blizzard: zones 4, 5, 7, 8 in 61 throws,
              zone 8 alone took 46 (its 8th frozen catch). So during a Blizzard the script aims every
              throw at the lowest frozen zone still missing a block, then PlaceHearts from the line.
              Progress is State.Cupid: Hand, Placed, Pity by zone. 18 placed = Ice King.

     INDEX  : Squishy.slotChances(zone, case, how far into the zone) is the game's own odds table: each third
              of a zone opens two more slots and the best case lands on the top two (18% / 82%). The script
              scans every reachable spot and aims at the best total odds of a missing dumpling. With a high
              case the first one or two slots of older zones are ~0% (Case 26: 0.18% / 0.00009%) and no
              remote picks an older case, so those are skipped (INDEX_MIN_ODDS).

     Movement (measured 2026-12-18): a direct teleport of ~85 studs held (plot -> throw line); the hop
     ladder held to 40 and ran out of floor, not into a revert. Trips here are all under ~150 studs and go
     in JUMP-sized teleports.

     Probed and dead (do not re-probe):
       Throw from the plot / 15 studs behind the line   "Stand on the throw line!"
       Throw meter > 1, cap 1e12                        clamped: same power as meter 1
       Rep from 63 studs off the bar                    no Power
       BuyCrate skipping a tier                         false, no charge
     Not wired: StealDNA (Robux products only), Dice / lucky packs / bar skips / starter pack (Robux),
       group reward (needs the group joined), Gift, AdminRun, ClaimTier (one tier; ClaimTiers takes them all), Place / Hold (hand
       placing; PlaceBest does it).

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().caseDumplingsStop() ]]

-- config ---------------------------------------------------------------------
local THROW_GAP = 2.45 -- after an accepted throw, before asking again; the server's floor is ~2.55
local THROW_RETRY = 0.12 -- between asks while the server answers "Too fast!"
local LINE_BACK = -8 -- studs behind the line's centre: accepted there, and the aim mode stays off (-15 refused)
local LIFT = 4 -- root height over a pad / the line
local JUMP = 80 -- longest single teleport; ~85 held. Lower it if you get pulled back
local JUMP_SETTLE = 0.35
local TAP_GAP = 0.5 -- Rep(true) beat while training; faster measured no better
local PLACE_EVERY = 3
local SELL_GAP = 0.25 -- between single sells
local BUY_EVERY = 1
local CLAIM_EVERY = 30
local SANTA_POLL = 5
local INDEX_MIN_ODDS = 5 -- % per throw; a missing dumpling below this is skipped as out of reach
local PLACE_RETRY = 10-- after the Winter Incubator refuses your Ice Blocks, before asking again
local STUCK_AFTER = 30

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer

if getgenv and getgenv().caseDumplingsStop then
	getgenv().caseDumplingsStop() -- re-running must not stack a second panel/loop
end

local Shared = ReplicatedStorage:WaitForChild("Shared", 10)
if not (Shared and Shared:FindFirstChild("Lib") and Shared.Lib:FindFirstChild("Squishy")) then
	warn("[cases] this is not Throw a Case for Dumplings (no Shared.Lib.Squishy)")
	return
end
local Net = require(Shared.Lib.Net)
local peek = require(Shared.Lib.Fusion).peek
local State = require(Shared.Client.State)
local Squishy = require(Shared.Lib.Squishy)
local GameConfig = require(Shared.Configs.GameConfig)
local SantaDrop = require(Shared.Configs.SantaDrop)
local CupidEvent = require(Shared.Lib.CupidEvent) -- the live event's clock, Winter included
local Registry = require(Shared.Lib.ClientRegistry)

local okNotify, Notify = pcall(require, Shared.Client.Notify)
if not okNotify then
	Notify = nil
end

local running = true
local conns = {}
local throwOn, trainOn, tapOn, luckyOn, toastOn = false, false, true, false, true
local placeOn, sellOn, iceOn, indexOn = false, false, false, false
local barOn, caseOn, plotOn, claimOn, santaOn = false, false, false, false, false
local keepRarity, keepMutation = {}, {} -- keepMutation is keyed by the item's m (1 = none)
local THROWS_PER_TURN, TRAIN_SECONDS = 15, 45
local stats = { throws = 0, since = os.clock(), last = "-", best = 0, bestName = "-", sold = 0, soldCash = 0, gifts = 0 }

-- notes ----------------------------------------------------------------------
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end
local function short(n)
	n = tonumber(n) or 0
	local units = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc" }
	local i = 1
	while math.abs(n) >= 1000 and i < #units do
		n, i = n / 1000, i + 1
	end
	return (i == 1 and "%.0f%s" or "%.2f%s"):format(n, units[i])
end
assert(short(950) == "950" and short(1500) == "1.50K" and short(2e14) == "200.00T")

local function ask(name, ...)
	local ok, r = pcall(Net.InvokeServer, Net, name, ...)
	if ok then
		return r
	end
	warn("[cases] " .. name .. " threw: " .. tostring(r))
	return nil
end

local function get(key)
	local ok, v = pcall(peek, State[key])
	return ok and v or nil
end

-- world ----------------------------------------------------------------------
local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		return char:FindFirstChild("HumanoidRootPart"), hum
	end
	return nil
end

local function game_()
	return workspace:FindFirstChild("SquishyGame")
end

local function lineSpot()
	local g = game_()
	local zone = g and g:FindFirstChild("ThrowZone") and g.ThrowZone:FindFirstChild("Zone")
	return zone and zone.Position + Vector3.new(0, LIFT, LINE_BACK)
end

local function barSpot()
	local g = game_()
	local plots = g and g:FindFirstChild("Plots")
	local plot = plots and plots:FindFirstChild("Plot" .. tostring(player:GetAttribute("Plot")))
	local pad = plot and plot:FindFirstChild("PullBar") and plot.PullBar:FindFirstChild("BarPad")
	return pad and pad.Position + Vector3.new(0, LIFT - 1, 0), pad
end

local function controller(name)
	local ok, c = pcall(Registry.TryGet, name)
	return ok and c or nil
end

-- Training anchors you to the bar; the game's own Stop releases it (and sends TrainStop).
local function leaveBar()
	if player:GetAttribute("Training") or get("Training") then
		local tr = controller("TrainController")
		if tr then
			pcall(tr.Stop)
		end
		task.wait(0.2)
		if player:GetAttribute("Training") then
			pcall(Net.FireServer, Net, "TrainStop") -- Stop says nothing when only the server was training
		end
	end
end

local function put(pos)
	local root = rootPart()
	if root then
		root.CFrame = CFrame.new(pos) * root.CFrame.Rotation
		root.AssemblyLinearVelocity = Vector3.zero
	end
end

local function flat(v)
	return Vector3.new(v.X, 0, v.Z).Magnitude
end

-- JUMP-sized teleports, each checked; two undone jumps in a row give up. Arrival is judged flat: a
-- landing a few studs below the aim point (physics settling onto the floor) is there, not a reason
-- to jump again, and the jump count is bounded so a target that can never be reached ends the trip.
local function travel(goal, alive)
	local undone = 0
	local root0 = rootPart()
	local jumps = root0 and math.ceil(flat(goal - root0.Position) / JUMP) + 3 or 0
	while alive() and undone < 2 and jumps > 0 do
		jumps -= 1
		local root = rootPart()
		if not root then
			return false
		end
		local d = goal - root.Position
		if flat(d) < 3 and math.abs(d.Y) < 10 then
			return true
		end
		local to = d.Magnitude <= JUMP and goal or root.Position + d.Unit * JUMP
		put(to)
		task.wait(JUMP_SETTLE)
		root = rootPart()
		if not root then
			return false
		end
		if flat(root.Position - to) > 8 then
			undone += 1
		else
			undone = 0
		end
	end
	local root = rootPart()
	return root ~= nil and flat(goal - root.Position) < 3
end

-- squishies ------------------------------------------------------------------
local function incomeOf(item)
	local ok, v = pcall(Squishy.income, item)
	return ok and tonumber(v) or 0
end

local function rarityOf(item)
	local def = GameConfig.Squishies[item.k]
	return def and def.Rarity or "?"
end

-- weakest placed income, placed count, slot count, and the unplaced list
local function plot()
	local inv, placed = get("Inv") or {}, get("Placed") or {}
	local isPlaced, low, n = {}, math.huge, 0
	for _, uid in pairs(placed) do
		isPlaced[uid] = true
		if inv[uid] then
			n += 1
			low = math.min(low, incomeOf(inv[uid]))
		end
	end
	local loose = {}
	for uid, item in pairs(inv) do
		if not isPlaced[uid] then
			table.insert(loose, { uid = uid, item = item, income = incomeOf(item) })
		end
	end
	return (n > 0 and low or 0), n, get("Slots") or 10, loose
end

local function sellable(e, low, full)
	if not full or e.income >= low then
		return false
	end
	if keepRarity[rarityOf(e.item)] then
		return false
	end
	return not keepMutation[e.item.m or 1]
end
do
	keepMutation[6] = true
	assert(sellable({ income = 1, item = { k = "?", m = 1 } }, 5, true))
	assert(not sellable({ income = 1, item = { k = "?", m = 1 } }, 5, false))
	assert(not sellable({ income = 9, item = { k = "?", m = 1 } }, 5, true))
	assert(sellable({ income = 1, item = { k = "?", m = 2 } }, 5, true))
	assert(not sellable({ income = 1, item = { k = "?", m = 6 } }, 5, true))
	keepMutation[6] = nil
end

local function showCatch(r)
	local item = { k = r.k, m = r.m, s = r.s }
	local okName, name = pcall(Squishy.fullName, item)
	name = okName and name or tostring(r.k)
	local inc = tonumber(r.income) or incomeOf(item)
	stats.last = ("%s $%s/s"):format(name, short(inc))
	if inc > stats.best then
		stats.best, stats.bestName = inc, name
	end
	if toastOn and Notify then
		pcall(Notify.push, "ok", ("%s%s  $%s/s  zone %s"):format(r.lucky and "LUCKY " or "", name, short(inc), tostring(r.zone)))
	end
end

-- farm -----------------------------------------------------------------------
local lastThrow = 0

-- cap limits the throw's power so it lands in a nearer zone; nil throws at full power
local function throwOnce(alive, cap)
	leaveBar()
	local spot = lineSpot()
	if not spot then
		step("no throw line")
		note("cannot find the throw line")
		task.wait(1)
		return
	end
	local root = rootPart()
	if not root then
		task.wait(0.5)
		return
	end
	if flat(root.Position - spot) > 3 then
		step("to the line")
		if not travel(spot, alive) then
			note("could not reach the throw line")
			task.wait(1)
			return
		end
	end
	local left = lastThrow + THROW_GAP - os.clock()
	if left > 0 then
		task.wait(left)
	end
	step("throw")
	while alive() do
		local lucky = luckyOn and (tonumber(player:GetAttribute("LuckyThrows")) or 0) > 0
		local r = ask("Throw", 1, cap or -1, lucky and not cap)
		if type(r) == "table" and r.ok then
			lastThrow = os.clock()
			stats.throws += 1
			showCatch(r)
			note(("threw %s (power %s)"):format(r.dist and math.floor(r.dist) .. " studs" or "?", short(r.power)))
			return r
		end
		local err = type(r) == "table" and tostring(r.err) or "no reply"
		if err ~= "Too fast!" then
			note("throw refused: " .. err)
			if not err:find("Backpack") then
				warn("[cases] throw refused: " .. err)
			end
			task.wait(err:find("Backpack") and 3 or 1)
			return nil
		end
		task.wait(THROW_RETRY)
	end
	return nil
end

local function trainFor(seconds, alive)
	local spot, pad = barSpot()
	if not spot then
		step("no bar")
		note("cannot find your bar")
		task.wait(1)
		return
	end
	local root = rootPart()
	if root and flat(root.Position - spot) > 4 and not get("Training") then
		step("to the bar")
		travel(spot, alive)
	end
	step("train")
	local p0, t0 = tonumber(player:GetAttribute("Power")) or 0, os.clock()
	while alive() and os.clock() - t0 < seconds do
		-- Begin is what a step onto the pad calls. A bare TrainStart trains on the server only: the
		-- client never enters training, so it spawns no bubbles and sends no reps of its own.
		local tr = not get("Training") and controller("TrainController")
		if tr then
			pcall(tr.Begin, pad)
		end
		local gained = (tonumber(player:GetAttribute("Power")) or 0) - p0
		note(("training +%s Power (%.1f/s)"):format(short(gained), gained / math.max(os.clock() - t0, 0.1)))
		task.wait(TAP_GAP)
	end
end

-- body thread: the only thing that moves the character ------------------------
local santaJob -- { id, t0, seed, count, got }

local function santaGifts(job)
	local out = {}
	local okPlan, plan = pcall(SantaDrop.plan, job.seed, job.count)
	if not okPlan then
		return out
	end
	local got = {}
	for _, i in ipairs(job.got or {}) do
		got[i] = true
	end
	local now = workspace:GetServerTimeNow()
	for i, g in pairs(plan) do
		local land = job.t0 + g.t + SantaDrop.Toss
		if not got[i] and now >= land and now < land + SantaDrop.Life then
			table.insert(out, { i = i, x = g.x, z = g.z })
		end
	end
	return out
end

local function groundY(x, z)
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = { player.Character }
	params.RespectCanCollide = true -- the gifts and their effects are not floor
	local hit = workspace:Raycast(Vector3.new(x, 400, z), Vector3.new(0, -600, 0), params)
	return hit and hit.Position.Y or 154
end

local function santaRun(running_)
	local function alive()
		return running_() and santaOn -- switching Santa off ends the trip, not only the next gift
	end
	local job = santaJob
	local gifts = santaGifts(job)
	if #gifts == 0 then
		local stillComing = workspace:GetServerTimeNow() < job.t0 + SantaDrop.length() + SantaDrop.Toss
		if not stillComing then
			santaJob = nil
		end
		return false
	end
	leaveBar()
	for _, g in ipairs(gifts) do
		if not (alive() and santaOn) then
			break
		end
		step("santa gift " .. g.i)
		travel(Vector3.new(g.x, groundY(g.x, g.z) + 3, g.z), alive)
		local r = ask("SantaClaim", job.id, g.i)
		job.got = job.got or {}
		table.insert(job.got, g.i)
		if type(r) == "table" and r.ok then
			stats.gifts += 1
			print(("[cases] santa gift %d: %s"):format(g.i, tostring(r.text)))
		else
			print(("[cases] santa gift %d refused: %s"):format(g.i, type(r) == "table" and tostring(r.err) or tostring(r)))
		end
	end
	return true
end

-- ice blocks: one per zone, caught only while that zone is frozen
local function ice()
	local c = get("Cupid")
	c = type(c) == "table" and c or {}
	local hand, placed = c.Hand or {}, c.Placed or {}
	return hand, placed, function(z)
		return hand[z] or hand[tostring(z)] or placed[z] or placed[tostring(z)]
	end
end

-- lowest zone that is wanted and within reach; the low ones have the best odds
local function pickZone(zones, owned, reach)
	local best
	for _, z in pairs(zones) do
		if z <= reach and not owned(z) and (not best or z < best) then
			best = z
		end
	end
	return best
end
do
	local has = function(z)
		return z == 4
	end
	assert(pickZone({ 4, 8, 5, 18 }, has, 13) == 5)
	assert(pickZone({ 4, 18 }, has, 13) == nil)
end

local function iceZone()
	local now = iceOn and CupidEvent.now()
	if not (now and now.active) then
		return nil
	end
	local _, _, owned = ice()
	local _, reach = Squishy.throwDistance(tonumber(player:GetAttribute("Power")) or 0, 1)
	return pickZone(now.zones, owned, reach), now
end

local placeAfter = 0
local function placeIce(alive)
	step("place ice blocks")
	local r = ask("PlaceHearts")
	if not (type(r) == "table" and r.ok) then
		-- never refused for distance so far; the pad is the fallback if it is
		local pad = game_() and game_():FindFirstChild("WinterStand") and game_().WinterStand:FindFirstChild("WinterPad")
		if pad then
			leaveBar()
			travel(pad.Position + Vector3.new(0, LIFT - 1, 0), alive)
			r = ask("PlaceHearts")
		end
	end
	if type(r) == "table" and r.ok then
		print(("[cases] placed %s ice block(s)"):format(tostring(r.moved)))
		for _, text in pairs(r.rewards or {}) do
			print("[cases] ice reward: " .. tostring(text))
		end
	else
		placeAfter = os.clock() + PLACE_RETRY
		warn("[cases] ice blocks refused: " .. (type(r) == "table" and tostring(r.err) or tostring(r)))
	end
end

-- true when it used the turn
local function iceRun()
	local function alive()
		return running and iceOn
	end
	if next((ice())) ~= nil and os.clock() >= placeAfter then
		placeIce(alive)
		return true
	end
	local z = iceZone()
	if not z then
		return false
	end
	local zone = GameConfig.Zones[z]
	local r = throwOnce(alive, math.ceil(Squishy.powerForDistance(zone.Start + zone.Length * 0.5)))
	if r then
		if r.cupid then
			task.wait(0.3) -- the block reaches State.Cupid with the next state push
		end
		-- r.cupid is only "this one is frozen"; the block itself shows up in Hand
		local got = r.cupid and next((ice())) ~= nil
		local what = got and "ICE BLOCK" or r.cupid and "frozen, no block" or "not frozen"
		print(("[cases] ice throw at zone %d landed in %s: %s"):format(z, tostring(r.zone), what))
		note(("ice: zone %d, %s"):format(z, what))
	end
	return true
end

-- index: the landing spot with the best total odds of something not in the index yet
local indexNote = "-"
local function indexTarget()
	local index, crate = get("Index") or {}, get("Crate")
	local farthest = Squishy.throwDistance(tonumber(player:GetAttribute("Power")) or 0, 1)
	local bestOdds, bestDist, bestZone, easy, hard = 0, nil, nil, 0, 0
	for z, list in ipairs(GameConfig.ZoneSquishies) do
		local zone, top = GameConfig.Zones[z], {}
		for f = 0.02, 0.98, 0.04 do
			local dist = zone.Start + zone.Length * f
			if dist > farthest then
				break
			end
			local sum = 0
			for i, chance in ipairs(Squishy.slotChances(z, crate, f)) do
				if not index[list[i]] then
					top[i] = math.max(top[i] or 0, chance)
					if chance >= INDEX_MIN_ODDS then
						sum += chance
					end
				end
			end
			if sum > bestOdds then
				bestOdds, bestDist, bestZone = sum, dist, z
			end
		end
		for i, k in ipairs(list) do
			if not index[k] then
				if (top[i] or 0) >= INDEX_MIN_ODDS then
					easy += 1
				else
					hard += 1
				end
			end
		end
	end
	indexNote = ("%d to catch, %d out of reach"):format(easy, hard)
	return bestDist, bestZone, bestOdds
end

-- true when it used the turn
local function indexRun()
	local dist, z, odds = indexTarget()
	if not dist then
		return false
	end
	-- a perfect throw adds MeterStuds on top of what the power gives
	local cap = math.ceil(Squishy.powerForDistance(dist - GameConfig.Throw.MeterStuds))
	local r = throwOnce(function()
		return running and indexOn
	end, cap)
	if r then
		note(("index: zone %d, %.0f%% odds, %s"):format(z, odds, r.isNew and "NEW!" or "not new"))
		if r.isNew then
			print(("[cases] index: new %s (zone %s, aimed %d at %.0f%%)"):format(tostring(r.k), tostring(r.zone), z, odds))
			ask("ClaimIndexAll")
		end
	end
	return true
end

local phase, phaseAt, phaseThrows = "throw", os.clock(), 0

task.spawn(function()
	while running do
		local function alive()
			return running
		end
		local ok, err = pcall(function()
			if santaOn and santaJob and santaRun(alive) then
				return
			end
			if iceOn and iceRun() then
				return
			end
			if indexOn and indexRun() then
				return
			end
			local mode = (throwOn and trainOn) and "both" or throwOn and "throw" or trainOn and "train" or nil
			if mode == "throw" then
				throwOnce(function()
					return running and throwOn
				end)
			elseif mode == "train" then
				trainFor(1, function()
					return running and trainOn and not throwOn
				end)
			elseif mode == "both" then
				local both = function()
					return running and throwOn and trainOn
				end
				if phase == "throw" then
					throwOnce(both)
					phaseThrows += 1
					if phaseThrows >= THROWS_PER_TURN then
						phase, phaseAt = "train", os.clock()
					end
				else
					trainFor(math.max(TRAIN_SECONDS - (os.clock() - phaseAt), 0), function()
						return both() and not iceZone() -- a Blizzard does not wait for the turn to end
					end)
					if os.clock() - phaseAt >= TRAIN_SECONDS then
						phase, phaseThrows = "throw", 0
					end
				end
			else
				step("idle")
				task.wait(0.2)
			end
		end)
		if not ok then
			warn("[cases] body loop threw:", err)
			task.wait(1)
		end
		task.wait()
	end
end)

-- loops that never move you ---------------------------------------------------
local function every(seconds, isOn, name, fn)
	task.spawn(function()
		while running do
			if isOn() then
				local ok, err = pcall(fn)
				if not ok then
					warn("[cases] " .. name .. " threw:", err)
				end
			end
			task.wait(seconds)
		end
	end)
end

-- the power-up bubble: popped the way a click does, plus the bare rep for rolls with no bubble up
every(TAP_GAP, function()
	return tapOn and player:GetAttribute("Training") == true
end, "tap", function()
	local bubble, tr = get("TrainBonus"), controller("TrainController")
	if bubble and not bubble.Popped and tr then
		tr.TapBonus(bubble.Id)
	else
		Net:FireServer("Rep", true)
	end
end)

local lastPlace = 0
every(PLACE_EVERY, function()
	return placeOn
end, "place best", function()
	local low, n, slots, loose = plot()
	for _, e in ipairs(loose) do
		if n < slots or e.income > low then
			local before = tonumber(player:GetAttribute("Income")) or 0
			lastPlace = os.clock()
			ask("PlaceBest")
			task.wait(1)
			local now = tonumber(player:GetAttribute("Income")) or 0
			if now ~= before then
				print(("[cases] place best: $%s/s -> $%s/s"):format(short(before), short(now)))
			end
			return
		end
	end
end)

every(1, function()
	return sellOn and os.clock() - lastPlace > 1.5
end, "sell", function()
	local low, n, slots, loose = plot()
	table.sort(loose, function(a, b)
		return a.income < b.income
	end)
	for _, e in ipairs(loose) do
		if not (running and sellOn) or os.clock() - lastPlace < 1.5 then
			return
		end
		-- placing first: a loose squishy that beats the weakest placed one is PlaceBest's, not ours
		if sellable(e, low, n >= slots) then
			local okP, price = pcall(Squishy.sellPrice, e.item)
			local r = ask("Sell", e.uid)
			if r then
				stats.sold += 1
				stats.soldCash += okP and tonumber(price) or 0
				print(("[cases] sold %s %s ($%s/s, weakest placed $%s/s)"):format(rarityOf(e.item), tostring(e.item.k), short(e.income), short(low)))
			else
				warn("[cases] sell refused: " .. tostring(e.uid))
				task.wait(5)
				return
			end
			task.wait(SELL_GAP)
		end
	end
end)

local function nextBuys()
	local rows = {}
	local bar, crate, slots = get("Bar") or 1, get("Crate") or 1, get("Slots") or 10
	if barOn and GameConfig.Bars[bar + 1] then
		local b = GameConfig.Bars[bar + 1]
		table.insert(rows, { name = b.Name, cost = b.Price, call = { "BuyBar" } })
	end
	if caseOn and GameConfig.Crates[crate + 1] then
		local c = GameConfig.Crates[crate + 1]
		table.insert(rows, { name = c.Name, cost = c.Price, call = { "BuyCrate", crate + 1 } })
	end
	if plotOn then
		for _, u in ipairs(GameConfig.SlotUpgrades or {}) do
			if u.Slots > slots then
				table.insert(rows, { name = u.Slots .. " slots", cost = u.Price, call = { "ExpandPlot" } })
				break
			end
		end
	end
	table.sort(rows, function(a, b)
		return a.cost < b.cost
	end)
	return rows
end

local parkedBuy = {}
every(BUY_EVERY, function()
	return barOn or caseOn or plotOn
end, "buy", function()
	local cash = tonumber(player:GetAttribute("Money")) or 0
	local rows = nextBuys()
	pending.next = rows[1] and ("%s $%s"):format(rows[1].name, short(rows[1].cost)) or "all bought"
	for _, row in ipairs(rows) do
		if cash >= row.cost and os.clock() > (parkedBuy[row.name] or 0) then
			local r = ask(table.unpack(row.call))
			if r == true or (type(r) == "table" and r.ok) then
				print(("[cases] bought %s for $%s"):format(row.name, short(row.cost)))
				note("bought " .. row.name)
			else
				parkedBuy[row.name] = os.clock() + 30
				warn(("[cases] buy refused: %s ($%s, cash $%s)"):format(row.name, short(row.cost), short(cash)))
			end
			return
		end
	end
end)

local function claimAll()
	local function report(what, r)
		if r == true or (type(r) == "table" and r.ok) then
			print("[cases] claimed " .. what)
		end
	end
	report("index", ask("ClaimIndexAll"))
	if player:GetAttribute("FreeClaimed") == false then
		report("free gift", ask("ClaimFree"))
	end
	if (tonumber(player:GetAttribute("OfflineCash")) or 0) > 0 then
		report("offline cash", ask("OfflineClaim"))
	end
	local nextDaily = tonumber(player:GetAttribute("DailyNext"))
	if nextDaily and nextDaily <= os.time() then
		report("daily reward", ask("ClaimDaily"))
	end
	local okQ, quests = pcall(HttpService.JSONDecode, HttpService, player:GetAttribute("Quests") or "[]")
	if okQ and type(quests) == "table" then
		for i, q in ipairs(quests) do
			if not q.c and (q.p or 0) >= (q.n or math.huge) then
				report("quest " .. i .. " (" .. tostring(q.k) .. ")", ask("ClaimQuest", i))
			end
		end
	end
	report("season tiers", ask("ClaimTiers"))
end
every(CLAIM_EVERY, function()
	return claimOn
end, "claim", claimAll)

-- Santa: the event hands over the drop; a poll catches one that started before we listened
local santaRemote = ReplicatedStorage:FindFirstChild("_Net") and ReplicatedStorage._Net:FindFirstChild("SantaFly")
if santaRemote then
	table.insert(conns, santaRemote.OnClientEvent:Connect(function(d)
		if type(d) == "table" and type(d.id) == "number" and type(d.t0) == "number" then
			santaJob = d
			print("[cases] santa drop " .. d.id .. " (" .. tostring(d.count) .. " gifts)")
		end
	end))
end
every(SANTA_POLL, function()
	return santaOn and not santaJob
end, "santa", function()
	-- a list of live drops (the game's own controller loops over it)
	local list = ask("SantaState")
	for _, d in pairs(type(list) == "table" and list or {}) do
		if type(d) == "table" and type(d.id) == "number" and type(d.t0) == "number" then
			santaJob = d
			break
		end
	end
end)

-- watchdog: a parked body thread cannot report itself
task.spawn(function()
	local warned = 0
	while running do
		task.wait(5)
		if mark ~= "idle" and mark ~= "train" and os.clock() - markAt > STUCK_AFTER and os.clock() - warned > STUCK_AFTER then
			warned = os.clock()
			warn(("[cases] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Throw a Case for Dumplings", statusBar = true })
if not Window then
	running = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	return -- panel_obsidian.lua already said why
end

-- A Multi dropdown hands over a map; a config restore can hand over a list.
local function ticked(picked)
	local out = {}
	for k, v in pairs(picked or {}) do
		if type(k) == "number" then
			out[v] = true
		elseif v then
			out[k] = true
		end
	end
	return out
end
assert(ticked({ "a" }).a and ticked({ a = true }).a and not ticked({ a = false }).a)

local Tab = Window:AddTab("Main", "package")
local Farm = Tab:AddLeftGroupbox("Farm", "target")
Farm:AddToggle("Throw", {
	Text = "Auto throw",
	Tooltip = "Perfect throw every ~2.6s (the server's limit), from just behind the throw line. With Auto train on too, they take turns.",
	Default = false,
	Callback = function(state)
		throwOn = state
		print("[cases] auto throw " .. (state and "on" or "off") .. (state and "" or ("\n" .. debug.traceback("", 2))))
		phase, phaseThrows = "throw", 0
		stats.since, stats.throws = os.clock(), 0
		if not state then
			note("stopped")
		end
	end,
})
Farm:AddToggle("Train", {
	Text = "Auto train",
	Tooltip = "Stands on your bar (training pays by itself there). With Auto throw on too, they take turns.",
	Default = false,
	Callback = function(state)
		trainOn = state
		if not state then
			task.spawn(leaveBar)
		end
	end,
})
Farm:AddToggle("Tap", {
	Text = "Press the power-up bubble",
	Tooltip = "Pops the x1 - x3 bubble whenever you are training, even with Auto train off.",
	Default = true,
	Callback = function(state)
		tapOn = state
	end,
})
Farm:AddInput("ThrowsPerTurn", {
	Text = "Throws per turn",
	Default = tostring(THROWS_PER_TURN),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		THROWS_PER_TURN = math.max(1, math.floor(tonumber(text) or THROWS_PER_TURN))
	end,
})
Farm:AddInput("TrainSeconds", {
	Text = "Train seconds per turn",
	Default = tostring(TRAIN_SECONDS),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		TRAIN_SECONDS = math.max(1, tonumber(text) or TRAIN_SECONDS)
	end,
})
Farm:AddToggle("Lucky", {
	Text = "Use my lucky throws",
	Tooltip = "Spends lucky throws you already own (x100 luck). Never buys any.",
	Default = false,
	Callback = function(state)
		luckyOn = state
	end,
})
Farm:AddToggle("Toasts", {
	Text = "Show each catch",
	Tooltip = "The game's own toast, since the throw animation is skipped.",
	Default = true,
	Callback = function(state)
		toastOn = state
	end,
})

local Pets = Tab:AddRightGroupbox("Squishies", "paw-print")
Pets:AddToggle("Place", {
	Text = "Auto place best",
	Tooltip = "The game's Place Best, whenever a squishy in your bag beats your weakest placed one or a slot is free.",
	Default = false,
	Callback = function(state)
		placeOn = state
	end,
})
Pets:AddToggle("Sell", {
	Text = "Sell weak squishies",
	Tooltip = "Sells unplaced squishies earning less than your weakest placed one, only once your plot is full. Permanent.",
	Default = false,
	Callback = function(state)
		sellOn = state
	end,
})
local rarities = {}
for name in pairs(GameConfig.Rarities) do
	table.insert(rarities, name)
end
table.sort(rarities, function(a, b)
	return GameConfig.Rarities[a].Order < GameConfig.Rarities[b].Order
end)
local keepDefault = {}
for _, name in ipairs(rarities) do
	if GameConfig.Rarities[name].Order >= 6 then -- Mythic and up start protected
		keepRarity[name] = true
		table.insert(keepDefault, name)
	end
end
Pets:AddDropdown("KeepRarities", {
	Text = "Never sell these rarities",
	Values = rarities,
	Default = keepDefault,
	Multi = true,
	Callback = function(picked)
		table.clear(keepRarity)
		for k in pairs(ticked(picked)) do
			keepRarity[k] = true
		end
	end,
})

-- Only the rare mutations start protected: Gold (13%) and the Frosty event mutation (every winter catch)
-- filled the 60-slot bag within minutes when every mutation was kept, and a full bag stops all throws.
local mutationNames, mutationIndex, keepMutDefault = {}, {}, {}
for i, m in ipairs(GameConfig.Mutations) do
	if m.Name and m.Name ~= "" then
		local label = ("%s x%s"):format(m.Name, tostring(m.Mult))
		mutationIndex[label] = i
		table.insert(mutationNames, label)
		if (m.Mult or 1) >= 10 then
			keepMutation[i] = true
			table.insert(keepMutDefault, label)
		end
	end
end
Pets:AddDropdown("KeepMutations", {
	Text = "Never sell these mutations",
	Values = mutationNames,
	Default = keepMutDefault,
	Multi = true,
	Callback = function(picked)
		table.clear(keepMutation)
		for label in pairs(ticked(picked)) do
			if mutationIndex[label] then
				keepMutation[mutationIndex[label]] = true
			end
		end
	end,
})

local Up = Tab:AddLeftGroupbox("Buy", "trending-up")
Up:AddToggle("Bars", {
	Text = "Auto buy bars",
	Tooltip = "Next pull-up bar: more Power per rep. From anywhere.",
	Default = false,
	Callback = function(state)
		barOn = state
	end,
})
Up:AddToggle("Cases", {
	Text = "Auto buy cases",
	Tooltip = "Next case: more luck on every throw. From anywhere.",
	Default = false,
	Callback = function(state)
		caseOn = state
	end,
})
Up:AddToggle("Plot", {
	Text = "Auto expand plot",
	Tooltip = "More slots for placed squishies. From anywhere.",
	Default = false,
	Callback = function(state)
		plotOn = state
	end,
})

local Free = Tab:AddRightGroupbox("Free stuff", "gift")
Free:AddToggle("Claim", {
	Text = "Auto claim rewards",
	Tooltip = "Index, free gift, offline cash, daily reward, finished quests and season tiers, every 30s. From anywhere.",
	Default = false,
	Callback = function(state)
		claimOn = state
	end,
})
Free:AddToggle("Santa", {
	Text = "Grab Santa's gifts",
	Tooltip = "When Santa flies over, teleports to each landed gift and claims it (cash, Power, sometimes a lucky throw).",
	Default = false,
	Callback = function(state)
		santaOn = state
	end,
})

Free:AddToggle("Ice", {
	Text = "Collect Ice Blocks",
	Tooltip = "During a Blizzard (5 min of every 30), aims throws at frozen zones you still need and places the blocks. Goes before Throw and Train. Keep Auto sell on, or the bag fills up.",
	Default = false,
	Callback = function(state)
		iceOn = state
	end,
})

Free:AddToggle("Index", {
	Text = "Complete the index",
	Tooltip = "Aims throws at the spot most likely to catch a dumpling you have never had, and claims each new one. Goes before Throw and Train until none are left in reach. Keep Auto sell on, or the bag fills up.",
	Default = false,
	Callback = function(state)
		indexOn = state
	end,
})

local function iceNote()
	local hand, placed = ice()
	local e = CupidEvent.now()
	local have = CupidEvent.count(hand) + CupidEvent.count(placed)
	local when = "over"
	if e.active then
		when = ("BLIZZARD %d:%02d"):format(e.left // 60, e.left % 60)
	elseif e.nextIn < math.huge then
		when = ("next %d:%02d"):format(e.nextIn // 60, e.nextIn % 60)
	end
	return ("%d/%d, %s"):format(have, CupidEvent.Total, when)
end

-- Worked out here, not in the Heartbeat below: calling the game's own module there made every later
-- SetStatus fail silently, and the strip froze on its first text.
local iceText = "-"
every(0.5, function()
	return iceOn
end, "ice status", function()
	iceText = iceNote()
end)

local nowNote, nextNote, nextStrip = "idle", "-", 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	if pending.now then
		nowNote, pending.now = pending.now, nil
	end
	if pending.next then
		nextNote, pending.next = pending.next, nil
	end
	local t = os.clock()
	if t < nextStrip then
		return
	end
	nextStrip = t + 0.5
	local mins = math.max((t - stats.since) / 60, 1 / 60)
	pcall(Window.SetStatus, Window, {
		{ "Cash", "$" .. short(player:GetAttribute("Money")) },
		{ "Income", "$" .. short(player:GetAttribute("Income")) .. "/s" },
		{ "Power", short(player:GetAttribute("Power")) },
		{ "Throws", throwOn and ("%d (%.1f/min)"):format(stats.throws, stats.throws / mins) or "-" },
		{ "Last", stats.last },
		{ "Best", stats.best > 0 and ("%s $%s/s"):format(stats.bestName, short(stats.best)) or "-" },
		{ "Sold", stats.sold > 0 and ("%d, $%s"):format(stats.sold, short(stats.soldCash)) or "-" },
		{ "Gifts", stats.gifts > 0 and tostring(stats.gifts) or "-" },
		{ "Ice", iceOn and iceText or "-" },
		{ "Index", indexOn and indexNote or "-" },
		{ "Next buy", (barOn or caseOn or plotOn) and nextNote or "-" },
		{ "Now", nowNote },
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
Window:AddSettingsTab("CaseDumplings", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	if not running then
		return
	end
	running = false
	iceOn, indexOn = false, false
	throwOn, trainOn, placeOn, sellOn, barOn, caseOn, plotOn, claimOn, santaOn = false, false, false, false, false, false, false, false, false
	task.spawn(leaveBar)
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().caseDumplingsStop = nil
end)

getgenv().caseDumplingsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().caseDumplingsStop = nil
end
