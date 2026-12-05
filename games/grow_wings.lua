--[[ Grow Wings -- catch the best bird your stamina reaches, pen the best, molt, upgrade, claim (135213262003668)

     CATCH   : birds fly in 13 altitude bands (Config.World.Bands; Meadow Air 22-72 ... The Cosmos 6830-7640), each
               a Configuration in ReplicatedStorage.GrowWings.Runtime.Pets with State = "Wild". Remotes.Catch(petId)
               is range-checked (refused from 262 studs, taken at 3); Util.PetPosition(attrs, serverNow) is the
               server's own position, so no rendered model is needed. Carry cap 1; landing inside the home disc
               (HomeZone DiscRadius 83, nest = Feathers.NestPosition()) banks it: Stats.Banked +1, new pet in
               Snapshot.Pets, and the game's PrizeRoll reveal opens ("Click to continue"), closed with its own
               PrizeRoll._abort. Flying into any bird picks it up (Rules.CarryingBlocksAutoPickup): a stray.
     STAMINA : the altitude gate. Server-billed per stud: climbing ~1.67 x ThinAir(y), level flight ~0.28 x
               ThinAir(y) x the wings' CostMult (measured ~11 per stud at Y 590 with Bluebird wings), descending
               ~free (120 studs down cost 5). ThinAir is x1 at the ground, x25 at 571, x10M at 7700. At 0 the
               server sets FlightState "Exhausted" and Rules.ExhaustedCannotCatch refuses every Catch (91 tries
               next to a SkyWhale). Rest islands (Islands.*, SurfaceType=Rest, tiers at Y ~78 / 162 / 315 / 580)
               refill to full in ~3s. So a strike is: climb island to island (each leg refilled), step off the
               rim, drop to the bird's height (free), cross level, Catch, drop to the ground, fly home low.
               2026-12-06: band-3 Toucan (1000/s) from T4 in 20s, 580 of 1947 stamina. A bird above the highest
               island is out of reach (Cosmos glide: Exhausted at 7200 with 1239 stamina).
     ISLANDS : all 13 tiers exist (Config.World.Tiers Y 80 ... 7700) but stream in only near them; the ladder uses
               tiers known in a row from T1 (T5 -> T11 in one leg ran dry 3 times), every island ever seen is kept
               by name, and an idle farm climbs to the next tier's height and hovers until it streams in (found
               T6 + T7 at Y 1497). Above the top known island a bird costs the priced climb (Eagle 223 up, fine).
     LIVE    : 2026-12-06 all toggles: 17 catches in 170s at bands 4-5, income $963/s -> $3.09M/s, molt stage
               4 (9.9K -> 30.8K stamina); later bands 6-7 (Eagle 857K/s, Falcon 546K/s), $4.8M/s, 0 errors.
     FLIGHT  : our own per-Heartbeat CFrame glide with the game's GWFlightVelocity (LinearVelocity, MaxForce 1e9)
               switched off each frame: with it on, every air glide was "pulled back". 250-450 studs/s held.
     PENS    : only PenSlots pets earn. PetAction("PenBest") + Upgrade("Pens") (100 cash): $71/s -> $964/s.
     MOLT    : Remotes.Molt() at the nest spends Config.Stage(n+1).Cost feathers and ADDS 60% of your stamina
               (Molt.StaminaPct; 6135 -> 9816), then a ~8s cutscene (Molt.Busy()). Feathers come from banking.
     WINGS   : PetAction("Equip", id) while grounded; the equipped species' CostMult scales flight cost
               (Sparrow 1, Bluebird 0.86, Toucan 0.68 ... GalaxyDragon 0.21). Equips the lowest owned.
     TRAINING: Upgrade("Training"): stamina growth multiplier (x6 -> x15 for 20K). Trampoline skipped: it only
               raises the launch, and the script never launches.
     CLAIMS  : ClaimGift(i) once GiftPlaytime >= PlaytimeGifts[i].Minutes (a burst answers "Slow down!"),
               ClaimDaily() when Daily.Claimable(), IndexClaim(species) for every Snapshot.IndexRewards entry
               (Toucan: +4000 Growth).

     Movement: Z.moves 2026-12-06: ground hops kept to 150, glide held to 3000 studs/s (UNBOUNDED); air glides
     use AIR_SPEED below. No kick in ~30 trips.

     Probed and dead (do not re-probe):
       Catch from 262 studs                          state stays Wild
       glide straight to The Cosmos (Y 7200)         Exhausted, BestY unchanged, no model in reach
       blink 116 up from T4 for a ThunderBat         stamina 0 in one 0.25s trip
       Config.FreeClimbCap as a free climb           a 57-up strike inside the "cap" still drained 1424
     Not wired: Potion / RerollBuy / SaveBuy / BuyPass / RoostWheel / MoltSkip (Robux), Admin / DevSFX (dev
       tools, kick risk), Bat (PvP knock), Ascend (AscUnlocked false), Roost "Call Feathers", FreePet, currents.
     Checklist remotes: ClaimGift, IndexClaim, Upgrade are all wired (CLAIMS, PENS, TRAINING).

     RightControl opens / closes the panel (so does the Zegion logo). Stop: getgenv().growWingsStop() ]]

