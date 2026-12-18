--[[ Build an AI -- builds, wires and upgrades towers, trains, fixes, moves to the apartment (125668991074299)

     BUILD   : buys the parts for the best tower or upgrade your cash, breakers, cooling and ports allow (cost per
               TF), opens the boxes, fits everything, plugs power and network, switches it on. Ordering works from
               anywhere; opening, fitting and plugging need you within 8 studs, so it teleports inside your lot.
     UPGRADE : the same planner on towers you already have: better GPU, then the RAM, PSU and fans it needs.
     TRAIN   : starts each run. While Build still has something worth buying and customers are not served in full,
               the run is paused: all compute earns. It resumes once compute reaches the demand cap.
     FIX     : glitches (loose cord -> replug, power blip -> breaker) inside the 60s window.
     KEEP    : towers that went off, tripped breakers, cords that came out, and the garage / balcony door opened
               when the towers make more heat than the closed room sheds (a hot room throttles, then shuts down).
     CLEAN   : flattens empty boxes and bins them, one at a time.
     SELL    : loose parts and boxes no tower or plan needs, 50% back, from anywhere.
     PREMISES: buys the apartment. Every cable comes out in a move; Build plugs them back in.
     ELECTRIC: extra outlets and circuits, only when power (not cooling) is what stops Build.

     Mechanics, all probed:
       replies are (ok, code/result, text). Position free: ShopIntent Buy/Sell, CrateIntent, TrainingIntent,
       ContractorIntent. Within 8 studs: PartIntent, PowerIntent, BreakerIntent, DoorIntent (a RemoteEvent).
       Just after a teleport the server may still see the old spot: TooFar is retried, not believed.
       Hands hold one thing. OpenBox wants the box on the floor. A Seat works while the tower runs; taking a
       part out is done with the tower off.
       Plug wants the host Instance, not its uid. Plugging one end puts the other end in your hand. A held plug is
       laid down with PowerIntent PutDown(uid, CFrame), on free floor within the lead's length of its other end.
       NoRoom = no free floor at the tower's narrow (-X) side; the movers park towers that close together.
       A glitch comes once per run, in its last 120 seconds. RedeemCodeRF answers { Success, Message }.
       Room heat is linear: watts above shed + door heat the room until it shuts down, so watts are capped there.
       Teleports of 12 to 60 studs held.
     Probed and dead (do not re-probe):
       SeatFrom for cartons (NotABox), BinFrom (needs a cart), DealIntent Sign (contracts are off for this
       account: attribute DealsOn=false), premises out of order (NotNext), GPUs of a later tier (Locked)
     Not wired: warehouses (racks and 208 V drops were never driven; only 3 of their circuits take a tower), window
     AC, dryer splitter. Robux: hour skips, 2x compute / training, contract slot, cash packs, paid crates.

     RightControl opens / closes the panel. Stop: getgenv().buildAiStop() ]]

-- config ---------------------------------------------------------------------
local REACH = 4 -- studs; further than this from the target and we hop. The server allows about 8
local SETTLE = 0.15 -- after a hop, before the first call. TooFar is retried anyway
local RETRY = 0.25 -- between retries of TooFar / Busy
local RETRY_MAX = 3 -- give up on one call after this many seconds
local STEP_GAP = 0.12 -- between steps of a job
local IDLE_GAP = 1 -- between looks when there is nothing to do
local CALL_WAIT = 6 -- an InvokeServer that has not answered by now is abandoned
local BREAKER_LOAD = 0.79 -- of a breaker's capacity. Above 0.8 it warms and trips within 5 minutes
local LEAD_MARGIN = 2.5 -- studs kept spare on a lead: pivots are not the exact port positions
local PLUG_ROOM = 1.5 -- studs of free floor beside a tower for its plugs
local MOVE_WAIT = 5 -- seconds the movers get before anything is touched in a new building
local CASH_FLOOR = 300 -- never spent on a move: new leads have to be bought before anything earns again
local SAVE_MINUTES = 10 -- customers fully served and the next place closer than this: save instead of building
local WAIT_MINUTES = 4 -- a better plan this far away is waited for instead of buying a worse one now
local REFUSED_FOR = 20 -- a thing the server refused is left alone this long
local SERVE_SHARE = 0.5 -- of the compute still serves customers during a run
local CRATE_EVERY, TRAIN_EVERY, SHOP_EVERY = 30, 3, 4
local NEW_TOWER = { case = "CaseMid", board = "BoardDuo" }
local DEFAULT_PART = { Motherboard = "BoardDuo", Cpu = "CpuStarter", Cooler = "CoolerStarter", Storage = "Drive250" }
local LEADS = { -- short and long lead per port kind: id, length
	Power = { { "PowerLead", 12 }, { "PowerLeadLong", 24 } },
	Net = { { "NetLead", 12 }, { "NetLeadLong", 24 } },
}
local TIERS = { Garage = 1, Apartment = 2, SmallWarehouse = 3, BigWarehouse = 4, DesertHall = 5 }

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer

if getgenv and getgenv().buildAiStop then
	getgenv().buildAiStop() -- re-running must not stack a second panel or loop
end

local running = true
local on = {} -- toggle name -> bool
local stats = { towers = 0, upgrades = 0, fixed = 0, sold = 0, binned = 0 }
local note, lastSaid = "idle", nil
local function say(msg, quiet)
	note = msg
	if not quiet and msg ~= lastSaid then
		lastSaid = msg
		print("[buildai]", msg)
	end
end
local function jitter(s)
	return s * (0.8 + math.random() * 0.4)
end

-- game -----------------------------------------------------------------------
local ok, Net, DC, Handling, Machine, Core = pcall(function()
	local core = RS.Balancing.Core
	return require(RS.Shared.RBXUtil.Net),
		require(player.PlayerScripts.Client.Init.Data.DataController),
		require(RS.Shared.Core.Handling),
		require(RS.Shared.Core.Machine),
		{
			Parts = require(core.Hardware).Parts,
			Heat = require(core.Heat),
			Premises = require(core.Premises).Tiers,
			Gens = require(core.Training).Generations,
			Jobs = require(core.Contractor).Jobs,
			Codes = require(core.Codes).Definitions,
			MovePrices = require(core.Moving).Prices,
		}
end)
if not ok then
	warn("[buildai] the game's modules did not load:", Net)
	return
end
local PART = {}
for _, d in pairs(Core.Parts) do
	PART[d.Id] = d
end

local function data()
	local d = DC.GetLocalData()
	return d and d.Data
end
local function cash()
	local d = data()
	return d and d.Economy and d.Economy.Cash or 0
end
local function attr(name)
	return player:GetAttribute(name)
end
local function gen()
	return attr("Gen") or -1
end

-- InvokeServer has no timeout: run it on its own thread and stop waiting on a clock
local function call(name, ...)
	local args, box = table.pack(...), nil
	task.spawn(function()
		box = table.pack(pcall(function()
			return Net:RemoteFunction(name):InvokeServer(table.unpack(args, 1, args.n))
		end))
	end)
	local dl = os.clock() + CALL_WAIT
	while not box and os.clock() < dl do
		task.wait()
	end
	if not box then
		return false, "Timeout"
	elseif not box[1] then
		return false, tostring(box[2])
	end
	return box[2], box[3], box[4]
end

