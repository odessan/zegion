--[[ RoChess -- shows the best moves as arrows and a ranked list (130878180532794)

     SHOW    : ranks the top moves for the position on the board. The game's own client engine answers
               first (Chess.Bot, depth ~6 in a second) while the server engine the Analysis board uses
               (Chess.VortexAnalyse, depth 17-19, ~3s a call) works out the real order and scores.
               Scores are for the side to move: +1.00 = a pawn up.
               Each row: score, win chance, and what the other side answers. The status strip says how much
               the choice matters: ONLY MOVE = everything else listed loses a lot.
     WHY     : the reasons behind the green arrow (fork, wins a piece, stops a threat, castling...) and what is
               wrong with the runner-up, even when one arrow is shown. Read off the board, so a deep plan
               shows up as "quiet move". With Hint only on it gives a clue without naming the move.
               It is in the panel and on a card on the emptiest part of the board (click-through, hidden
               while you hold a piece).
     IDEA    : pick a piece up and every square it can go to is colored by what the move costs you: green
               fine, amber inaccuracy, orange mistake, red blunder. Client engine first, then the server
               checks the three best squares. With Hint only on, it marks the bad squares and no others.
     ARROWS  : green = best, blue = second, amber = third, grey = the rest.
     HINT    : only marks the square of the piece to move. "Reveal move" shows the rest for this turn.
     BLUNDER : after each of your moves in a bot game, the score before and after it and the better move.
               Judged on win chance lost, so a slip in a won game isn't called a blunder.
               Stepping through a finished game grades the move that was played from the position shown.
     THREAT  : red arrow = what the other side would play if you passed, only when that costs you a pawn or more.
     LINE    : the next few expected moves (the first reply is the server's, the rest the client engine's).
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
local SERVER_BEST = 1.6 -- seconds of server search for the best move (the most the game's own Analysis board asks for)
local SERVER_ALT = 0.2 -- and for each other listed move (still depth ~17)
local SERVER_TIMEOUT = 8 -- a server answer later than this is given up on, the client list stays
local POLL = 0.15 -- how often the board is checked for a new position
local SHOW_MAX = 5
local SHOW_DEFAULT = 3
local COLORS = { Color3.fromRGB(70, 200, 90), Color3.fromRGB(70, 140, 240), Color3.fromRGB(240, 170, 50) }
local COLOR_REST = Color3.fromRGB(150, 150, 150)
local COLOR_THREAT = Color3.fromRGB(230, 60, 60)
local COLOR_MISTAKE = Color3.fromRGB(235, 120, 40)
local IDEA_TIME = 1 -- seconds of client search over the moves of the piece you picked up
local IDEA_CHECK = 3 -- how many of those moves the server checks, best first, ~3s each
local WHY_MAX = 3 -- reasons given for the best move, strongest first
local CARD_COLS = 4 -- width of the Why card on the board, in squares
local CARD_CHARS, CARD_LINES = 36, 4 -- letters per line and lines per square it is sized for. Lower = bigger card, bigger text
local IDEA_TEXT = 8 -- how many of them the panel names (the board colors all)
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

local function judge(cost)
	if cost >= BLUNDER then
		return "BLUNDER", COLOR_THREAT
	elseif cost >= MISTAKE then
		return "mistake", COLOR_MISTAKE
	elseif cost >= INACCURACY then
		return "inaccuracy", COLORS[3]
	end
	return "fine", COLORS[1]
end
assert(judge(BLUNDER) == "BLUNDER" and judge(0) == "fine")

-- how much the choice matters, from a ranked list
local function verdict(rows)
	if not rows[2] then
		return "done"
	end
	local gap = winChance(rows[1].v) - winChance(rows[2].v)
	if gap >= BLUNDER then
		return ("ONLY MOVE: %s, next best loses %d%%"):format(rows[1].san, gap)
	elseif gap >= INACCURACY then
		return "clear best: " .. rows[1].san
	end
	local equal = 0
	for _, row in ipairs(rows) do
		equal += winChance(rows[1].v) - winChance(row.v) < INACCURACY and 1 or 0
	end
	return ("top %d are about equal"):format(equal)
end
assert(verdict({ { v = 0, san = "a" }, { v = -300, san = "b" } }):find("ONLY MOVE", 1, true))
assert(verdict({ { v = 20 }, { v = 10 }, { v = -400 } }) == "top 2 are about equal")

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
-- `keep(uci)` limits it to some of the root moves.
local function searchLocal(fen, moves, want, seconds, cancelled, publish, keep)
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
		local uci = e:moveToUci(m)
		if not keep or keep(uci) then
			rows[#rows + 1] = { move = m, uci = uci, san = e:moveToSan(m), v = 0, depth = 0 }
		end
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

-- `first` and the replies after it, as "Nf3 Nc6 Bb5 a6". first.reply (from the server) is used when known
local function findLine(fen, moves, first, cancelled)
	local after, sans = table.clone(moves), { first.san }
	after[#after + 1] = first.uci
	if first.reply then
		sans[2] = first.reply
		after[#after + 1] = first.replyUci
	end
	for _ = #sans + 1, LINE_PLIES do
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

-- the server's score for `side` after it plays `uci`, the raw answer, and the move it was asked after
local function scoreAfter(fen, moves, uci, side, cancelled)
	local after = table.clone(moves)
	after[#after + 1] = uci
	local reply = askServer(fen, after, SERVER_ALT, cancelled)
	if cancelled() or not (reply and (reply.best or reply.terminal)) then
		return nil
	elseif reply.terminal then
		return reply.terminal == "checkmate" and MATE - 1 or 0, reply, after
	end
	return scoreFor(reply, side, true), reply, after
end

-- fills in what the other side answers to `row`
local function setReply(row, fen, after, reply)
	if reply.best then
		local e = Bot.buildEngine(fen, after)
		local m = e:moveFromUci(reply.best)
		row.reply, row.replyUci = m and e:moveToSan(m) or nil, m and reply.best or nil
	end
end

-- why ------------------------------------------------------------------------
-- The engines say which move, never why. These are facts read off the board around the move, strongest first;
-- nothing here is guessed, and when no fact stands out it says so.
local PIECES = { "pawn", "knight", "bishop", "rook", "queen", "king" }
local WORTH = { 1, 3, 3, 5, 9, 100 }
local DIAGONAL, STRAIGHT = { -11, -9, 9, 11 }, { -10, -1, 1, 10 } -- steps on Engine's 10-wide board
local STEPS = { -- [piece] = the directions it attacks in; pawns are handled apart
	[2] = { { -21, -19, -12, -8, 8, 12, 19, 21 } },
	[3] = { DIAGONAL },
	[4] = { STRAIGHT },
	[5] = { DIAGONAL, STRAIGHT },
	[6] = { DIAGONAL, STRAIGHT },
}

-- squares of the enemy pieces that the piece on `sq` attacks, as a set
local function attackedFrom(board, sq)
	local piece, side = math.abs(board[sq]), board[sq] > 0 and 1 or -1
	local hits = {}
	local function look(step, far)
		local at = sq + step
		while far and board[at] == 0 do
			at += step
		end
		local v = board[at]
		if v and v * side < 0 and math.abs(v) <= 6 then -- past 6 is the board's edge marker
			hits[at] = true
		end
	end
	if piece == 1 then
		look(9 * side, false)
		look(11 * side, false)
	else
		for _, steps in ipairs(STEPS[piece]) do
			for _, step in ipairs(steps) do
				look(step, piece >= 3 and piece <= 5)
			end
		end
	end
	return hits
end

-- is the piece on `sq` there to be won: attacked with no defender, or attacked by something cheaper
local function inDanger(e, sq)
	local v = e.board[sq]
	local side = v > 0 and 1 or -1
	if not e:isAttacked(sq, -side) then
		return false
	elseif not e:isAttacked(sq, side) then
		return true
	end
	for i = 1, 64 do
		local from = Engine.algToSq(Engine.index64ToAlg(i))
		local by = e.board[from]
		if by * side < 0 and WORTH[math.abs(by)] < WORTH[math.abs(v)] and attackedFrom(e.board, from)[sq] then
			return true
		end
	end
	return false
end

-- pawns on the file of `sq`: mine, theirs. `ahead` also looks at the files beside it, past `sq` only
local function pawnsNear(board, sq: number, side: number, ahead: boolean?)
	local mine, theirs = 0, 0
	local file, rank = (sq - 22) % 10, (sq - 22) // 10
	for f = math.max(0, ahead and file - 1 or file), math.min(7, ahead and file + 1 or file) do
		for r = 0, 7 do
			local v = board[22 + f + r * 10]
			if math.abs(v) == 1 and (not ahead or (r - rank) * side > 0) then
				if v == side then
					mine += 1
				else
					theirs += 1
				end
			end
		end
	end
	return mine, theirs
end

local function points(cp)
	local n = math.floor(cp / 100 + 0.5)
	return n .. (n == 1 and " point" or " points")
end

-- reasons for `row`, as a list of { text, clue }. The clue gives the idea away but not the move (Hint only).
local function reasonsFor(fen, moves, row, danger)
	local e = Bot.buildEngine(fen, moves)
	local move = e:moveFromUci(row.uci)
	if not move then
		return {}
	elseif #e:legalMoves() == 1 then
		return { { "It's your only legal move.", "there is only one legal move" } }
	end
	local side, board = e.side, e.board
	local uci: string = row.uci
	local from, to = Engine.algToSq(uci:sub(1, 2)), Engine.algToSq(uci:sub(3, 4))
	local piece, taken = math.abs(board[from]), math.abs(board[to])
	local fileStep = (to - 22) % 10 - (from - 22) % 10
	if piece == 1 and fileStep ~= 0 and taken == 0 then
		taken = 1 -- en passant
	end
	local name = PIECES[piece]
	local wasInDanger, before = piece ~= 6 and inDanger(e, from), attackedFrom(board, from)
	local homeRank = (from - 22) // 10 == (side == 1 and 0 or 7)
	local opening = (tonumber(e:getFen():split(" ")[6]) or 99) <= 12
	local loss = Bot.materialLoss(fen, moves, row.uci) -- once the captures that follow are played out
	e:makeMove(move)
	if e:status() == "checkmate" then
		return { { "It's checkmate.", "there is a checkmate" } }
	end

	local out = {}
	local function add(text, clue)
		out[#out + 1] = { text, clue }
	end
	if math.abs(row.v) >= MATE - 500 and row.v > 0 then
		add("It forces " .. scoreText(row.v) .. ".", "there is a forced mate")
	end
	if #uci == 5 then
		add("It promotes the pawn.", "a pawn can promote")
	elseif taken > 0 and loss <= -100 then
		add(("It takes the %s and you come out %s ahead."):format(PIECES[taken], points(-loss)), "you can win material")
	elseif loss >= 200 then
		add(("It gives up about %s on purpose. The rest scores worse."):format(points(loss)), "it's a sacrifice")
	elseif taken > 0 then
		add(("It trades your %s for their %s."):format(name, PIECES[taken]), "look at the captures")
	end

	local check = e:inCheck()
	local hits, fresh = {}, false
	for sq in attackedFrom(board, to) do
		local target = math.abs(board[sq])
		if target == 6 or WORTH[target] > WORTH[piece] or not e:isAttacked(sq, -side) then
			hits[#hits + 1] = target
			fresh = fresh or not before[sq]
		end
	end
	table.sort(hits, function(a, b)
		return a > b
	end)
	if fresh and loss < 100 and #hits >= 2 then
		add(("Fork: your %s hits the %s and the %s at once."):format(name, PIECES[hits[1]], PIECES[hits[2]]), "look for a fork")
	elseif check then
		add("It gives check, so they have to answer it.", "look at the checks")
	elseif fresh and loss < 100 and hits[1] then
		add(("It attacks their %s."):format(PIECES[hits[1]]), "you can attack something")
	end

	if danger then
		if not e:moveFromUci(danger.uci) then
			add(("It stops %s, which they were threatening."):format(danger.san), "they are threatening something")
		elseif row.replyUci and row.replyUci ~= danger.uci then
			add(("They wanted %s. After this it's no longer their best move."):format(danger.san), "they are threatening something")
		end
	end
	if wasInDanger and not inDanger(e, to) then
		add(("Your %s was in danger, and here it's safe."):format(name), "one of your pieces is in danger")
	end

	if piece == 6 and math.abs(fileStep) == 2 then
		add("Castling: the king gets safe and the rook joins in.", "think about king safety")
	elseif opening and (piece == 2 or piece == 3) and homeRank then
		add(("It develops your %s, one more piece in play."):format(name), "develop a piece")
	elseif opening and piece == 1 and (Engine.sqToAlg(to):match("^[de][45]$")) then
		add("It takes space in the center.", "fight for the center")
	elseif opening and piece == 1 and Engine.sqToAlg(from):match(side == 1 and "^[de]2$" or "^[de]7$") then
		add("It opens the way for your bishop and queen.", "let your pieces out")
	elseif piece == 1 and #uci == 4 and select(2, pawnsNear(board, to, side, true)) == 0 then
		add("It's a passed pawn: no enemy pawn can stop it from promoting.", "look at your pawns")
	elseif piece == 4 and fileStep ~= 0 and pawnsNear(board, to, side) == 0 then
		add("It puts the rook on a file with none of your pawns in the way.", "find your rook a better file")
	end
	if not out[1] then
		add("No tactic here. It's a quiet move that improves your position a little.", "no tactic, just a quiet move")
	end
	return out
end

-- the best move against the runner-up
local function compare(best, second)
	if not second then
		return nil
	end
	local gap = winChance(best.v) - winChance(second.v)
	if gap < INACCURACY then
		return ("%s is about as good, so play the one you understand."):format(second.san)
	end
	local reply = second.reply and (", because they answer %s"):format(second.reply) or ""
	return ("Why not %s? It's %d%% worse%s."):format(second.san, gap, reply)
end
assert(compare({ v = 300, san = "a" }, { v = -300, san = "b", reply = "c" }):find("they answer c", 1, true))

-- worker ---------------------------------------------------------------------
local on, arrows, want = true, true, SHOW_DEFAULT
local hintOnly, gradeOn, threatOn, lineOn, auto = false, true, true, true, false
local revealed = false -- "Reveal move" was pressed for this position
local threat, line, gradeText = nil, nil, nil
local ideaOn, idea, ideaJob = true, nil, 0 -- idea = { rows, text } for the piece in your hand
local whyOn, lesson = true, nil -- lesson = { text, clue } for the best move
local quickBest -- uci of the client engine's pick, set once its search is over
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
	local e = Bot.buildEngine(fen, before)
	local side = e.side
	local root = askServer(fen, before, SERVER_BEST, cancelled)
	if cancelled() or not (root and root.best) then
		return
	end
	local rootV = scoreFor(root, side)
	local v, played = rootV, {}
	if uci ~= root.best then
		local found, reply, after = scoreAfter(fen, before, uci, side, cancelled)
		if not found then
			return
		end
		v = found
		setReply(played, fen, after, reply)
	end
	local cost = winChance(rootV) - winChance(v)
	local text = ("%s: %s, %s -> %s"):format(san, (judge(cost)), scoreText(rootV), scoreText(v))
	if cost >= INACCURACY then
		local m = e:moveFromUci(root.best)
		text ..= (played.reply and ", because they answer " .. played.reply or "")
			.. ". Best was "
			.. (m and e:moveToSan(m) or root.best)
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

-- what each move of the piece on `from` costs, before you play it
local function rateIdea(fen, moves, from, best, cancelled)
	local rows = {}
	local function show(text)
		table.sort(rows, function(a, b)
			return a.cost < b.cost
		end)
		idea, dirty = { rows = table.clone(rows), text = text }, true
	end
	-- every move gets a full window (want = huge), and the best move is searched alongside as the yardstick
	local _, side = searchLocal(fen, moves, math.huge, IDEA_TIME, cancelled, function(found)
		if cancelled() then
			return
		end
		table.clear(rows)
		for _, row in ipairs(found) do
			if row.uci:sub(1, 2) == from then
				row.cost = winChance(found[1].v) - winChance(row.v)
				rows[#rows + 1] = row
			end
		end
		show("quick look")
	end, function(uci)
		return uci:sub(1, 2) == from or uci == best
	end)
	if cancelled() or not rows[1] then
		return
	end
	local root = askServer(fen, moves, SERVER_BEST, cancelled)
	if cancelled() or not (root and root.best) then
		return
	end
	local rootV = scoreFor(root, side)
	for i, row in ipairs(table.clone(rows)) do
		if i > IDEA_CHECK then
			break
		end
		local v = row.uci == root.best and rootV or scoreAfter(fen, moves, row.uci, side, cancelled)
		if cancelled() then
			return
		elseif v then
			row.cost, row.checked = math.max(0, winChance(rootV) - winChance(v)), true
			show("checking")
		end
	end
	show("* = checked by the server")
	log("idea", from, rows[1] and rows[1].san or "-", rows[1] and ("%.1f"):format(rows[1].cost) or "")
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
	quickBest = rows[1].uci
	if threatOn or whyOn then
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
			local v, reply, after = scoreAfter(fen, moves, row.uci, side, cancelled)
			if cancelled() then
				return
			elseif v then
				row.v, row.depth = v, tonumber(reply.depth) or 0
				setReply(row, fen, after, reply)
			end
		end
	end
	sortRows(list)
	publish(list, verdict(list))
	log(("%s  %s  depth %d"):format(list[1].san, scoreText(list[1].v), list[1].depth))
	return list[1], list[2]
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
	local function explain(row, second)
		if not whyOn or playing then
			return
		end
		local ok, reasons = pcall(reasonsFor, fen, moves, row, threat)
		if not ok then
			warn("[rochess] why threw: " .. tostring(reasons))
			return
		end
		local texts = {}
		for i = 1, math.min(WHY_MAX, #reasons) do
			texts[i] = "- " .. reasons[i][1]
		end
		texts[#texts + 1] = compare(row, second)
		lesson = { text = ("Why %s:\n%s"):format(row.san, table.concat(texts, "\n")), clue = reasons[1] and reasons[1][2] }
		dirty = true
	end
	-- auto-play only needs the one move, so it doesn't wait for the others to be scored. Otherwise the runner-up
	-- is scored even when one arrow is shown: "best" means little without what it's better than
	local first, second = analyse(fen, moves, playing and 1 or math.max(2, want), cancelled, function(row)
		explain(row)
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
		return
	end
	explain(first, second)
	-- last, because it costs another ~3s: what the server answers to the best move
	if not first.reply then
		local v, reply, after = scoreAfter(fen, moves, first.uci, Bot.buildEngine(fen, moves).side, cancelled)
		if cancelled() then
			return
		elseif v then
			setReply(first, fen, after, reply)
			if shown[1] and shown[1].uci == first.uci then
				shown[1].reply, dirty = first.reply, true
			end
			explain(first, second)
		end
	end
	if lineOn and (first.reply or first.uci ~= lineFrom) then
		showLine(first)
	end
end

task.spawn(function()
	local lastKey, seen, plies, lastIdea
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
			threat, line, revealed, quickBest, lesson = nil, nil, false, nil, nil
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
		-- the piece in your hand, once the client engine has a best move to compare with
		local board = App.board
		local held = ideaOn and not why and quickBest and board and not board.selectingPremove and board.selected
		local ideaKey = held and job .. "|" .. held or nil
		if ideaKey ~= lastIdea then
			lastIdea = ideaKey
			ideaJob += 1
			idea, dirty = nil, true
			if held then
				local mine, best = ideaJob, quickBest
				local function dropped()
					return not running or ideaJob ~= mine or App.session ~= s or blocked(s) ~= nil
				end
				task.spawn(function()
					local ok, err = pcall(rateIdea, fen, moves, Engine.index64ToAlg(held), best, dropped)
					if not ok and not dropped() then
						warn("[rochess] idea threw: " .. tostring(err))
					end
				end)
			end
		end
		task.wait(POLL)
	end
end)

-- board arrows ---------------------------------------------------------------
local IDEA_ID = "zegionIdea"
local function drawIdea(board, rows)
	local keep = {}
	for _, row in ipairs(rows) do -- best first, so a promotion square keeps its best piece
		local to = Engine.algToIndex64(row.uci:sub(3, 4))
		local id = IDEA_ID .. to
		if not keep[id] then
			keep[id] = true
			local _, color = judge(row.cost)
			board:setTint(id, to, color, 0.35)
		end
	end
	for id in table.clone(board.tints or {}) do
		if tostring(id):sub(1, #IDEA_ID) == IDEA_ID and not keep[id] then
			board:setTint(id, nil)
		end
	end
end

local function drawArrows(rows, danger, hintRow, ideaRows)
	local board = App.board
	if not board then
		return
	end
	drawIdea(board, ideaRows or {})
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

-- why card -------------------------------------------------------------------
-- The explanation on the board itself. It lives in the board's own top layer, so it follows the board when that
-- moves, resizes or closes, and everything is sized by Scale because the game puts its own UIScale on top.

-- the CARD_COLS x `tall` spot that covers least. cost[row][col], from 0, as seen on screen
local function pickSpot(cost, tall)
	local bestX, bestY, least = 0, 0, math.huge
	for y = 0, 8 - tall do
		for x = 0, 8 - CARD_COLS do
			local sum = 0
			for row = y, y + tall - 1 do
				for col = x, x + CARD_COLS - 1 do
					sum += cost[row][col]
				end
			end
			if sum < least then
				bestX, bestY, least = x, y, sum
			end
		end
	end
	return bestX, bestY
end
do
	local cost = {}
	for row = 0, 7 do
		cost[row] = {}
		for col = 0, 7 do
			cost[row][col] = (row >= 5 and row <= 6 and col >= 3 and col <= 6) and 0 or 1
		end
	end
	local x, y = pickSpot(cost, 2)
	assert(x == 3 and y == 5)
end

local card, cardOn = nil, true

local function screenSquare(board, index)
	local pos = board:sqPos(index)
	return math.clamp(math.floor(pos.X.Scale * 8 + 0.5), 0, 7), math.clamp(math.floor(pos.Y.Scale * 8 + 0.5), 0, 7)
end

-- `marked` = the moves drawn as arrows, so the card keeps off them
local function drawCard(text, marked)
	local board = App.board
	if not (board and text and cardOn) then
		if card then
			card:Destroy()
			card = nil
		end
		return
	end
	if not (card and card.Parent == board.dragLayer) then
		if card then
			card:Destroy()
		end
		card = Instance.new("TextLabel")
		card.Name = "Why"
		card.Active = false -- clicks go through to the piece under it
		card.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
		card.BackgroundTransparency = 0.15
		card.BorderSizePixel = 0
		card.Font = Enum.Font.GothamMedium
		card.TextColor3 = Color3.fromRGB(240, 240, 240)
		card.TextScaled = true
		card.TextWrapped = true
		card.TextXAlignment = Enum.TextXAlignment.Left
		card.ZIndex = 5
		local limit = Instance.new("UITextSizeConstraint")
		limit.MaxTextSize = 18
		limit.Parent = card
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.06, 0)
		corner.Parent = card
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft, pad.PaddingRight = UDim.new(0.04, 0), UDim.new(0.03, 0)
		pad.PaddingTop, pad.PaddingBottom = UDim.new(0.05, 0), UDim.new(0.05, 0)
		pad.Parent = card
		card.Parent = board.dragLayer
	end

	local cost = {}
	for row = 0, 7 do
		cost[row] = table.create(8, 0)
		cost[row][0] = 0
	end
	for i = 1, 64 do
		if board.position[i] ~= 0 then
			local col, row = screenSquare(board, i)
			cost[row][col] += 3
		end
	end
	for _, row in ipairs(marked) do
		local x1, y1 = screenSquare(board, Engine.algToIndex64(row.uci:sub(1, 2)))
		local x2, y2 = screenSquare(board, Engine.algToIndex64(row.uci:sub(3, 4)))
		local steps = math.max(math.abs(x2 - x1), math.abs(y2 - y1))
		for i = 0, steps do
			local t = i / steps
			cost[math.floor(y1 + (y2 - y1) * t + 0.5)][math.floor(x1 + (x2 - x1) * t + 0.5)] += 10
		end
	end
	local textLines = 0
	for _, part in ipairs(text:split("\n")) do
		textLines += math.ceil(#part / CARD_CHARS)
	end
	local tall = math.clamp(math.ceil(textLines / CARD_LINES), 1, 3)
	local x, y = pickSpot(cost, tall)
	card.Text = text
	card.Size = UDim2.fromScale(CARD_COLS / 8, tall / 8)
	card.Position = UDim2.fromScale(x / 8, y / 8)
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
local whyLabel = Moves:AddLabel("Why: -", true)
local ideaLabel = Moves:AddLabel("Your idea: -", true)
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

Opts:AddToggle("Why", {
	Text = "Explain the best move",
	Tooltip = "Says why the green arrow is best and what's wrong with the runner-up. With Hint only on, gives a clue instead",
	Default = true,
	Callback = function(state)
		whyOn = state
		rev += 1
	end,
})
Opts:AddToggle("WhyBoard", {
	Text = "Explanation on the board",
	Tooltip = "Shows it on the emptiest part of the board too. Clicks go through it, and it hides while you hold a piece",
	Default = true,
	Callback = function(state)
		cardOn, dirty = state, true
	end,
})
Opts:AddToggle("Idea", {
	Text = "Check my idea",
	Tooltip = "Pick a piece up: green squares are fine, amber and orange lose some chances, red is a blunder",
	Default = true,
	Callback = function(state)
		ideaOn = state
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
	Tooltip = "The next few moves. Past the first reply it's the weaker client engine, so less sure than the list",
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
	if card then
		card.Visible = not (App.board and App.board.selected)
	end
	if not dirty then
		return
	end
	dirty = false
	local hiding = hintOnly and not revealed and shown[1] ~= nil
	local rows = hiding and {} or shown
	local ideaRows, ideaText = {}, {}
	for _, row in ipairs(idea and idea.rows or {}) do
		if not hiding or row.cost >= INACCURACY then -- a green square would give the hint away
			ideaRows[#ideaRows + 1] = row
			if #ideaText < IDEA_TEXT then
				local loss = row.cost >= INACCURACY and (" -%d%%"):format(row.cost) or ""
				ideaText[#ideaText + 1] = row.san .. " " .. judge(row.cost) .. loss .. (row.checked and "*" or "")
			end
		end
	end
	local danger = threatOn and threat or nil -- the explanation looks for it even with the arrow off
	pcall(drawArrows, arrows and rows or {}, arrows and danger or nil, hiding and shown[1] or nil, ideaRows)
	local whyText = lesson and (hiding and "Clue: " .. (lesson.clue or "-") .. "." or lesson.text) or nil
	local marked = {}
	if arrows then
		marked = table.clone(rows)
		marked[#marked + 1] = danger
	end
	local ok, err = pcall(drawCard, whyText, marked)
	if not ok then
		log("card failed:", err)
	end
	pcall(function()
		for i, label in ipairs(lines) do
			local row = rows[i]
			label:SetText(
				row
						and ("%d. %s   %s   %d%%%s"):format(
							i,
							row.san,
							scoreText(row.v),
							winChance(row.v),
							row.reply and "   then " .. row.reply or ""
						)
					or "-"
			)
		end
		ideaLabel:SetText(
			"Your idea: "
				.. (idea and (#ideaText > 0 and table.concat(ideaText, ", ") or "nothing bad") .. " (" .. idea.text .. ")" or "-")
		)
		if hiding then
			lines[1]:SetText("Move the piece on " .. shown[1].uci:sub(1, 2))
		end
		lineLabel:SetText("Line: " .. (not hiding and line or "-"))
		threatLabel:SetText("Threat: " .. (danger and danger.san or "-"))
		whyLabel:SetText(whyText or "Why: -")
		gradeLabel:SetText("Your move: " .. (gradeText or "-"))
		Window:SetStatus({ { "Best", rows[1] and rows[1].san or "-" }, { "Now", hiding and "hint on" or note } }) -- the note can name the move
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
	pcall(drawCard, nil)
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