-- config ---------------------------------------------------------------------
local CLIMB_SPEED = 300 -- studs/s island to island; 400 drew one pull-back in ~20 legs
local AIR_SPEED = 300 -- studs/s level and chase legs; level cost is per stud, so speed only saves time
local DROP_SPEED = 600 -- studs/s straight down (descending is ~free)
local LOW_Y = 8 -- height of the trip home; ThinAir is x1 down here
local REST_FILL = 0.95 -- share of MaxStamina to refill on an island before the next leg
local REST_MAX = 8 -- seconds to wait on an island before going on anyway
local BUDGET = 0.6 -- share of MaxStamina a strike's level leg may cost; raise if strikes never run dry
local COST_PER_STUD = 0.28 * 1.7 -- x ThinAir(y) x CostMult; 1.7 = measured over the config's 0.28
local WANDER = 40 -- studs added to the island-to-bird distance (it moves while you fly)
local ABOVE = 6 -- the launch island's top must be at least this far above the bird
local RIM = 25 -- step this far off the island edge before dropping
local CATCH_FIRE = 18 -- studs from the bird at which Catch fires every frame
local STRIKE_MAX = 6 -- seconds of chasing before giving up on a bird
local BANK_WAIT = 6 -- seconds at the nest for the server to bank the carried bird
local BENCH = 60 -- seconds a bird that got away is skipped
local NEW_WEIGHT = 5 -- a species not in your index scores this many times its income ("New species first")
local ECON_EVERY = 2
local CLAIM_EVERY = 15
local GIFT_GAP = 2.5 -- seconds between gift claims; a burst gets "Slow down!"
local BUY_BACKOFF = 20 -- a refused upgrade is not retried for this long
local WATCHDOG = 60

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().growWingsStop then
	getgenv().growWingsStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[wings]", ...)
end

local pending, lastSaid = nil, nil
local function say(msg)
	pending = msg
	if msg ~= lastSaid then
		lastSaid = msg
		log(msg)
	end
end

local firsts = {}
local function first(name, ...)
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
local GW = ReplicatedStorage:WaitForChild("GrowWings", 15)
local Remotes = GW and GW:WaitForChild("Remotes", 15)
local PetsFolder = GW and GW:WaitForChild("Runtime", 15) and GW.Runtime:WaitForChild("Pets", 15)
local World = workspace:WaitForChild("GrowWingsWorld", 15)
local Islands = World and World:WaitForChild("Islands", 15)
if not (Remotes and PetsFolder and Islands and Remotes:FindFirstChild("Catch")) then
	warn("[wings] GrowWings.Remotes.Catch not found: not Grow Wings, or the game changed")
	return
end
local Config = require(GW.Shared.Config)
local Util = require(GW.Shared.Util)
local G
for _ = 1, 30 do
	G = getrenv and getrenv()._G.GrowWingsClient
	if G and G.Store and G.Store.Snapshot then
		break
	end
	task.wait(0.5)
end
if not (G and G.Store) then
	warn("[wings] _G.GrowWingsClient not ready: the game's client has not loaded")
	return
end

local conns = {}
local stats = { caught = 0, strays = 0, dry = 0, missed = 0, molts = 0, buys = 0, best = "-" }

local function attr(n)
	return player:GetAttribute(n)
end
local function money()
	return attr("Money") or 0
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

local function snap()
	return G.Store.Snapshot or {}
end
local function carrying()
	return attr("CarryingPetId") or ""
end
local function exhausted()
	return attr("FlightState") == "Exhausted"
end
local function root()
	local c = player.Character
	return c and c:FindFirstChild("HumanoidRootPart")
end
local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

local function birdPos(p)
	local ok, pos = pcall(Util.PetPosition, p:GetAttributes(), workspace:GetServerTimeNow())
	if ok and typeof(pos) == "Vector3" then
		return pos
	end
	return nil
