-- ---------------------------------------------------------------------------
-- NetwalkSolver — deduction + backtracking over tile orientations.
--
-- A tile is a 4-bit mask of the arms it has: N=1, E=2, S=4, W=8. The player
-- can only rotate tiles, so each cell's unknown is which rotation of its
-- shape it ends up in. The solver keeps, per cell, the list of rotations
-- still possible (a straight pipe has 2 distinct ones, a cross only 1) and
-- narrows them with three levels of deduction, each including the one below:
--
--   level 0  local: an arm can't point off the grid, and the arm on one side
--            of an edge must agree with its neighbour's.
--   level 1  loops: two cells already joined by placed pipes can't be
--            joined again.
--   level 2  ways out: a group of joined cells that is not the whole grid
--            must keep at least one way out. With one way out left, that
--            way is forced; an edge that would merge two groups into one
--            closed group (two dead ends facing each other, typically) is
--            forbidden.
--
-- The generator rates puzzles by the lowest level that cracks them.
-- countSolutions adds branching on top of level 2 and is what the tests use
-- to confirm, independently, that a puzzle has exactly one answer.
--
-- Pure Lua arithmetic on purpose (no `bit` module): this file also runs under
-- the test suite's plain Lua.
-- ---------------------------------------------------------------------------

-- The solver is built for K directions: K = 4 (squares: N, E, S, W) or
-- K = 6 (hexagons: E, SE, SW, W, NW, NE, game-common grid_topology's
-- order). FWD lists the directions in which each edge is looked at once.
local function build(K, FWD)
    local Solver = {}

    -- Direction d has bit BIT[d] = 2^(d-1); OPP[d] is the direction back.
    local BIT, OPP = {}, {}
    for d = 1, K do
        BIT[d] = d == 1 and 1 or BIT[d - 1] * 2   -- integers, not 2^d floats
        local half = math.floor(K / 2)
        OPP[d] = d > half and d - half or d + half
    end
    local TOP = BIT[K]
    local FULL = TOP * 2 - 1
    local FWD_SET = {}
    for _, d in ipairs(FWD) do FWD_SET[d] = true end

    -- HAS[mask + 1][d] = true when the mask has an arm in direction d.
    local HAS = {}
    for m = 0, FULL do
        HAS[m + 1] = {}
        for d = 1, K do
            HAS[m + 1][d] = math.floor(m / BIT[d]) % 2 == 1
        end
    end

    local function hasArm(mask, d) return HAS[mask + 1][d] end

    -- Rotating clockwise moves every arm one step round (N->E, E->S, S->W,
    -- W->N on squares; one sixth of a turn on hexagons).
    local function rotateCW(mask)
        return (mask * 2) % (FULL + 1) + math.floor(mask / TOP)
    end

    local function rotateCCW(mask)
        return math.floor(mask / 2) + (mask % 2) * TOP
    end

    -- The distinct orientations of a shape, in clockwise order from `mask`.
    local function rotations(mask)
        local out, seen, m = {}, {}, mask
        for _ = 1, K do
            if not seen[m] then
                seen[m] = true
                out[#out + 1] = m
            end
            m = rotateCW(m)
        end
        return out
    end

    local function armCount(mask)
        local n = 0
        for d = 1, K do if hasArm(mask, d) then n = n + 1 end end
        return n
    end

    Solver.K         = K
    Solver.BIT       = BIT
    Solver.OPP       = OPP
    Solver.hasArm    = hasArm
    Solver.rotateCW  = rotateCW
    Solver.rotateCCW = rotateCCW
    Solver.rotations = rotations
    Solver.armCount  = armCount

    -- ---------------------------------------------------------------------------
    -- Grid geometry. Cells are numbered 1..rows*cols in reading order;
    -- nb[i][d] is the neighbour of cell i in direction d, or false off the grid.
    -- ---------------------------------------------------------------------------

    local DR  = { -1, 0, 1, 0 }
    local DC  = { 0, 1, 0, -1 }

    local function neighbours(rows, cols)
        local nb = {}
        for r = 1, rows do
            for c = 1, cols do
                local i = (r - 1) * cols + c
                nb[i] = {}
                for d = 1, 4 do
                    local nr, nc = r + DR[d], c + DC[d]
                    if nr >= 1 and nr <= rows and nc >= 1 and nc <= cols then
                        nb[i][d] = (nr - 1) * cols + nc
                    else
                        nb[i][d] = false
                    end
                end
            end
        end
        return nb
    end
    Solver.neighbours = neighbours

    -- Edge state as seen from cell i: true (every candidate has the arm),
    -- false (none has it) or nil (still open).
    local function edgeState(cands, i, d)
        local list = cands[i]
        local on, off = true, true
        for k = 1, #list do
            if hasArm(list[k], d) then off = false else on = false end
        end
        if on then return true end
        if off then return false end
        return nil
    end

    -- Keep only cell i's candidates for which keep(mask) is true.
    -- Returns "empty" on contradiction, true when something was removed.
    local function filter(cands, i, keep)
        local list, out = cands[i], {}
        for k = 1, #list do
            if keep(list[k]) then out[#out + 1] = list[k] end
        end
        if #out == 0 then return "empty" end
        if #out ~= #list then
            cands[i] = out
            return true
        end
        return false
    end

    -- AND16[a + 1][b + 1] = a AND b for K-bit masks (no `bit` module here).
    local AND16 = {}
    for a = 0, FULL do
        AND16[a + 1] = {}
        for b = 0, FULL do
            local r = 0
            for d = 1, K do
                if HAS[a + 1][d] and HAS[b + 1][d] then r = r + BIT[d] end
            end
            AND16[a + 1][b + 1] = r
        end
    end

    -- Arms present in every candidate (all_on) and in at least one (any_on).
    local function summary(list)
        local all_on, any_on = FULL, 0
        for k = 1, #list do
            local m = list[k]
            all_on = AND16[all_on + 1][m + 1]
            any_on = any_on + m - AND16[any_on + 1][m + 1]   -- OR
        end
        return all_on, any_on
    end

    -- Level 1a: arc consistency between neighbouring cells, to a fixpoint.
    -- `start` lists the cells to look at first (default: every cell); the
    -- fixpoint does not depend on that order, only the work does. Same result
    -- as filtering each cell with edgeState() of its neighbours, but each
    -- cell's "arms always / ever present" summary is kept up to date instead of
    -- rescanning neighbour lists: this loop is most of the generator's time.
    local function propagateLocal(ctx, cands, start)
        local nb, n = ctx.nb, ctx.n
        local queue, queued = {}, {}
        local all_on, any_on = {}, {}
        for i = 1, n do all_on[i], any_on[i] = summary(cands[i]) end
        if start then
            for k = 1, #start do
                local i = start[k]
                if not queued[i] then queue[#queue + 1] = i; queued[i] = true end
            end
        else
            for i = 1, n do queue[i] = i; queued[i] = true end
        end
        local head, tail = 1, #queue
        while head <= tail do
            local i = queue[head]; head = head + 1
            queued[i] = false
            local nbi = nb[i]
            -- Arms cell i must have (req_on) and must not have (req_off).
            local req_on, req_off = 0, 0
            for d = 1, K do
                local j = nbi[d]
                if not j then
                    req_off = req_off + BIT[d]
                else
                    local od = OPP[d]
                    if HAS[all_on[j] + 1][od] then
                        req_on = req_on + BIT[d]
                    elseif not HAS[any_on[j] + 1][od] then
                        req_off = req_off + BIT[d]
                    end
                end
            end
            local list = cands[i]
            local out, kept = nil, 0
            for k = 1, #list do
                local m = list[k]
                local am = AND16[m + 1]
                if am[req_on + 1] == req_on and am[req_off + 1] == 0 then
                    kept = kept + 1
                    if out then out[kept] = m end
                elseif not out then
                    out = {}
                    for q = 1, kept do out[q] = list[q] end
                end
            end
            if kept == 0 then return false end
            if out then
                cands[i] = out
                all_on[i], any_on[i] = summary(out)
                for d = 1, K do
                    local j = nbi[d]
                    if j and not queued[j] then
                        tail = tail + 1
                        queue[tail] = j
                        queued[j] = true
                    end
                end
            end
        end
        return true
    end

    -- Groups of cells joined by placed (certain) pipes. Returns comp[i] (a root
    -- id), or nil when the placed pipes already close a loop.
    local function components(ctx, cands)
        local nb, n = ctx.nb, ctx.n
        local parent = {}
        for i = 1, n do parent[i] = i end
        local function find(x)
            while parent[x] ~= x do
                parent[x] = parent[parent[x]]
                x = parent[x]
            end
            return x
        end
        for i = 1, n do
            -- Forward directions only (east and south on squares), so each
            -- edge is looked at once.
            for _, d in ipairs(FWD) do
                local j = nb[i][d]
                if j and edgeState(cands, i, d) == true then
                    local a, b = find(i), find(j)
                    if a == b then return nil end
                    parent[a] = b
                end
            end
        end
        local comp = {}
        for i = 1, n do comp[i] = find(i) end
        return comp
    end

    -- Force the edge (i, d) on or off, from both sides. The two cells and
    -- their neighbours go on ctx.touched, so the next local pass only has to
    -- start from there.
    local function touch(ctx, i)
        local t, nb = ctx.touched, ctx.nb[i]
        t[#t + 1] = i
        for d = 1, K do
            if nb[d] then t[#t + 1] = nb[d] end
        end
    end

    local function forceEdge(ctx, cands, i, d, on)
        local j = ctx.nb[i][d]
        local res = filter(cands, i, function(m) return hasArm(m, d) == on end)
        if res == "empty" then return false end
        if res then touch(ctx, i) end
        if j then
            res = filter(cands, j, function(m) return hasArm(m, OPP[d]) == on end)
            if res == "empty" then return false end
            if res then touch(ctx, j) end
        end
        return true
    end

    -- One pass of the global rules. Returns ok, changed.
    local function globalPass(ctx, cands, level)
        local nb, n = ctx.nb, ctx.n
        local comp = components(ctx, cands)
        if not comp then return false, false end

        -- Loops: an open edge inside one group would close a cycle.
        local changed = false
        for i = 1, n do
            for _, d in ipairs(FWD) do
                local j = nb[i][d]
                if j and comp[i] == comp[j] and edgeState(cands, i, d) == nil then
                    if not forceEdge(ctx, cands, i, d, false) then return false, false end
                    changed = true
                end
            end
        end
        if changed or level < 2 then return true, changed end

        -- Ways out of each group: the open edges leaving it.
        local size, exits, last_exit, between = {}, {}, {}, {}
        for i = 1, n do
            local g = comp[i]
            size[g] = (size[g] or 0) + 1
            exits[g] = exits[g] or 0
        end
        for i = 1, n do
            for d = 1, K do
                local j = nb[i][d]
                if j and edgeState(cands, i, d) == nil then
                    local g, h = comp[i], comp[j]
                    exits[g] = exits[g] + 1
                    last_exit[g] = { i, d }
                    if FWD_SET[d] then
                        local key = g < h and (g * 65536 + h) or (h * 65536 + g)
                        between[key] = (between[key] or 0) + 1
                    end
                end
            end
        end
        for g, s in pairs(size) do
            if s < n then
                if exits[g] == 0 then return false, false end
                if exits[g] == 1 then
                    local e = last_exit[g]
                    if not forceEdge(ctx, cands, e[1], e[2], true) then return false, false end
                    changed = true
                end
            end
        end
        if changed then return true, true end

        -- Joining two groups: if the merged group would have no way out left
        -- (and isn't everything), the edge between them must stay empty. Placing
        -- the pipe also pins the two cells it touches, which can close their
        -- other open arms -- two dead ends facing each other is the usual case.
        -- Only applied when that edge is the sole link between the groups, so
        -- the count of what is left stays exact.
        local function openArms(i)
            local k = 0
            for d = 1, K do
                if nb[i][d] and edgeState(cands, i, d) == nil then k = k + 1 end
            end
            return k
        end
        -- Open arms of cell i other than d still possible once arm d is placed.
        local function openArmsWith(i, d)
            local possible = {}
            for _, m in ipairs(cands[i]) do
                if hasArm(m, d) then
                    for e = 1, K do
                        if e ~= d and hasArm(m, e) then possible[e] = true end
                    end
                end
            end
            local k = 0
            for e = 1, K do
                if possible[e] and nb[i][e] and edgeState(cands, i, e) == nil then k = k + 1 end
            end
            return k
        end
        for i = 1, n do
            for _, d in ipairs(FWD) do
                local j = nb[i][d]
                if j and edgeState(cands, i, d) == nil then
                    local g, h = comp[i], comp[j]
                    local key = g < h and (g * 65536 + h) or (h * 65536 + g)
                    if size[g] + size[h] < n and between[key] == 1 then
                        local left_g = exits[g] - openArms(i) + openArmsWith(i, d)
                        local left_h = exits[h] - openArms(j) + openArmsWith(j, OPP[d])
                        if left_g + left_h == 0 then
                            if not forceEdge(ctx, cands, i, d, false) then return false, false end
                            changed = true
                        end
                    end
                end
            end
        end
        return true, changed
    end

    -- Run deduction at `level` to a fixpoint. Returns false on contradiction.
    local function deduce(ctx, cands, level)
        local start = nil   -- first pass: every cell
        while true do
            if not propagateLocal(ctx, cands, start) then return false end
            ctx.touched = {}
            start = ctx.touched
            if level < 1 then return true end
            local ok, changed = globalPass(ctx, cands, level)
            if not ok then return false end
            if not changed then return true end
        end
    end

    local function copyCands(cands)
        local out = {}
        for i = 1, #cands do
            local src, dst = cands[i], {}
            for k = 1, #src do dst[k] = src[k] end
            out[i] = dst
        end
        return out
    end

    -- A full assignment is a solution when every arm meets an arm, nothing
    -- points off the grid, and the pipes form one tree over every cell.
    local function isTree(ctx, masks)
        local nb, n = ctx.nb, ctx.n
        local edges = 0
        for i = 1, n do
            for d = 1, K do
                local j = nb[i][d]
                local here = hasArm(masks[i], d)
                if not j then
                    if here then return false end
                elseif here ~= hasArm(masks[j], OPP[d]) then
                    return false
                elseif here and FWD_SET[d] then
                    edges = edges + 1
                end
            end
        end
        if edges ~= n - 1 then return false end
        local seen, stack, count = { [1] = true }, { 1 }, 0
        while #stack > 0 do
            local i = table.remove(stack)
            count = count + 1
            for d = 1, K do
                local j = nb[i][d]
                if j and not seen[j] and hasArm(masks[i], d) then
                    seen[j] = true
                    stack[#stack + 1] = j
                end
            end
        end
        return count == n
    end

    -- `nb` (optional): nb[i][d] for another grid (Solver.topologyNeighbours);
    -- the default is the classic square grid.
    local function newContext(rows, cols, nb)
        return { rows = rows, cols = cols, n = rows * cols, nb = nb or neighbours(rows, cols) }
    end

    -- Candidate lists are never changed in place (filtering builds a new
    -- list), so every cell of a given shape can start from one shared list.
    local ROTATIONS = {}
    for m = 0, FULL do ROTATIONS[m] = rotations(m) end

    local function initialCands(shapes)
        local cands = {}
        for i = 1, #shapes do cands[i] = ROTATIONS[shapes[i]] end
        return cands
    end

    -- shapes: flat list of masks (any rotation). Returns true when deduction at
    -- `level` alone pins every tile, plus the resulting masks.
    function Solver.solveByDeduction(shapes, rows, cols, level, nb)
        local ctx   = newContext(rows, cols, nb)
        local cands = initialCands(shapes)
        if not deduce(ctx, cands, level) then return false end
        local masks = {}
        for i = 1, ctx.n do
            if #cands[i] ~= 1 then return false end
            masks[i] = cands[i][1]
        end
        if not isTree(ctx, masks) then return false end
        return true, masks
    end

    -- The lowest deduction level (up to max_level) that pins every tile, or nil.
    -- Same answer as calling solveByDeduction at 0, 1, 2... in turn, but each
    -- level carries on from where the level below stopped instead of starting
    -- over: every rule only removes rotations that cannot be in any solution,
    -- and a higher level runs all the lower rules too, so it reaches the same
    -- fixpoint either way (cross-checked against the fresh runs on thousands of
    -- random trees). The generator rates every candidate tree with this.
    function Solver.rate(shapes, rows, cols, max_level, nb)
        local ctx   = newContext(rows, cols, nb)
        local cands = initialCands(shapes)
        for level = 0, max_level do
            if not deduce(ctx, cands, level) then return nil end
            local pinned = true
            for i = 1, ctx.n do
                if #cands[i] ~= 1 then pinned = false; break end
            end
            if pinned then
                local masks = {}
                for i = 1, ctx.n do masks[i] = cands[i][1] end
                if isTree(ctx, masks) then return level end
                return nil
            end
        end
        return nil
    end

    -- Number of solutions, stopping at `limit` (default 2). Second result: the
    -- first solution found, as a flat list of masks.
    function Solver.countSolutions(shapes, rows, cols, limit, nb)
        limit = limit or 2
        local ctx = newContext(rows, cols, nb)
        local count, first = 0, nil
        local function search(cands)
            if count >= limit then return end
            if not deduce(ctx, cands, 2) then return end
            local best, best_n = nil, 99
            for i = 1, ctx.n do
                local k = #cands[i]
                if k > 1 and k < best_n then best, best_n = i, k end
            end
            if not best then
                local masks = {}
                for i = 1, ctx.n do masks[i] = cands[i][1] end
                if isTree(ctx, masks) then
                    count = count + 1
                    if not first then first = masks end
                end
                return
            end
            for _, m in ipairs(cands[best]) do
                local nxt = copyCands(cands)
                nxt[best] = { m }
                search(nxt)
                if count >= limit then return end
            end
        end
        search(initialCands(shapes))
        return count, first
    end

    -- Is this full assignment of masks a solved network?
    function Solver.isSolved(masks, rows, cols, nb)
        return isTree(newContext(rows, cols, nb), masks)
    end
    return Solver
end

local Solver = build(4, { 2, 3 })
Solver.DR = { -1, 0, 1, 0 }
Solver.DC = { 0, 1, 0, -1 }

-- The solver for hexagonal tiles (6-bit masks).
Solver.hex = build(6, { 1, 2, 3 })

-- nb[i][d] for a game-common grid_topology (squares, hexagons, connected
-- edges): cell i's neighbour in direction d, or false. Directions follow
-- the topology's numbering, which is the solver's.
function Solver.topologyNeighbours(topo)
    local nb, cols = {}, topo.cols
    for r = 1, topo.rows do
        for c = 1, cols do
            local l = {}
            for d = 1, topo.ndirs do
                local nr, nc = topo:step(r, c, d)
                l[d] = nr and ((nr - 1) * cols + nc) or false
            end
            nb[(r - 1) * cols + c] = l
        end
    end
    return nb
end

return Solver
