--[[ Phonk Chess -- best-move arrow and move ratings, move review after every game (98440368952605)

     ARROW   : in a game, draws the engine's best move on the board when it is your turn (now works against real people)
     RATINGS : puts a badge on each move as it lands: !! brilliant, ! great, * best, ?! inaccuracy, ? mistake, ?? blunder
     REVIEW  : when a game ends, counts your ratings and lists your worst moves with what was better

     `live()` is the gate. It now allows games against real people to be analysed and drawn while running.
     (Note: The game still reports window focus loss to the server in rated games, KnightFork.TurnFocus.)

     PLAY moves you to another server of the same place, which ends every script: the executor starts the published
     version again on arrival, with the same switches. A game already running there is rebuilt from the client's own move
     log (match.resume.log, 5 characters a move) when it has one, and otherwise picked up from the next move.

     How it reads the game: every ChessBattle "move" carries the whole position after it (pos, side, rights, ep, ply), so
     the board is never read off the screen. The match record is the client's own lobby table, found once by shape.
     It only listens. It sends nothing and never moves a piece.

     RightControl opens / closes the panel (so does the Zegion logo). Stop: getgenv().phonkChessStop() ]]

-- config ---------------------------------------------------------------------
local THINK = 1.5 -- seconds per position for the arrow (slider); raise for stronger moves, lower for a faster arrow
local GRADE_SECS = 0.5 -- seconds to look at a position nobody analysed yet; raise if ratings look wrong
local SLICE = 0.006 -- seconds of thinking per frame; lower if the game stutters, higher for deeper search
local MAX_DEPTH = 12 -- plies; only reached in bare endgames
local TT_SIZE = 131071 -- remembered positions (about 8 MB); raise for long think times
local WORST_SHOWN = 5 -- moves listed in the review
-- win chance (0-100) a move may throw away before it drops a grade; Lichess uses the same three steps
local DROP_INACCURACY, DROP_MISTAKE, DROP_BLUNDER = 5, 10, 15
local DROP_BEST = 1 -- within this of the engine's move counts as best
local SACRIFICE = 200 -- centipawns left hanging before a best move is called brilliant
local STILL_WON = 900 -- centipawns; if a plain move also wins by this much, a sacrifice is showing off, not brilliant