end

local function costMult(species)
	local s = Config.Species[species or ""]
	return s and s.CostMult or 1
end

local function income(a)
	local ok, v = pcall(Config.PetIncome, a.Species, a.Size, a.Mutation or "None")
	if ok and type(v) == "number" then
		return v
	end
	local s = Config.Species[a.Species or ""]
	return s and s.Income or 0
end

-- islands: rest surfaces, tops found by a ray down onto each. Rebuilt when one is added: only tiers 1-5 of the
-- 13 in Config.World.Tiers stood in the world on 2026-12-06 (T5 streamed in only after the first climbs)
-- islands never move, so one seen once is kept by name: T6 streamed out again ~30s after it first appeared
local tiers, maxTier, islandsDirty = {}, 0, true
local seenIsland = {} -- name -> { tier, top }
local function rebuildIslands()
	islandsDirty = false
	for _, m in ipairs(Islands:GetChildren()) do
		local t = m:GetAttribute("Tier")
		if t and not seenIsland[m.Name] and m:GetAttribute("SurfaceType") == "Rest" and m:IsA("Model") then
			local p = m:GetPivot().Position
			local rp = RaycastParams.new()
			rp.FilterType = Enum.RaycastFilterType.Include
			rp.FilterDescendantsInstances = { m }
			local hit = workspace:Raycast(p + Vector3.new(0, 80, 0), Vector3.new(0, -200, 0), rp)
			if hit or p.Magnitude > 1 then -- a model with no parts streamed in reports the origin
				seenIsland[m.Name] = { tier = t, top = (hit and hit.Position or p + Vector3.new(0, 4, 0)) + Vector3.new(0, 3, 0) }
			end
		end
	end
	local t2 = {}
	for name, s in pairs(seenIsland) do
		t2[s.tier] = t2[s.tier] or {}
		table.insert(t2[s.tier], { name = name, tier = s.tier, top = s.top })
	end
	-- the ladder needs every tier from 1 up: with 6-10 unseen it jumped T5 -> T11 (4900 studs) and ran dry 3 times
	local top = 0
	while t2[top + 1] do
		top += 1
	end
	if top ~= maxTier then
		log(("rest islands: tiers 1-%d in a row"):format(top))
	end
	tiers, maxTier = t2, top
end
rebuildIslands()
if maxTier == 0 then
	warn("[wings] no rest islands found (Islands.*, Tier + SurfaceType=Rest)")
	return
end
table.insert(
	conns,
	Islands.ChildAdded:Connect(function()
		islandsDirty = true
	end)
)


local function nearestOf(tier, pos)
	local best, bd
	for _, isl in ipairs(tiers[tier] or {}) do
		local d = (flat(isl.top) - flat(pos)).Magnitude
		if not bd or d < bd then
			best, bd = isl, d
		end
	end
	return best, bd
end

-- flight ---------------------------------------------------------------------
-- one frame of our own flight: the game's flight actuator off, position written, velocity zeroed
local function place(pos)
	local r = root()
	if not r then
		return false
	end
	local lv = r:FindFirstChild("GWFlightVelocity")
	if lv then
		lv.Enabled = false
	end
	r.CFrame = CFrame.new(pos) * r.CFrame.Rotation
	r.AssemblyLinearVelocity = Vector3.zero
	return true
end

-- glide to goal (a Vector3, or a function giving one each frame); onFrame(distance) returning true stops it
local function fly(goal, speed, alive, onFrame, maxTime)
	local r = root()
	if not r then
		return false
	end
	local pos = r.Position
	local deadline = os.clock() + (maxTime or 60)
	local off = 0
	while alive() and os.clock() < deadline do
		local dt = RunService.Heartbeat:Wait()
		r = root()
		if not r then
			return false
		end
		if (r.Position - pos).Magnitude > 8 then
			off += 1
			if off >= 3 then -- pulled back: carry on from where the server put us
				first("pull-back", ("at %d studs/s near %s"):format(speed, tostring(r.Position)))
				pos, off = r.Position, 0
			end
		else
			off = 0
		end
		local g = type(goal) == "function" and goal() or goal
		if not g then
			return false
		end
		local d = g - pos
		if d.Magnitude > 0.01 then
			pos += d.Unit * math.min(d.Magnitude, speed * dt)
		end
		place(pos)
		local left = (g - pos).Magnitude
		if onFrame then
			if onFrame(left) then
				return true
			end
		elseif left <= 0.5 then
			return true
		end
	end
	return false
end

