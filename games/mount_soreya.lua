--[[ Mount Soreya -- instant fishing from where you stand (118517641508250)

     FISH   : casts, wins the reel the moment the server will take it, recasts. Stand at the
              water with a rod; nothing moves you. The game's own catch popup shows each fish.
     CORE   : every hour at :00 for 10 min, goes to the Withering Core spot, fishes there,
              comes back. Buttons go there / back by hand.

     Withering Core event (probed 2026-12-10, Withering Rod):
       - workspace.SpotCore: a 200x6x200 zone, attribute CoreAktif; workspace.EventCore's board shows the
         countdown, casts in the spot and fishers in it. Windows open on the server hour, 600s each
         (CoreConfig Siklus 3600 / Aktif 600; seen 14:00:00 -> 14:10:00). Away from it SpotCore streams
         out, so the script computes the window from GetServerTimeNow().
       - Rules on the board: Withering Rod only, 2+ players in the spot. Fishing the window from
         CORE_STAND (bait lands inside) caught a Festive Withering Core [SECRET] in the first window
         tried; ~15 more were announced across servers in those 10 minutes. A catch comes as
         Remote.Admin.PesanChat with the display name (no second arg = this server; "Global" = others),
         plus Remote.Index.IndexBerubah / Remote.Core.CoreBerubah to you.
       - Travel: TeleportSpot pads are server Touched teleports to the pad their Tujuan names, and
         firetouchinterest works from 3800 studs. Hub KeSpotCore -> DariSpotCore, ~300 studs off the
         spot, then a 600 studs/s glide; hub -> standing in the spot took ~1s and held.

     How it works (probed through zbridge, 2026-12-03, Ghostfinn Rod, speed 80):
       rod.Mechanics.Remotes.CastEvent:FireServer(true)               start the charge
       rod.Mechanics.Remotes.CastEvent:FireServer(false, power, dir)  release (no charge wait needed)
       server -> MiniGame "Start" {name, rarity, speed, ...}, NotifyClient "Bite"
       rod.Mechanics.Remotes.MiniGame:FireServer(true)                win; server -> NotifyClient "GotFish"
     - The win is refused (fish lost, MiniGame "Stop") when fired too soon after Start. The floor
       follows rod Speed, i.e. the minigame's click count (MiniGameHandler applyDifficulty: 340 -> 5
       clicks, 260 -> 7, 190 -> 9, 130 -> 11, 80 -> 13): Ghostfinn (80) 1.0 refused / 1.1 paid,
       Bamboo (130) 0.75 refused / 0.80 paid, Withering (340, 2026-12-10) 0.40 refused once, 0.45
       paid 7/7, 0.50 paid 4/4, 0.35 paid once and 0.30 refused (jittery near the floor).
       WIN_DELAY holds the measured rods; an unlisted rod walks down from 1.15 and settles
       one step above its first refusal (live: Bamboo 1.15 -> 0.80 paid, 0.75 refused, settled 0.85).
     - Cast -> Start is the server's bite timer, 1.6-4.3s on both rods: rod Speed does NOT move it,
       and no cast arg does (power 100 vs 1000, charge 0 vs 0.3s). Power under the floor:
       CastFailed "Power terlalu rendah". A short throw is worse: power 20 averaged 3.61s with 3 of
       8 casts never biting, vs 2.70s at 100 (Withering, 2026-12-10). The client's own bite timer
       (BaitHandler: flight + 0.35 + rand*2.6, then FishEvent) is a BindableEvent the server never
       hears, and the cast animation (RodAnimClient) is cosmetic: nothing here waits on either.
     - Recast: CastFailed "Cooldown" until ~0.3s after the win, "Sedang memancing" while a cast
       is pending. The next cast goes at win + 0.33s, without waiting on GotFish (+0.13s).
     - CastEvent("tool unequipped") is the game's own cancel on unequip; the loop re-equips instead.
     PROBED AND DEAD: win at 0s / 0.5s / 1.0s (refused, fish lost); game teleport panel
       (TeleportSpot.Pindah) "Butuh 5 kali summit" under 5 summits.
     NOT WIRED: sell from bag (SellAnywhere gamepass). Sell at the NPC (InfoJual "semua" quote,
       JualSemua) skipped for now; the NPC is ~250 studs from the pier, hops revert past 10
       studs, glide held to 3000 studs/s.
     Not in the menu: EquipTitle2 / TukarSpin / UpgradeDaftar (titles, spin wheel, pet upgrades).

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().soreyaStop() ]]

