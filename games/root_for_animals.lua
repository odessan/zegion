--[[ Root for Animals -- pull roots at perfect grip, plant, sell, train, buy, replant, claim (108126178486037)

     PULL    : the whole pull without the minigames. Hops beside the nearest free root (the game's own
               Teleport("field") first when the field is far), then Grab -> Grip(1) -> PullDone. The server
               reads the client's grip: 1 is the deepest roll (0.6 gave 54 m where 1 gave 90 m; above 1 it
               clamps). It paces the pulls itself, holding the next Grab until the last find's floor (2.7s
               Common .. 5.5s Epic), so the loop just retries on its TooFast wait. Every pull also pays Pull
               XP (about +100 Power a pull early on). A ring course in the reply is answered with a perfect
               RingsDone 7s later (the server refuses it sooner): first one paid $236M and a +5% Power tier.
     LUCKY   : UseSuperLucky (x25 luck on the next pull) while you have Super Lucky pulls and the server
               shows SuperLuckyReady. It answered Busy every time on the probe day, so it waits for that flag.
     TRAIN   : stands on your plot's TrainerPad, TrainSet(true) (retried while the server still says NotOnPad),
               pops the x2 bubble (TrainBoost) when it shows. With Pull on too they take turns. Early it
               matches pulling (25 vs 27 Power/s); at 800 m pulling was ahead (~1.9K vs ~900 Power/s, plus
               finds), so it is worth it only while you are away from the field anyway.
     PLANT   : the game's EQUIP BEST, from anywhere: the best finds (bag + hotbar) go into your beds.
     SELL    : SellMany on the bag finds of the ticked rarities, from anywhere, after an Equip Best. A sale
               pays 60s of the find's income. Golden and mutated finds are kept unless you untick that.
               A full bag (30) never blocks a pull: the server sells the new find, or the bag's worst to
               keep a better one, by itself. This only chooses what goes first.
     UPGRADE : the cheapest of: trainer tier and Expand (from anywhere), the next bed (Teleport("bed")) and
               the next fertilizer (Teleport("shop")). Prices are the server's own (profile.unlocks).
     MERCHANT: BuyMerchant(slot), from anywhere, for a cash row whose price is under its duration's income.
     REPLANT : the game's rebirth when the server says ready (Old Ruins depth + $300M on the first one).
               Resets cash, Power and training for x1.43 cash and +10% luck forever.
     CLAIMS  : ClaimAllQuests (quests and bounties in one call), playtime gifts as they ripen, the daily
               login (day, 28), the free find, and every code in the game's config once.

     Probed and dead: Grip above 1 (clamped), push clicks (Config.Push.enabled = false), Grab from 111 studs
     (TooFar; the server's grabRange is 12), a 200-stud single CFrame jump plot -> field (TooFar after, so
     far trips use Teleport("field")), TrainSet off the pad (NotOnPad), BuyFertilizer / Buy("bed") away from
     the shop (NotAtShop), Expand before 8 beds (NeedBeds). Not wired: RigBuy (it opens a 9-Robux prompt),
     FastPull / beds4 / autoTrain / cash2x passes, GiantSkip, DailySkip, the TestMenu dev remote, World 2
     (Descent is disabled in config). Equip best buddies: only clay_mole owned on the probe day, the rest
     are Robux or a 1-in-180 egg, so nothing to equip. Movement: Z.moves 2026-11-29 held 150-stud hops and
     3000 studs/s glides; the speed check in config only logs (Config.Speed.check.act = "log").

     RightControl opens / closes the panel (so does the Zegion logo).
     Stop: getgenv().rootAnimalsStop() ]]