local function rest(alive)
	local t0 = os.clock()
	while alive() and os.clock() - t0 < REST_MAX do
		if not exhausted() and (attr("Stamina") or 0) >= (attr("MaxStamina") or 1) * REST_FILL then
			return true
		end
		task.wait(0.1)
	end
	return false
end

local function nest()
	local ok, p = pcall(G.Feathers.NestPosition)
	if ok and typeof(p) == "Vector3" then
		return p
	end
	return Vector3.new(-82.7, 0.55, -21.9) -- measured 2026-12-06, only if the game's getter fails
end

-- the reveal the game plays for every banked bird waits for a click; its own finish closes it
local function closeReveal()
	local PR = G.PrizeRoll
	if not (PR and PR.Busy) then
		return
	end
	for _ = 1, 10 do
		local okB, busy = pcall(PR.Busy)
		if not (okB and busy) then
			return
		end
		if PR._abort then
			pcall(PR._abort)
		end
		task.wait(0.4)
	end
end

local function goHome(alive)
	local r = root()
	if not r then
		return false
	end
	step("farm", "home")
	if r.Position.Y > LOW_Y + 4 then
		fly(Vector3.new(r.Position.X, LOW_Y, r.Position.Z), DROP_SPEED, alive)
	end
	local n = nest()
	fly(Vector3.new(n.X, LOW_Y, n.Z + 8), AIR_SPEED, alive)
	fly(n + Vector3.new(0, 5, 8), AIR_SPEED, alive)
	local id = carrying()
	local t0 = os.clock()
	while id ~= "" and carrying() == id and os.clock() - t0 < BANK_WAIT and alive() do
		task.wait(0.1)
	end
	local banked = id ~= "" and carrying() ~= id
	if banked then
		task.wait(0.5)
		closeReveal()
	end
	return banked
end

-- hunt -----------------------------------------------------------------------
local opt = { newFirst = false, bankStrays = true }
local bench = setmetatable({}, { __mode = "k" })
local costScale = 1 -- learned: x1.25 when a strike runs dry, x0.97 back down on a clean catch

-- stamina to climb from y0 to y1: ClimbCostPerStud x ThinAir, summed in 10-stud slices
local function climbCost(y0, y1)
	local c = 0
	for y = y0, y1, 10 do
		c += 10 * Config.Stamina.ClimbCostPerStud * Config.ThinAirAt(y)
	end
	return c
end
assert(climbCost(0, 0) > 0 and climbCost(500, 600) > climbCost(100, 200), "climbCost")

-- a catch is worth the trip only if it beats the weakest pet earning in a full pen
local function penFloor()
	local s = snap()
	local slots = attr("PenSlots") or 0
	local byId, n, low = {}, 0, math.huge
	for _, pet in ipairs(s.Pets or {}) do
		byId[pet.Id] = pet
	end
	for _, id in pairs(s.Pen or {}) do
		local pet = byId[id]
		if pet then
			n += 1
			local ok, v = pcall(Config.PetIncome, pet.S, pet.Z, pet.M or "None")
			low = math.min(low, ok and type(v) == "number" and v or 0)
		end
	end
	return n >= slots and low < math.huge and low or 0
end

local function pickTarget()
	if islandsDirty then
		rebuildIslands()
	end
	local stam = attr("MaxStamina") or 0
	local cm = costMult(attr("Species"))
	local found = snap().Discovered or {}
	local floor = penFloor()
	local now = os.clock()
	local best, bestScore, bestIsl, bestCost
	for _, p in ipairs(PetsFolder:GetChildren()) do
		local a = p:GetAttributes()
		if
			a.State == "Wild"
			and not a.Roost
			and (a.OwnerUserId or 0) == 0
			and (a.TutorialOwner or 0) == 0
			and ((a.ReservedFor or 0) == 0 or a.ReservedFor == player.UserId)
			and (bench[p] or 0) < now
		then
			local pos = birdPos(p)
			local isNew = not found[a.Species]
			local inc = income(a)
			if pos and (inc > floor or (opt.newFirst and isNew)) then
				-- the lowest tier whose top is above the bird, else the top tier and a climb; its island nearest the bird
				local isl, h, climb
				for t = 1, maxTier do
					isl, h = nearestOf(t, pos)
					if isl and isl.top.Y >= pos.Y + ABOVE then
						break
					end
					isl = nil
				end
				if not isl then
					isl, h = nearestOf(maxTier, pos)
					climb = isl and climbCost(isl.top.Y, pos.Y + ABOVE) * cm * costScale
				end
				if isl then
					local cost = (h + WANDER) * COST_PER_STUD * cm * Config.ThinAirAt(pos.Y) * costScale + (climb or 0)
					if cost <= stam * BUDGET then
						local score = inc
						if opt.newFirst and isNew then
							score *= NEW_WEIGHT
						end
						if not bestScore or score > bestScore or (score == bestScore and cost < bestCost) then
							best, bestScore, bestIsl, bestCost = p, score, isl, cost
						end
					end
				end
			end
		end
	end
	return best, bestIsl, bestCost