-- config ---------------------------------------------------------------------
-- Seconds after Start before the win, per rod. Measured floors: Ghostfinn 1.0 refused / 1.1 paid,
-- Bamboo 0.75 refused / 0.80 paid, Withering 0.40 refused / 0.45 paid. A listed rod starts settled; any
-- other starts at NEW_ROD and walks down DESCEND per catch until the first refusal (one lost fish), then
-- settles WIN_STEP above it.
local WIN_DELAY = { ["Ghostfinn Rod"] = 1.15, ["Bamboo Rod"] = 0.85, ["Withering Rod"] = 0.5 }
local NEW_ROD = 1.15 -- start for an unmeasured rod: paid on Ghostfinn, so safe for anything faster
local DESCEND = 0.05 -- per catch, while an unmeasured rod is still finding its floor
local WIN_MIN = 0.3 -- never go under this while descending
local WIN_STEP = 0.1 -- added after a refused win (costs that one fish)
local WIN_MAX = 3 -- never wait longer than this; the game's own bar auto-fills in ~6s
local POWER = 100 -- cast power; the server refuses too-low power, higher buys nothing
local START_TIMEOUT = 10 -- no Start this long after a cast: recast (bite wait seen 2.4-4.3s)
local CONFIRM_TIMEOUT = 3 -- no GotFish this long after the win: count it refused
local RECAST_AFTER = 0.33 -- next cast this long after the win: "Cooldown" refused casts sent before ~0.3s
local RETRY = 0.05 -- recast beat after CastFailed "Cooldown"
local REST = 1.5 -- pause after any other failure, so a broken state is not spammed

-- Core event: where to stand (you stood here 2026-12-10, casts landed inside SpotCore, a core was caught),
-- facing the water so the cast goes into the spot.
local CORE_STAND = CFrame.lookAt(Vector3.new(-9008.7, 1254.1, -6647.6), Vector3.new(-9033.4, 1254.1, -6644.0))
local PAD_OVER = 1200 -- a trip longer than this takes the game's TeleportSpot pad first, then glides the rest
local GLIDE = 600 -- studs/s for the glide leg (held to 3000 on 2026-12-03); lower it if you get pulled back
-- The four pads are world-fixed; a pad sends you to the pad its "Tujuan" attribute names, so these are destinations.
local PADS = {
	KeSpotCore = Vector3.new(-6830.5, 1315.7, -9815.9), -- hub
	KeSpotMancing = Vector3.new(-6830.5, 1315.7, -9873.9), -- hub
	DariSpotCore = Vector3.new(-8796.1, 1233.1, -6447.7), -- ~300 studs from the core spot
	DariSpotMancing = Vector3.new(-8210.5, 1284.8, -6454.0), -- by SpotMancing
}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().soreyaStop then
	getgenv().soreyaStop() -- re-running must not stack a second panel/loop
end

-- world ----------------------------------------------------------------------
local function remotesOf(tool)
	local m = tool and tool:FindFirstChild("Mechanics")
	local r = m and m:FindFirstChild("Remotes")
	return r and r:FindFirstChild("CastEvent") and r:FindFirstChild("MiniGame") and r:FindFirstChild("NotifyClient") and r or nil
end

-- The server casts and reels with the rod you HOLD: take the held one, else equip one from the bag.
local function heldRod()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return nil
	end
	for _, t in ipairs(char:GetChildren()) do
		if t:IsA("Tool") and remotesOf(t) then
			return t
		end
	end
	for _, t in ipairs(player.Backpack:GetChildren()) do
		if t:IsA("Tool") and remotesOf(t) then
			pcall(hum.EquipTool, hum, t)
			task.wait(0.3)
			return t.Parent == char and t or nil
		end
	end
	return nil
