local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

package.preload["gettext"] = function()
    return setmetatable({}, { __call = function(_, s) return s end })
end
package.path = DIR .. "common/?.lua;" .. DIR .. "?.lua;" .. package.path

-- Board variants: hexagonal tiles and connected edges. Each must deal a
-- unique puzzle solved by deduction at its level, keep its stored solution
-- solved, turn tiles the right number of steps, and save and load.
describe("Net variants", function()
    local Board, Solver

    setup(function()
        Board  = dofile(DIR .. "board.lua")
        Solver = dofile(DIR .. "solver.lua")
    end)

    local function newBoard(n, variant, diff, seed)
        math.randomseed(seed or 1)
        local b = Board:new{ n = n, variant = variant }
        b:generate(diff)
        return b
    end

    it("hex tiles have six directions and turn back after six steps", function()
        local S = Solver.hex
        assert.are.equal(6, S.K)
        local m = 1 + 4 + 16   -- E, SW, NW
        assert.are.equal(2 + 8 + 32, S.rotateCW(m))
        local k = m
        for _ = 1, 6 do k = S.rotateCW(k) end
        assert.are.equal(m, k)
        assert.are.equal(m, S.rotateCCW(S.rotateCW(m)))
        assert.are.equal(2, #S.rotations(m))
        assert.are.equal(6, #S.rotations(1))
        assert.are.equal(4, S.OPP[1])
    end)

    it("every variant deals a unique puzzle, solved by its stored solution", function()
        for _, v in ipairs(Board.VARIANTS) do
            for _, n in ipairs({ 5, 7 }) do
                for _, d in ipairs({ "easy", "medium", "hard" }) do
                    local b = newBoard(n, v.id, d, n)
                    assert.is_false(b:isSolved())
                    local shapes = b:_flat(b.tiles)
                    local count = b.S.countSolutions(shapes, b.rows, b.cols, 2, b.solver_nb)
                    assert.are.equal(1, count, v.id .. " " .. n .. " " .. d)
                    b.tiles = b.solution
                    assert.is_true(b:isSolved())
                    assert.are.equal(b.rows * b.cols, b:countPowered())
                end
            end
        end
    end)

    it("Easy needs only the local rules, Hard more than Easy, on average", function()
        for _, v in ipairs(Board.VARIANTS) do
            local sum = { easy = 0, hard = 0 }
            for seed = 1, 4 do
                for _, d in ipairs({ "easy", "hard" }) do
                    local b = newBoard(7, v.id, d, seed)
                    local level = b.S.rate(b:_flat(b.solution), b.rows, b.cols, 2, b.solver_nb)
                    if d == "easy" then assert.are.equal(0, level, v.id) end
                    sum[d] = sum[d] + level
                end
            end
            assert.is_true(sum.hard > sum.easy, v.id)
        end
    end)

    it("connected edges let pipes cross the border", function()
        local crossing = false
        for seed = 1, 5 do
            local b = newBoard(5, "square_wrap", "easy", seed)
            for r = 1, b.rows do
                if Solver.hasArm(b.solution[r][1], 4) then crossing = true end
            end
        end
        assert.is_true(crossing)
    end)

    it("a tap turns a hex tile a sixth of a turn", function()
        local b = newBoard(5, "hex", "easy", 3)
        for r = 1, b.rows do
            for c = 1, b.cols do
                local m = b.tiles[r][c]
                if Solver.hex.rotateCW(m) ~= m then
                    assert.is_true(b:rotate(r, c))
                    assert.are.equal(Solver.hex.rotateCW(m), b.tiles[r][c])
                    return
                end
            end
        end
    end)

    it("saves and loads the variant; a save from before the variants is classic", function()
        local b = newBoard(7, "hex", "medium", 2)
        b:rotate(1, 1)
        local b2 = Board:new()
        assert.is_true(b2:load(b:serialize()))
        assert.are.equal("hex", b2.variant)
        assert.are.equal(6, b2:directions())
        assert.are.same(b.tiles, b2.tiles)

        local old = newBoard(5, nil, "easy", 1):serialize()
        old.variant = nil
        local b3 = Board:new{ variant = "hex" }
        assert.is_true(b3:load(old))
        assert.are.equal("square", b3.variant)
        assert.are.equal(4, b3:directions())
    end)

    it("the same seed deals the same variant board", function()
        local a = newBoard(7, "square_wrap", "hard", 9)
        local b = newBoard(7, "square_wrap", "hard", 9)
        assert.are.same(a.tiles, b.tiles)
    end)
end)