end

-- a bird in the hand that is not the target: bank it, or drop it
local function stray(alive)
	stats.strays += 1
	if opt.bankStrays then
		say("banking a stray pickup")
		goHome(alive)
	else
		pcall(Remotes.Drop.FireServer, Remotes.Drop)
		task.wait(0.3)
	end
end

local function strike(p, isl, alive)
	local a = p:GetAttributes()
	local tag = ("%s (%s/s, band %s)"):format(tostring(a.Species), fmt(income(a)), tostring(a.Band))
	local tier = isl.tier
	-- ladder: each tier's island nearest the launch island, refilled on each
	for t = 1, tier do
		local leg = t == tier and isl or nearestOf(t, isl.top)
		local r = root()
		if not (r and alive()) then
			return "stopped"
		end
		if leg and leg.top.Y > r.Position.Y + 5 then
			step("farm", "climb T" .. t)
			say(("climbing T%d for %s"):format(t, tag))
			fly(leg.top + Vector3.new(0, 1, 0), CLIMB_SPEED, alive)
			rest(alive)
			if carrying() ~= "" then
				return "stray"
			end
		end
	end
	local id = p.Name
	if p.Parent ~= PetsFolder or p:GetAttribute("State") ~= "Wild" then
		return "gone"
	end
	local b = birdPos(p)
	local r = root()
	if not (b and r) then
		return "gone"
	end
	-- off the rim, to the bird's height (down is free, up past the top island is the priced climb), then level
	step("farm", "to height of " .. tag)
	local dir = flat(b - isl.top)
	dir = dir.Magnitude > 1 and dir.Unit or Vector3.new(1, 0, 0)
	local rim = isl.top + dir * RIM
	fly(rim, AIR_SPEED, alive)
	if b.Y > rim.Y then
		first("climb past the top island", tag, ("%d studs up"):format(b.Y - rim.Y))
	end
	fly(Vector3.new(rim.X, b.Y + 2, rim.Z), b.Y > rim.Y and CLIMB_SPEED or DROP_SPEED, alive)
	step("farm", "chase " .. tag)
	local fired = 0
	fly(function()
		local q = birdPos(p)
		return q and q + Vector3.new(0, 1, 0)
	end, AIR_SPEED, alive, function(left)
		if left < CATCH_FIRE then
			Remotes.Catch:FireServer(id)
			fired += 1
		end
		return carrying() ~= "" or exhausted() or p:GetAttribute("State") ~= "Wild"
	end, STRIKE_MAX)
	local held = carrying()
	if held == id then
		costScale = math.max(1, costScale * 0.97)
		stats.caught += 1
		stats.best = tag
		say("caught " .. tag)
		goHome(alive)
		return "caught"
	elseif held ~= "" then
		return "stray"
	end
	bench[p] = os.clock() + BENCH
	if exhausted() then
		stats.dry += 1
		costScale = math.min(4, costScale * 1.25)
		say(("ran dry chasing %s (fired %d): cost x%.2f"):format(tag, fired, costScale))
	else
		stats.missed += 1
		say(("missed %s (fired %d, state %s)"):format(tag, fired, tostring(p:GetAttribute("State"))))
	end
	goHome(alive)
	return "missed"
end