-- config ---------------------------------------------------------------------
local HOP_STEP = 100 -- studs per jump; 150 held, a 200-stud jump did not
local HOP_SETTLE = 0.15 -- after each jump. Raise if Grab says TooFar right after a hop
local FIELD_FAR = 140 -- nearest root further than this: the game's Teleport("field") instead of hops
local TP_COOLDOWN = 3.1 -- Config.Teleport.cooldown is 3
local BESIDE = 4 -- studs from the root's pivot; Grab range is 12
local GRIP = 1 -- Config.Pull.gripMax: the deepest roll the server allows
local REQ_TIMEOUT = 15 -- a Request that has not answered by then is given up on
local TOOFAST_TRIES = 12 -- Grab retries on the server's TooFast wait
local RING_SLACK = 0.25 -- after the course's duration; sooner is TooSoon
local PULLS_PER_ROUND = 40 -- with Train on too: pulls per round...
local TRAIN_SECONDS = 60 -- ...and seconds on the pad per round
local TRAIN_RECHECK = 2 -- Training attribute off this long and it hops back on the pad
local PAD_RETRY = { 0.35, 0.6, 1, 2 } -- TrainSet right after landing says NotOnPad: retry on this ladder
local PLANT_EVERY = 10
local SELL_AT = 20 -- bag finds that trigger a sale (the bag holds 30)
local BUY_EVERY = 6 -- between pulls; a bed or fertilizer buy costs two teleports
local MERCHANT_EVERY = 20
local CLAIM_EVERY = 30
local FREE_EVERY = 92 -- the free find refreshes every FreeDelay (90s)
local CODE_GAP = 2 -- RedeemCode answers TooFast faster than this
local STUCK_AFTER = 40

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer

if getgenv and getgenv().rootAnimalsStop then
	getgenv().rootAnimalsStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[rootanimals]", ...)
end

local said = {}
local function first(name, ...)
	if not said[name] then
		said[name] = true
		log("first", name, ...)
	end
end

-- The strip is drained from a Heartbeat: a loop thread writing to the window throws
-- "lacking capability Plugin" after its first task.wait.
local pending, lastSaid = {}, nil
local function say(msg, slot)
	pending[slot or "now"] = msg
	if msg ~= lastSaid then
		lastSaid = msg
		log(msg)
	end
end

local mark, markAt = "idle", os.clock()
local function step(m)
	mark, markAt = m, os.clock()
end

-- game -----------------------------------------------------------------------
local okMods, Net, State, Config = pcall(function()
	local ui = player:WaitForChild("PlayerScripts", 15):WaitForChild("Client", 15):WaitForChild("UI", 15)
	return require(ReplicatedStorage.Shared.Net), require(ui.State), require(ReplicatedStorage.Shared.Config)
end)
if not okMods or type(Net) ~= "table" or type(Net.Request) ~= "function" then
	warn("[rootanimals] the game's modules did not load:", Net)
	return
end

local RARITIES = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic", "Relic", "Secret" }
local CODES = {}
for code in (Config.Codes and Config.Codes.list) or {} do
	table.insert(CODES, code)
end
table.sort(CODES)