local refused = {} -- key -> os.clock() until which it is left alone
local function parked(key)
	return (refused[key] or 0) > os.clock()
end
local function park(key, secs)
	refused[key] = os.clock() + (secs or REFUSED_FOR)
end

-- world ----------------------------------------------------------------------
local function myLot()
	local street = workspace:FindFirstChild("Street")
	local lots = street and street:FindFirstChild("Lots")
	for _, l in ipairs(lots and lots:GetChildren() or {}) do
		if l:GetAttribute("OwnerUserId") == player.UserId and l:FindFirstChild("Building") and l:FindFirstChild("Objects") then
			return l
		end
	end
	return nil
end
local function tierOf(lot)
	return lot:GetAttribute("Premises") or "Garage"
end
local function pos(o)
	return o:GetPivot().Position
end
local function root()
	local c = player.Character
	return c and c:FindFirstChild("HumanoidRootPart")
end

-- floor height of the building, read once per building
local floorCache = setmetatable({}, { __mode = "k" })
local function floorOf(lot)
	local b = lot.Building
	if not floorCache[b] then
		local mark = b:FindFirstChild("Spawn") or b:FindFirstChild("OwnerSpawn")
		if not mark then
			return nil
		end
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { player.Character, lot.Objects, mark }
		rp.RespectCanCollide = true
		local hit = workspace:Raycast(mark.Position + Vector3.new(0, 3, 0), Vector3.new(0, -12, 0), rp)
		floorCache[b] = { y = hit and hit.Position.Y or mark.Position.Y, mid = mark.Position }
	end
	return floorCache[b]
end

local function hopNear(lot, p)
	local r, f = root(), floorOf(lot)
	if not r or not f then
		return false
	end
	local flat = Vector3.new(r.Position.X - p.X, 0, r.Position.Z - p.Z)
	if flat.Magnitude <= REACH and math.abs(r.Position.Y - p.Y) < REACH then
		return true
	end
	-- stand on the room's side of it, so a wall socket does not put us in the wall
	local inward = Vector3.new(f.mid.X - p.X, 0, f.mid.Z - p.Z)
	inward = inward.Magnitude > 0.5 and inward.Unit or Vector3.new(0, 0, -1)
	r.AssemblyLinearVelocity = Vector3.zero
	r.CFrame = CFrame.new(p.X + inward.X * 3, f.y + 3.1, p.Z + inward.Z * 3)
	task.wait(SETTLE)
	return true
end

local refusals = 0 -- in a row; the worker slows down with each, so no refused call is ever hammered
-- a call the server range-checks: hop, fire, retry while it still sees the old position
local function near(lot, p, remote, ...)
	local t0, good, code, text = os.clock(), nil, nil, nil
	repeat
		if not running or not hopNear(lot, p) then
			return false, "NoCharacter"
		end
		good, code, text = call(remote, ...)
		if good or (code ~= "TooFar" and code ~= "Busy") then
			break
		end
		task.wait(RETRY)
	until os.clock() - t0 > RETRY_MAX
	if not good then
		refusals += 1
		print("[buildai] refused:", remote, (...), code, text)
	else
		refusals = 0
	end
	return good, code
end

local function uidObj(lot, uid)
	return lot.Objects:FindFirstChild(uid)
end

-- the resting spot within 16 studs of a point that scores lowest
local function freeSpot(lot, around, size, score, ignore)
	local f = floorOf(lot)
	if not f then
		return nil
	end
	local best, bestScore
	for dx = -16, 16 do
		for dz = -16, 16 do
			local x, z = around.X + dx, around.Z + dz
			local s = score(Vector3.new(x, f.y + size.Y / 2, z))
			if s and (not bestScore or s < bestScore) then
				-- the plugs stick out of a tower's narrow side: without this air the server says NoRoom
				local good, cf = pcall(Handling.Settle, CFrame.new(x, f.y + size.Y / 2 + 0.2, z), size + Vector3.new(PLUG_ROOM * 2, 0, 0.6), ignore)
				if good and cf and cf.Position.Y - size.Y / 2 < f.y + 0.3 then
					best, bestScore = cf, s
				end
			end
		end
	end
	return best, bestScore
end

local function heldObject(lot)
	for _, o in ipairs(lot.Objects:GetChildren()) do
		if o:GetAttribute("State") == "Held" then
			return o
		end
	end
	return nil
end
local function putDown(lot, o)
	local r = root()
	if not r then
		return false
	end
	local from = r.Position
	local spot = freeSpot(lot, from, o:GetExtentsSize(), function(p)
		local d = (p - from).Magnitude
		return d > 2 and d
	end, { player.Character, o })
	return spot and near(lot, spot.Position, "PartIntent", "PutDown", o.Name, spot)
end
-- where a tower reaches both a socket with room for it and the router
local function towerSpot(lot, o, a, reach)
	local b = pos(lot.Building.Router)
	return freeSpot(lot, (a + b) / 2, o:GetExtentsSize(), function(p)
		local far = math.max((p - a).Magnitude, (p - b).Magnitude) -- two short leads beat a small total
		return far <= reach and far or nil
	end, { player.Character, o })
end
local function heldPlug(lot)
	for _, e in ipairs(lot.Cables:GetDescendants()) do
		if e:GetAttribute("State") == "Held" then
			return e
		end
	end
	return nil
end
local function dropPlug(lot)
	local e, r, f = heldPlug(lot), root(), floorOf(lot)
	if not (e and r and f) then
		return false
	end
	if parked("drop") then
		return true -- still in hand, nothing else can work until it is down
	end
	local at, anchor, cable = r.Position, nil, e.Parent
	local len = (cable:GetAttribute("Length") or 12) * 0.8
	for _, other in ipairs(cable:GetChildren()) do
		if other ~= e and other:GetAttribute("State") == "Plugged" then
			-- it can only lie within its own length of the end that is plugged in
			anchor = pos(other)
			local away = at - anchor
			if away.Magnitude > len then
				at = anchor + away.Unit * len * 0.8
			end
		end
	end
	local me = r.Position
	local spot = freeSpot(lot, at, Vector3.new(1, 0.4, 1), function(p)
		local d = (p - at).Magnitude
		return d < 12 and (not anchor or (p - anchor).Magnitude < len) and (p - me).Magnitude > 1.5 and d + math.random() * 2 or nil
	end, { player.Character })
	if not spot or not near(lot, spot.Position, "PowerIntent", "PutDown", e:GetAttribute("Uid"), CFrame.new(spot.Position)) then
		park("drop", 2)
	end
	return true
end