-- higher islands only stream in near them, and the ladder only uses tiers known in a row. While idle, climb from
-- the top known island to the next tier's height and hover (free) until it streams in. RequestStreamAroundAsync
-- at those heights is not enough: one try brought in T7 and T8 but not T6.
local nextExplore = 0
local function exploreIslands(alive)
	local ys = Config.World.Tiers or {}
	if os.clock() < nextExplore or maxTier >= #ys or not ys[maxTier + 1] then
		return
	end
	nextExplore = os.clock() + 60
	local isl = nearestOf(maxTier, Vector3.zero)
	local h = ys[maxTier + 1].Y + 5
	local cost = isl and climbCost(isl.top.Y, h) * costMult(attr("Species")) * costScale
	if not (isl and cost <= (attr("MaxStamina") or 0) * BUDGET) then
		first("explore too dear", ("T%d at %d costs ~%s"):format(maxTier + 1, h, fmt(cost)))
		return
	end
	say(("looking for T%d islands at Y %d"):format(maxTier + 1, h))
	for t = 1, maxTier do
		local leg = nearestOf(t, isl.top)
		local r = root()
		if leg and r and leg.top.Y > r.Position.Y + 5 then
			step("farm", "explore climb T" .. t)
			fly(leg.top + Vector3.new(0, 1, 0), CLIMB_SPEED, alive)
			rest(alive)
		end
	end
	step("farm", "explore hover")
	fly(Vector3.new(isl.top.X, h, isl.top.Z), CLIMB_SPEED, alive)
	local was = maxTier
	local t0 = os.clock()
	while alive() and os.clock() - t0 < 4 and not islandsDirty do
		place(Vector3.new(isl.top.X, h, isl.top.Z))
		RunService.Heartbeat:Wait()
	end
	rebuildIslands()
	say(maxTier > was and ("found T%d islands"):format(maxTier) or ("no T%d islands near Y %d"):format(was + 1, h))
	goHome(alive)
end

-- at home -------------------------------------------------------------------
local homeOpt = { molt = false, wings = false }

local function tryMolt(alive)
	local stage = attr("Stage") or 1
	if not homeOpt.molt or stage >= #Config.Stages or carrying() ~= "" then
		return
	end
	local cost = Config.Stage(stage + 1).Cost or math.huge
	if (attr("Feathers") or 0) < cost then
		return
	end
	step("farm", "molt")
	local max0 = attr("MaxStamina") or 0
	Remotes.Molt:FireServer()
	local t0 = os.clock()
	while (attr("Stage") or 1) == stage and os.clock() - t0 < 3 do
		task.wait(0.1)
	end
	if (attr("Stage") or 1) == stage then
		first("molt refused", "stage", stage, "feathers", attr("Feathers"), "cost", cost)
		return
	end
	stats.molts += 1
	say(("molted to stage %d: stamina %s -> %s"):format(attr("Stage"), fmt(max0), fmt(attr("MaxStamina"))))
	-- the cutscene pivots the character; moving during it fights the camera
	t0 = os.clock()
	while alive() and os.clock() - t0 < 12 do
		local okB, busy = pcall(G.Molt.Busy)
		if not (okB and busy) then
			break
		end
		task.wait(0.25)
	end
end

local function bestWings()
	local best, bm
	for _, pet in ipairs(snap().Pets or {}) do
		local m = costMult(pet.S)
		if not bm or m < bm then
			best, bm = pet, m
		end
	end
	return best, bm
end

local function tryWings()
	if not homeOpt.wings or attr("FlightState") ~= "Grounded" then
		return
	end
	local best, bm = bestWings()
	if best and snap().Equipped ~= best.Id and bm < costMult(attr("Species")) then
		local ok, res, msg = pcall(Remotes.PetAction.InvokeServer, Remotes.PetAction, "Equip", best.Id)
		say(("wings -> %s (cost x%.2f): %s %s"):format(tostring(best.S), bm, tostring(ok and res), tostring(msg or "")))
	end
end

local function homeErrands(alive)
	if not alive() then
		return
	end
	-- the character lands on its own from the nest hover; equip and molt want the ground
	local t0 = os.clock()
	while alive() and attr("FlightState") ~= "Grounded" and os.clock() - t0 < 3 do
		task.wait(0.1)
	end
	tryMolt(alive)
	tryWings()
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
					warn("[wings]", name, "pass threw:", err)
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

local farm = makeLoop("farm", 0.1, function(alive)
	if not root() then
		step("farm", "idle")
		task.wait(1)
		return
	end
	closeReveal()
	if exhausted() then
		step("farm", "exhausted")
		say("exhausted: going home to land")
		goHome(alive)
		task.wait(1)
		return
	end
	if carrying() ~= "" then
		stray(alive)
		return
	end
	homeErrands(alive)
	local p, isl, cost = pickTarget()
	if not p then
		say(("no bird in reach beats your pen's weakest ($%s/s; stamina %s)"):format(fmt(penFloor()), fmt(attr("MaxStamina"))))
		exploreIslands(alive)
		step("farm", "idle")
		task.wait(3)
		return
	end
	first("strike", p:GetAttribute("Species"), "band", p:GetAttribute("Band"), "from", isl.name, "est cost", math.floor(cost or 0))
	local res = strike(p, isl, alive)
	if res == "stray" then
		stray(alive)
	end
end)