-- What starts again after a server move. Always the published version, also when this copy was pasted by hand.
local RUN_AGAIN = [[loadstring(game:HttpGet("https://raw.githubusercontent.com/odessan/Zegion/main/loader.lua?t=" .. tick()))()]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

if getgenv and getgenv().phonkChessStop then
	getgenv().phonkChessStop() -- re-running must not stack a second panel or a second arrow
end

-- engine ---------------------------------------------------------------------
-- Mailbox alpha-beta. The game's own ChessBot is a 2-ply search with random noise, too weak to grade moves with.
-- Squares are rank * 10 + file + 11 (a1 = 22, h8 = 99) in a 120 board with a -1 rim, so off-board needs no test.
-- Pieces are 1-6 white pnbrqk, 7-12 black, 0 empty. Side is 0 white, 1 black.
local Engine = (function()
	local band, bxor = bit32.band, bit32.bxor
	local floor, abs, max, min = math.floor, math.abs, math.max, math.min
	local MATE = 30000
	local KIND = { p = 1, n = 2, b = 3, r = 4, q = 5, k = 6 }
	local LETTER = { "p", "n", "b", "r", "q", "k" }
	local VALUE = { 100, 320, 330, 500, 900, 0, 100, 320, 330, 500, 900, 0 }
	local ENDVALUE = { 120, 320, 330, 520, 920, 0 }
	local PHASE = { 0, 1, 1, 2, 4, 0, 0, 1, 1, 2, 4, 0 }
	local KNIGHT = { -21, -19, -12, -8, 8, 12, 19, 21 }
	local KING = { -11, -10, -9, -1, 1, 9, 10, 11 }
	local DIAG, LINE = { -11, -9, 9, 11 }, { -10, -1, 1, 10 }
	local EP, CASTLE, DOUBLE = 1, 2, 3 -- move flags

	-- piece-square tables, rank 8 first as you would read a board (the "simplified evaluation function" set)
	local TABLES = {
		{ 0, 0, 0, 0, 0, 0, 0, 0, 50, 50, 50, 50, 50, 50, 50, 50, 10, 10, 20, 30, 30, 20, 10, 10, 5, 5, 10, 25, 25, 10, 5, 5, 0, 0, 0, 20, 20, 0, 0, 0, 5, -5, -10, 0, 0, -10, -5, 5, 5, 10, 10, -20, -20, 10, 10, 5, 0, 0, 0, 0, 0, 0, 0, 0 },
		{ -50, -40, -30, -30, -30, -30, -40, -50, -40, -20, 0, 0, 0, 0, -20, -40, -30, 0, 10, 15, 15, 10, 0, -30, -30, 5, 15, 20, 20, 15, 5, -30, -30, 0, 15, 20, 20, 15, 0, -30, -30, 5, 10, 15, 15, 10, 5, -30, -40, -20, 0, 5, 5, 0, -20, -40, -50, -40, -30, -30, -30, -30, -40, -50 },
		{ -20, -10, -10, -10, -10, -10, -10, -20, -10, 0, 0, 0, 0, 0, 0, -10, -10, 0, 5, 10, 10, 5, 0, -10, -10, 5, 5, 10, 10, 5, 5, -10, -10, 0, 10, 10, 10, 10, 0, -10, -10, 10, 10, 10, 10, 10, 10, -10, -10, 5, 0, 0, 0, 0, 5, -10, -20, -10, -10, -10, -10, -10, -10, -20 },
		{ 0, 0, 0, 0, 0, 0, 0, 0, 5, 10, 10, 10, 10, 10, 10, 5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, -5, 0, 0, 0, 0, 0, 0, -5, 0, 0, 0, 5, 5, 0, 0, 0 },
		{ -20, -10, -10, -5, -5, -10, -10, -20, -10, 0, 0, 0, 0, 0, 0, -10, -10, 0, 5, 5, 5, 5, 0, -10, -5, 0, 5, 5, 5, 5, 0, -5, 0, 0, 5, 5, 5, 5, 0, -5, -10, 5, 5, 5, 5, 5, 0, -10, -10, 0, 5, 0, 0, 0, 0, -10, -20, -10, -10, -5, -5, -10, -10, -20 },
		{ -30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30, -30, -40, -40, -50, -50, -40, -40, -30, -20, -30, -30, -40, -40, -30, -30, -20, -10, -20, -20, -20, -20, -20, -20, -10, 20, 20, 0, 0, 0, 0, 20, 20, 20, 30, 10, 0, 0, 10, 30, 20 },
	}
	local KING_END = { -50, -40, -30, -20, -20, -30, -40, -50, -30, -20, -10, 0, 0, -10, -20, -30, -30, -10, 20, 30, 30, 20, -10, -30, -30, -10, 30, 40, 40, 30, -10, -30, -30, -10, 30, 40, 40, 30, -10, -30, -30, -10, 20, 30, 30, 20, -10, -30, -30, -30, 0, 0, 0, 0, -30, -30, -50, -30, -30, -30, -30, -30, -30, -50 }
	local PAWN_END = { 0, 10, 10, 20, 35, 60, 100, 0 } -- by rank

	-- flat [piece * 128 + square], signed for white
	local mgT, egT = table.create(1792, 0), table.create(1792, 0)
	local zA, zB = table.create(1792, 0), table.create(1792, 0)
	local rng = Random.new(20260131)
	for piece = 1, 12 do
		local kind = piece > 6 and piece - 6 or piece
		local sign = piece > 6 and -1 or 1
		for rank = 1, 8 do
			for file = 1, 8 do
				local i = piece * 128 + rank * 10 + file + 11
				local own = piece > 6 and 9 - rank or rank
				local cell = (8 - own) * 8 + file
				local eg = kind == 6 and KING_END[cell] or kind == 1 and PAWN_END[own] or TABLES[kind][cell]
				mgT[i] = sign * (VALUE[kind] + TABLES[kind][cell])
				egT[i] = sign * (ENDVALUE[kind] + eg)
				zA[i], zB[i] = rng:NextInteger(1, 2 ^ 31 - 1), rng:NextInteger(1, 2 ^ 20 - 1)
			end
		end
	end
	local sideA, sideB = rng:NextInteger(1, 2 ^ 31 - 1), rng:NextInteger(1, 2 ^ 20 - 1)
	local function keyOf(a, b, castle, ep) -- both halves plus the state bits, exact below 2^53
		return bxor(a, castle * 16777213 + ep * 65521) * 1048576 + b
	end

	-- castling bits: 1 K, 2 Q, 4 k, 8 q. Touching a king or rook square clears its bits
	local keep = table.create(120, 15)
	keep[26], keep[22], keep[29] = 12, 13, 14
	keep[96], keep[92], keep[99] = 3, 7, 11

	local board = table.create(120, -1)
	local king = { 0, 0 } -- [side + 1]
	local side, castle, ep, half = 0, 0, 0, 0
	local mg, eg, phase, hashA, hashB = 0, 0, 0, 0, 0
	local undo = {} -- stacks, flat
	local depthNow = 0
	local path, seen = {}, {}
	local nodes, stop, tick = 0, false, nil
	local ttKey, ttMove = table.create(TT_SIZE, -1), table.create(TT_SIZE, 0)
	local ttScore, ttInfo = table.create(TT_SIZE, 0), table.create(TT_SIZE, 0)
	local history = table.create(1792, 0)
	local killer, lists, orders = {}, {}, {}
	for i = 0, 127 do
		killer[i], lists[i], orders[i] = 0, {}, {}
	end

	local function toSq(name)
		return tonumber(string.sub(name, 2)) * 10 + string.byte(name) - 96 + 11
	end
	local function toName(sq)
		local n = sq - 11
		return string.char(96 + n % 10) .. n // 10
	end

	local function put(piece, sq)
		local i = piece * 128 + sq
		board[sq] = piece
		mg += mgT[i]
		eg += egT[i]
		phase += PHASE[piece]
		hashA, hashB = bxor(hashA, zA[i]), bxor(hashB, zB[i])
	end
	local function lift(sq)
		local piece = board[sq]
		local i = piece * 128 + sq
		board[sq] = 0
		mg -= mgT[i]
		eg -= egT[i]
		phase -= PHASE[piece]
		hashA, hashB = bxor(hashA, zA[i]), bxor(hashB, zB[i])
		return piece
	end

	local function attacked(sq, by) -- is sq hit by side `by`
		local base = by * 6
		local pawn = by == 0 and -10 or 10
		if board[sq + pawn - 1] == base + 1 or board[sq + pawn + 1] == base + 1 then
			return true
		end
		local n, k = base + 2, base + 6
		for i = 1, 8 do
			if board[sq + KNIGHT[i]] == n or board[sq + KING[i]] == k then
				return true
			end
		end
		local q, b, r = base + 5, base + 3, base + 4
		for i = 1, 4 do
			local d = DIAG[i]
			local s = sq + d
			while board[s] == 0 do
				s += d
			end
			local p = board[s]
			if p == q or p == b then
				return true
			end
			d = LINE[i]
			s = sq + d
			while board[s] == 0 do
				s += d
			end
			p = board[s]
			if p == q or p == r then
				return true
			end
		end
		return false
	end

	-- move = from + to * 128 + promotion kind * 16384 + flag * 131072
	local function generate(out, noisy)
		local n = 0
		local base = side * 6
		local lo, hi = 7 - base, 12 - base -- the enemy's piece range
		local forward = side == 0 and 10 or -10
		local startRank, lastRank = side == 0 and 2 or 7, side == 0 and 8 or 1
		for rank = 1, 8 do
			for from = rank * 10 + 12, rank * 10 + 19 do
				local kind = board[from] - base
				if kind == 1 then
					local to = from + forward
					local promo = (to - 11) // 10 == lastRank
					if board[to] == 0 and (promo or not noisy) then
						if promo then
							for k = 5, noisy and 5 or 2, -1 do
								n += 1
								out[n] = from + to * 128 + k * 16384
							end
						else
							n += 1
							out[n] = from + to * 128
							if rank == startRank and board[to + forward] == 0 then
								n += 1
								out[n] = from + (to + forward) * 128 + DOUBLE * 131072
							end
						end
					end
					for side2 = -1, 1, 2 do
						local hit = to + side2
						local p = board[hit]
						if p >= lo and p <= hi then
							if promo then
								for k = 5, noisy and 5 or 2, -1 do
									n += 1
									out[n] = from + hit * 128 + k * 16384
								end
							else
								n += 1
								out[n] = from + hit * 128
							end
						elseif hit == ep and ep ~= 0 then
							n += 1
							out[n] = from + hit * 128 + EP * 131072
						end
					end
				elseif kind == 2 or kind == 6 then
					local steps = kind == 2 and KNIGHT or KING
					for i = 1, 8 do
						local to = from + steps[i]
						local p = board[to]
						if p >= lo and p <= hi or p == 0 and not noisy then
							n += 1
							out[n] = from + to * 128
						end
					end
					if kind == 6 and not noisy and castle ~= 0 and not attacked(from, 1 - side) then
						local kBit, qBit = side == 0 and 1 or 4, side == 0 and 2 or 8
						if band(castle, kBit) ~= 0 and board[from + 1] == 0 and board[from + 2] == 0 and not attacked(from + 1, 1 - side) then
							n += 1
							out[n] = from + (from + 2) * 128 + CASTLE * 131072
						end
						if band(castle, qBit) ~= 0 and board[from - 1] == 0 and board[from - 2] == 0 and board[from - 3] == 0 and not attacked(from - 1, 1 - side) then
							n += 1
							out[n] = from + (from - 2) * 128 + CASTLE * 131072
						end
					end
				elseif kind >= 3 and kind <= 5 then
					for set = kind == 4 and 2 or 1, kind == 3 and 1 or 2 do
						local steps = set == 1 and DIAG or LINE
						for i = 1, 4 do
							local d = steps[i]
							local to = from + d
							while board[to] == 0 do
								if not noisy then
									n += 1
									out[n] = from + to * 128
								end
								to += d
							end
							local p = board[to]
							if p >= lo and p <= hi then
								n += 1
								out[n] = from + to * 128
							end
						end
					end
				end
			end
		end
		return n
	end

	local function unmake(move)
		local u = undo[depthNow]
		depthNow -= 1
		side = 1 - side
		if move ~= 0 then
			local from, to, flag = move % 128, move // 128 % 128, move // 131072
			if flag == CASTLE then
				local right = to > from
				local rookTo = right and to - 1 or to + 1
				board[right and to + 1 or to - 2] = board[rookTo]
				board[rookTo] = 0
			end
			board[from], board[to] = u[1], 0
			if u[2] ~= 0 then
				board[u[3]] = u[2]
			end
			if u[1] == side * 6 + 6 then
				king[side + 1] = from
			end
		end
		castle, ep, half, mg, eg, phase, hashA, hashB = u[4], u[5], u[6], u[7], u[8], u[9], u[10], u[11]
	end

	local function make(move) -- false (and undone) when it leaves our own king hanging. move 0 = pass
		depthNow += 1
		local u = undo[depthNow]
		if not u then
			u = table.create(11, 0)
			undo[depthNow] = u
		end
		u[1], u[2], u[3], u[4], u[5], u[6] = 0, 0, 0, castle, ep, half
		u[7], u[8], u[9], u[10], u[11] = mg, eg, phase, hashA, hashB
		path[depthNow] = keyOf(hashA, hashB, castle, ep)
		local mover = side
		half += 1
		ep = 0
		if move ~= 0 then
			local from, to = move % 128, move // 128 % 128
			local promo, flag = move // 16384 % 8, move // 131072
			local taken = flag == EP and (side == 0 and to - 10 or to + 10) or to
			if board[taken] ~= 0 then
				u[2], u[3] = lift(taken), taken
				half = 0
			end
			local piece = lift(from)
			u[1] = piece
			put(promo ~= 0 and side * 6 + promo or piece, to)
			local kind = piece - side * 6
			if kind == 1 then
				half = 0
				if flag == DOUBLE then
					-- only when a pawn can really take, so the same position always hashes the same
					local foe = 7 - side * 6
					if board[to - 1] == foe or board[to + 1] == foe then
						ep = (from + to) // 2
					end
				end
			elseif kind == 6 then
				king[side + 1] = to
				if flag == CASTLE then
					local right = to > from
					put(lift(right and to + 1 or to - 2), right and to - 1 or to + 1)
				end
			end
			castle = band(castle, keep[from], keep[to])
		end
		side = 1 - side
		hashA, hashB = bxor(hashA, sideA), bxor(hashB, sideB)
		if attacked(king[mover + 1], side) then
			unmake(move)
			return false
		end
		return true
	end

	local function evaluate()
		local p = min(phase, 24)
		local score = (mg * p + eg * (24 - p)) / 24
		if p <= 8 and abs(eg) > 400 then
			-- bare endgames: drive the losing king to the edge and bring ours up, or a won ending shuffles forever
			local w, b = king[1] - 11, king[2] - 11
			local lose = eg > 0 and b or w
			local edge = abs(lose % 10 - 4.5) + abs(lose // 10 - 4.5)
			local apart = abs(w % 10 - b % 10) + abs(w // 10 - b // 10)
			score += (eg > 0 and 1 or -1) * (edge * 10 + (14 - apart) * 4)
		end
		return floor(side == 0 and score or -score) + 10
	end

	local function order(moves, scores, n, first, ply)
		for i = 1, n do
			local m = moves[i]
			if m == first then
				scores[i] = 1e9
			else
				local from, to = m % 128, m // 128 % 128
				local victim = board[to]
				if victim ~= 0 then
					scores[i] = 1e6 + VALUE[victim] * 10 - VALUE[board[from]]
				elseif m // 16384 % 8 == 5 or m // 131072 == EP then
					scores[i] = 1e6
				elseif m == killer[ply] then
					scores[i] = 9e5
				else
					scores[i] = history[board[from] * 128 + to]
				end
			end
		end
	end
	local function pick(moves, scores, i, n) -- selection sort, one step: most nodes cut before the list is sorted
		local best = i
		for j = i + 1, n do
			if scores[j] > scores[best] then
				best = j
			end
		end
		moves[i], moves[best] = moves[best], moves[i]
		scores[i], scores[best] = scores[best], scores[i]
		return moves[i]
	end

	local function count()
		nodes += 1
		if nodes % 256 == 0 and tick and tick() then
			stop = true
		end
	end

	local function quiesce(alpha, beta, ply)
		count()
		if stop or ply >= 100 then
			return evaluate()
		end
		local checked = attacked(king[side + 1], 1 - side)
		local stand = -MATE + ply
		if not checked then
			stand = evaluate()
			if stand >= beta then
				return stand
			end
			alpha = max(alpha, stand)
		end
		local moves, scores = lists[ply], orders[ply]
		local n = generate(moves, not checked)
		order(moves, scores, n, 0, ply)
		local best = stand
		for i = 1, n do
			local m = pick(moves, scores, i, n)
			local victim = board[m // 128 % 128]
			if checked or m // 16384 % 8 ~= 0 or stand + VALUE[max(victim, 1)] + 150 > alpha then
				if make(m) then
					local score = -quiesce(-beta, -alpha, ply + 1)
					unmake(m)
					if stop then
						return best
					end
					if score > best then
						best = score
						alpha = max(alpha, score)
						if alpha >= beta then
							break
						end
					end
				end
			end
		end
		return best
	end

	local function repeated(key)
		if seen[key] then
			return true
		end
		for i = depthNow - 1, max(1, depthNow - half), -2 do
			if path[i] == key then
				return true
			end
		end
		return false
	end

	local function search(depth, alpha, beta, ply, canPass)
		count()
		if stop then
			return 0
		end
		local key = keyOf(hashA, hashB, castle, ep)
		if half >= 100 or repeated(key) then
			return 0
		end
		local checked = attacked(king[side + 1], 1 - side)
		if checked then
			depth += 1
		end
		if depth <= 0 or ply >= 60 then
			return quiesce(alpha, beta, ply)
		end
		local slot = key % TT_SIZE + 1
		local first = 0
		if ttKey[slot] == key then
			first = ttMove[slot]
			local info, score = ttInfo[slot], ttScore[slot]
			if info // 4 >= depth then
				if score > MATE - 200 then
					score -= ply
				elseif score < -MATE + 200 then
					score += ply
				end
				local bound = info % 4 -- 0 exact, 1 at least, 2 at most
				if bound == 0 or bound == 1 and score >= beta or bound == 2 and score <= alpha then
					return score
				end
			end
		end
		-- pass and still beat beta: a real move will too. Not with only pawns left, where passing can be best
		if canPass and not checked and depth >= 3 and phase >= 4 and beta < MATE - 200 and evaluate() >= beta then
			make(0)
			local score = -search(depth - 3, -beta, -beta + 1, ply + 1, false)
			unmake(0)
			if stop then
				return 0
			end
			if score >= beta then
				return beta
			end
		end
		local moves, scores = lists[ply], orders[ply]
		local n = generate(moves, false)
		order(moves, scores, n, first, ply)
		local best, bestMove, legal, start = -MATE, 0, 0, alpha
		for i = 1, n do
			local m = pick(moves, scores, i, n)
			local quiet = scores[i] < 9e5
			if make(m) then
				legal += 1
				local score
				if legal == 1 then
					score = -search(depth - 1, -beta, -alpha, ply + 1, true)
				else
					local cut = quiet and not checked and legal > 4 and depth >= 3 and 1 or 0
					score = -search(depth - 1 - cut, -alpha - 1, -alpha, ply + 1, true)
					if score > alpha and (cut > 0 or score < beta) then
						score = -search(depth - 1, -beta, -alpha, ply + 1, true)
					end
				end
				unmake(m)
				if stop then
					return 0
				end
				if score > best then
					best, bestMove = score, m
					alpha = max(alpha, score)
					if alpha >= beta then
						if quiet then
							killer[ply] = m
							local h = board[m % 128] * 128 + m // 128 % 128
							history[h] = min(history[h] + depth * depth, 8e5)
						end
						break
					end
				end
			end
		end
		if legal == 0 then
			return checked and -MATE + ply or 0
		end
		ttKey[slot], ttMove[slot] = key, bestMove
		ttScore[slot] = best > MATE - 200 and best + ply or best < -MATE + 200 and best - ply or best
		ttInfo[slot] = depth * 4 + (best >= beta and 1 or best <= start and 2 or 0)
		return best
	end

	-- static exchange on one square: what the side to move wins there with best captures, by playing them out
	local function exchange(sq)
		local moves = {}
		local n = generate(moves, true)
		local from, cheapest = 0, 1e9
		for i = 1, n do
			local m = moves[i]
			if m // 128 % 128 == sq and m // 131072 ~= EP then
				local v = board[m % 128] == side * 6 + 6 and 5000 or VALUE[board[m % 128]]
				if v < cheapest and make(m) then
					unmake(m)
					from, cheapest = m, v
				end
			end
		end
		if from == 0 then
			return 0
		end
		local won = VALUE[board[sq]]
		make(from)
		won -= exchange(sq)
		unmake(from)
		return max(0, won)
	end

	local E = { MATE = MATE }

	-- state is the game's own shape: pos["e4"] = "wp", side, rights, ep, half
	function E.load(state, earlier)
		board = table.create(120, -1)
		mg, eg, phase, hashA, hashB, depthNow = 0, 0, 0, 0, 0, 0
		for rank = 1, 8 do
			for sq = rank * 10 + 12, rank * 10 + 19 do
				board[sq] = 0
			end
		end
		for name, text in state.pos do
			local sq = toSq(name)
			local color = string.sub(text, 1, 1) == "w" and 0 or 1
			local kind = KIND[string.sub(text, 2)]
			put(color * 6 + kind, sq)
			if kind == 6 then
				king[color + 1] = sq
			end
		end
		side = state.side == "w" and 0 or 1
		if side == 1 then
			hashA, hashB = bxor(hashA, sideA), bxor(hashB, sideB)
		end
		castle = 0
		for letter, bit in { K = 1, Q = 2, k = 4, q = 8 } do
			if string.find(state.rights, letter, 1, true) then
				castle += bit
			end
		end
		half, ep = state.half or 0, 0
		if state.ep then
			local sq = toSq(state.ep)
			local behind, pawn = side == 0 and sq - 10 or sq + 10, side * 6 + 1
			if board[behind - 1] == pawn or board[behind + 1] == pawn then
				ep = sq
			end
		end
		seen = earlier or {}
		return keyOf(hashA, hashB, castle, ep)
	end

	local function legalMoves()
		local raw, out = {}, {}
		for i = 1, generate(raw, false) do
			if make(raw[i]) then
				unmake(raw[i])
				out[#out + 1] = raw[i]
			end
		end
		return out
	end
	local function find(a, b, promo)
		local from, to = toSq(a), toSq(b)
		for _, m in legalMoves() do
			local k = m // 16384 % 8
			if m % 128 == from and m // 128 % 128 == to and (k == 0 or LETTER[k] == (promo or "q")) then
				return m
			end
		end
		return nil
	end

	-- Deepen until `halt()` says so. Always returns the last finished depth, and depth 1 always finishes.
	function E.think(halt)
		local moves = legalMoves()
		if #moves == 0 then
			return nil
		end
		for i = 1, #history do
			history[i] = history[i] // 8
		end
		stop, nodes, tick = false, 0, nil
		local best, bestScore, done = moves[1], 0, 0
		for depth = 1, MAX_DEPTH do
			local alpha, top = -MATE, moves[1]
			for i, m in moves do
				make(m)
				local score
				if i == 1 then
					score = -search(depth - 1, -MATE, MATE, 1, true)
				else
					score = -search(depth - 1, -alpha - 1, -alpha, 1, true)
					if score > alpha and not stop then
						score = -search(depth - 1, -MATE, -alpha, 1, true)
					end
				end
				unmake(m)
				if stop then
					break
				end
				if score > alpha or i == 1 then
					alpha, top = score, m
				end
			end
			if stop then
				break
			end
			best, bestScore, done = top, alpha, depth
			table.remove(moves, table.find(moves, top)) -- best first makes the next depth cheap
			table.insert(moves, 1, top)
			if abs(bestScore) > MATE - 200 and depth >= MATE - abs(bestScore) then
				break -- a mate this short cannot get shorter
			end
			tick = halt
		end
		local promo = best // 16384 % 8
		return {
			a = toName(best % 128),
			b = toName(best // 128 % 128),
			promo = promo ~= 0 and LETTER[promo] or nil,
			score = bestScore,
			depth = done,
			nodes = nodes,
			only = #moves == 1,
		}
	end

	-- the played move at the same depth as the best one, so the two scores compare
	function E.scoreMove(a, b, promo, depth, halt)
		local m = find(a, b, promo)
		if not m then
			return nil
		end
		stop, nodes, tick = false, 0, halt
		make(m)
		local score = -search(max(depth - 1, 0), -MATE, MATE, 1, true)
		unmake(m)
		return not stop and score or nil
	end

	-- does any other move reach `bar`? A null window per move, far cheaper than scoring them all
	function E.otherReaches(a, b, promo, depth, bar, halt)
		local skip = find(a, b, promo)
		stop, nodes, tick = false, 0, halt
		for _, m in legalMoves() do
			if m ~= skip then
				make(m)
				local score = -search(max(depth - 1, 0), -bar, -bar + 1, 1, true)
				unmake(m)
				if stop or score >= bar then
					return true
				end
			end
		end
		return false
	end

	-- centipawns of pieces the move leaves to be taken, less what it took
	function E.offered(a, b, promo)
		local m = find(a, b, promo)
		if not m then
			return 0
		end
		local victim = board[m // 128 % 128]
		local gained = victim > 0 and VALUE[victim] or 0
		make(m)
		local lost = 0
		local base = (1 - side) * 6
		for rank = 1, 8 do
			for sq = rank * 10 + 12, rank * 10 + 19 do
				local kind = board[sq] - base
				if kind >= 2 and kind <= 5 then
					lost = max(lost, exchange(sq))
				end
			end
		end
		unmake(m)
		return lost - gained
	end

	function E.perft(depth)
		local total = 0
		for _, m in legalMoves() do
			if depth == 1 then
				total += 1
			else
				make(m)
				total += E.perft(depth - 1)
				unmake(m)
			end
		end
		return total
	end
	return E
end)()

local function startState()
	local pos = {}
	for i, kind in { "r", "n", "b", "q", "k", "b", "n", "r" } do
		local file = string.char(96 + i)
		pos[file .. 1], pos[file .. 2] = "w" .. kind, "wp"
		pos[file .. 7], pos[file .. 8] = "bp", "b" .. kind
	end
	return { pos = pos, side = "w", ply = 0, rights = "KQkq", half = 0 }
end
Engine.load(startState())
assert(Engine.perft(2) == 400, "phonk_chess: move generator broken")

-- ratings --------------------------------------------------------------------
local GRADES = {
	Brilliant = { mark = "!!", color = Color3.fromRGB(14, 226, 204) }, -- the game's own four colours where it has one
	Great = { mark = "!", color = Color3.fromRGB(68, 147, 255) },
	Best = { mark = "*", color = Color3.fromRGB(120, 190, 70) },
	Good = { mark = "ok", color = Color3.fromRGB(130, 150, 120) },
	Inaccuracy = { mark = "?!", color = Color3.fromRGB(240, 200, 60) },
	Mistake = { mark = "?", color = Color3.fromRGB(255, 158, 46) },
	Blunder = { mark = "??", color = Color3.fromRGB(251, 63, 83) },
}
local GRADE_ORDER = { "Brilliant", "Great", "Best", "Good", "Inaccuracy", "Mistake", "Blunder" }

local function winChance(cp) -- Lichess's curve: a pawn matters at 0.0 and hardly at +9
	return 100 / (1 + math.exp(-0.00368208 * math.clamp(cp, -1500, 1500)))
end
assert(winChance(0) == 50 and winChance(300) > 74 and winChance(-300) < 26)

local function gradeFor(facts) -- facts: best, played (centipawns for the mover), same, offered, alone, forced, recapture
	local drop = winChance(facts.best) - winChance(facts.played)
	if drop >= DROP_BLUNDER then
		return "Blunder", drop
	elseif drop >= DROP_MISTAKE then
		return "Mistake", drop
	elseif drop >= DROP_INACCURACY then
		return "Inaccuracy", drop
	elseif not facts.same and drop >= DROP_BEST then
		return "Good", drop
	elseif facts.forced then
		return "Best", drop
	elseif facts.offered >= SACRIFICE and facts.played >= -50 and (facts.best < STILL_WON or facts.alone) then
		return "Brilliant", drop
	elseif facts.alone and not facts.recapture then
		return "Great", drop
	end
	return "Best", drop
end
assert(gradeFor({ best = 50, played = -400, offered = 0 }) == "Blunder")
assert(gradeFor({ best = 1400, played = 1100, offered = 0 }) == "Good", "still winning is not a blunder")
assert(gradeFor({ best = 100, played = 100, same = true, offered = 320 }) == "Brilliant")
assert(gradeFor({ best = 29997, played = 29997, same = true, offered = 800, alone = true }) == "Brilliant", "a mating sacrifice")
assert(gradeFor({ best = 29997, played = 29997, same = true, offered = 800 }) == "Best", "was winning anyway")
assert(gradeFor({ best = 100, played = 100, same = true, offered = 0, alone = true }) == "Great")
assert(gradeFor({ best = 100, played = 100, same = true, offered = 0 }) == "Best")

-- match ----------------------------------------------------------------------
local on = { arrow = true, mine = true, bot = true, review = true }
local running = true
local conns = {}
local note = "starting" -- the strip's Now; loops write it, the Heartbeat shows it
local lobby -- the client's own match table: match.id, .color, .bot, ended
local game_ = nil -- { id, states = {[ply]}, moves = {[ply]}, found = {[ply]}, grades = {[ply]}, last, over }

local function findLobby()
	for _, t in getgc(true) do
		if type(t) == "table" and type(rawget(t, "turnReady")) == "function" and type(rawget(t, "submit")) == "function" and type(rawget(t, "poll")) == "function" then
			return t
		end
	end
	return nil
end

local function newGame(id)
	game_ = { id = id, states = {}, moves = {}, found = {}, grades = {}, last = -1, over = false }
	return game_
end

local function matchOf(g) -- the lobby's record, only while it is this game's
	local m = lobby and lobby.match
	return m and g and m.id == g.id and m or nil
end

-- The gate. True only in a game that is still running (now includes real people).
local function live(g)
	local m = matchOf(g)
	return m ~= nil and not g.over
end

local function isState(s)
	return type(s) == "table" and type(s.pos) == "table" and type(s.ply) == "number" and type(s.rights) == "string"
end

local function addState(g, state, a, b)
	if g.states[state.ply] then
		return
	end
	g.states[state.ply] = state
	if a and b then
		local piece = state.pos[b]
		local before = g.states[state.ply - 1]
		local pawn = before and before.pos[a] and string.sub(before.pos[a], 2) == "p"
		g.moves[state.ply] = { a = a, b = b, promo = pawn and piece and string.sub(piece, 2) ~= "p" and string.sub(piece, 2) or nil }
	end
	g.last = math.max(g.last, state.ply)
	if state.result then
		g.over = true
	end
end

local function replay(g, log) -- the whole game so far, from the client's "e2e4-" / "a7a8q" move log
	-- its own thread: the game's functions drop the caller's identity, and the coach still has to draw after this
	task.spawn(function()
		local ok, err = pcall(function()
			local rules = require(ReplicatedStorage.KnightFork.MatchRules)
			local state, counts = rules.initial()
			addState(g, state)
			for i = 1, #log, 5 do
				local a, b, promo = string.sub(log, i, i + 1), string.sub(log, i + 2, i + 3), string.sub(log, i + 4, i + 4)
				state = assert(rules.advance(state, counts, a, b, promo ~= "-" and promo or nil), "bad move log")
				addState(g, state, a, b)
			end
		end)
		if not ok then
			g.states, g.moves, g.last = {}, {}, -1 -- half a game would put the arrow on an old position
			warn("[phonk chess] could not rebuild the game: " .. tostring(err))
		end
	end)
end

local function onMessage(kind, body)
	if type(body) ~= "table" or not body.id then
		return
	end
	if kind == "move" or kind == "endGame" or kind == "moveStatus" then
		local g = game_
		if not g or g.id ~= body.id then
			g = newGame(body.id) -- pasted mid-game: pick it up from this move
		end
		for _, event in kind == "moveStatus" and body.events or { body } do
			if isState(event.state) then
				addState(g, event.state, event.a, event.b)
			end
			if event.result then
				g.over = true
			end
		end
	elseif kind == "start" then -- bot games send no clocks here, rated ones do
		if not game_ or game_.id ~= body.id then
			local g = newGame(body.id)
			if type(body.resume) == "table" and type(body.resume.log) == "string" then
				replay(g, body.resume.log)
			elseif not body.resume and (not body.clocks or body.clocks.ply == 0) then
				addState(g, startState())
			end -- anything else waits for its next move
		end
	end
end

-- Started after the game did: its "start" message is gone, but the lobby still holds the same record. Only trusted when
-- it matches the move count on the client's screen, or the arrow would be for a position that has passed.
local function adopt()
	local m = lobby.match
	if not m or lobby.ended or game_ and game_.id == m.id then
		return
	end
	local gui = player:FindFirstChildOfClass("PlayerGui")
	gui = gui and gui:FindFirstChild("ForkStudy")
	local ply = gui and gui:GetAttribute("Ply") or 0
	local log = type(m.resume) == "table" and m.resume.log
	if ply == (type(log) == "string" and #log / 5 or 0) then
		onMessage("start", m)
	else
		newGame(m.id)
	end
end

-- connected before the panel downloads: after a server move the game can start while that is still loading
table.insert(conns, ReplicatedStorage:WaitForChild("ChessBattle").OnClientEvent:Connect(onMessage))

-- analysis -------------------------------------------------------------------
local sliceEnd = 0
local function halter(secs, cancelled)
	local deadline = os.clock() + secs
	sliceEnd = os.clock() + SLICE
	return function() -- true = stop searching
		local now = os.clock()
		if now >= sliceEnd then
			task.wait()
			sliceEnd = os.clock() + SLICE
		end
		return not running or now >= deadline or cancelled()
	end
end

local function loadPly(g, ply)
	local seen = {}
	for p = ply - 1, math.max(0, ply - (g.states[ply].half or 0)), -1 do
		if g.states[p] then
			seen[Engine.load(g.states[p])] = true
		end
	end
	Engine.load(g.states[ply], seen)
end

local function analyse(g, ply, secs, cancelled)
	local had = g.found[ply]
	if had and had.secs >= secs then
		return had
	end
	loadPly(g, ply)
	local found = Engine.think(halter(secs, cancelled))
	if found then
		found.secs = cancelled() and 0 or secs -- cut short: good enough to show, worth redoing for a rating
		g.found[ply] = found
	end
	return found
end

local function grade(g, ply, cancelled) -- rates the move that led to `ply`
	local move, before = g.moves[ply], g.states[ply - 1]
	if not move or not before then
		return nil
	end
	local found = analyse(g, ply - 1, GRADE_SECS, cancelled)
	if not found or cancelled() then
		return nil
	end
	loadPly(g, ply - 1)
	local halt = halter(THINK * 2, cancelled)
	local same = move.a == found.a and move.b == found.b and move.promo == found.promo
	local played = same and found.score or Engine.scoreMove(move.a, move.b, move.promo, found.depth, halt)
	if not played then
		return nil
	end
	local best = math.max(found.score, played)
	local facts = { best = best, played = played, same = same, offered = 0, forced = found.only }
	if same or winChance(best) - winChance(played) < DROP_BEST then
		facts.offered = Engine.offered(move.a, move.b, move.promo)
		local last = g.moves[ply - 1]
		facts.recapture = last ~= nil and last.b == move.b
		-- capped at STILL_WON: a mate beats every other move, but it is only special if nothing else was winning
		local bar = math.min(played, STILL_WON) - 150
		facts.alone = not found.only and not Engine.otherReaches(move.a, move.b, move.promo, found.depth, bar, halt)
	end
	local name, drop = gradeFor(facts)
	return { name = name, drop = drop, better = not same and found or nil }
end

-- board ----------------------------------------------------------------------
-- Drawn on Stage.HitArea, the unzoomed 8x8 square the game's own right-click arrows use.
local overlay, arrowParts, badge
local function square(name, black) -- centre of a square in board fractions, from the player's side
	local x, y = (string.byte(name) - 96.5) / 8, (8.5 - tonumber(string.sub(name, 2))) / 8
	return black and Vector2.new(1 - x, 1 - y) or Vector2.new(x, y)
end
assert(square("a1", false) == Vector2.new(0.0625, 0.9375) and square("a1", true) == Vector2.new(0.9375, 0.0625))

local function piece(class, props, parent)
	local o = Instance.new(class)
	o.AnchorPoint = Vector2.new(0.5, 0.5)
	o.BorderSizePixel = 0
	o.Active = false
	o.Interactable = false -- a click must reach the board under it
	for k, v in props do
		o[k] = v
	end
	o.Parent = parent
	return o
end

local ARROW_COLOR = Color3.fromRGB(60, 220, 130)
local function wing(parent, angle) -- half a rectangle, cut on its diagonal: two make the arrow head
	local f = piece("Frame", { BackgroundColor3 = ARROW_COLOR, BackgroundTransparency = 0.15, Size = UDim2.fromScale(0.05, 0.036), ZIndex = 3 }, parent)
	local cut = Instance.new("UIGradient")
	cut.Rotation = angle
	cut.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.491, 0),
		NumberSequenceKeypoint.new(0.509, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	cut.Parent = f
	return f
end

local function ensureOverlay()
	if overlay and overlay.Parent then
		return true
	end
	local gui = player:FindFirstChildOfClass("PlayerGui")
	gui = gui and gui:FindFirstChild("ForkStudy")
	local stage = gui and gui:FindFirstChild("Stage", true)
	local area = stage and stage:FindFirstChild("HitArea")
	if not area then
		return false
	end
	overlay = piece("Frame", { Name = "ZegionCoach", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Position = UDim2.fromScale(0.5, 0.5), ZIndex = 20 }, area)
	arrowParts = {
		shaft = piece("Frame", { BackgroundColor3 = ARROW_COLOR, BackgroundTransparency = 0.15, ZIndex = 3 }, overlay),
		upper = wing(overlay, -54.16),
		lower = wing(overlay, 54.16),
	}
	badge = piece("TextLabel", { Size = UDim2.fromScale(0.05, 0.05), TextScaled = true, Font = Enum.Font.GothamBlack, TextColor3 = Color3.new(1, 1, 1), ZIndex = 5 }, overlay)
	Instance.new("UICorner", badge).CornerRadius = UDim.new(1, 0)
	return true
end

local function hideArrow()
	if arrowParts then
		for _, part in arrowParts do
			part.Visible = false
		end
	end
end
local function hideBadge()
	if badge then
		badge.Visible = false
	end
end

local function drawArrow(a, b, black)
	local from, to = square(a, black), square(b, black)
	local unit = (to - from).Unit
	local angle = math.deg(math.atan2(unit.Y, unit.X))
	local tail, neck = from + unit * 0.03, to - unit * 0.05
	local mid = (tail + neck) / 2
	arrowParts.shaft.Size = UDim2.fromScale((neck - tail).Magnitude, 0.022)
	arrowParts.shaft.Position = UDim2.fromScale(mid.X, mid.Y)
	local head, out = to - unit * 0.025, Vector2.new(-unit.Y, unit.X) * 0.018
	arrowParts.upper.Position = UDim2.fromScale(head.X - out.X, head.Y - out.Y)
	arrowParts.lower.Position = UDim2.fromScale(head.X + out.X, head.Y + out.Y)
	for _, part in arrowParts do
		part.Rotation = angle
		part.Visible = true
	end
end

local function drawBadge(name, at, black)
	local g, p = GRADES[name], square(at, black)
	badge.Text = g.mark
	badge.BackgroundColor3 = g.color
	badge.Position = UDim2.fromScale(math.clamp(p.X + 0.045, 0.025, 0.975), math.clamp(p.Y - 0.045, 0.025, 0.975))
	badge.Visible = true
end

-- coach ----------------------------------------------------------------------
local best_ = "-" -- strip and labels, written by the loop, shown by the Heartbeat
local eval_ = "-"
local lastRating = "-"
local reviewText = "Finish a game to see your review."

local function moveText(m)
	return m.a .. "-" .. m.b .. (m.promo and "=" .. string.upper(m.promo) or "")
end
local function evalText(found, side)
	local cp = side == "w" and found.score or -found.score -- shown for white, like every chess site
	if math.abs(cp) > Engine.MATE - 200 then
		return (cp > 0 and "+" or "-") .. "M" .. math.ceil((Engine.MATE - math.abs(cp)) / 2)
	end
	return string.format("%+.1f", cp / 100)
end

local function review(g, color)
	local counts, bad = {}, {}
	local function cancelled()
		return not running or game_ ~= g or not on.review
	end
	for ply = 1, g.last do
		local before = g.states[ply - 1]
		if before and before.side == color and g.moves[ply] then
			note = ("reviewing move %d of %d"):format((ply + 1) // 2, (g.last + 1) // 2)
			local r = g.grades[ply] or grade(g, ply, cancelled)
			if cancelled() then
				return false
			end
			if r then
				g.grades[ply] = r
				counts[r.name] = (counts[r.name] or 0) + 1
				if r.better and r.drop >= DROP_INACCURACY then
					bad[#bad + 1] = { ply = ply, r = r }
				end
			end
		end
	end
	local lines = {}
	for _, name in GRADE_ORDER do
		if counts[name] then
			lines[#lines + 1] = counts[name] .. " " .. string.lower(name)
		end
	end
	local text = #lines > 0 and table.concat(lines, ", ") or "No moves of yours were seen."
	table.sort(bad, function(x, y)
		return x.r.drop > y.r.drop
	end)
	for i = 1, math.min(#bad, WORST_SHOWN) do
		local m = bad[i]
		text ..= ("\nMove %d: %s%s, better was %s"):format((m.ply + 1) // 2, moveText(g.moves[m.ply]), GRADES[m.r.name].mark, moveText(m.r.better))
	end
	reviewText = text
	print("[phonk chess] review: " .. string.gsub(text, "\n", " | "))
	return true
end

local function coachStep()
	local g = game_
	local m = matchOf(g)
	if not g or not m then
		hideArrow()
		hideBadge()
		best_, eval_ = "-", "-"
		note = "waiting for a game"
		return
	end
	if not live(g) then
		hideArrow()
		hideBadge()
		best_, eval_ = "-", "-"
		if not g.over then
			note = "waiting for match data"
		elseif on.review and not g.reviewed then
			g.reviewed = review(g, m.color)
		else
			note = "game over"
		end
		return
	end

	local ply = g.last
	local state = g.states[ply]
	if not state or not ensureOverlay() then
		note = "waiting for the first move"
		return
	end
	local black, mine = m.color == "b", state.side == m.color
	local function cancelled()
		return g.last ~= ply or not live(g)
	end
	if g.shown ~= ply then -- a new position: what is on the board belongs to the old one
		g.shown = ply
		hideArrow()
		hideBadge()
		best_ = "-"
	end

	local function think()
		if g.found[ply] and g.found[ply].secs >= THINK then
			return
		end
		note = mine and "finding your best move" or "watching opponent's turn"
		local found = analyse(g, ply, THINK, cancelled)
		if found and not cancelled() then
			eval_ = evalText(found, state.side) .. " (depth " .. found.depth .. ")"
			if mine then
				print(("[phonk chess] best %d %s eval %s nodes %d"):format(ply, moveText(found), eval_, found.nodes))
			end
		end
	end
	local function rate()
		local byMe = not mine
		if g.grades[ply] or not (byMe and on.mine or not byMe and on.bot) then
			return
		end
		note = "rating the last move"
		local r = grade(g, ply, cancelled)
		if r then
			g.grades[ply] = r
			lastRating = (byMe and "You" or "Opponent") .. ": " .. moveText(g.moves[ply]) .. " " .. string.lower(r.name)
			print(("[phonk chess] rated %d %s (-%.1f%%)"):format(ply, lastRating, r.drop))
		end
	end
	-- your turn: the arrow is what you are waiting for. Opponent's turn: your own move's rating is
	if mine then
		if on.arrow then
			think()
		end
	else
		rate()
		think()
	end
	local found = g.found[ply]
	if cancelled() then
		return
	end
	if mine and on.arrow and found then
		best_ = moveText(found)
		drawArrow(found.a, found.b, black)
	else
		hideArrow()
		best_ = "-"
	end
	if mine then
		rate()
	end
	if cancelled() then
		return
	end
	local r = g.grades[ply]
	if r and (mine and on.bot or not mine and on.mine) then
		drawBadge(r.name, g.moves[ply].b, black)
	else
		hideBadge()
	end
	note = mine and "your move" or "opponent's move"
end

-- gui ------------------------------------------------------------------------
local PANEL_URL = "https://raw.githubusercontent.com/odessan/Zegion/main/panel_obsidian.lua"
local panel = loadstring(game:HttpGet(PANEL_URL))()
local Window, Library = panel({ game = "Phonk Chess", statusBar = true })
if not Window then
	conns[1]:Disconnect()
	return -- panel_obsidian.lua already said why
end

local Tab = Window:AddTab("Coach", "crown")
local Coach = Tab:AddLeftGroupbox("Coach", "crown")
local Review = Tab:AddRightGroupbox("After the game", "list")

local function toggle(group, idx, text, tip, key)
	group:AddToggle(idx, {
		Text = text,
		Tooltip = tip,
		Default = on[key],
		Callback = function(v)
			on[key] = v
		end,
	})
end
toggle(Coach, "Arrow", "Best move arrow", "Draws the engine's best move when it is your turn", "arrow")
toggle(Coach, "RateMine", "Rate my moves", "!! brilliant, ! great, * best, ok good, ?! inaccuracy, ? mistake, ?? blunder", "mine")
toggle(Coach, "RateBot", "Rate opponent's moves", "A ? or ?? on the opponent's move means there is something to punish", "bot")
Coach:AddSlider("Think", {
	Text = "Think time",
	Tooltip = "Longer finds stronger moves, shorter shows the arrow sooner",
	Default = THINK,
	Min = 0.5,
	Max = 5,
	Rounding = 1,
	Suffix = " s",
	Callback = function(v)
		THINK = v
	end,
})
local ratingLine = Coach:AddLabel("-", true)
toggle(Review, "Review", "Review my moves", "Rates your whole game once it is over. Works for games against people too", "review")
local reviewLine = Review:AddLabel(reviewText, true)

local nextStrip, shownRating, shownReview = 0, nil, nil
table.insert(
	conns,
	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		if now < nextStrip then
			return
		end
		nextStrip = now + 0.5
		pcall(Window.SetStatus, Window, { { "Best", best_ }, { "Eval", eval_ }, { "Now", note } })
		if shownRating ~= lastRating then
			shownRating = lastRating
			pcall(ratingLine.SetText, ratingLine, "Last rating: " .. lastRating)
		end
		if shownReview ~= reviewText then
			shownReview = reviewText
			pcall(reviewLine.SetText, reviewLine, reviewText)
		end
	end)
)

Window:SetStatusAction("Unload", function()
	Library:Unload()
end, true)
Window:AddSettingsTab("PhonkChess", {}) -- last, so the autoload finds every control

-- carry ----------------------------------------------------------------------
local CARRIED = { "Arrow", "RateMine", "RateBot", "Review", "Think" }
local function control(idx)
	return Library.Toggles[idx] or Library.Options[idx]
end
local queueNext = queue_on_teleport or queueonteleport
local queued = false
table.insert(
	conns,
	player.OnTeleport:Connect(function(_, place)
		if queued or not queueNext or place ~= game.PlaceId then
			return
		end
		queued = true
		local state = {}
		for _, idx in CARRIED do
			state[idx] = control(idx).Value
		end
		queueNext(("getgenv().phonkChessCarry = %q\nif not game:IsLoaded() then game.Loaded:Wait() end\n%s"):format(HttpService:JSONEncode(state), RUN_AGAIN))
	end)
)

local carry = getgenv().phonkChessCarry
getgenv().phonkChessCarry = nil
if carry then
	local ok, err = pcall(function()
		for idx, value in HttpService:JSONDecode(carry) do
			control(idx):SetValue(value)
		end
	end)
	print("[phonk chess] back after the server move" .. (ok and "" or ", switches lost: " .. tostring(err)))
end

-- close ----------------------------------------------------------------------
local function stopAll()
	running = false
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	if overlay then
		overlay:Destroy()
	end
end
Library:OnUnload(function()
	stopAll()
	getgenv().phonkChessStop = nil
end)
getgenv().phonkChessStop = function()
	stopAll()
	pcall(function()
		Library:Unload()
	end)
	getgenv().phonkChessStop = nil
end

-- start ----------------------------------------------------------------------
task.spawn(function()
	while running do
		if not lobby then
			lobby = findLobby() -- one heap scan; the table lives as long as the client does
			if not lobby then
				note = "waiting for the lobby to load"
				task.wait(3)
				continue
			end
		end
		local ok, err = pcall(function()
			adopt()
			coachStep()
		end)
		if not ok then
			warn("[phonk chess] " .. tostring(err))
			note = "error, see the console"
			task.wait(1)
		end
		task.wait(0.1)
	end
end)
print("[phonk chess] ready")