-- towers ----------------------------------------------------------------------
-- MachineJson on the case is the server's own tree of what sits in it
local function readTower(o)
	local good, m = pcall(function()
		return HttpService:JSONDecode(o:GetAttribute("MachineJson"))
	end)
	if not good or type(m) ~= "table" or not m.Case then
		return nil
	end
	local t = { o = o, uid = o.Name, case = m.Case.Id, socks = {}, order = {}, draw = 0 }
	t.draw = PART[t.case] and PART[t.case].Watts or 0
	for _, s in ipairs(Machine.Sockets(m)) do
		local id = s.Part and s.Part.Id
		t.socks[s.Path] = { kind = s.Kind, id = id, uid = s.Part and s.Part.Uid }
		t.order[#t.order + 1] = s.Path
		t.draw += id and PART[id] and PART[id].Watts or 0
	end
	return t
end
local function towers(lot)
	local out = {}
	for _, o in ipairs(lot.Objects:GetChildren()) do
		local d = PART[o:GetAttribute("PartId") or ""]
		-- Form: servers and racks are another wiring altogether, left to the player
		if d and d.Kind == "Case" and not d.Form then
			out[#out + 1] = readTower(o)
		end
	end
	return out
end
-- the same shape for a tower that does not exist yet
local function emptyTower()
	local t = { case = NEW_TOWER.case, socks = {}, order = {}, draw = 0 }
	local function add(id, prefix)
		for _, s in ipairs(PART[id].Sockets or {}) do
			t.socks[prefix .. s.Id] = { kind = s.Kind }
			t.order[#t.order + 1] = prefix .. s.Id
			if s.Kind == "Motherboard" then
				add(NEW_TOWER.board, prefix .. s.Id .. "/")
			end
		end
	end
	add(t.case, "")
	return t
end

local function unlocked(d, lot)
	if d.Exclusive or d.Sold == false or d.Form or d.Dev then
		return false
	end
	local u = d.Unlock or {}
	return (not u.Gen or gen() >= u.Gen) and (not u.Premises or TIERS[tierOf(lot)] >= (TIERS[u.Premises] or 99))
end
local function partsOf(kind, lot, field)
	local out = {}
	for _, d in pairs(PART) do
		if d.Kind == kind and d[field] and unlocked(d, lot) then
			out[#out + 1] = d
		end
	end
	table.sort(out, function(a, b)
		return a[field] < b[field]
	end)
	return out
end

-- path -> part id for this tower with n GPUs of at least this model, and the RAM, PSU and fans that go with it
local function target(t, gpu, n, lot)
	local want, gpus, rams, fans, psus, hasBoard = {}, {}, {}, {}, {}, false
	for _, path in ipairs(t.order) do
		local s = t.socks[path]
		want[path] = s.id
		if s.kind == "Gpu" then
			gpus[#gpus + 1] = path
		elseif s.kind == "Ram" then
			rams[#rams + 1] = path
		elseif s.kind == "Fan" then
			fans[#fans + 1] = path
		elseif s.kind == "Psu" then
			psus[#psus + 1] = path
		elseif DEFAULT_PART[s.kind] and not path:find("[2-9]$") then
			want[path] = s.id or DEFAULT_PART[s.kind]
			hasBoard = hasBoard or s.kind == "Motherboard"
		end
	end
	if not hasBoard or #gpus < n or #psus ~= 1 then
		return nil
	end
	table.sort(gpus, function(a, b) -- empty and weakest slots first
		local x, y = PART[want[a] or ""], PART[want[b] or ""]
		x, y = x and x.Compute or 0, y and y.Compute or 0
		if x ~= y then
			return x < y
		end
		return a < b
	end)
	for i = 1, n do
		local have = PART[want[gpus[i]] or ""]
		if not have or have.Compute < gpu.Compute then
			want[gpus[i]] = gpu.Id
		end
	end
	local need, tf = 0, 0
	for _, path in ipairs(gpus) do
		local d = PART[want[path] or ""]
		need += d and d.RamNeedGB or 0
		tf += d and d.Compute or 0
	end
	-- RAM below the GPUs' need halves the tower. One size for every stick that has to change
	local bestRam, bestCost
	for _, r in ipairs(partsOf("Ram", lot, "RamGB")) do
		local pick, sum, cost = {}, 0, 0
		for _, path in ipairs(rams) do
			local have = PART[want[path] or ""]
			sum += have and have.RamGB or 0
		end
		for _, path in ipairs(rams) do
			local have = PART[want[path] or ""]
			if sum < need and (have and have.RamGB or 0) < r.RamGB then
				sum += r.RamGB - (have and have.RamGB or 0)
				cost += r.Price
				pick[path] = r.Id
			end
		end
		if sum >= need and (not bestCost or cost < bestCost) then
			bestRam, bestCost = pick, cost
		end
	end
	if not bestRam then
		return nil
	end
	for path, id in pairs(bestRam) do
		want[path] = id
	end
	local function draw()
		local w = PART[t.case].Watts or 0
		for _, id in pairs(want) do
			w += PART[id] and PART[id].Watts or 0
		end
		return w
	end
	-- fans: airflow below the draw halves it too
	local fanList = partsOf("Fan", lot, "Airflow")
	local air = 0
	for _, path in ipairs(fans) do
		air += PART[want[path] or ""] and PART[want[path]].Airflow or 0
	end
	for _, path in ipairs(fans) do
		if air < draw() and #fanList > 0 then
			local have = PART[want[path] or ""]
			local best = fanList[#fanList]
			if not have or have.Airflow < best.Airflow then
				air += best.Airflow - (have and have.Airflow or 0)
				want[path] = best.Id
			end
		end
	end
	local w = draw()
	if air < w and not PART[t.case].Fanless and not PART[t.case].OpenAir then
		return nil
	end
	local have = PART[want[psus[1]] or ""]
	if not have or have.CapacityWatts < w then
		want[psus[1]] = nil
		for _, d in ipairs(partsOf("Psu", lot, "CapacityWatts")) do
			if d.CapacityWatts >= w then
				want[psus[1]] = d.Id
				break
			end
		end
		if not want[psus[1]] then
			return nil
		end
	end
	return want, w, tf
end
do -- self-check on the kit that was built by hand: two flagships = 1200 W PSU, 64 GB, enough air
	local fake = { GetAttribute = function() return "Garage" end }
	local realGen = gen
	gen = function() return 2 end
	local want, w, tf = target(emptyTower(), PART.GpuFlagship, 2, fake)
	gen = realGen
	assert(want and tf == 80 and w > 850 and w <= 1200 and want.Psu == "Psu1200" and want["Board/Gpu2"] == "GpuFlagship", "target: two flagship tower")
end

local function towerTf(t)
	local tf = 0
	for _, s in pairs(t.socks) do
		tf += s.kind == "Gpu" and s.id and PART[s.id].Compute or 0
	end
	return tf
end
local function missing(t, want)
	local out = {}
	for path, id in pairs(want) do
		if not t.socks[path] or t.socks[path].id ~= id then
			out[#out + 1] = path
		end
	end
	local function rank(p) -- the board carries the rest, the cooler sits on the CPU
		return p == "Board" and 0 or p:find("Cpu") and 1 or 2
	end
	table.sort(out, function(a, b)
		if rank(a) ~= rank(b) then
			return rank(a) < rank(b)
		end
		return a < b
	end)
	return out
end

-- cables ----------------------------------------------------------------------
local function ends(cable)
	local out = {}
	for _, e in ipairs(cable:GetChildren()) do
		if e:GetAttribute("End") then
			out[e:GetAttribute("End")] = e
		end
	end
	return out
end
local function plugged(e)
	return e:GetAttribute("State") == "Plugged"
end
-- port string ("Outlet1/2", "p36/Net") -> the end sitting in it, and that end's cable
local function portMap(lot)
	local map = {}
	for _, c in ipairs(lot.Cables:GetChildren()) do
		for _, e in pairs(ends(c)) do
			if plugged(e) then
				map[e:GetAttribute("Port") or ""] = { e = e, cable = c }
			end
		end
	end
	return map
end
local function farEnd(c, e)
	local pair = ends(c)
	return pair.A == e and pair.B or pair.A
end
local function connected(map, uid)
	local has = {}
	for _, kind in ipairs({ "Power", "Net" }) do
		local at = map[uid .. "/" .. kind]
		local other = at and farEnd(at.cable, at.e)
		has[kind] = other ~= nil and plugged(other)
	end
	return has
end

local function outlets(lot)
	local out = {}
	local cfg = Core.Premises[tierOf(lot)] or {}
	for _, o in ipairs(lot.Building.Outlets:GetChildren()) do
		local special = cfg.OutletTypes and cfg.OutletTypes[o.Name]
		if o:GetAttribute("Circuit") and not (special and special.Type and special.Type ~= "Power") then
			out[#out + 1] = { o = o, circuit = o:GetAttribute("Circuit"), ports = special and special.Ports or cfg.OutletPorts or 2 }
		end
	end
	return out, cfg.RouterPorts or 8
end
-- watts still free on a circuit; planned = draws of towers that are wired but switched off
local function circuitRoom(lot, circuit, list, map)
	local panel = lot.Building:FindFirstChild("Panel")
	local cap = panel and panel:GetAttribute("Breaker" .. circuit .. "Capacity")
	if not cap then
		return 0
	end
	local live, plan = panel:GetAttribute("Breaker" .. circuit .. "Watts") or 0, 0
	for _, t in ipairs(list) do
		local at = map[t.uid .. "/Power"]
		local other = at and farEnd(at.cable, at.e)
		local host = other and plugged(other) and (other:GetAttribute("Port") or ""):match("^(.-)/")
		local out = host and lot.Building.Outlets:FindFirstChild(host)
		if out and out:GetAttribute("Circuit") == circuit then
			plan += t.draw
			t.circuit = circuit
		end
	end
	return cap * BREAKER_LOAD - math.max(live, plan)
end
local function lead(kind, dist)
	for _, l in ipairs(LEADS[kind]) do
		if dist <= l[2] - LEAD_MARGIN then
			return l
		end
	end
	return nil
end

-- closest free socket (with room on its breaker) to a point, or the best over the whole room when p is nil
local function pickOutlet(lot, p, watts, list, map)
	local best, bestD
	local router = pos(lot.Building.Router)
	for _, s in ipairs((outlets(lot))) do
		if circuitRoom(lot, s.circuit, list, map) >= watts then
			for i = 1, s.ports do
				if not map[s.o.Name .. "/" .. i] then
					local d = (pos(s.o) - (p or router)).Magnitude
					if (not p or lead("Power", d)) and (not bestD or d < bestD) then
						best, bestD = { o = s.o, port = tostring(i), circuit = s.circuit }, d
					end
					break
				end
			end
		end
	end
	return best
end
local function pickRouter(lot, map)
	local r = lot.Building.Router
	local _, n = outlets(lot)
	for i = 1, n do
		if not map["Router/" .. i] then
			return { o = r, port = tostring(i) }
		end
	end
	return nil
end

-- stock -----------------------------------------------------------------------
local function isFlat(o)
	return o:GetAttribute("Flat") == true
end
local function boxOf(o) -- part id inside a box that is still shut
	return o:GetAttribute("Kind") == "Box" and not o:GetAttribute("Open") and o:GetAttribute("Contains") or nil
end
local function covered(lot, o)
	for _, x in ipairs(lot.Objects:GetChildren()) do
		if x:GetAttribute("On") == o.Name then
			return true
		end
	end
	return false
end
local function looseParts(lot, id)
	local out = {}
	for _, o in ipairs(lot.Objects:GetChildren()) do
		local pid = o:GetAttribute("PartId")
		local st = o:GetAttribute("State")
		if (st == "Loose" or st == "Held") and PART[pid or ""] and PART[pid].Kind ~= "Case" and (not id or pid == id) then
			out[#out + 1] = o
		end
	end
	return out
end
local function boxes(lot, id)
	local out = {}
	for _, o in ipairs(lot.Objects:GetChildren()) do
		local c = boxOf(o)
		if c and (not id or c == id) then
			out[#out + 1] = o
		end
	end
	return out
end
local sent = {} -- part id -> { n, at }: bought, not yet in the save's order list
local function pending(id)
	local n = 0
	for _, o in pairs(data() and data().Economy.Orders or {}) do
		if o.Id == id then
			n += o.Count or 1
		end
	end
	local s = sent[id]
	if s and os.clock() - s.at < 2 then
		n = math.max(n, s.n) -- the save replicates a beat after the reply
	end
	return n
end
local function buy(id, n)
	if parked("buy" .. id) then
		return false
	end
	local good, code, text = call("ShopIntent", "Buy", id, n)
	if good then
		sent[id] = { n = pending(id) + n, at = os.clock() }
		print("[buildai] ordered", n, id)
		return true
	end
	park("buy" .. id)
	say(("%s not ordered: %s"):format(id, tostring(text or code)))
	return false
end

local function looseLead(lot, kind, length)
	for _, c in ipairs(lot.Cables:GetChildren()) do
		local id, e = c:GetAttribute("CableId"), ends(c)
		if e.A and e.B and not plugged(e.A) and not plugged(e.B) then
			for _, l in ipairs(LEADS[kind]) do
				if l[1] == id and l[2] >= length then
					return c
				end
			end
		end
	end
	return nil
end

local function plugEnd(lot, e, host, port)
	if e:GetAttribute("State") ~= "Held" then
		if not near(lot, pos(e), "PowerIntent", "Take", e:GetAttribute("Uid")) then
			return false
		end
	end
	if near(lot, pos(host), "PowerIntent", "Plug", e:GetAttribute("Uid"), host, port) then
		return true
	end
	dropPlug(lot) -- a plug left in hand blocks every later step
	return false
end

local lastPort = {} -- plug uid -> { host Instance, port }: where a cord sat before it came out

-- a lead hanging by one end holds a port nobody uses: pull it, and it counts as a loose one again
local function freeHanging(lot, kind)
	for _, c in ipairs(lot.Cables:GetChildren()) do
		local e = ends(c)
		local ours = c:GetAttribute("CableId") == LEADS[kind][1][1] or c:GetAttribute("CableId") == LEADS[kind][2][1]
		if ours and e.A and e.B and plugged(e.A) ~= plugged(e.B) then
			local stuck = plugged(e.A) and e.A or e.B
			if not parked("pull" .. c.Name) then
				park("pull" .. c.Name)
				if near(lot, pos(stuck), "PowerIntent", "Take", stuck:GetAttribute("Uid")) then
					lastPort[e.A:GetAttribute("Uid")], lastPort[e.B:GetAttribute("Uid")] = nil, nil
					dropPlug(lot)
					return true
				end
			end
		end
	end
	return false
end

-- both leads are ordered together, as soon as the tower stands: a lead takes 20s to arrive
local function orderLeads(lot, t, list, draw)
	local map = portMap(lot)
	local has = connected(map, t.uid)
	for _, kind in ipairs({ "Power", "Net" }) do
		local src = not has[kind] and not map[t.uid .. "/" .. kind]
			and (kind == "Power" and pickOutlet(lot, pos(t.o), draw, list, map) or kind == "Net" and pickRouter(lot, map))
		local spec = src and lead(kind, (pos(src.o) - pos(t.o)).Magnitude)
		if spec and not looseLead(lot, kind, spec[2]) and pending(spec[1]) == 0 then
			buy(spec[1], 1)
		end
	end
end

-- one step towards a tower that is plugged in: true = both leads sit, "busy" = did or ordered something, false = cannot
local function wire(lot, t, list)
	local map = portMap(lot)
	local has = connected(map, t.uid)
	for _, kind in ipairs({ "Power", "Net" }) do
		if not has[kind] then
			local src
			if kind == "Power" then
				src = pickOutlet(lot, pos(t.o), t.draw, list, map)
			else
				src = pickRouter(lot, map)
			end
			local spec = src and lead(kind, (pos(src.o) - pos(t.o)).Magnitude)
			if not spec then
				return false, kind
			end
			local at = map[t.uid .. "/" .. kind]
			local cable = at and at.cable or looseLead(lot, kind, spec[2])
			if at and (cable:GetAttribute("Length") or 0) < spec[2] then
				-- plugged into the tower but too short for this socket: take it out and use a longer one
				near(lot, pos(at.e), "PowerIntent", "Take", at.e:GetAttribute("Uid"))
				dropPlug(lot)
				return "busy"
			end
			if not cable and freeHanging(lot, kind) then
				return "busy"
			elseif not cable then
				orderLeads(lot, t, list, t.draw)
				say("waiting for a lead for " .. t.uid, true)
				task.wait(0.5)
				return "busy"
			end
			local e = ends(cable)
			-- mains end is A on a power lead; a network lead goes either way round
			if not plugged(e.B) and not plugEnd(lot, e.B, t.o, kind) then
				return false, kind
			end
			task.wait(STEP_GAP)
			if not plugged(e.A) and not plugEnd(lot, e.A, src.o, src.port) then
				return false, kind
			end
			task.wait(STEP_GAP)
			return "busy"
		end
	end
	return true
end

-- plan ------------------------------------------------------------------------
local job -- { uid, want, tf, draw, cost, label, upgrade, at }
local blocked = nil -- what stops Build: "cooling", "power", "ports", or nil
local saving = false

local function doorOf(lot)
	local cfg = Core.Premises[tierOf(lot)]
	local c = cfg and cfg.Cooling and cfg.Cooling[1]
	return c and lot.Building:FindFirstChild(c.Door), c and Core.Heat.Cooling[c.Cooling]
end
local function heatCap(lot)
	local room = Core.Heat.Rooms[tierOf(lot)]
	local _, door = doorOf(lot)
	return (room and room.Shed or 0) + (door and door.Removes or 0)
end
local function costOf(lot, t, want, extraLeads)
	local cost, used = extraLeads and 40 or 0, {}
	for _, path in ipairs(missing(t, want)) do
		local id = want[path]
		used[id] = (used[id] or 0) + 1
		if used[id] > #looseParts(lot, id) + #boxes(lot, id) + pending(id) then
			cost += PART[id].Price
		end
	end
	if not t.uid and #boxes(lot, t.case) + pending(t.case) == 0 then
		cost += PART[t.case].Price
	end
	return cost
end
-- by its sockets: the Need attribute also speaks up when a whole tower is merely unplugged
local function incomplete(t)
	local has = {}
	for _, s in pairs(t.socks) do
		has[s.kind] = has[s.kind] or s.id ~= nil
	end
	return not (has.Motherboard and has.Cpu and has.Cooler and has.Ram and has.Psu and has.Storage and has.Gpu)
end

local function plan(lot)
	local list, map = towers(lot), portMap(lot)
	local gpus = partsOf("Gpu", lot, "Compute")
	local total, compute = 0, 0
	for _, t in ipairs(list) do
		total += t.draw
		compute += towerTf(t)
		t.room = 0
	end
	for _, s in ipairs((outlets(lot))) do
		local room = circuitRoom(lot, s.circuit, list, map)
		for _, t in ipairs(list) do
			if t.circuit == s.circuit then
				t.room = room
			end
		end
	end
	local demand, income = attr("DemandCap") or 0, attr("IncomePerMin") or 0
	local nextPrice = on.Premises and tierOf(lot) == "Garage" and Core.MovePrices.Apartment or nil
	saving = nextPrice ~= nil and compute >= demand and (nextPrice + CASH_FLOOR - cash()) <= income * SAVE_MINUTES
	local why, best = {}, nil
	local budget = cash() + income * WAIT_MINUTES
	local heat = heatCap(lot)
	local function consider(t, gpu, n, fresh)
		local want, w, tf = target(t, gpu, n, lot)
		if not want then
			return
		end
		local gain = tf - (fresh and 0 or towerTf(t))
		local finish = not fresh and incomplete(t)
		if gain <= 0 and not finish then
			return
		end
		local more = w - (fresh and 0 or t.draw)
		if total + more > heat then
			why.cooling = true
			return
		end
		if fresh or not t.circuit then
			if not pickRouter(lot, map) and not map[(t.uid or "") .. "/Net"] then
				why.ports = true
				return
			elseif not pickOutlet(lot, nil, w, list, map) then
				why.power = true
				return
			end
		elseif more > t.room then
			why.power = true
			return
		end
		local cost = costOf(lot, t, want, fresh)
		if cost > budget then
			why.cash = math.min(why.cash or math.huge, cost)
			return
		end
		-- half a tower now beats a whole one in four minutes: the second card goes in later
		local score = (finish and 1e6 or 0) + (cost <= cash() and 1e3 or 0) + math.max(gain, 1) / math.max(cost, 1)
		if not best or score > best.score then
			best = { uid = t.uid, want = want, cost = cost, score = score, tf = tf, draw = w, upgrade = not fresh and not finish,
				label = ("%s: %dx %s, %d TF"):format(fresh and "new tower" or t.uid, n, gpu.Name or gpu.Id, tf) }
		end
	end
	-- strongest card first, weaker ones only when no plan with it is in reach: cost per TF alone picks the
	-- cheap card, which then fills a slot and is thrown out minutes later
	for i = #gpus, 1, -1 do
		local gpu = gpus[i]
		if best then
			break
		end
		for n = 1, 2 do
			for _, t in ipairs(list) do
				local unfinished = incomplete(t)
				if (unfinished and on.Build) or (not unfinished and on.Upgrade and not saving) then
					consider(t, gpu, n, false)
				end
			end
			if on.Build and not saving then
				consider(emptyTower(), gpu, n, true)
			end
		end
	end
	blocked = nil
	if not best then
		blocked = saving and "saving" or why.cash and "cash" or why.power and "power" or why.cooling and "cooling" or why.ports and "ports" or "done"
		say(saving and ("saving for the apartment: %d / %d"):format(cash(), nextPrice + CASH_FLOOR)
			or why.cash and ("next build costs %d"):format(why.cash)
			or ("nothing to build here (%s)"):format(blocked), true)
		return nil
	elseif best.cost > cash() then
		say(("waiting for %d: %s"):format(best.cost, best.label), true)
		return nil
	end
	say(("plan: %s for %d"):format(best.label, best.cost))
	best.at = os.clock()
	return best
end

-- build -----------------------------------------------------------------------
local function wanted(t, want)
	local need = {}
	for _, path in ipairs(missing(t, want)) do
		need[want[path]] = (need[want[path]] or 0) + 1
	end
	return need
end

-- one step of the current job. true = did something, false = waiting
local function buildStep(lot)
	if not job then
		job = plan(lot)
		if not job then
			return false
		end
	end
	local list = towers(lot)
	local t
	for _, x in ipairs(list) do
		if x.uid == job.uid then
			t = x
		end
	end
	if job.uid and not t then
		job = nil -- sold or moved by hand
		return true
	end
	-- order what is not here and not on its way
	local need = wanted(t or emptyTower(), job.want)
	local short, all = false, true
	if not t then
		need[NEW_TOWER.case] = 1
	end
	for id, n in pairs(need) do
		local here = #looseParts(lot, id) + #boxes(lot, id)
		if here < n then
			all = false
			local lack = n - here - pending(id)
			if lack > 0 then
				short = true
				buy(id, lack)
				task.wait(jitter(STEP_GAP * 2)) -- the shop takes 20 calls per 4s
			end
		end
	end
	if short then
		return true
	end
	-- unpack what the job needs; a case box turns into the tower itself
	for id in pairs(need) do
		local box = #looseParts(lot, id) < need[id] and boxes(lot, id)[1]
		if box and not parked(box.Name) then
			local known = {}
			for _, x in ipairs(list) do
				known[x.uid] = true
			end
			say("unpacking " .. id, true)
			if not near(lot, pos(box), "PartIntent", "OpenBox", box.Name) then
				park(box.Name)
				return true
			end
			task.wait(STEP_GAP * 2)
			if id == NEW_TOWER.case and not t then
				for _, x in ipairs(towers(lot)) do
					if not known[x.uid] then
						job.uid = x.uid
						job.place = true
					end
				end
			end
			return true
		end
	end
	if not t then
		say("waiting for delivery: " .. job.label, true)
		return false
	end
	if job.place then
		local out = pickOutlet(lot, nil, job.draw, list, portMap(lot))
		local spot = out and towerSpot(lot, t.o, pos(out.o), LEADS.Power[2][2] - LEAD_MARGIN)
		if not spot then
			blocked = "ports"
			say("no free floor within a lead of a socket and the router")
			job = nil
			return false
		end
		if near(lot, pos(t.o), "PartIntent", "Take", t.uid) and near(lot, spot.Position, "PartIntent", "PutDown", t.uid, spot) then
			job.place = nil
			orderLeads(lot, t, list, job.draw)
		end
		task.wait(STEP_GAP)
		return true
	end
	-- a running tower is only opened once every part is in the room
	if t.o:GetAttribute("Running") and not all then
		say("waiting for delivery: " .. job.label, true)
		return false
	end
	for _, path in ipairs(missing(t, job.want)) do
		local part = looseParts(lot, job.want[path])[1]
		local parent = path:match("^(.*)/")
		if part and (not parent or (t.socks[parent] and t.socks[parent].id)) then
			local old = t.socks[path]
			if old and old.uid then
				if t.o:GetAttribute("Running") then
					near(lot, pos(t.o), "PartIntent", "Power", t.uid)
					task.wait(STEP_GAP)
				end
				if not near(lot, pos(t.o), "PartIntent", "Take", old.uid) then
					job = nil
					return false
				end
				task.wait(STEP_GAP)
				local h = heldObject(lot)
				if h then
					putDown(lot, h)
				end
			end
			say(("fitting %s in %s"):format(job.want[path], t.uid), true)
			if part:GetAttribute("State") == "Held" or near(lot, pos(part), "PartIntent", "Take", part.Name) then
				if not near(lot, pos(t.o), "PartIntent", "Seat", part.Name, t.uid, path) then
					putDown(lot, part)
					job.fails = (job.fails or 0) + 1
					if job.fails > 4 then
						warn("[buildai] giving up on", job.label)
						job = nil
					end
				end
			end
			task.wait(STEP_GAP)
			return true
		end
	end
	if #missing(t, job.want) > 0 then
		say("waiting for delivery: " .. job.label, true)
		return false
	end
	local w, kind = wire(lot, t, list)
	if w == "busy" then
		return true
	elseif not w then
		say(("no %s port in reach of %s"):format(kind, t.uid))
		blocked = kind == "Power" and "power" or "ports"
		park("wire" .. t.uid, 60)
		job = nil
		return false
	end
	if not t.o:GetAttribute("Running") then
		local good, code = near(lot, pos(t.o), "PartIntent", "Power", t.uid)
		if not good then
			say(("%s does not start: %s"):format(t.uid, tostring(code)))
			park("power" .. t.uid)
		end
		task.wait(0.5)
	end
	stats[job.upgrade and "upgrades" or "towers"] += 1
	say(("finished in %ds, %s, running %s"):format(os.clock() - job.at, job.label, tostring(t.o:GetAttribute("Running"))))
	job = nil
	return true
end

-- towers that came out of a move (or a paste mid-build) whole but unplugged
local function rewireStep(lot)
	local list, map = towers(lot), portMap(lot)
	for _, t in ipairs(list) do
		if not (job and job.uid == t.uid) and towerTf(t) > 0 and not parked("wire" .. t.uid) then
			local has = connected(map, t.uid)
			if not (has.Power and has.Net) then
				say("plugging in " .. t.uid, true)
				local w, kind = wire(lot, t, list)
				if w == "busy" then
					return true
				elseif not w then
					-- out of reach, or the movers left no room for the plugs: carry it to a better spot
					local out = pickOutlet(lot, nil, t.draw, list, map)
					local spot = out and towerSpot(lot, t.o, pos(out.o), LEADS.Power[2][2] - LEAD_MARGIN)
					if spot and not parked("carry" .. t.uid) and near(lot, pos(t.o), "PartIntent", "Take", t.uid) then
						park("carry" .. t.uid, 60)
						near(lot, spot.Position, "PartIntent", "PutDown", t.uid, spot)
						return true
					end
					say(("%s: no %s port in reach"):format(t.uid, tostring(kind)))
					park("wire" .. t.uid, 30)
				end
			end
		end
	end
	return false
end

-- keep running ----------------------------------------------------------------
local function rememberPorts(lot)
	for _, c in ipairs(lot.Cables:GetChildren()) do
		for _, e in pairs(ends(c)) do
			local hostName, port = (e:GetAttribute("Port") or ""):match("^(.-)/(.+)$")
			if plugged(e) and hostName then
				local host = uidObj(lot, hostName) or lot.Building:FindFirstChild(hostName) or lot.Building.Outlets:FindFirstChild(hostName)
				if host then
					lastPort[e:GetAttribute("Uid")] = { host, port }
				end
			end
		end
	end
end
local function replugStep(lot, glitchOnly)
	for _, c in ipairs(lot.Cables:GetChildren()) do
		for _, e in pairs(ends(c)) do
			local uid = e:GetAttribute("Uid")
			local was = lastPort[uid]
			if e:GetAttribute("State") == "Loose" and was and was[1].Parent and not parked("plug" .. uid)
				and (not glitchOnly or e:GetAttribute("Glitch") == true) then
				local other = farEnd(c, e)
				if plugged(other) and (pos(other) - pos(was[1])).Magnitude > (c:GetAttribute("Length") or 12) then
					-- the tower was carried off since: free the other end too, so wiring can use the lead again
					lastPort[uid] = nil
					if near(lot, pos(other), "PowerIntent", "Take", other:GetAttribute("Uid")) then
						dropPlug(lot)
					end
					return true
				elseif plugEnd(lot, e, was[1], was[2]) then
					say(("plugged %s back into %s/%s"):format(uid, was[1].Name, was[2]))
					return true
				end
				park("plug" .. uid, 5)
			end
		end
	end
	return false
end
local function resetBreaker(lot, n)
	local panel = lot.Building:FindFirstChild("Panel")
	return panel and near(lot, pos(panel), "BreakerIntent", n, true)
end
local function glitchStep(lot)
	local g = attr("Glitch") or ""
	if g == "" then
		return false
	end
	local t0 = os.clock()
	local target2 = tostring(attr("GlitchTarget") or "")
	local did
	if g == "PowerBlip" then
		did = tonumber(target2) and resetBreaker(lot, tonumber(target2))
	else
		did = replugStep(lot, true) or replugStep(lot)
	end
	if did then
		stats.fixed += 1
		say(("fixed %s (%s) in %.1fs"):format(g, target2, os.clock() - t0))
		task.wait(0.5)
	elseif not parked("glitchlog") then
		park("glitchlog")
		warn("[buildai] glitch not fixed:", g, target2)
	end
	return did
end
local function openDoor(lot)
	local door = doorOf(lot)
	local therm = lot.Building:FindFirstChild("Thermometer")
	if not door or not therm or door:GetAttribute("Open") ~= false or parked("door") then
		return false
	end
	if (therm:GetAttribute("HeatWatts") or 0) <= (therm:GetAttribute("CoolWatts") or math.huge) then
		return false
	end
	park("door", 5)
	hopNear(lot, pos(door))
	Net:RemoteEvent("DoorIntent"):FireServer(door)
	task.wait(0.6)
	say("opened the door for cooling: " .. tostring(door:GetAttribute("Open")))
	return true
end
local function keepStep(lot)
	local panel = lot.Building:FindFirstChild("Panel")
	for n = 1, panel and 20 or 0 do
		if panel:GetAttribute("Breaker" .. n .. "On") == false and not parked("breaker" .. n) then
			if resetBreaker(lot, n) then
				say("breaker " .. n .. " back on")
				return true
			end
			park("breaker" .. n, 15) -- it has to cool first
		end
	end
	if openDoor(lot) or replugStep(lot) then
		return true
	end
	for _, t in ipairs(towers(lot)) do
		if not (job and job.uid == t.uid) and t.o:GetAttribute("Running") ~= true and (t.o:GetAttribute("Need") or "") == ""
			and towerTf(t) > 0 and not parked("power" .. t.uid) then
			park("power" .. t.uid)
			local has = connected(portMap(lot), t.uid)
			if has.Power and has.Net and near(lot, pos(t.o), "PartIntent", "Power", t.uid) then
				say("switched " .. t.uid .. " on")
				return true
			end
		end
	end
	return false
end

-- clean -----------------------------------------------------------------------
local function cleanStep(lot)
	local bin = lot.Building:FindFirstChild("RecycleBin")
	for _, o in ipairs(lot.Objects:GetChildren()) do
		if o:GetAttribute("Kind") == "Box" and o:GetAttribute("Open") and not parked(o.Name) and not covered(lot, o) then
			if not isFlat(o) then
				if not near(lot, pos(o), "PartIntent", "Flatten", o.Name) then
					park(o.Name)
				end
				return true
			elseif bin then
				if near(lot, pos(o), "PartIntent", "Take", o.Name) then
					if near(lot, pos(bin), "PartIntent", "Recycle") then
						stats.binned += 1
					else
						putDown(lot, o)
						park(o.Name, 120)
					end
				else
					park(o.Name)
				end
				return true
			end
		end
	end
	return false
end

-- sell ------------------------------------------------------------------------
local function sellStep(lot)
	if (on.Build or on.Upgrade) and not job and not blocked then
		return -- no plan made yet: the parts lying here may be the next job's
	end
	local keep = {}
	if job then
		local t = job.uid and uidObj(lot, job.uid)
		keep = wanted(t and readTower(t) or emptyTower(), job.want)
		keep[NEW_TOWER.case] = 1
	end
	local function spare(o, id)
		if (keep[id] or 0) > 0 then
			keep[id] -= 1
			return false
		end
		return PART[id] ~= nil and not PART[id].Exclusive and PART[id].Kind ~= "Case" and o:GetAttribute("State") == "Loose" and not parked("sell" .. o.Name)
	end
	local pick
	for _, o in ipairs(looseParts(lot)) do
		pick = spare(o, o:GetAttribute("PartId")) and o or pick
	end
	for _, o in ipairs(boxes(lot)) do
		pick = spare(o, boxOf(o)) and o or pick
	end
	if pick then
		local id = boxOf(pick) or pick:GetAttribute("PartId")
		local good, paid, text = call("ShopIntent", "Sell", pick.Name)
		if good then
			stats.sold += 1
			say(("sold a spare %s for %s"):format(id, tostring(paid)))
		else
			park("sell" .. pick.Name, 120)
			print("[buildai] not sold:", id, paid, text)
		end
	end
end

-- position-free jobs ----------------------------------------------------------
local function trainStep(lot)
	local d = data()
	local run = d and d.Training and d.Training.Run
	local compute, demand = 0, attr("DemandCap") or 0
	for _, t in ipairs(towers(lot)) do
		compute += towerTf(t) -- not SiteCompute: that drops for the seconds a tower is open, and the run would flap
	end
	if not run or not run.Active then
		if not parked("run") then
			park("run", 15)
			local good, code, text = call("TrainingIntent", "StartRun")
			say(good and ("training Gen " .. tostring(code)) or ("no run started: " .. tostring(text or code)))
		end
		return
	end
	-- a run takes half the compute away from customers; worth it once they are served in full, or
	-- when there is nothing left to spend the extra money on
	local growing = (on.Build or on.Upgrade) and (blocked == nil or blocked == "cash" or blocked == "saving")
	-- a real boolean: a toggle never touched is nil, and the server refuses PauseRun(nil)
	local pause = growing == true and (compute * SERVE_SHARE < demand or saving) -- the apartment's cards train far faster than these
	if (run.Paused == true) ~= pause and not parked("pause") then
		park("pause", 10)
		local good, code = call("TrainingIntent", "PauseRun", pause)
		say(good and (pause and "run paused, all compute earns" or "run resumed") or ("run not switched: " .. tostring(code)))
	end
end
local function crateStep()
	if (attr("DailyCrateAt") or math.huge) <= workspace:GetServerTimeNow() and not parked("crate") then
		park("crate", 60)
		local good, code = call("CrateIntent", "Daily", "Daily")
		say(good and "daily crate claimed" or ("daily crate: " .. tostring(code)))
	end
end
local function electricStep(lot)
	if (attr("ContractorJob") or "") ~= "" or parked("job") or (blocked ~= "power" and (on.Build or on.Upgrade)) then
		return
	end
	local owned = "," .. tostring(attr("ContractorOwned") or ""):gsub("%s", "") .. ","
	local best
	for id, j in pairs(Core.Jobs) do
		local ready = j.Premises == tierOf(lot) and j.Outlets and next(j.Outlets) and not owned:find("," .. id .. ",", 1, true)
		for _, r in pairs(j.Requires or {}) do
			ready = ready and owned:find("," .. r .. ",", 1, true) ~= nil
		end
		if ready and j.Price <= cash() and (not best or j.Price < best.Price) then
			best = j
		end
	end
	if best then
		park("job", 10)
		local good, code = call("ContractorIntent", "Order", best.Id)
		say(("electrician: %s for %d, %s"):format(best.Name or best.Id, best.Price, good and "on the way" or tostring(code)))
	end
end
local function premisesStep(lot)
	local price = Core.MovePrices.Apartment
	if tierOf(lot) ~= "Garage" or cash() < price + CASH_FLOOR or parked("move") or job or (attr("ContractorJob") or "") ~= "" then
		return
	end
	if #(data().Economy.Orders or {}) > 0 then
		return -- let the truck arrive first
	end
	park("move", 20)
	local good, code, text = call("PremisesIntent", "Buy", "Apartment")
	say(good and "bought the apartment, moving" or ("apartment: " .. tostring(text or code)))
	if good then
		table.clear(lastPort) -- those hosts are gone
		park("moving", MOVE_WAIT)
	end
end

local function redeemCodes()
	local done = data() and data().RedeemedCodes or {}
	local n = 0
	for code, def in pairs(Core.Codes) do
		if def.Enabled and not done[code] then
			local reply, why = call("RedeemCodeRF", code) -- the one call that answers with { Success, Message }
			local good = type(reply) == "table" and reply.Success == true
			print("[buildai] code", code, good, type(reply) == "table" and reply.Message or why)
			n += good and 1 or 0
			task.wait(jitter(1))
		end
	end
	say(n .. " codes redeemed")
end

-- loops -----------------------------------------------------------------------
-- One thread owns the character, so nothing here ever fights over it.
task.spawn(function()
	while running do
		local did = false
		local good, err = pcall(function()
			local lot = myLot()
			if not lot or not root() or parked("moving") then
				say("waiting for your lot", true)
				return
			end
			rememberPorts(lot)
			if on.Glitch and glitchStep(lot) then
				did = true
				return
			end
			local busy = on.Build or on.Upgrade or on.Keep or on.Clean
			if busy and dropPlug(lot) then
				did = true
				return
			end
			local held = busy and heldObject(lot)
			if held and not (job and job.uid) then
				did = putDown(lot, held) -- left in hand by a stopped run
				return
			end
			did = (on.Keep and keepStep(lot))
				or ((on.Build or on.Upgrade) and openDoor(lot))
				or (on.Build and rewireStep(lot))
				or ((on.Build or on.Upgrade) and buildStep(lot))
				or (on.Clean and cleanStep(lot))
				or false
		end)
		if not good then
			warn("[buildai] step failed:", err)
			job = nil
			task.wait(2)
		end
		task.wait(jitter(refusals > 0 and math.min(refusals, 10) or did and STEP_GAP or IDLE_GAP))
	end
end)

local function every(name, secs, fn)
	task.spawn(function()
		while running do
			if on[name] then
				local lot = myLot()
				local good, err = pcall(function()
					if lot and data() then
						fn(lot)
					end
				end)
				if not good then
					warn("[buildai]", name, "failed:", err)
				end
			end
			task.wait(jitter(secs))
		end
	end)
end
every("Train", TRAIN_EVERY, trainStep)
every("Crate", CRATE_EVERY, crateStep)
every("Sell", SHOP_EVERY, sellStep)
every("Electric", SHOP_EVERY, electricStep)
every("Premises", SHOP_EVERY, premisesStep)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Build an AI", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end
local Tab = Window:AddTab("Main", "cpu")
local Towers = Tab:AddLeftGroupbox("Towers", "cpu")
local Up = Tab:AddLeftGroupbox("Upkeep", "wrench")
local Grow = Tab:AddRightGroupbox("Growth", "trending-up")
local Free = Tab:AddRightGroupbox("Free stuff", "gift")

local function row(box, idx, text, tip)
	box:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = false,
		Callback = function(state)
			on[idx] = state
			if (idx == "Build" or idx == "Upgrade") and not (on.Build or on.Upgrade) then
				job, blocked = nil, nil
			end
		end,
	})
end
row(Towers, "Build", "Auto Build Towers", "Orders parts, builds the tower with the best compute per dollar, plugs it in and switches it on. Teleports inside your lot. Garage and apartment")
row(Towers, "Upgrade", "Auto Upgrade Towers", "Swaps in better GPUs with the RAM, power supply and fans they need. The tower is off for a few seconds during the swap")
row(Towers, "Sell", "Auto Sell Spare Parts", "Sells loose parts and unopened part boxes that no current build needs, for half price. This includes parts you bought yourself. Shop exclusives are kept")
row(Up, "Glitch", "Auto Fix Glitches", "Replugs the loose cord or resets the breaker during a training run")
row(Up, "Keep", "Keep Towers Running", "Switches towers back on, resets breakers, replugs cords and opens the door when the room heats up. Turn it off if you want a tower to stay off")
row(Up, "Clean", "Auto Clean Up Boxes", "Flattens empty boxes and puts them in the recycling bin")
row(Grow, "Train", "Smart Training", "Starts each run. Pauses it while Build still needs the money and customers are not served in full. With Build off it always trains")
row(Grow, "Premises", "Auto Buy Apartment", "Moves you at $25k plus a small reserve. Every cable comes out, so keep Auto Build on. Warehouses are not automated")
row(Grow, "Electric", "Auto Electrician", "Orders new outlets and circuits when power is what stops Build. With Build off it buys them as soon as you can pay")
row(Free, "Crate", "Auto Daily Crate", "Claims the free crate from anywhere, every 20 hours")
Free:AddButton({
	Text = "Redeem all codes",
	Tooltip = "Tries every code in the game's own list. Some start a 10 to 15 minute boost right away",
	Func = function()
		task.spawn(redeemCodes)
	end,
})
row(Free, "Afk", "Anti-AFK", "Stops the idle kick")

local SUFFIX = { "", "K", "M", "B", "T" }
local function fmt(n)
	local i = 1
	while n >= 1000 and i < #SUFFIX do
		n /= 1000
		i += 1
	end
	return ("%.4g"):format(n) .. SUFFIX[i]
end
assert(fmt(25000) == "25K" and fmt(950) == "950", "fmt")

local conns, nextStrip = {}, 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	if os.clock() < nextStrip then
		return
	end
	nextStrip = os.clock() + 0.5
	pcall(function()
		Window:SetStatus({
			{ "Cash", fmt(cash()) },
			{ "Per min", fmt(attr("IncomePerMin") or 0) },
			{ "TF", ("%s/%s"):format(fmt(attr("SiteCompute") or 0), fmt(attr("DemandCap") or 0)) },
			{ "Gen", gen() },
			{ "Built", stats.towers .. " +" .. stats.upgrades .. " up" },
			{ "Fixed", stats.fixed },
			{ "Now", note },
		})
	end)
end))
table.insert(conns, player.Idled:Connect(function()
	if on.Afk then
		pcall(function()
			local vu = game:GetService("VirtualUser")
			vu:CaptureController()
			vu:ClickButton2(Vector2.new())
		end)
	end
end))
Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)
Window:AddSettingsTab("BuildAnAI", {}) -- last, so the autoload finds every control

-- close ----------------------------------------------------------------------
local function stopAll()
	running = false
	table.clear(on)
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end
Library:OnUnload(function()
	stopAll()
	getgenv().buildAiStop = nil
end)
getgenv().buildAiStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().buildAiStop = nil
end