-- economy: no body, so it runs beside the farm
local econOpt = { pens = false, training = false, claims = false }
local backoff = {}
local lastPetCount, lastPenBest = -1, 0
local nextClaim, giftHold, claimedIdx = 0, 0, {}

local function invoke(name, ...)
	local r = Remotes:FindFirstChild(name)
	if not r then
		return false, "no remote"
	end
	local ok, a, b = pcall(r.InvokeServer, r, ...)
	if not ok then
		return false, a
	end
	return a, b
end

local LEVEL_ATTR = { Pens = "PenLevel", Training = "TrainingLevel" }
local function tryBuy()
	local want = {}
	if econOpt.pens and #(snap().Pets or {}) > (attr("PenSlots") or 0) then
		table.insert(want, "Pens")
	end
	if econOpt.training then
		table.insert(want, "Training")
	end
	local pick, pc
	for _, name in ipairs(want) do
		local ok, cost = pcall(Util.UpgradeCost, name, attr(LEVEL_ATTR[name]) or 0)
		if ok and type(cost) == "number" and cost <= money() and (backoff[name] or 0) < os.clock() then
			if not pc or cost < pc then
				pick, pc = name, cost
			end
		end
	end
	if not pick then
		return
	end
	local okU, msg = invoke("Upgrade", pick)
	if okU then
		stats.buys += 1
		say(("bought %s for $%s"):format(pick, fmt(pc)))
		lastPenBest = 0
	else
		backoff[pick] = os.clock() + BUY_BACKOFF
		first("upgrade refused " .. pick, tostring(msg))
	end
end

local function tryClaims()
	if os.clock() < nextClaim then
		return
	end
	nextClaim = os.clock() + CLAIM_EVERY
	local s = snap()
	local played = attr("GiftPlaytime") or 0
	local claimed = s.Gifts and s.Gifts.Claimed or {}
	if os.clock() >= giftHold then
		for i, g in ipairs(Config.PlaytimeGifts or {}) do
			if not claimed[tostring(i)] and played >= (g.Minutes or math.huge) * 60 then
				local ok, msg = invoke("ClaimGift", i)
				if ok then
					say(("gift %d: %s"):format(i, tostring(msg)))
				elseif tostring(msg):find("Slow") then
					giftHold = os.clock() + 10
					break
				end
				task.wait(GIFT_GAP)
			end
		end
	end
	local okD, can = pcall(G.Daily.Claimable)
	if okD and can then
		local ok, msg = invoke("ClaimDaily")
		say("daily: " .. tostring(ok) .. " " .. tostring(msg))
	end
	for species, on in pairs(s.IndexRewards or {}) do
		if on and not claimedIdx[species] then
			claimedIdx[species] = true
			local ok, res = invoke("IndexClaim", species)
			say(("index %s: %s"):format(species, type(ok) == "table" and ("+" .. tostring(ok.Growth or "?") .. " growth") or tostring(res or ok)))
		end
	end
	for species in pairs(claimedIdx) do
		if not (s.IndexRewards or {})[species] then
			claimedIdx[species] = nil
		end
	end
end

local econ = makeLoop("econ", ECON_EVERY, function()
	if econOpt.pens then
		local n = #(snap().Pets or {})
		if n ~= lastPetCount or os.clock() - lastPenBest > 30 then
			lastPetCount, lastPenBest = n, os.clock()
			local before = attr("IncomePerSec") or 0
			local ok = invoke("PetAction", "PenBest")
			task.wait(0.5)
			local after = attr("IncomePerSec") or 0
			if ok and after > before + 0.5 then
				say(("pen best: $%s/s -> $%s/s"):format(fmt(before), fmt(after)))
			end
		end
	end
	if econOpt.pens or econOpt.training then
		tryBuy()
	end
	if econOpt.claims then
		tryClaims()
	end
	if not farm.on then
		tryWings()
	end
end)
local function setEcon()
	local on = econOpt.pens or econOpt.training or econOpt.claims or homeOpt.wings
	if on ~= econ.on then
		econ.set(on)
	end
end

-- watchdog -------------------------------------------------------------------
local watching = true
task.spawn(function()
	while watching do
		task.wait(5)
		for name, m in pairs(marks) do
			if loops[name] and loops[name].on and m[1] ~= "idle" and os.clock() - m[2] > WATCHDOG then
				warn(("[wings] %s stuck %ds at: %s"):format(name, os.clock() - m[2], m[1]))
				m[2] = os.clock()
			end
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Grow Wings", statusBar = true })
if not Window then
	watching = false
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "feather")
local CatchBox = Tab:AddLeftGroupbox("Catch", "bird")
local HomeBox = Tab:AddLeftGroupbox("Wings", "feather")
local EconBox = Tab:AddRightGroupbox("Pens and upgrades", "coins")
local ClaimBox = Tab:AddRightGroupbox("Claims", "gift")