end

local function lookDir()
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local v = root and root.CFrame.LookVector or Vector3.new(0, 0, -1)
	local flat = Vector3.new(v.X, 0, v.Z)
	return flat.Magnitude > 0.1 and flat.Unit or Vector3.new(0, 0, -1)
end

-- The window's timing, from the game's own config (Siklus 3600 / Aktif 600 when we looked).
local coreCfg = {}
pcall(function()
	coreCfg = require(game:GetService("ReplicatedStorage").Modules.Fishing.CoreConfig)
end)
local CYCLE, OPEN = tonumber(coreCfg.Siklus) or 3600, tonumber(coreCfg.Aktif) or 600

-- Seconds into the current cycle. SpotCore streams out away from it, so its CoreAktif flag is only
-- readable nearby; the schedule is the server hour (seen open 14:00:00 -> 14:10:00), so compute it.
local function corePhase()
	return workspace:GetServerTimeNow() % CYCLE
end
local function coreLive()
	local spot = workspace:FindFirstChild("SpotCore")
	local flag = spot and spot:GetAttribute("CoreAktif")
	if flag ~= nil then
		return flag == true
	end
	return corePhase() < OPEN
end

local function inCoreSpot(pos)
	local spot = workspace:FindFirstChild("SpotCore")
	if not spot then
		return (pos - CORE_STAND.Position).Magnitude < 100 -- streamed out means you are far from it anyway
	end
	local r = spot.CFrame:PointToObjectSpace(pos)
	return math.abs(r.X) <= spot.Size.X / 2 and math.abs(r.Z) <= spot.Size.Z / 2
end

local function rootPart()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	return hum and hum.Health > 0 and char:FindFirstChild("HumanoidRootPart") or nil
end

-- The pad (streamed in near you) whose destination lands closest to `goal`, if that saves real distance.
local function bestPad(from, goal)
	local folder = workspace:FindFirstChild("TeleportSpot")
	local best, bestD = nil, (goal - from).Magnitude - 200
	for _, pad in ipairs(folder and folder:GetChildren() or {}) do
		local dest = PADS[pad:GetAttribute("Tujuan") or ""]
		if dest and pad:IsA("BasePart") and (dest - goal).Magnitude < bestD then
			best, bestD = pad, (dest - goal).Magnitude
		end
	end
	return best
end

-- Per-Heartbeat lerp: a CFrame write the server keeps (hops past 10 studs revert, glides held).
local function glide(goal)
	local speed = GLIDE
	local last
	local root0 = rootPart()
	local deadline = os.clock() + 10 + (root0 and (goal.Position - root0.Position).Magnitude / 60 or 0)
	while true do
		local root = rootPart()
		if not root or os.clock() > deadline then
			return false
		end
		if last and (root.Position - last).Magnitude > 10 then
			speed = math.max(60, speed * 0.7) -- pulled back: slow down and carry on from where we are
		end
		local d = goal.Position - root.Position
		if d.Magnitude < 3 then
			root.CFrame = goal
			root.AssemblyLinearVelocity = Vector3.zero
			return true
		end
		local dt = RunService.Heartbeat:Wait()
		local stepTo = root.Position + d.Unit * math.min(d.Magnitude, speed * dt)
		root.CFrame = CFrame.new(stepTo) * goal.Rotation
		root.AssemblyLinearVelocity = Vector3.zero
		last = stepTo
	end
end

-- Pad first when far (server-side teleport, never reverted, works from anywhere), then glide the rest.
local function travelTo(goal)
	local root = rootPart()
	if not root then
		return false
	end
	if (goal.Position - root.Position).Magnitude > PAD_OVER then
		local pad = bestPad(root.Position, goal.Position)
		if pad then
			local before = root.Position
			pcall(firetouchinterest, root, pad, 0)
			task.wait(0.1)
			pcall(firetouchinterest, root, pad, 1)
			local t0 = os.clock()
			while rootPart() and (rootPart().Position - before).Magnitude < 50 and os.clock() - t0 < 4 do
				task.wait(0.05)
			end
			task.wait(0.5) -- let the destination stream in before gliding over it
		end
	end
	return glide(goal)
