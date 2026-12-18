--[[ RoChess -- shows the best moves as arrows and a ranked list (130878180532794)

     SHOW    : ranks the top moves for the position on the board. The game's own client engine answers
               first (Chess.Bot, depth ~6 in a second) while the server engine the Analysis board uses
               (Chess.VortexAnalyse, depth 17-19, ~3s a call) works out the real order and scores.
               Scores are for the side to move: +1.00 = a pawn up.
     ARROWS  : green = best, blue = second, amber = third, grey = the rest.
     HINT    : only marks the square of the piece to move. "Reveal move" shows the rest for this turn.
     BLUNDER : after each of your moves in a bot game, the score before and after it and the better move.
               Judged on win chance lost, so a slip in a won game isn't called a blunder.
               Stepping through a finished game grades the move that was played from the position shown.
     THREAT  : red arrow = what the other side would play if you passed, only when that costs you a pawn or more.
     LINE    : the next few expected moves (client engine, so less sure than the list).
     AUTO    : plays the best move in bot games only. Bot games don't count for tasks (the game's Tasks page says so).

     Works in : any board with a position. If you have a color, only when it's your move (live or
               while stepping). Analysis with no seat still lists both sides. Variants still get a
               list; the engines only know standard chess, so that list is noise.
               Every online move carries a count of the turns on which an engine search or an arrow was
               seen (App.tripCode), and staff have a "Cheat review" page.

     Needs no remote but VortexAnalyse. Nothing spends; only AUTO plays a move, through App.onBoardMove.

     RightControl opens / closes the panel (so does the Zegion logo). Stop: getgenv().rochessStop() ]]

-- config ---------------------------------------------------------------------
local LOCAL_TIME = 1 -- seconds of client search before the server is asked. Raise if the first list is often wrong
local LOCAL_DEPTH = 12 -- cap for that search, reached only in bare endgames
local SERVER_BEST = 1 -- seconds of server search for the best move
local SERVER_ALT = 0.2 -- and for each other listed move (still depth ~17)
local SERVER_TIMEOUT = 8 -- a server answer later than this is given up on, the client list stays
local POLL = 0.15 -- how often the board is checked for a new position
local SHOW_MAX = 5
local SHOW_DEFAULT = 3
local COLORS = { Color3.fromRGB(70, 200, 90), Color3.fromRGB(70, 140, 240), Color3.fromRGB(240, 170, 50) }
local COLOR_REST = Color3.fromRGB(150, 150, 150)
local COLOR_THREAT = Color3.fromRGB(230, 60, 60)
local THREAT_TIME = 0.4 -- seconds of client search for the threat
local THREAT_MIN = 100 -- centipawns passing must cost you before it counts as a threat. Lower = more red arrows
local LINE_PLIES = 4 -- moves in the expected line
local LINE_TIME = 0.25 -- client search per move of it
local AUTO_WAIT = 0.5 -- pause before auto-play moves, so the arrow can be seen
local INACCURACY, MISTAKE, BLUNDER = 5, 10, 15 -- points of win chance (0-100) lost by a move
local PREFETCH = 0.3 -- seconds on a position before the server is asked. Raise if stepping fast through a game lags
local RETRY_WAIT = 0.5 -- pause before asking a busy server again
local MATE = 30000 -- Bot.MATE: a mate scores this minus the plies to it

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

if getgenv and getgenv().rochessStop then
	getgenv().rochessStop() -- re-running must not stack a second panel or loop
end

local function log(...)
	print("[rochess]", ...)
end

local Chess = ReplicatedStorage:WaitForChild("Chess")
local App = require(ReplicatedStorage:WaitForChild("ChessClient"):WaitForChild("App"))
local Bot = require(Chess:WaitForChild("Bot"))
local Engine = require(Chess:WaitForChild("Engine"))

-- scores ---------------------------------------------------------------------
-- every score here is centipawns for the side to move at the root
local function scoreText(v)
	if math.abs(v) >= MATE - 500 then
		return (v > 0 and "mate in " or "mated in ") .. math.ceil((MATE - math.abs(v)) / 2)
	end
	return math.abs(v) < 0.5 and "0.00" or ("%+.2f"):format(v / 100) -- or an even position reads "-0.00"
