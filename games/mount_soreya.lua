--[[ Mount Soreya -- instant fishing from where you stand (118517641508250)

     FISH   : casts, wins the reel the moment the server will take it, recasts. Stand at the
              water with a rod; nothing moves you. The game's own catch popup shows each fish.

     How it works (probed through zbridge, 2026-12-03, Ghostfinn Rod, speed 80):
       rod.Mechanics.Remotes.CastEvent:FireServer(true)               start the charge
       rod.Mechanics.Remotes.CastEvent:FireServer(false, power, dir)  release (no charge wait needed)
       server -> MiniGame "Start" {name, rarity, speed, ...}, NotifyClient "Bite"
       rod.Mechanics.Remotes.MiniGame:FireServer(true)                win; server -> NotifyClient "GotFish"
     - The win is refused (fish lost, MiniGame "Stop") when fired too soon after Start. The floor
       follows rod Speed: Ghostfinn (80) 1.0 refused / 1.1 paid, Bamboo (130) 0.75 refused / 0.80
       paid. WIN_DELAY holds the measured rods; an unlisted rod walks down from 1.15 and settles
       one step above its first refusal (live: Bamboo 1.15 -> 0.80 paid, 0.75 refused, settled 0.85).
     - Cast -> Start is the server's bite timer, 1.6-4.3s on both rods: rod Speed does NOT move it,
       and no cast arg does (power 100 vs 1000, charge 0 vs 0.3s). Power under the floor:
       CastFailed "Power terlalu rendah".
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
-- Bamboo 0.75 refused / 0.80 paid. A listed rod starts settled; any other starts at NEW_ROD and
-- walks down DESCEND per catch until the first refusal (one lost fish), then settles WIN_STEP above it.
local WIN_DELAY = { ["Ghostfinn Rod"] = 1.15, ["Bamboo Rod"] = 0.85 }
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
			step("find rod")
			local rod = heldRod()
			if not rod then
				note("no rod: put a fishing rod in your hotbar")
				task.wait(REST)
				continue
			end
			rodName = rod.Name
			local ok, res = pcall(castOnce, rod, alive)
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
	Tooltip = "Cast, reel the moment the server allows (~1.1s), recast. Stand at the water with a rod.",
	Default = false,
	Callback = function(state)
		local ok, err = pcall(setFishing, state)
		if not ok then
			warn("[soreya] start failed:", err)
		end
	end,
})
Box:AddLabel("Stand at the water. Nothing moves you; the bite wait (2-4s) is the server's.", true)

local conns = {}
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
	running, fishing = false, false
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
