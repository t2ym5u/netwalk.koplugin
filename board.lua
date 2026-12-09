-- ---------------------------------------------------------------------------
-- NetwalkBoard — game state and logic for Net (Simon Tatham's "Net").
--
-- The solution is a spanning tree of pipes over the grid, powered from a
-- source tile in the middle. Every tile was rotated at random; the player
-- rotates them back. Tiles are 4-bit arm masks (N=1, E=2, S=4, W=8, see
-- solver.lua), so the state is just tiles[r][c] plus a lock flag per cell.
--
-- Variants: hexagonal tiles (6-bit masks, E=1, SE=2, SW=4, W=8, NW=16,
-- NE=32, a tap turns them a sixth of a turn) and connected edges (a pipe
-- may leave one edge and come back on the opposite one). The neighbours
-- come from game-common's grid_topology; the classic board keeps the
-- solver's own square geometry, so its puzzles are dealt as before.
--
-- The win check never compares against the stored solution: any rotation of
-- the tiles that forms one loop-free network with no loose end wins. The
-- generator proves the solution unique anyway (see generate()), so in
-- practice the two agree; the stored one is only there for hints and for
-- "Show solution".
-- ---------------------------------------------------------------------------

local _dir = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"
local function lrequire(name)
    local key = _dir .. name
    if not package.loaded[key] then
        package.loaded[key] = assert(loadfile(_dir .. name .. ".lua"))()
    end
    return package.loaded[key]
end

local UndoStack = require("undo_stack")

local Timer     = require("timer")
local Hint      = require("hint")
local Topology  = require("grid_topology")
local Solver    = lrequire("solver")

local SIZES     = { 5, 7, 9, 11 }
local DEFAULT_N = 7

-- Deduction level that must crack a puzzle of each difficulty, and the level
-- that must NOT (so medium/hard really need the extra reasoning). See the
-- header of solver.lua for what each level knows.
--   easy    local rules only
--   medium  needs loop avoidance
--   hard    needs "a group must keep a way out" -- rare in random trees, so
--           the generator tries a while and then settles for medium-grade.
local LEVELS = {
    easy   = { solve = 0, beat = nil },
    medium = { solve = 1, beat = 0 },
    hard   = { solve = 2, beat = 1 },
}
local MAX_TRIES = 80

-- Board variants, in menu order. No hexagons with connected edges: measured
-- on 2026-11-30, 85-97 % of their random trees cannot be solved by
-- deduction alone and none needs only the local rules, so generation took
-- up to a third of a second on the Mac (about 8 s on a Kobo) and Easy did
-- not exist. (The board code still handles them: a hexagonal board with
-- connected edges gets one more row than its size when that is odd.)
local VARIANTS = {
    { id = "square",      kind = "square", wrap = false },
    { id = "square_wrap", kind = "square", wrap = true },
    { id = "hex",         kind = "hex",    wrap = false },
}
local VARIANT_BY_ID = { hex_wrap = { id = "hex_wrap", kind = "hex", wrap = true } }
for _, v in ipairs(VARIANTS) do VARIANT_BY_ID[v.id] = v end

-- The undo stack is saved with the game, so it is bounded like the rest of
-- the fleet's. Saves from before the bound may hold more moves: keep the
-- most recent UNDO_MAX.
local UNDO_MAX = 200
local function recentUndo(list)
    if type(list) ~= "table" or #list <= UNDO_MAX then return list end
    local out = {}
    for i = #list - UNDO_MAX + 1, #list do out[#out + 1] = list[i] end
    return out
end

local NetwalkBoard = {}
NetwalkBoard.__index = NetwalkBoard

function NetwalkBoard:new(opts)
    opts = opts or {}
    local n = opts.n or DEFAULT_N
    local variant = VARIANT_BY_ID[opts.variant or ""] and opts.variant or "square"
    local v = VARIANT_BY_ID[variant]
    local rows = (v.kind == "hex" and v.wrap and n % 2 == 1) and n + 1 or n
    local b = setmetatable({
        n             = n,
        rows          = rows,
        cols          = n,
        variant       = variant,
        difficulty    = opts.difficulty or "easy",
        tiles         = {},   -- tiles[r][c]    = current arm mask
        solution      = {},   -- solution[r][c] = solved arm mask
        locked        = {},   -- locked[r][c]   = true when the player pinned it
        src_r         = math.floor((rows + 1) / 2),
        src_c         = math.floor((n + 1) / 2),
        moves         = 0,
        hints_used    = 0,
        show_solution = false,
        selected      = nil,
        undo_stack    = UndoStack:new({ max_size = UNDO_MAX }),
        timer         = Timer:new(),
    }, self)
    b:_buildGeometry()
    return b
end

-- The solver for the tile shape, and nb[i][d] for the board (nil on the
-- classic board: the solver's own square grid).
function NetwalkBoard:_buildGeometry()
    local v = VARIANT_BY_ID[self.variant]
    self.grid = v.kind
    self.wrap = v.wrap
    self.S = v.kind == "hex" and Solver.hex or Solver
    self.topo = Topology.new{ kind = v.kind, rows = self.rows, cols = self.cols, wrap = v.wrap }
    self.nb = Solver.topologyNeighbours(self.topo)
    self.solver_nb = self.variant ~= "square" and self.nb or nil
end

-- Number of directions a tile can point to (4 or 6).
function NetwalkBoard:directions()
    return self.S.K
end

-- ---------------------------------------------------------------------------
-- Generation
-- ---------------------------------------------------------------------------

-- A random spanning tree grown outward from the source (randomised Prim:
-- each step adds one random edge from the tree to a cell outside it). This
-- gives the bushy, many-branched trees Net is known for. Returns flat masks.
-- `nb` and `S` (optional) give another grid and tile shape.
local function randomTree(n, src, nb, S, rows)
    S = S or Solver
    rows = rows or n
    nb = nb or Solver.neighbours(rows, n)
    local BIT, OPP = S.BIT, S.OPP
    local total = rows * n
    local masks, intree, frontier = {}, { [src] = true }, {}
    for i = 1, total do masks[i] = 0 end
    local function addFrontier(i)
        for d = 1, S.K do
            local j = nb[i][d]
            if j and not intree[j] then frontier[#frontier + 1] = { i, d } end
        end
    end
    addFrontier(src)
    local count = 1
    while count < total do
        local k = math.random(#frontier)
        local e = frontier[k]
        frontier[k] = frontier[#frontier]
        frontier[#frontier] = nil
        local i, d = e[1], e[2]
        local j = nb[i][d]
        if not intree[j] then
            masks[i] = masks[i] + BIT[d]
            masks[j] = masks[j] + BIT[OPP[d]]
            intree[j] = true
            count = count + 1
            addFrontier(j)
        end
    end
    return masks
end

-- Does this tree's puzzle land in the band asked for? Solving by deduction
-- also proves the solution unique (every rule only removes rotations that
-- cannot be part of any solution), so a puzzle that passes is unique.
-- Solver.rate runs the levels one after the other on the same state, so a
-- tree too easy for Hard costs one level-1 solve instead of a level-2 solve
-- plus a level-1 one (same verdicts as before, about twice as fast).
local function fits(self, masks, band, strict)
    local level = self.S.rate(masks, self.rows, self.cols, band.solve, self.solver_nb)
    if not level then return false end
    if strict and band.beat and level <= band.beat then return false end
    return true
end

-- on_progress (optional) is called with a 0..1 fraction between tries.
function NetwalkBoard:generate(difficulty, on_progress)
    self.difficulty = difficulty or self.difficulty
    local n    = self.n
    local rows, cols = self.rows, self.cols
    local band = LEVELS[self.difficulty] or LEVELS.easy
    local src  = (self.src_r - 1) * cols + self.src_c
    local S, nb = self.S, self.nb
    local function tree() return randomTree(n, src, self.solver_nb and nb, S, rows) end

    -- First pass: insist the puzzle needs the level it is rated at. The hard
    -- band is rare, so after MAX_TRIES accept anything one level easier that
    -- still needs more than local rules; last resort, any unique puzzle.
    local masks
    local function progress(k)
        if on_progress then on_progress(k / (2 * MAX_TRIES)) end
    end
    for k = 1, MAX_TRIES do
        progress(k)
        local t = tree()
        if fits(self, t, band, true) then masks = t; break end
    end
    if not masks and band.solve == 2 then
        for k = 1, MAX_TRIES do
            progress(MAX_TRIES + k)
            local t = tree()
            if fits(self, t, LEVELS.medium, true) then masks = t; break end
        end
    end
    while not masks do
        local t = tree()
        if fits(self, t, band, false) then masks = t end
    end

    self.tiles, self.solution, self.locked = {}, {}, {}
    for r = 1, rows do
        self.tiles[r], self.solution[r], self.locked[r] = {}, {}, {}
        for c = 1, cols do
            local m = masks[(r - 1) * cols + c]
            self.solution[r][c] = m
            -- Scramble: a random number of turns per tile.
            for _ = 1, math.random(0, S.K - 1) do m = S.rotateCW(m) end
            self.tiles[r][c] = m
            self.locked[r][c] = false
        end
    end
    -- Starting already solved would be a non-puzzle: turn one asymmetric
    -- tile (any non-cross tile has a rotation that differs).
    if self:isSolved() then
        local done = false
        for r = 1, rows do
            for c = 1, cols do
                local m = self.tiles[r][c]
                if not done and S.rotateCW(m) ~= m then
                    self.tiles[r][c] = S.rotateCW(m)
                    done = true
                end
            end
        end
    end

    self.moves         = 0
    self.hints_used    = 0
    self.show_solution = false
    self.selected      = nil
    self.undo_stack:clear()
    self.timer:reset()
    self.timer:start()
end

-- ---------------------------------------------------------------------------
-- Moves
-- ---------------------------------------------------------------------------

-- Rotate the tile at (r, c) a quarter turn (clockwise unless ccw). Locked
-- tiles and a finished board refuse. Returns true when the tile turned.
function NetwalkBoard:rotate(r, c, ccw)
    if self.show_solution or self:isSolved() then return false end
    if self.locked[r][c] then return false end
    local m = self.tiles[r][c]
    local turned = ccw and self.S.rotateCCW(m) or self.S.rotateCW(m)
    if turned == m then return false end   -- a cross looks the same every way
    self.undo_stack:push({ r = r, c = c, mask = m, locked = false })
    self.tiles[r][c] = turned
    self.moves = self.moves + 1
    self.selected = nil
    if not self.timer:isRunning() then self.timer:start() end
    if self:isSolved() then self.timer:stop() end
    return true
end

-- Lock marks are the player's notes ("this one is right"): they block
-- rotation and are undoable, but don't count as moves.
function NetwalkBoard:toggleLock(r, c)
    if self.show_solution or self:isSolved() then return false end
    self.undo_stack:push({ r = r, c = c, mask = self.tiles[r][c], locked = self.locked[r][c] })
    self.locked[r][c] = not self.locked[r][c]
    self.selected = nil
    return true
end

function NetwalkBoard:canUndo()
    return self.undo_stack:canUndo() and not self.show_solution and not self:isSolved()
end

function NetwalkBoard:undo()
    if not self:canUndo() then return false end
    local e = self.undo_stack:pop()
    if e.mask ~= self.tiles[e.r][e.c] and not e.hint then
        self.moves = math.max(0, self.moves - 1)
    end
    self.tiles[e.r][e.c]  = e.mask
    self.locked[e.r][e.c] = e.locked
    self.selected = nil
    return true
end

-- ---------------------------------------------------------------------------
-- Network state
-- ---------------------------------------------------------------------------

function NetwalkBoard:_flat(grid)
    local out, cols = {}, self.cols
    for r = 1, self.rows do
        for c = 1, cols do out[(r - 1) * cols + c] = grid[r][c] end
    end
    return out
end

-- Every arm meets an arm, nothing points off the grid, and the pipes form
-- one tree over every tile.
function NetwalkBoard:isSolved()
    if not self.tiles[1] then return false end
    return self.S.isSolved(self:_flat(self.tiles), self.rows, self.cols, self.solver_nb)
end

-- Cells reached from the source through arms that meet: powered[r][c].
-- `grid` defaults to the current tiles.
function NetwalkBoard:getPowered(grid)
    grid = grid or self.tiles
    local cols, S = self.cols, self.S
    local powered = {}
    for r = 1, self.rows do powered[r] = {} end
    local stack = { { self.src_r, self.src_c } }
    powered[self.src_r][self.src_c] = true
    local count = 1
    while #stack > 0 do
        local cell = table.remove(stack)
        local r, c = cell[1], cell[2]
        local nbi = self.nb[(r - 1) * cols + c]
        for d = 1, S.K do
            local j = nbi[d]
            local nr, nc = j and math.floor((j - 1) / cols) + 1, j and (j - 1) % cols + 1
            if j and not powered[nr][nc]
                    and S.hasArm(grid[r][c], d) and S.hasArm(grid[nr][nc], S.OPP[d]) then
                powered[nr][nc] = true
                count = count + 1
                stack[#stack + 1] = { nr, nc }
            end
        end
    end
    return powered, count
end

function NetwalkBoard:countPowered()
    local _, count = self:getPowered()
    return count
end

-- What the widget should draw: the solution while it is shown.
function NetwalkBoard:getDisplayTiles()
    return self.show_solution and self.solution or self.tiles
end

function NetwalkBoard:isShowingSolution()
    return self.show_solution
end

function NetwalkBoard:toggleSolution()
    self.show_solution = not self.show_solution
    self.selected = nil
end

function NetwalkBoard:setSelection(r, c)
    self.selected = { r = r, c = c }
end

-- ---------------------------------------------------------------------------
-- Hints
--
-- A tile counts as "answered" once the player has locked it, or once it
-- already sits the right way: the hint then points at a tile that is still
-- wrong, or at a locked tile that is wrong (a mistake, which it unlocks).
-- Masks are compared, not rotation counts, so a straight pipe turned 180°
-- is as right as the stored one.
-- ---------------------------------------------------------------------------

-- Set a tile to `mask` and lock it, as one undoable step (not a move).
function NetwalkBoard:_hintSet(r, c, mask)
    self.undo_stack:push({ r = r, c = c, mask = self.tiles[r][c],
                           locked = self.locked[r][c], hint = true })
    self.tiles[r][c]  = mask
    self.locked[r][c] = true
    if self:isSolved() then self.timer:stop() end
    return true
end

function NetwalkBoard:_hintUnlock(r, c)
    self.undo_stack:push({ r = r, c = c, mask = self.tiles[r][c],
                           locked = self.locked[r][c], hint = true })
    self.locked[r][c] = false
    return true
end

Hint.install(NetwalkBoard, {
    getUser = function(b, r, c)
        local m = b.tiles[r][c]
        if b.locked[r][c] or m == b.solution[r][c] then return m end
        return nil
    end,
    getSolution = function(b, r, c) return b.solution[r][c] end,
    setCell     = function(b, r, c, v) return b:_hintSet(r, c, v) end,
    clearCell   = function(b, r, c) return b:_hintUnlock(r, c) end,
})

-- ---------------------------------------------------------------------------
-- Persistence
-- ---------------------------------------------------------------------------

function NetwalkBoard:serialize()
    -- Timer:serialize stops the clock to bank the elapsed time; keep it
    -- running, since saving happens after every move.
    local timer = self.timer:serialize()
    if timer.was_running then self.timer:start() end
    local locked = {}
    for r = 1, self.rows do
        for c = 1, self.cols do
            locked[(r - 1) * self.cols + c] = self.locked[r][c] and 1 or 0
        end
    end
    return {
        n          = self.n,
        variant    = self.variant,
        difficulty = self.difficulty,
        tiles      = self:_flat(self.tiles),
        solution   = self:_flat(self.solution),
        locked     = locked,
        moves      = self.moves,
        hints_used = self.hints_used,
        timer      = timer,
        undo       = self.undo_stack:serialize(),
    }
end

function NetwalkBoard:load(data)
    if type(data) ~= "table" or type(data.tiles) ~= "table"
            or type(data.solution) ~= "table" or not data.n then
        return false
    end
    -- Saves from before the variants have none: the classic board.
    local shape = NetwalkBoard:new{ n = data.n, variant = data.variant }
    local rows, cols = shape.rows, shape.cols
    if #data.tiles ~= rows * cols or #data.solution ~= rows * cols then return false end
    self.n, self.rows, self.cols, self.variant = shape.n, rows, cols, shape.variant
    self:_buildGeometry()
    self.src_r, self.src_c = shape.src_r, shape.src_c
    self.difficulty = data.difficulty or self.difficulty
    self.tiles, self.solution, self.locked = {}, {}, {}
    for r = 1, rows do
        self.tiles[r], self.solution[r], self.locked[r] = {}, {}, {}
        for c = 1, cols do
            local i = (r - 1) * cols + c
            self.tiles[r][c]    = data.tiles[i]
            self.solution[r][c] = data.solution[i]
            self.locked[r][c]   = (data.locked and data.locked[i] == 1) or false
        end
    end
    self.moves         = data.moves or 0
    self.hints_used    = data.hints_used or 0
    self.show_solution = false
    self.selected      = nil
    self.timer         = Timer:new()
    if data.timer then self.timer:load(data.timer) end
    self.undo_stack:load(recentUndo(data.undo))
    return true
end

NetwalkBoard.SIZES     = SIZES
NetwalkBoard.DEFAULT_N = DEFAULT_N
NetwalkBoard.LEVELS    = LEVELS
NetwalkBoard.VARIANTS  = VARIANTS
NetwalkBoard.randomTree = randomTree

return NetwalkBoard