end

-- farm -----------------------------------------------------------------------
local stats = { caught = 0, refused = 0, casts = 0, biteSum = 0, biteN = 0, last = "-", started = 0 }
local pending = {} -- loop threads leave notes here, the Heartbeat drains them
local mark, markAt = "idle", os.clock()
local function step(s)
	mark, markAt = s, os.clock()
end
local function note(s)
	pending.now = s
end

local fishing, gen = false, 0
local fishToggle
local traveling, inCast = false, false -- the core trips park the cast loop between casts
local settled = {} -- rod name -> true once its delay is known (listed, or a refusal found the floor)
for name in pairs(WIN_DELAY) do
	settled[name] = true
end
local rodName = "-" -- the rod in use, for the status strip

-- One cast, start to finish. Returns "caught" | "refused" | "cooldown" | "nobite" | reason string.
local function castOnce(rod, alive)
	local R = remotesOf(rod)
	if not R then
		return "rod has no remotes"
	end
	local ev = {} -- what the server said during this cast
	local conns = {
		R.MiniGame.OnClientEvent:Connect(function(a, b)
			if a == "Start" and not ev.start then
				ev.start, ev.info = os.clock(), b
			elseif a == "Stop" then
				ev.stop = true
			end
		end),
		R.NotifyClient.OnClientEvent:Connect(function(a, b)
			if a == "GotFish" then
				ev.got = b or true
			elseif a == "CastFailed" then
				ev.fail = type(b) == "table" and tostring(b.reason) or "?"
			elseif a == "NoFishingZone" then
				ev.fail = "no fishing zone here: stand at the water"
			elseif a == "FishingCanceled" then
				ev.fail = "canceled by the server"
			end
		end),
	}
	local function done(result)
		for _, c in ipairs(conns) do
			c:Disconnect()
		end
		return result
	end

	step("cast")
	local t0 = os.clock()
	stats.casts += 1
	pcall(R.CastEvent.FireServer, R.CastEvent, true)
	pcall(R.CastEvent.FireServer, R.CastEvent, false, POWER, lookDir())

	step("wait for bite")
	while alive() and not ev.start and not ev.fail and os.clock() - t0 < START_TIMEOUT do
		task.wait(0.03)
	end
	if ev.fail then
		return done(ev.fail == "Cooldown" and "cooldown" or ev.fail)
	end
	if not ev.start then
		return done(alive() and "nobite" or "stopped")
	end
	stats.biteSum += ev.start - t0
	stats.biteN += 1
	local info = type(ev.info) == "table" and ev.info or {}
	note(("reeling %s (%s)"):format(tostring(info.name or "?"), tostring(info.rarity or "?")))

	-- No alive() check here: once the fish is on, finishing costs the delay and saves it.
	step("reel")
	local name = rod.Name
	local delay = WIN_DELAY[name] or NEW_ROD
	WIN_DELAY[name] = delay
	task.wait(math.max(0, delay - (os.clock() - ev.start)))
	pcall(R.MiniGame.FireServer, R.MiniGame, true)

	step("confirm")
	local tw = os.clock()
	while not ev.got and os.clock() - tw < CONFIRM_TIMEOUT do
		task.wait(0.03)
	end
	-- GotFish lands ~0.13s after the win; the server takes the next cast from ~0.3s, so wait out the rest.
	task.wait(math.max(0, RECAST_AFTER - (os.clock() - tw)))
	if ev.got then
		stats.caught += 1
		stats.last = ("%s (%s)"):format(tostring(info.name or "?"), tostring(info.rarity or "?"))
		print(("[soreya] caught %s  bite %.2fs  reel %.2fs  cycle %.2fs  #%d"):format(stats.last, ev.start - t0, delay, os.clock() - t0, stats.caught))
		if not settled[name] then
			WIN_DELAY[name] = math.max(WIN_MIN, delay - DESCEND)
		end
		return done("caught")
	end
	stats.refused += 1
	settled[name] = true
	WIN_DELAY[name] = math.min(WIN_MAX, delay + WIN_STEP)
	warn(("[soreya] %s win refused at %.2fs (stop=%s): settled at %.2f"):format(name, delay, tostring(ev.stop), WIN_DELAY[name]))
	return done("refused")