end
assert(scoreText(35) == "+0.35" and scoreText(MATE - 3) == "mate in 2" and scoreText(4 - MATE) == "mated in 2")

-- 0-100. Moves are graded on this, not on pawns: +12 to +9 is still a won game, +1 to -2 is not
local function winChance(v)
	return 100 / (1 + math.exp(-0.00368208 * v)) -- lichess's curve
end
assert(winChance(0) == 50 and winChance(1200) - winChance(900) < INACCURACY)
assert(winChance(100) - winChance(-200) >= BLUNDER and winChance(MATE) > 99.9)

-- an engine reply (White's point of view) as a score for `side`. `after` = the reply is for the position
-- one move later, so a mate we deliver is one move further away than it says.
local function scoreFor(reply, side, after)
	local mate = tonumber(reply.mate)
	if mate and mate ~= 0 then
		local mine = mate * side > 0
		local plies = math.abs(mate) * 2 - (mine and 1 or 0) + (after and mine and 2 or 0)
		return (mine and 1 or -1) * (MATE - plies)
	end
	return (tonumber(reply.score) or 0) * side
end
assert(scoreText(scoreFor({ mate = 2 }, 1)) == "mate in 2" and scoreText(scoreFor({ mate = 2 }, 1, true)) == "mate in 3")
assert(scoreText(scoreFor({ mate = 2 }, -1)) == "mated in 2" and scoreFor({ score = 40 }, -1) == -40)

-- best first; equal scores keep the order they had (table.sort is not stable)
local function sortRows(rows)
	for i, row in ipairs(rows) do
		row.i = i
	end
	table.sort(rows, function(a, b)
		if a.v ~= b.v then
			return a.v > b.v
		end
		return a.i < b.i
	end)
end

-- position -------------------------------------------------------------------
-- no board, or their clock / a position they played from
local function blocked(s)
	if not s or s.kind == "idle" then
		return "open a game or the Analysis board"
	elseif s.myColor then
		local ply = s.viewPly or #s.ucis
		local who = s.movers and s.movers[ply + 1]
		if who then
			if who ~= s.myColor then
				return "their turn"
			end
		elseif not s.over then
			local ok, mine = pcall(function()
				return s:isMyTurn()
			end)
			if ok and not mine then
				return "their turn"
			end
		end
	end
	return nil
end

-- startFen, moves for the position on screen (which can be an earlier one than the last move)
local function position(s)
	local ply = s.viewPly or #s.ucis
	if ply >= #s.ucis then
		return s:searchArgs()
	elseif s.summonPly then
		return nil -- an admin-summoned piece: earlier positions can't be rebuilt from the moves
	end
	return s.startFen, table.move(s.ucis, 1, ply, 1, {})
end

-- engines --------------------------------------------------------------------
-- Top `want` moves by iterative deepening. Bot.analyse only returns one move, so this runs the same search
-- object over the root moves itself; moves that can't reach the top `want` fail low and cost little.
local function searchLocal(fen, moves, want, seconds, cancelled, publish)
	local e = Bot.buildEngine(fen, moves)
	if e:status() ~= "ongoing" then
		return nil
	end
	local search = Bot.Search.new(e)
	search.cancelled = cancelled
	search.cpuTime = true -- the budget counts search time, not the frames it yields to the game
	search.sliceStart = os.clock()
	search.deadline = search.sliceStart + seconds
	local rows = {}
	for _, m in ipairs(e:legalMoves()) do
		rows[#rows + 1] = { move = m, uci = e:moveToUci(m), san = e:moveToSan(m), v = 0, depth = 0 }
	end
	for depth = 1, LOCAL_DEPTH do
		local top, found = {}, {}
		for i, row in ipairs(rows) do
			local alpha = #top >= want and top[want] or -32000
			e:makeMove(row.move)
			local v = -search:negamax(depth - 1, -32000, -alpha, 1, true)
			e:undoMove()
			if search.stop then
				return rows, e.side
			end
			found[i] = v
			top[#top + 1] = v
			table.sort(top, function(a, b)
				return a > b
			end)
		end
		for i, row in ipairs(rows) do
			row.v, row.depth = found[i], depth
		end
		sortRows(rows)
		if publish then
			publish(rows)
		end
	end
	return rows, e.side
end

-- what the other side would play if we passed, when that costs us THREAT_MIN or more
local function findThreat(fen, moves, bestV, cancelled)
	local e = Bot.buildEngine(fen, moves)
	if e:inCheck() then
		return nil -- passing in check isn't a position
	end
	local parts = e:getFen():split(" ")
	parts[2] = parts[2] == "w" and "b" or "w"
	parts[4] = "-" -- an en passant square belongs to the side that really moves
	local rows = searchLocal(table.concat(parts, " "), {}, 1, THREAT_TIME, cancelled)
	if rows and bestV + rows[1].v >= THREAT_MIN then
		return rows[1]
	end
	return nil
end

-- `first` and the replies after it, as "Nf3 Nc6 Bb5 a6"
local function findLine(fen, moves, first, cancelled)
	local after, sans = table.clone(moves), { first.san }
	after[#after + 1] = first.uci
	for _ = 2, LINE_PLIES do
		local rows = searchLocal(fen, after, 1, LINE_TIME, cancelled)
		if not rows or cancelled() then
			break
		end
		sans[#sans + 1] = rows[1].san
		after[#after + 1] = rows[1].uci
	end
	return table.concat(sans, " ")
end

-- The server answers one question at a time per player and returns nil at once to any other (probed: 3 in
-- parallel, 1 answered), so every call queues here, the ones left over from an old position included.
-- Answers are kept for the session: stepping back, changing an option and grading a move then cost nothing.
local asking = false
local replies = {}
local function askServer(fen, moves, seconds, cancelled)
	local remote = Chess:FindFirstChild("VortexAnalyse")
	if not remote then
		return nil
	end
	local key = table.concat({ tostring(fen), table.concat(moves, " "), seconds }, "|")
	while asking and not replies[key] do
		task.wait(0.05)
	end
	if cancelled() then
		return nil
	elseif replies[key] then
		return replies[key]
	end
	asking = true -- nothing yields between the check above and this
	local done, reply = false, nil
	task.spawn(function()
		local ok, res = pcall(remote.InvokeServer, remote, { startFen = fen, moves = moves, seconds = seconds })
		reply, done = ok and type(res) == "table" and res or nil, true
		if reply and (reply.best or reply.terminal) then
			replies[key] = reply -- here, so an answer past the timeout still counts
		end
	end)
	local untilT = os.clock() + SERVER_TIMEOUT
	while not done and os.clock() < untilT do
		task.wait(0.05)
	end
	asking = false
	return reply
end

-- worker ---------------------------------------------------------------------
local on, arrows, want = true, true, SHOW_DEFAULT
local hintOnly, gradeOn, threatOn, lineOn, auto = false, true, true, true, false
local revealed = false -- "Reveal move" was pressed for this position
local threat, line, gradeText = nil, nil, nil
local rev = 0 -- an option that changes the search bumps it, so the position is looked at again
local running = true
local job = 0 -- a new position bumps it, which cancels the search in flight
local shown, note, dirty = {}, "starting", true -- what the panel and the board should show

local function publish(rows, text)
	shown = {}
	for i = 1, math.min(want, #rows) do
		shown[i] = table.clone(rows[i])
	end
	note, dirty = text, true
end

local function rootKey(fen, moves)
	return tostring(fen) .. "|" .. table.concat(moves, " ")
end

-- what move number `ply` of session `s` cost the side that played it
local function grade(s, ply, cancelled)
	local uci, san, fen = s.ucis[ply], s.sans[ply], s.startFen
	local before = table.move(s.ucis, 1, ply - 1, 1, {})
	local after = table.move(s.ucis, 1, ply, 1, {})
	local e = Bot.buildEngine(fen, before)
	local side = e.side
	local root = askServer(fen, before, SERVER_BEST, cancelled)
	if cancelled() or not (root and root.best) then
		return
	end
	local rootV = scoreFor(root, side)
	local v = rootV
	if uci ~= root.best then
		local reply = askServer(fen, after, SERVER_ALT, cancelled)
		if cancelled() or not reply then
			return
		elseif reply.terminal then
			v = reply.terminal == "checkmate" and MATE - 1 or 0
		else
			v = scoreFor(reply, side, true)
		end
	end
	local cost = winChance(rootV) - winChance(v)
	local word = cost >= BLUNDER and "BLUNDER"
		or cost >= MISTAKE and "mistake"
		or cost >= INACCURACY and "inaccuracy"
		or "fine"
	local text = ("%s: %s, %s -> %s"):format(san, word, scoreText(rootV), scoreText(v))
	if cost >= INACCURACY then
		local m = e:moveFromUci(root.best)
		text ..= ". Best was " .. (m and e:moveToSan(m) or root.best)
	end
	gradeText, dirty = text, true
	log("grade", text)
end

local function spawnGrade(s, ply)
	task.spawn(function()
		local ok, err = pcall(grade, s, ply, function()
			return not running or not gradeOn or App.session ~= s
		end)
		if not ok then
			warn("[rochess] grade threw: " .. tostring(err))
		end
	end)
end

local PROMO = { q = 5, r = 4, b = 3, n = 2 }
local function playBest(s, row, cancelled)
	task.wait(AUTO_WAIT)
	if cancelled() or not auto or s.kind ~= "bot" or s.over or s.viewPly ~= #s.ucis then
		return
	end
	App.onBoardMove(
		Engine.algToIndex64(row.uci:sub(1, 2)),
		Engine.algToIndex64(row.uci:sub(3, 4)),
		PROMO[row.uci:sub(5, 5)] or 0,
		false
	)
end

local function analyse(fen, moves, count, cancelled, onBest)
	-- the server thinks while the client search runs; the askServer below picks its answer up
	task.delay(PREFETCH, askServer, fen, moves, SERVER_BEST, cancelled)
	local rows, side = searchLocal(fen, moves, count, LOCAL_TIME, cancelled, function(rows)
		publish(rows, "quick look, depth " .. rows[1].depth)
	end)
	if cancelled() then
		return
	elseif not rows then
		publish({}, "game over")
		return
	end
	if threatOn then
		local found = findThreat(fen, moves, rows[1].v, cancelled)
		if cancelled() then
			return
		end
		threat, dirty = found, true
	end
	local best = askServer(fen, moves, SERVER_BEST, cancelled)
	if not best and not cancelled() then
		task.wait(RETRY_WAIT)
		best = askServer(fen, moves, SERVER_BEST, cancelled) -- nil = the game's own Analysis board was asking
	end
	if cancelled() then
		return
	elseif not (best and best.best) then
		publish(rows, "server engine silent, depth " .. rows[1].depth)
		return rows[1]
	end
	-- the server's pick leads, then the client's others, each re-scored by the server
	local list = {}
	for _, row in ipairs(rows) do
		if row.uci == best.best then
			row.v, row.depth = scoreFor(best, side), tonumber(best.depth) or 0
			table.insert(list, 1, row)
		elseif #list < count then
			list[#list + 1] = row
		end
	end
	while #list > count do
		table.remove(list)
	end
	onBest(list[1]) -- before the others are scored, or it would wait ~3s for each of them
	publish(list, "checking the others")
	for _, row in ipairs(table.clone(list)) do
		if row.uci ~= best.best and math.abs(row.v) < MATE - 500 then
			local after = table.clone(moves)
			after[#after + 1] = row.uci
			local reply = askServer(fen, after, SERVER_ALT, cancelled)
			if cancelled() then
				return
			elseif reply and not reply.terminal and reply.best then
				row.v, row.depth = scoreFor(reply, side, true), tonumber(reply.depth) or 0
			end
		end
	end
	sortRows(list)
	publish(list, "done")
	log(("%s  %s  depth %d"):format(list[1].san, scoreText(list[1].v), list[1].depth))
	return list[1]
end

local function work(s, fen, moves, cancelled)
	local playing = auto and s.kind == "bot" and not s.over
	local lineFrom
	local function showLine(row)
		lineFrom = row.uci
		local text = findLine(fen, moves, row, cancelled)
		if not cancelled() and lineFrom == row.uci then
			line, dirty = text, true
			log("line", text, " threat", threat and threat.san or "-")
		end
	end
	-- auto-play only needs the one move, so it doesn't wait for the others to be scored
	local first = analyse(fen, moves, playing and 1 or want, cancelled, function(row)
		if gradeOn and s.ucis[#moves + 1] and not s.summonPly then
			spawnGrade(s, #moves + 1) -- stepping through a game: judge what was played from here
		end
		if lineOn and not playing then
			task.spawn(function()
				pcall(showLine, row)
			end)
		end
	end)
	if not first or cancelled() then
		return
	elseif playing then
		playBest(s, first, cancelled)
	elseif lineOn and first.uci ~= lineFrom then
		showLine(first) -- scoring the others put a different move on top
	end
end

task.spawn(function()
	local lastKey, seen, plies
	while running do
		local s = App.session
		if s ~= seen then
			seen, plies = s, s and #s.ucis or 0
			gradeText, dirty = nil, true
			table.clear(replies)
		elseif s and #s.ucis ~= plies then
			for ply = plies + 1, #s.ucis do
				if gradeOn and s.kind == "bot" and s.movers[ply] == s.myColor and not s.summonPly then
					spawnGrade(s, ply)
				end
			end
			plies = #s.ucis
		end
		local why = not on and "switched off" or blocked(s)
		local fen, moves
		if not why then
			fen, moves = position(s)
			why = not moves and "can't rebuild this position" or nil
		end
		local key = why or table.concat({ tostring(s), rootKey(fen, moves), want, rev }, "|")
		if key ~= lastKey then
			lastKey = key
			job += 1
			threat, line, revealed = nil, nil, false
			publish({}, why or "thinking")
			if not why then
				local mine = job
				local function cancelled()
					return not running or job ~= mine or App.session ~= s or blocked(s) ~= nil
				end
				task.spawn(function()
					local ok, err = pcall(work, s, fen, moves, cancelled)
					if not ok and not cancelled() then
						warn("[rochess] search threw: " .. tostring(err))
						publish({}, "search failed, see F9")
					end
				end)
			end
		end
		task.wait(POLL)
	end
end)

-- board arrows ---------------------------------------------------------------
local function drawArrows(rows, danger, hintRow)
	local board = App.board
	if not board then
		return
	end
	board:setTint("zegion", hintRow and Engine.algToIndex64(hintRow.uci:sub(1, 2)) or nil, COLORS[1], 0.35)
	if danger then
		board:setArrow(
			"zegionThreat",
			Engine.algToIndex64(danger.uci:sub(1, 2)),
			Engine.algToIndex64(danger.uci:sub(3, 4)),
			COLOR_THREAT,
			0.4
		)
	elseif board.arrows.zegionThreat then
		board:setArrow("zegionThreat", nil)
	end
	for i = 1, SHOW_MAX do
		local id = "zegion" .. i
		local row = rows[i]
		if row then
			local from = Engine.algToIndex64(row.uci:sub(1, 2))
			local to = Engine.algToIndex64(row.uci:sub(3, 4))
			board:setArrow(id, from, to, COLORS[i] or COLOR_REST, i == 1 and 0.1 or 0.4)
		elseif board.arrows[id] then
			board:setArrow(id, nil)
		end
	end
end

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "RoChess", statusBar = true })
if not Window then
	running = false
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Main", "crown")
local Moves = Tab:AddLeftGroupbox("Best moves", "crown")
local Opts = Tab:AddRightGroupbox("Options", "settings")

local lines = {}
for i = 1, SHOW_MAX do
	lines[i] = Moves:AddLabel("-", true)
end
local lineLabel = Moves:AddLabel("Line: -", true)
local threatLabel = Moves:AddLabel("Threat: -", true)
local gradeLabel = Moves:AddLabel("Your move: -", true)
Moves:AddButton({
	Text = "Reveal move",
	Tooltip = "With Hint only on, shows the full move for this turn",
	Func = function()
		revealed, dirty = true, true
	end,
})

Opts:AddToggle("Show", {
	Text = "Show best moves",
	Tooltip = "Ranks the position when it's your move",
	Default = true,
	Callback = function(state)
		on = state
	end,
})
Opts:AddToggle("Arrows", {
	Text = "Arrows on the board",
	Tooltip = "Green = best, blue = second, amber = third",
	Default = true,
	Callback = function(state)
		arrows, dirty = state, true
	end,
})
Opts:AddDropdown("Count", {
	Text = "Moves to show",
	Tooltip = "Each extra move costs the server engine about 3 more seconds",
	Values = { "1", "2", "3", "4", "5" },
	Default = tostring(SHOW_DEFAULT),
	Callback = function(picked)
		want = tonumber(picked) or SHOW_DEFAULT
	end,
})

Opts:AddToggle("Hint", {
	Text = "Hint only",
	Tooltip = "Marks which piece to move and hides where. Reveal move shows the rest",
	Default = false,
	Callback = function(state)
		hintOnly, revealed, dirty = state, false, true
	end,
})
Opts:AddToggle("Grade", {
	Text = "Blunder check",
	Tooltip = "Says what each of your moves cost. In a finished game it judges the move played from the position shown",
	Default = true,
	Callback = function(state)
		gradeOn = state
	end,
})
Opts:AddToggle("Threat", {
	Text = "Threat arrow",
	Tooltip = "Red = what the other side would play if you passed. Only shown when it costs you a pawn or more",
	Default = true,
	Callback = function(state)
		threatOn = state
		rev += 1
	end,
})
Opts:AddToggle("Line", {
	Text = "Expected line",
	Tooltip = "The next few moves. From the weaker client engine, so less sure than the list",
	Default = true,
	Callback = function(state)
		lineOn = state
		rev += 1
	end,
})
Opts:AddToggle("Auto", {
	Text = "Auto-play vs bots",
	Tooltip = "Plays the best move for you, in bot games only",
	Default = false,
	Callback = function(state)
		auto = state
		rev += 1
	end,
})

-- Heartbeat, not the worker: a resumed thread may not write to the panel
local drain = RunService.Heartbeat:Connect(function()
	if not dirty then
		return
	end
	dirty = false
	local hiding = hintOnly and not revealed and shown[1] ~= nil
	local rows = hiding and {} or shown
	pcall(drawArrows, arrows and rows or {}, arrows and threat or nil, hiding and shown[1] or nil)
	pcall(function()
		for i, label in ipairs(lines) do
			local row = rows[i]
			label:SetText(row and ("%d. %s   %s   (depth %d)"):format(i, row.san, scoreText(row.v), row.depth) or "-")
		end
		if hiding then
			lines[1]:SetText("Move the piece on " .. shown[1].uci:sub(1, 2))
		end
		lineLabel:SetText("Line: " .. (not hiding and line or "-"))
		threatLabel:SetText("Threat: " .. (threat and threat.san or "-"))
		gradeLabel:SetText("Your move: " .. (gradeText or "-"))
		Window:SetStatus({ { "Best", rows[1] and rows[1].san or "-" }, { "Now", note } })
	end)
end)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)

-- last, so the autoload finds every control
Window:AddSettingsTab("RoChess", {})

-- close ----------------------------------------------------------------------
local function stopAll()
	running = false
	drain:Disconnect()
	pcall(drawArrows, {})
end

Library:OnUnload(function()
	stopAll()
	getgenv().rochessStop = nil
end)

getgenv().rochessStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().rochessStop = nil
end