local function guarded(fn)
	return function(state)
		local okCb, err = pcall(fn, state)
		if not okCb then
			warn("[wings] toggle failed:", err)
		end
	end
end

CatchBox:AddToggle("Catch", {
	Text = "Auto Catch best in reach",
	Tooltip = "Climbs the rest islands, drops onto the highest-paying bird your stamina can reach, catches it and banks it at your nest",
	Default = false,
	Callback = guarded(function(state)
		farm.set(state)
		if not state then
			say("idle")
		end
	end),
})
CatchBox:AddToggle("NewFirst", {
	Text = "New species first",
	Tooltip = ("A species missing from your index counts x%d its income (each first catch pays an index reward)"):format(NEW_WEIGHT),
	Default = false,
	Callback = function(state)
		opt.newFirst = state
	end,
})
CatchBox:AddToggle("BankStrays", {
	Text = "Bank stray pickups",
	Tooltip = "Flying into a bird picks it up. On: take it home and bank it. Off: drop it and go on",
	Default = true,
	Callback = function(state)
		opt.bankStrays = state
	end,
})

HomeBox:AddToggle("Molt", {
	Text = "Auto Molt",
	Tooltip = "Grows your wings at the nest whenever you have the feathers: each molt adds 60% to your stamina (~8s cutscene)",
	Default = false,
	Callback = function(state)
		homeOpt.molt = state
	end,
})
HomeBox:AddToggle("Wings", {
	Text = "Auto equip best wings",
	Tooltip = "Wears the pet species with the lowest flight cost (Toucan 0.68, PaperCrane 0.40 ...), so every strike reaches further",
	Default = false,
	Callback = guarded(function(state)
		homeOpt.wings = state
		setEcon()
	end),
})

EconBox:AddToggle("Pens", {
	Text = "Auto pen best + buy slots",
	Tooltip = "The game's Pen Best whenever you bank a pet, and the next pen slot when you own more pets than slots",
	Default = false,
	Callback = guarded(function(state)
		econOpt.pens = state
		lastPetCount = -1
		setEcon()
	end),
})
EconBox:AddToggle("Training", {
	Text = "Auto buy Wing Training",
	Tooltip = "The next Wing Training level when affordable: a bigger stamina multiplier",
	Default = false,
	Callback = guarded(function(state)
		econOpt.training = state
		setEcon()
	end),
})
EconBox:AddLabel("One buy per pass, the cheapest first. Cash only, never Robux.", true)

ClaimBox:AddToggle("Claims", {
	Text = "Auto claim gifts, daily, index",
	Tooltip = "Playtime gifts as they unlock, the daily reward, and every index reward",
	Default = false,
	Callback = guarded(function(state)
		econOpt.claims = state
		nextClaim = 0
		setEcon()
	end),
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
		pcall(Window.SetStatus, Window, {
			{ "Cash", ("$%s ($%s/s)"):format(fmt(money()), fmt(attr("IncomePerSec"))) },
			{ "Stamina", ("%s / %s"):format(fmt(attr("Stamina")), fmt(attr("MaxStamina"))) },
			{ "Wings", ("stage %s, %s feathers, %s"):format(tostring(attr("Stage")), fmt(attr("Feathers")), tostring(attr("Species"))) },
			{ "Caught", ("%d (%d strays, %d dry, %d missed)"):format(stats.caught, stats.strays, stats.dry, stats.missed) },
			{ "Best", stats.best },
			{ "Now", note },
		})
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("GrowWings", {})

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
	econOpt.pens, econOpt.training, econOpt.claims = false, false, false
	homeOpt.molt, homeOpt.wings = false, false
	for _, L in pairs(loops) do
		L.set(false)
	end
	watching = false
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
	local r = root()
	local lv = r and r:FindFirstChild("GWFlightVelocity")
	if lv and r.Position.Y > 30 then
		-- left mid-air: put the character on the ground at home rather than hanging there
		place(nest() + Vector3.new(0, 5, 8))
	end
end

Library:OnUnload(function()
	stopAll()
	getgenv().growWingsStop = nil
end)

getgenv().growWingsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().growWingsStop = nil
end