end

local function setFishing(on)
	fishing = on
	if not on then
		note("stopped")
		return
	end
	gen += 1
	local mine = gen
	local function alive()
		return fishing and gen == mine
	end
	stats.started = os.clock()
	task.spawn(function()
		while alive() do
			if traveling then
				step("idle") -- not stuck: a core trip is moving you
				task.wait(0.2)
				continue
			end
			step("find rod")
			local rod = heldRod()
			if not rod then
				note("no rod: put a fishing rod in your hotbar")
				task.wait(REST)
				continue
			end
			rodName = rod.Name
			inCast = true
			local ok, res = pcall(castOnce, rod, alive)
			inCast = false
			if not ok then
				warn("[soreya] cast threw:", res)
				task.wait(REST)
			elseif res == "caught" then
				note("caught " .. stats.last)
			elseif res == "cooldown" then
				task.wait(RETRY)
			elseif res == "Sedang memancing" or res == "Sudah memancing" then
				task.wait(0.5) -- a cast already in flight (a previous run's, or a manual click) finishes first
			elseif res == "nobite" or res == "refused" or res == "stopped" then
				-- straight back round: the next cast is the retry
				if res == "nobite" then
					note("no bite in " .. START_TIMEOUT .. "s: recasting (are you at the water?)")
					print("[soreya] no bite in " .. START_TIMEOUT .. "s, recasting")
				end
			else
				note("cast refused: " .. res)
				warn("[soreya] cast refused:", res)
				if res:find("no fishing zone") then
					fishing = false -- standing in the wrong place will not fix itself
					pcall(function()
						fishToggle:SetValue(false)
					end)
					note("cast refused: " .. res) -- after SetValue, or the off branch's "stopped" wins
					break
				end
				task.wait(REST)
			end
		end
		step("idle")
	end)
end

-- watchdog: a parked cast thread cannot report itself
local running = true
task.spawn(function()
	local warned = 0
	while running do
		task.wait(5)
		if fishing and mark ~= "idle" and os.clock() - markAt > 20 and os.clock() - warned > 20 then
			warned = os.clock()
			warn(("[soreya] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
		end
	end
end)

-- core event -----------------------------------------------------------------
-- Casts landing in SpotCore during the window roll for a Withering Core (Withering Rod only, 2+ fishers).
local coreOn = false
local coreHome -- where a window moved you from; set only by a trip, cleared once you are back
local coreCaught = 0

local function trip(goal, why)
	if traveling then
		return false
	end
	traveling = true
	note(why)
	local t0 = os.clock()
	while inCast and os.clock() - t0 < 10 do
		task.wait(0.05) -- land the fish on the line first
	end
	local ok, arrived = pcall(travelTo, goal)
	traveling = false
	arrived = ok and arrived
	print(("[soreya] %s: %s"):format(why, arrived and "arrived" or "did not arrive"))
	note(why .. (arrived and ": there" or ": did not arrive"))
	return arrived
end

local function goCore()
	local root = rootPart()
	if not root then
		return
	end
	if inCoreSpot(root.Position) then
		note("already in the core spot")
		return
	end
	coreHome = root.CFrame
	if trip(CORE_STAND, "to the core spot") and not fishing then
		-- a dry start spot turned fishing off ("no fishing zone"); the window is only worth anything with casts
		pcall(function()
			fishToggle:SetValue(true)
		end)
	end
end

local function goBack()
	if not coreHome then
		note("nothing to go back to: the core trip did not move you")
		return
	end
	if trip(coreHome, "back from the core spot") then
		coreHome = nil
	end
end

local autoMoved = false -- only a trip the window made is undone when it closes; a button trip stays put
task.spawn(function()
	while running do
		if coreOn then
			local root = rootPart()
			local live = coreLive()
			if live and root and not autoMoved and not inCoreSpot(root.Position) then
				goCore()
				autoMoved = coreHome ~= nil
			elseif not live and autoMoved then
				goBack()
				autoMoved = coreHome ~= nil -- a failed trip back retries next beat
			end
		end
		task.wait(1)
	end
end)

local function mmss(s)
	s = math.max(0, math.floor(s))
	return ("%d:%02d"):format(s // 60, s % 60)
end

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Mount Soreya", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "fish")
local Box = Tab:AddLeftGroupbox("Fishing", "fish")

fishToggle = Box:AddToggle("InstantFish", {
	Text = "Instant fish",
	Tooltip = "Cast, reel the moment the server allows (0.5-1.1s by rod), recast. Stand at the water with a rod.",
	Default = false,
	Callback = function(state)
		local ok, err = pcall(setFishing, state)
		if not ok then
			warn("[soreya] start failed:", err)
		end
	end,
})
Box:AddLabel("Stand at the water. Nothing moves you; the bite wait (2-4s) is the server's.", true)

local CoreBox = Tab:AddRightGroupbox("Withering Core", "flame")
CoreBox:AddToggle("CoreEvent", {
	Text = "Fish the core window",
	Tooltip = "Every hour at :00 for 10 min: goes to the core spot (pad, then glide), fishes there (switches Instant fish on), comes back. Withering Rod only.",
	Default = false,
	Callback = function(state)
		coreOn = state
	end,
})
CoreBox:AddButton("GoCore", {
	Text = "Go to core spot",
	Func = function()
		task.spawn(goCore)
	end,
})
CoreBox:AddButton("GoBack", {
	Text = "Go back",
	Func = function()
		task.spawn(goBack)
	end,
})
CoreBox:AddLabel("Your cast has to land in the spot, 2+ players must be fishing there, and you need at least one catch.", true)

local conns = {}
-- A catch announces itself in chat; our own server's copy has no "Global" second argument.
local remoteFolder = game:GetService("ReplicatedStorage"):FindFirstChild("Remote")
local adminFolder = remoteFolder and remoteFolder:FindFirstChild("Admin")
local pesan = adminFolder and adminFolder:FindFirstChild("PesanChat")
if pesan then
	table.insert(conns, pesan.OnClientEvent:Connect(function(msg, scope)
		if scope == nil and type(msg) == "string" and msg:find("Withering Core", 1, true) and msg:find(player.DisplayName .. "</b>", 1, true) then
			coreCaught += 1
			print("[soreya] Withering Core: " .. (msg:gsub("<[^>]+>", "")))
		end
	end))
end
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
	local mins = math.max((t - stats.started) / 60, 1 / 60)
	pcall(Window.SetStatus, Window, {
		{ "Caught", stats.caught .. (stats.refused > 0 and (" (" .. stats.refused .. " lost)") or "") },
		{ "Per min", fishing and ("%.1f"):format(stats.caught / mins) or "-" },
		{ "Bite wait", stats.biteN > 0 and ("%.2fs"):format(stats.biteSum / stats.biteN) or "-" },
		{ "Reel at", ("%s %.2fs%s"):format(rodName, WIN_DELAY[rodName] or NEW_ROD, settled[rodName] and "" or " (finding floor)") },
		{
			"Core",
			(coreLive() and ("LIVE %s left"):format(mmss(OPEN - corePhase())) or ("in %s"):format(mmss(CYCLE - corePhase())))
				.. (coreCaught > 0 and (", " .. coreCaught .. " caught") or ""),
		},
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
Window:AddSettingsTab("MountSoreya", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	running, fishing, coreOn = false, false, false
	gen += 1
	for _, c in ipairs(conns) do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().soreyaStop = nil
end)

getgenv().soreyaStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().soreyaStop = nil
end