-- Net.Request has no timeout: a handler that never answers would park the loop with the toggle lit.
local function req(name, ...)
	local args = table.pack(...)
	local done, okR, res = false, false, nil
	task.spawn(function()
		okR, res = pcall(Net.Request, name, table.unpack(args, 1, args.n))
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < REQ_TIMEOUT do
		task.wait()
	end
	if not done then
		first("timeout " .. name, REQ_TIMEOUT)
		return { ok = false, code = "Timeout" }
	end
	if not okR then
		warn("[rootanimals]", name, "threw:", res)
		return { ok = false, code = "Threw" }
	end
	return type(res) == "table" and res or { ok = false, code = tostring(res) }
end

local function send(name, ...)
	pcall(Net.Send, name, ...)
end

local function prof()
	local p = State.profile
	return type(p) == "table" and p or nil
end

local function attr(k, default)
	local v = player:GetAttribute(k)
	if v == nil then
		return default
	end
	return v
end

local SUFFIX = { "K", "M", "B", "T", "Qd", "Qn", "Sx", "Sp", "Oc", "No", "Dc" }
local function fmt(n)
	n = tonumber(n) or 0
	local i = 0
	while math.abs(n) >= 1000 and i < #SUFFIX do
		n, i = n / 1000, i + 1
	end
	return i == 0 and tostring(math.floor(n)) or ("%.2f%s"):format(n, SUFFIX[i])
end
assert(fmt(1622546) == "1.62M" and fmt(950) == "950", "fmt")

-- world ----------------------------------------------------------------------
local function root()
	local c = player.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if h and h.Health > 0 and r then
		return r
	end
	return nil
end

-- The game's own server-side move (base, field, trainer, bed, shop, merchant). Waits out its cooldown.
local lastTp = 0
local function tpServer(where)
	local wait = lastTp + TP_COOLDOWN - os.clock()
	if wait > 0 then
		task.wait(wait)
	end
	local r = req("Teleport", where)
	lastTp = os.clock()
	if not r.ok then
		first("teleport " .. where .. " refused", r.code)
	end
	task.wait(0.4)
	return r.ok
end

-- Jumps no longer than the measured ceiling, judged on arrival.
local function hopTo(pos)
	local hrp = root()
	if not hrp then
		return false
	end
	local from = hrp.Position
	local n = math.max(1, math.ceil((pos - from).Magnitude / HOP_STEP))
	for i = 1, n do
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.CFrame = CFrame.new(from:Lerp(pos, i / n))
		task.wait(HOP_SETTLE)
	end
	return (hrp.Position - pos).Magnitude < 6
end

local function freeRoot(hrp)
	local roots = workspace:FindFirstChild("Roots")
	local best, bd
	for _, r in (roots and roots:GetChildren() or {}) do
		local by = r:GetAttribute("ReservedBy")
		if (by == nil or by == 0 or by == player.UserId) and r:FindFirstChild("Base") and r:GetAttribute("SpotId") then
			local d = (r:GetPivot().Position - hrp.Position).Magnitude
			if not bd or d < bd then
				best, bd = r, d
			end
		end
	end
	return best, bd
end

local function plot()
	local plots = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Plots")
	return plots and plots:FindFirstChild("Plot" .. tostring(attr("PlotIndex", 0)))
end

-- stats ----------------------------------------------------------------------
local stats = { pulls = 0, rings = 0, ringCash = 0, sold = 0, soldCash = 0, bought = 0, claims = 0, replants = 0, lucky = 0, tooFar = 0 }
local best -- this session's best find: { text, cash }
local power0 = attr("Power", 0)

-- pull -----------------------------------------------------------------------
local pullOn, trainOn, luckyOn = false, false, false

local function answerRings(rings)
	local course = type(rings) == "table" and rings.course
	if type(course) ~= "table" or not rings.token then
		return
	end
	local hits = {}
	for i = 1, #course do
		hits[i] = i
	end
	task.delay((tonumber(rings.duration) or 7) + RING_SLACK, function()
		local r = req("RingsDone", rings.token, hits, 0)
		if r.ok then
			stats.rings += 1
			local paid = type(r.paid) == "table" and tonumber(r.paid.cash) or 0
			stats.ringCash += paid
			say(("rings perfect: +%s, %s rings"):format(fmt(paid), tostring(r.total)))
		else
			first("rings refused", r.code)
		end
	end)
end

local function armLucky()
	if luckyOn and attr("SuperLucky", 0) > 0 and attr("SuperLuckyReady", false) == true and not attr("SuperLuckyArmed", false) then
		local r = req("UseSuperLucky")
		if r.ok then
			stats.lucky += 1
			say("super lucky armed (x25 luck)")
		else
			first("super lucky refused", r.code)
		end
	end
end

local bagFull = false
local function pullOnce()
	local hrp = root()
	if not hrp then
		step("pull / no character")
		task.wait(1)
		return
	end
	step("pull / pick")
	local target, d = freeRoot(hrp)
	if not target or d > FIELD_FAR then
		step("pull / teleport field")
		tpServer("field")
		hrp = root()
		target = hrp and freeRoot(hrp)
		if not target then
			say("no free root in the field")
			task.wait(1)
			return
		end
	end
	local spot = target:GetAttribute("SpotId")
	local p = target:GetPivot().Position
	step("pull / hop " .. target.Name)
	hopTo(p + Vector3.new(BESIDE, 3, 0))
	armLucky()
	step("pull / grab " .. target.Name)
	local g = req("Grab", spot)
	local tries = 0
	while not g.ok and tries < TOOFAST_TRIES and (g.code == "TooFast" or g.code == "TooFar") do
		tries += 1
		if g.code == "TooFar" then
			stats.tooFar += 1
			first("grab TooFar after hop", target.Name, root() and root().Position)
			hopTo(p + Vector3.new(BESIDE, 3, 0))
		else
			task.wait(math.clamp(tonumber(g.wait) or 0.5, 0.05, 15))
		end
		if not target.Parent then
			return -- someone else pulled it
		end
		g = req("Grab", spot)
	end
	if not g.ok then
		first("grab refused", g.code)
		say(("grab refused: %s"):format(tostring(g.code)))
		task.wait(0.5)
		return
	end
	step("pull / grip")
	local gr = req("Grip", GRIP, nil)
	if gr.ok and type(gr.item) == "table" then
		stats.pulls += 1
		local it = gr.item
		local text = ("%s%s %s %s"):format(it.golden and "Golden " or "", tostring(it.size or ""), tostring(it.rarity), tostring(it.name or it.id))
		local cash = tonumber(it.cash) or 0
		if not best or cash > best.cash then
			best = { text = text, cash = cash }
		end
		say(("%s, %s m (%s), %s/s"):format(text, fmt(gr.depth), tostring(gr.layerName), fmt(cash)))
		answerRings(gr.rings)
		bagFull = false
	else
		first("grip reply", gr.code)
		say(("grip refused: %s"):format(tostring(gr.code)))
		if tostring(gr.code):find("Full") then
			bagFull = true
		end
	end
	step("pull / done")
	send("PullDone", tonumber(gr.floor) or 0)
end

-- train ----------------------------------------------------------------------
local function padCF()
	local pl = plot()
	local pad = pl and pl:FindFirstChild("TrainerPad", true)
	return pad and pad:IsA("BasePart") and pad.CFrame * CFrame.new(0, pad.Size.Y / 2 + 3, 0) or nil
end

local function toPad()
	local cf = padCF()
	if not cf then
		tpServer("base")
		cf = padCF()
	end
	local hrp = root()
	if not (cf and hrp) then
		return false
	end
	if (hrp.Position - cf.Position).Magnitude > FIELD_FAR then
		tpServer("trainer")
	end
	hopTo(cf.Position)
	local r
	for _, gap in PAD_RETRY do -- the server has to see you on the pad first (the probe waited 0.6s)
		task.wait(gap)
		r = req("TrainSet", true)
		if r.ok or r.code ~= "NotOnPad" then
			break
		end
		hopTo(cf.Position)
	end
	if not r.ok then
		first("TrainSet refused", r.code, root() and root().Position, cf.Position)
	end
	return r.ok
end

local function trainRound()
	local start, offSince = os.clock(), nil
	step("train / to pad")
	toPad()
	while trainOn and not (pullOn and os.clock() - start >= TRAIN_SECONDS) do
		local onPad = player.Character and player.Character:GetAttribute("Training") == true
		if onPad then
			offSince = nil
			local bubble = attr("TrainBubble", 0)
			if bubble > 0 then
				step("train / bubble")
				local b = req("TrainBoost", bubble)
				if not b.ok then
					first("TrainBoost refused", b.code)
				end
			end
			say(("training: Power %s (+%s)"):format(fmt(attr("Power", 0)), fmt(attr("Power", 0) - power0)), "phase")
		else
			offSince = offSince or os.clock()
			if os.clock() - offSince > TRAIN_RECHECK then
				step("train / re-pad")
				toPad()
				offSince = nil
			end
		end
		step("train / wait")
		task.wait(0.5)
	end
	send("TrainSet", false)
end

-- spend ----------------------------------------------------------------------
local upgradeOn, replantOn, sellOn, plantOn, merchantOn, claimOn = false, false, false, false, false, false
local reserve = 0
local sellSet = { Common = true, Uncommon = true, Rare = true }
local keepSpecial = true

-- The cheapest upgrade the cash covers: { kind, price, where } (where = a Teleport name, or nil for anywhere).
local function nextUpgrade(p, cash)
	local u, prices = p.unlocks or {}, p.prices or {}
	local rows = {}
	if u.trainer and u.trainer.price then
		table.insert(rows, { kind = "trainer", price = u.trainer.price })
	end
	if u.bed and u.bed.price then
		table.insert(rows, { kind = "bed", price = u.bed.price, where = "bed" })
	end
	if u.fertilizer and u.fertilizer.price and u.fertilizer.id then
		table.insert(rows, { kind = "fertilizer", price = u.fertilizer.price, where = "shop", id = u.fertilizer.id })
	end
	local st = p.plotStage
	if type(st) == "table" and st.price and st.beds and st.cap and st.beds >= st.cap and (st.stage or 0) < (#(Config.Expand and Config.Expand.stages or {})) then
		table.insert(rows, { kind = "expand", price = st.price })
	elseif prices.expand and not st then
		table.insert(rows, { kind = "expand", price = prices.expand })
	end
	table.sort(rows, function(a, b)
		return a.price < b.price
	end)
	for _, row in rows do
		if row.price <= cash then
			return row
		end
	end
	return nil
end
do
	local pick = nextUpgrade({ unlocks = { trainer = { price = 5 }, bed = { price = 3 } }, plotStage = { beds = 6, cap = 8, price = 1, stage = 0 } }, 4)
	assert(pick and pick.kind == "bed", "nextUpgrade: cheapest affordable, Expand only at the bed cap")
end

local function buyOnce()
	local p = prof()
	if not p then
		return false
	end
	local row = nextUpgrade(p, (tonumber(p.cash) or attr("Cash", 0)) - reserve)
	if not row then
		return false
	end
	step("buy / " .. row.kind)
	if row.where then
		tpServer(row.where)
	end
	local r
	if row.kind == "expand" then
		r = req("Expand")
	elseif row.kind == "fertilizer" then
		r = req("BuyFertilizer", row.id)
	else
		r = req("Buy", row.kind)
	end
	if r.ok then
		stats.bought += 1
		say(("bought %s for %s"):format(row.kind, fmt(row.price)))
		if row.kind == "bed" or row.kind == "expand" then
			req("EquipBest")
		end
		return true
	end
	first("buy refused " .. row.kind, r.code)
	say(("%s refused: %s"):format(row.kind, tostring(r.code)))
	return false
end

local nextBuy = 0
local function replantIfReady()
	local p = prof()
	local nx = p and p.replant and p.replant.next
	if not (type(nx) == "table" and nx.ready == true) then
		return
	end
	step("replant")
	local r = req("Replant")
	if r.ok then
		stats.replants += 1
		task.delay(1.5, function() -- the reset Power lands after the reply
			power0 = attr("Power", 0)
		end)
		nextBuy = os.clock() + 4 -- the profile's prices are the pre-replant ones until the next push
		say(("REPLANTED (#%s): cash x%s, luck x%s"):format(tostring(nx.n), tostring(nx.cashMult), tostring(nx.luck)))
	else
		first("replant refused", r.code)
		say(("replant refused: %s"):format(tostring(r.code)))
	end
end

-- body -----------------------------------------------------------------------
-- One thread owns the character: pulling, training and the buys that teleport take turns on it.
local bodyRunning = false
local function bodyLoop()
	bodyRunning = true
	while pullOn or trainOn do
		if pullOn then
			local n = 0
			while pullOn and not (trainOn and n >= PULLS_PER_ROUND) do
				pending.phase = ("pulling %d/%s"):format(n + 1, trainOn and tostring(PULLS_PER_ROUND) or "-")
				if replantOn then
					replantIfReady()
				end
				if upgradeOn and os.clock() >= nextBuy then
					nextBuy = os.clock() + BUY_EVERY
					buyOnce()
				end
				pullOnce()
				n += 1
			end
		end
		if trainOn then
			trainRound()
		end
	end
	step("idle")
	pending.phase = "idle"
	bodyRunning = false
end

local function kickBody()
	if not bodyRunning and (pullOn or trainOn) then
		task.spawn(function()
			local okB, err = pcall(bodyLoop)
			if not okB then
				bodyRunning = false
				warn("[rootanimals] body loop died:", err)
			end
		end)
	end
end

-- side loops (no body) -------------------------------------------------------
local running = true

local function plantPass()
	local p = prof()
	if p and (#(p.bag or {}) > 0 or #(p.carried or {}) > 0) then
		local r = req("EquipBest")
		if r.ok and (tonumber(r.planted) or 0) > 0 then
			first("planted", r.planted)
		end
	end
end

local function sellPass()
	local p = prof()
	if not p then
		return
	end
	local bag = p.bag or {}
	if #bag < SELL_AT and not bagFull then
		return
	end
	req("EquipBest") -- anything better than the beds goes in before the sale
	task.wait(0.4)
	p = prof() or p
	local uids, cash = {}, 0
	for _, it in (p.bag or {}) do
		if type(it) == "table" and it.uid and sellSet[it.rarity] and not it.locked and not (keepSpecial and (it.golden or it.mutation)) then
			table.insert(uids, it.uid)
			cash += tonumber(it.cash) or 0
		end
	end
	if #uids == 0 then
		first("bag full of kept finds", #(p.bag or {}))
		return
	end
	local r = req("SellMany", uids)
	if not r.ok and r.code == "Confirm" then
		r = req("SellMany", uids, true) -- the server's are-you-sure for an above-average Epic+; it was ticked
	end
	if r.ok then
		stats.sold += tonumber(r.sold) or #uids
		stats.soldCash += tonumber(r.cash) or 0
		say(("sold %d finds for %s"):format(tonumber(r.sold) or #uids, fmt(r.cash)))
		bagFull = false
	else
		first("sell refused", r.code)
	end
end

local function merchantPass()
	local p = prof()
	local m = p and p.merchant
	if type(m) ~= "table" or type(m.rows) ~= "table" then
		return
	end
	local cash = (tonumber(p.cash) or 0) - reserve
	local cps = tonumber(p.cashPerSec) or 0
	for _, row in m.rows do
		-- worth it when it costs less than the income of its own duration; rbx rows are paid, never touched
		local price = tonumber(row.price) or math.huge
		if not row.rbx and not row.robux and not row.soldOut and (row.stock or 0) > 0 and row.slot and price <= cash and price <= cps * (tonumber(row.minutes) or 0) * 60 then
			local r = req("BuyMerchant", row.slot)
			if r.ok then
				stats.bought += 1
				cash -= price
				say(("merchant: %s for %s"):format(tostring(row.label), fmt(price)))
			else
				first("merchant refused " .. tostring(row.key), r.code)
			end
		end
	end
end

local codesDone = false
local nextFree = 0
local function claimPass()
	local p = prof()
	if not p then
		return
	end
	local function took(what)
		stats.claims += 1
		say("claimed " .. what)
	end
	local q = req("ClaimAllQuests")
	if q.ok and ((q.quests or 0) + (q.bounties or 0)) > 0 then
		took(("%d quests + %d bounties (%s)"):format(q.quests or 0, q.bounties or 0, fmt(q.cash)))
	end
	for _, g in (p.gifts and p.gifts.list or {}) do
		if type(g) == "table" and g.ready and not g.claimed then
			local r = req("ClaimGift", g.id)
			if r.ok then
				took("gift " .. tostring(g.label))
			else
				first("gift refused", g.id, r.code)
			end
		end
	end
	local d = p.daily
	if type(d) == "table" and d.claimed == false and (tonumber(d.nextAt) or 0) <= workspace:GetServerTimeNow() then
		local r = req("ClaimDaily", d.day, 28)
		if r.ok then
			took("daily day " .. tostring(d.day))
		else
			first("daily refused", r.code)
		end
	end
	if os.clock() >= nextFree then
		local r = req("ClaimFree")
		nextFree = os.clock() + FREE_EVERY
		if r.ok and type(r.item) == "table" then
			took(("free find %s %s"):format(tostring(r.item.rarity), tostring(r.item.name)))
		end
	end
	if not codesDone then
		codesDone = true
		for _, code in CODES do
			local r = req("RedeemCode", code)
			if r.ok then
				took("code " .. code)
			end
			task.wait(CODE_GAP)
		end
	end
end

local function every(gap, isOn, fn, name)
	task.spawn(function()
		while running do
			if isOn() then
				local okP, err = pcall(fn)
				if not okP then
					warn("[rootanimals]", name, "failed:", err)
				end
			end
			task.wait(gap)
		end
	end)
end
every(PLANT_EVERY, function()
	return plantOn
end, plantPass, "plant")
every(5, function()
	return sellOn
end, sellPass, "sell")
every(MERCHANT_EVERY, function()
	return merchantOn
end, merchantPass, "merchant")
every(CLAIM_EVERY, function()
	return claimOn
end, claimPass, "claims")

task.spawn(function() -- watchdog: a thread parked in a yield can't report itself
	local warned = nil
	while running do
		task.wait(5)
		if bodyRunning and os.clock() - markAt > STUCK_AFTER and warned ~= markAt then
			warned = markAt
			warn(("[rootanimals] stuck %ds at: %s"):format(math.floor(os.clock() - markAt), mark))
		end
	end
end)

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Root for Animals", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "sprout")
local Farm = Tab:AddLeftGroupbox("Farm", "shovel")
local Bag = Tab:AddLeftGroupbox("Plant + Sell", "package")
local Spend = Tab:AddRightGroupbox("Spend", "coins")
local Extra = Tab:AddRightGroupbox("Claims", "gift")

Farm:AddToggle("Pull", {
	Text = "Auto Pull (perfect grip)",
	Tooltip = "Hops beside the nearest root and pulls at max grip, paced by the server (about 3-5s a pull). Ring courses get a perfect report",
	Default = false,
	Callback = function(state)
		pullOn = state
		kickBody()
		if not state then
			say("pulling off")
		end
	end,
})
Farm:AddToggle("Lucky", {
	Text = "Use Super Lucky pulls",
	Tooltip = "x25 luck on the next pull, while you have some and the game shows the Super Lucky button",
	Default = false,
	Callback = function(state)
		luckyOn = state
	end,
})
Farm:AddToggle("Train", {
	Text = "Auto Train",
	Tooltip = "Stands on your plot's trainer pad and pops the x2 bubble. With Pull on too they take turns",
	Default = false,
	Callback = function(state)
		trainOn = state
		kickBody()
		if not state then
			say("training off")
		end
	end,
})
Farm:AddInput("PullsPerRound", {
	Text = "Pulls per round (with Train)",
	Default = tostring(PULLS_PER_ROUND),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		PULLS_PER_ROUND = math.max(1, math.floor(tonumber(text) or PULLS_PER_ROUND))
	end,
})
Farm:AddInput("TrainSeconds", {
	Text = "Training seconds per round",
	Default = tostring(TRAIN_SECONDS),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		TRAIN_SECONDS = math.max(5, tonumber(text) or TRAIN_SECONDS)
	end,
})

Bag:AddToggle("Plant", {
	Text = "Auto Plant (Equip Best)",
	Tooltip = "The game's EQUIP BEST every 10s, from anywhere: your best finds go into your beds",
	Default = false,
	Callback = function(state)
		plantOn = state
	end,
})
Bag:AddToggle("Sell", {
	Text = "Auto Sell bag",
	Tooltip = "At the bag size below: Equip Best, then sells the bag finds of the ticked rarities (60s of their income each)",
	Default = false,
	Callback = function(state)
		sellOn = state
	end,
})
local defaults = {}
for r in sellSet do
	table.insert(defaults, r)
end
Bag:AddDropdown("SellRarities", {
	Text = "Rarities to sell",
	Values = RARITIES,
	Default = defaults,
	Multi = true,
	Callback = function(picked)
		table.clear(sellSet)
		for k, v in picked do
			if v == true then
				sellSet[k] = true
			elseif type(v) == "string" then
				sellSet[v] = true
			end
		end
	end,
})
Bag:AddToggle("KeepSpecial", {
	Text = "Keep golden + mutated",
	Default = true,
	Callback = function(state)
		keepSpecial = state
	end,
})
Bag:AddInput("SellAt", {
	Text = "Sell when the bag holds",
	Default = tostring(SELL_AT),
	Numeric = true,
	Finished = true,
	Callback = function(text)
		SELL_AT = math.clamp(math.floor(tonumber(text) or SELL_AT), 1, 30)
	end,
})

Spend:AddToggle("Upgrade", {
	Text = "Auto Upgrades",
	Tooltip = "Cheapest first: trainer, bed, fertilizer, plot Expand. Beds and fertilizer teleport to the shop and back",
	Default = false,
	Callback = function(state)
		upgradeOn = state
	end,
})
Spend:AddToggle("Merchant", {
	Text = "Auto Merchant boosts",
	Tooltip = "Buys a merchant cash row (Luck x2, Cash x2 ...) when its price is under the income of its own duration",
	Default = false,
	Callback = function(state)
		merchantOn = state
	end,
})
Spend:AddToggle("Replant", {
	Text = "Auto Replant (rebirth)",
	Tooltip = "Replants the moment the game says ready. Resets cash, Power and training for x1.43 cash and +10% luck, forever",
	Risky = true,
	Default = false,
	Callback = function(state)
		replantOn = state
	end,
})
Spend:AddInput("Reserve", {
	Text = "Cash reserve (never spent)",
	Default = "0",
	Numeric = true,
	Finished = true,
	Callback = function(text)
		reserve = math.max(0, tonumber(text) or 0)
	end,
})

Extra:AddToggle("Claims", {
	Text = "Auto Claim all",
	Tooltip = "Quests + bounties, playtime gifts, daily login, the free find every 90s, and every code once",
	Default = false,
	Callback = function(state)
		claimOn = state
	end,
})

local conns = {}
local note, phase = "idle", "idle"
local nextStrip = 0
table.insert(conns, RunService.Heartbeat:Connect(function()
	if pending.now then
		note, pending.now = pending.now, nil
	end
	if pending.phase then
		phase, pending.phase = pending.phase, nil
	end
	local now = os.clock()
	if now < nextStrip then
		return
	end
	nextStrip = now + 0.5
	local p = prof()
	local st = p and p.stats or {}
	pcall(Window.SetStatus, Window, {
		{ "Cash", fmt(attr("Cash", 0)) },
		{ "Cash/s", fmt(p and p.cashPerSec or 0) },
		{ "Power", ("%s (+%s)"):format(fmt(attr("Power", 0)), fmt(attr("Power", 0) - power0)) },
		{ "Depth", ("%s m (best %s)"):format(fmt(st.lastDepthM or attr("LastDepth", 0)), fmt(st.deepestM or attr("BestDepth", 0))) },
		{ "Pulls", stats.pulls },
		{ "Best", best and ("%s %s/s"):format(best.text, fmt(best.cash)) or "-" },
		{ "Rings", ("%d (+%s)"):format(stats.rings, fmt(stats.ringCash)) },
		{ "Sold", ("%d (+%s)"):format(stats.sold, fmt(stats.soldCash)) },
		{ "Bought", stats.bought },
		{ "Claims", stats.claims },
		{ "Phase", phase },
		{ "Now", note },
	})
end))

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("RootForAnimals", {})

-- The game's own Idled handler rejoins after Economy.afkRejoinSeconds (1110s), which ends a long farm: mute
-- it while loaded, and answer Idled ourselves.
local muted = {}
if getconnections then
	for _, c in getconnections(player.Idled) do
		pcall(function()
			c:Disable()
			table.insert(muted, c)
		end)
	end
else
	first("no getconnections: the game's AFK rejoin stays armed")
end
local VirtualUser = game:GetService("VirtualUser")
table.insert(conns, player.Idled:Connect(function()
	pcall(function()
		VirtualUser:CaptureController()
		VirtualUser:ClickButton2(Vector2.new())
	end)
end))

-- close ----------------------------------------------------------------------
local function stopAll()
	running = false
	if trainOn then
		send("TrainSet", false)
	end
	pullOn, trainOn, luckyOn = false, false, false
	upgradeOn, replantOn, sellOn, plantOn, merchantOn, claimOn = false, false, false, false, false, false
	for _, c in muted do
		pcall(function()
			c:Enable()
		end)
	end
	table.clear(muted)
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
end

Library:OnUnload(function()
	stopAll()
	getgenv().rootAnimalsStop = nil
end)

getgenv().rootAnimalsStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().rootAnimalsStop = nil
end
