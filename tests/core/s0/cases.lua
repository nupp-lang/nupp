-- The cases run.lua selects and runs: IR text (nupp.compiler.backend.reader),
-- runs of integer arguments with the result each must give, and what the
-- selected code must or must not contain. `inspect` is run.lua's.
return function(inspect)
    local arm = inspect.arm

    -- A callee for the cases that need values to live across a call.
    local identity = [[
function %identity(i64) -> i64 tail {
block0(v0: i64):
    return v0
}
]]

    -- A sum of the first `count` of 1,024 words, `repeats` times over (at
    -- least once), each sum added to the answer. Word i holds (i + 1) *
    -- 0x100000001, so a lane that kept only its low half would show. The
    -- vector form sums two lanes at a time while two words remain, then
    -- hands the scalar loop, the same one, what is left; `vector = false`
    -- gives the scalar loop the whole count.
    local SUM_WORDS = 1024
    local SUM_WORD = 0x100000001

    local vectorLoop = [[
    v21 = vsplat.i64x2 0
    v22 = iconst.i64 0
    brif v17, block4(v22, v21), block5(v21)
block4(v23: i64, v24: v128):
    v25 = vload.i64x2 v2, v23
    v26 = vbin.i64x2 add v24, v25
    v27 = iconst.i64 16
    v28 = iadd v23, v27
    v29 = icmp ult v28, v17
    brif v29, block4(v28, v26), block5(v26)
block5(v30: v128):
    v31 = vreduce.i64x2 add v30
    jump block6(v15, v31)
]]
    local scalarStart = [[
    v22 = iconst.i64 0
    jump block6(v15, v22)
]]

    local function sum(name, vector)
        return (
            [[
function %%%s(i64, i64) -> i64 tail {
    ss0 = explicit_slot %d, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    v3 = iconst.i64 0
    jump block1(v3)
block1(v4: i64):
    v5 = iconst.i64 1
    v6 = iadd v4, v5
    v7 = iconst.i64 %d
    v8 = imul v6, v7
    v9 = iconst.i64 3
    v10 = ishl v4, v9
    v11 = iadd v2, v10
    store v8, v11
    v12 = iconst.i64 %d
    v13 = icmp ult v6, v12
    brif v13, block1(v6), block2()
block2():
    v14 = iconst.i64 %d
    v15 = band v0, v14
    v16 = iconst.i64 3
    v17 = ishl v15, v16
    v18 = iconst.i64 0
    jump block3(v1, v18)
block3(v19: i64, v20: i64):
%sblock6(v32: i64, v33: i64):
    v34 = icmp ult v32, v0
    brif v34, block7(), block8()
block7():
    v35 = iconst.i64 3
    v36 = ishl v32, v35
    v37 = iadd v2, v36
    v38 = load.i64 v37
    v39 = iadd v33, v38
    v40 = iconst.i64 1
    v41 = iadd v32, v40
    jump block6(v41, v39)
block8():
    v42 = iadd v20, v33
    v43 = iconst.i64 1
    v44 = isub v19, v43
    brif v44, block3(v44, v42), block9()
block9():
    return v42
}
]]
        ):format(name, SUM_WORDS * 8, SUM_WORD, SUM_WORDS, vector and -2 or 0, vector and vectorLoop or scalarStart)
    end

    -- What `sum` answers (wrapping, as the code does).
    local function summed(count, repeats)
        return repeats * SUM_WORD * (count * (count + 1) // 2)
    end

    local sumRuns = {}
    for _, count in ipairs({0, 1, 2, 3, 17, SUM_WORDS}) do
        sumRuns[#sumRuns + 1] = {args = {count, 1}, result = summed(count, 1)}
    end
    sumRuns[#sumRuns + 1] = {args = {17, 3}, result = summed(17, 3)}

    return {
        {
            name = "leaf",
            text = [[
function %leaf(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iadd v0, v1
    return v2
}
]],
            runs = {{args = {2, 40}, result = 42}, {args = {-1, 1}, result = 0}},
            check = function(codes)
                -- A function that calls nothing leaves LR where it is.
                assert(codes.leaf.words[1] ~= arm.str(8, 30, 23, 0), "leaf saves LR")
            end
        },
        {
            -- A block that stores its parameter on entry (it lives across
            -- a call) and only jumps on is still entered: branches to it
            -- were once sent past it, and the call's result added garbage.
            name = "parameterstore",
            text = identity
            .. [[
function %merge(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = iconst.i64 1
    v3 = iconst.i64 2
    brif v0, block1(v2), block2(v3)
block1(v10: i64):
    jump block3(v10)
block2(v11: i64):
    jump block3(v11)
block3(v4: i64):
    jump block4(v4)
block4(v5: i64):
    v6 = call fn0(v1)
    v7 = iadd v5, v6
    return v7
}
]],
            runs = {{args = {1, 100}, result = 101}, {args = {0, 100}, result = 102}}
        },
        {
            -- Saving lazily (the function dispatches by a tail call), a
            -- value live across a call is stored at the call, so the path
            -- that calls nothing stores nothing.
            name = "lazystore",
            text = identity
            .. [[
function %lazy(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    brif v0, block1(), block2()
block1():
    v2 = call fn0(v1)
    v3 = iadd v2, v1
    return_call fn0(v3)
block2():
    return_call fn0(v1)
}
]],
            runs = {{args = {1, 5}, result = 10}, {args = {0, 7}, result = 7}},
            check = function(codes)
                for _, word in ipairs(codes.lazy.words) do
                    assert(not inspect.isFrameStore(word), "stores to the frame before its first branch")
                    if inspect.isConditionalBranch(word) then
                        break
                    end
                end
            end
        },
        {
            -- Saving lazily, literals their readers take as immediates are
            -- live across the second call and made by no instruction,
            -- more of them than the registers a call preserves.
            name = "foldedacross",
            text = identity
            .. [[
function %folded(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = call fn0(v1)
    v3 = iconst.i64 1
    v4 = iconst.i64 2
    v5 = iconst.i64 3
    v6 = iconst.i64 4
    v7 = iconst.i64 5
    v8 = iconst.i64 6
    v9 = iconst.i64 7
    v10 = iconst.i64 8
    v11 = iadd v2, v3
    v12 = iadd v11, v4
    v13 = iadd v12, v5
    v14 = iadd v13, v6
    v15 = iadd v14, v7
    v16 = iadd v15, v8
    v17 = iadd v16, v9
    v18 = iadd v17, v10
    v19 = call fn0(v18)
    v20 = iadd v19, v3
    v21 = iadd v20, v4
    v22 = iadd v21, v5
    v23 = iadd v22, v6
    v24 = iadd v23, v7
    v25 = iadd v24, v8
    v26 = iadd v25, v9
    v27 = iadd v26, v10
    v28 = iadd v27, v0
    return_call fn0(v28)
}
]],
            runs = {{args = {1, 5}, result = 78}, {args = {-72, 0}, result = 0}}
        },
        {
            -- An `or` merged through a block parameter branches directly.
            name = "threading",
            text = [[
function %either(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iconst.i64 10
    v3 = icmp ult v0, v2
    brif v3, block2(v3), block1()
block1():
    v4 = icmp ult v1, v2
    jump block2(v4)
block2(v5: i8):
    brif v5, block3(), block4()
block3():
    v6 = iconst.i64 1
    return v6
block4():
    v7 = iconst.i64 0
    return v7
}
]],
            runs = {{args = {3, 50}, result = 1}, {args = {50, 3}, result = 1}, {args = {50, 50}, result = 0}},
            check = function(codes)
                assert(
                    inspect.count(codes, "either", inspect.isConditionalSet) == 0,
                    "a comparison is set and tested again"
                )
                -- Both comparisons take the literal as an immediate.
                assert(inspect.count(codes, "either", inspect.isMoveWide) == 2, "makes the literal both take")
            end
        },
        {
            -- Two loads of neighbouring words from one base are one pair.
            name = "loadpair",
            text = [[
function %pairs(i64, i64) -> i64 tail {
    ss0 = explicit_slot 16, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    store v0, v2
    store v1, v2+8
    v3 = load.i64 v2
    v4 = load.i64 v2+8
    v5 = isub v3, v4
    return v5
}
]],
            runs = {{args = {50, 8}, result = 42}},
            check = function(codes)
                assert(inspect.count(codes, "pairs", inspect.isLoadPair) == 1, "the loads are not paired")
            end
        },
        {
            -- A shift feeding an add is the add's shifted operand; a multiply
            -- by a power of two is a shift.
            name = "shifts",
            text = [[
function %shifts(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iconst.i64 4
    v3 = ishl v1, v2
    v4 = iadd v0, v3
    v5 = iconst.i64 8
    v6 = imul v4, v5
    return v6
}
]],
            runs = {{args = {1, 2}, result = 264}, {args = {-3, 1}, result = 104}},
            check = function(codes)
                assert(inspect.count(codes, "shifts", inspect.isMultiply) == 0, "a power of two is multiplied")
                assert(inspect.count(codes, "shifts", inspect.isShiftImmediate) == 1, "the shift is not fused")
            end
        },
        {
            -- Adding zero selects as nothing.
            name = "addzero",
            text = [[
function %addzero(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iconst.i64 0
    v3 = iadd v0, v2
    v4 = iadd v3, v1
    return v4
}
]],
            runs = {{args = {40, 2}, result = 42}},
            check = function(codes)
                assert(inspect.count(codes, "addzero", inspect.isAddZero) == 0, "adds zero")
            end
        },
        {
            -- A value dead on one path does not hold its register there:
            -- the fast path computes the next argument into x0 itself,
            -- though x0's first value is used again on the slow path after.
            name = "holes",
            text = identity
            .. [[
function %holes(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    brif v1, block1(), block2()
block1():
    v2 = iconst.i64 16
    v3 = iadd v0, v2
    return_call fn0(v3)
block2():
    v4 = call fn0(v0)
    v5 = iadd v4, v0
    return v5
}
]],
            runs = {{args = {5, 1}, result = 21}, {args = {5, 0}, result = 10}},
            check = function(codes)
                assert(inspect.count(codes, "holes", inspect.isMoveToFirst) == 0, "moves into x0 before the tail call")
            end
        },
        {
            -- A copy between two indexed words is a load and a store, each
            -- with the scaled index in its address: the load of the stored
            -- value, though nearer the store, is not the store's address.
            name = "indexedcopy",
            text = [[
function %copy(i64, i64, i64) -> i64 tail {
    ss0 = explicit_slot 32, align = 16
block0(v0: i64, v1: i64, v2: i64):
    v3 = stack_addr.i64 ss0
    store v2, v3+8
    v4 = iconst.i64 8
    v5 = imul v1, v4
    v6 = iadd v3, v5
    v7 = load.i64 v6
    v8 = imul v0, v4
    v9 = iadd v3, v8
    store v7, v9
    v10 = load.i64 v3
    return v10
}
]],
            runs = {{args = {0, 1, 42}, result = 42}},
            check = function(codes)
                assert(inspect.count(codes, "copy", inspect.isAddShifted) == 0, "an indexed address is added apart")
            end
        },
        {
            -- A table indexed by a byte (a dispatch on an opcode) is one
            -- load with the scaled index in its address.
            name = "indexeddispatch",
            text = [[
function %table(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
block0(v0: i64, v1: i64):
    v5 = load.i64 v0
    v6 = uload8.i64 v1
    v7 = iconst.i64 3
    v8 = ishl v6, v7
    v9 = iadd v5, v8
    v10 = load.i64 v9
    return_call_indirect sig0, v10(v1)
}
]],
            runs = {},
            check = function(codes)
                assert(inspect.count(codes, "table", inspect.isShiftImmediate) == 0, "the index is shifted apart")
            end
        },
        {
            -- A shift reaches the add it feeds past a load whose address was
            -- fused into it: a fused add writes no register of its own. Nor
            -- does the literal shift amount, which the allocator may have
            -- placed where that load writes.
            name = "shiftpastfused",
            text = [[
function %pastfused(i64, i64) -> i64 tail {
    ss0 = explicit_slot 16, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    store v0, v2
    store v1, v2+8
    v3 = load.i64 v2
    v4 = iconst.i64 4
    v5 = ishl v3, v4
    v6 = iconst.i64 8
    v7 = iadd v2, v6
    v8 = load.i64 v7
    v9 = iadd v8, v5
    return v9
}
]],
            runs = {{args = {2, 3}, result = 35}},
            check = function(codes)
                assert(inspect.count(codes, "pastfused", inspect.isShiftImmediate) == 0, "the shift is not fused")
            end
        },
        {
            -- The same, from an argument's fields: base + 48 shifted, added
            -- to base + 40, as a code-end bound is.
            name = "shiftpastfieldload",
            text = [[
function %fields(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iconst.i64 48
    v3 = iadd v0, v2
    v4 = load.i64 v3
    v5 = iconst.i64 4
    v6 = ishl v4, v5
    v7 = iconst.i64 40
    v8 = iadd v0, v7
    v9 = load.i64 v8
    v10 = iadd v9, v6
    v11 = icmp ult v1, v10
    brif v11, block1(v6), block2(v6)
block1(v12: i64):
    return v10
block2(v13: i64):
    return v1
}
]],
            runs = {},
            check = function(codes)
                assert(inspect.count(codes, "fields", inspect.isShiftImmediate) == 0, "the shift is not fused")
            end
        },
        {
            -- Checks that fail the same way share one failing block, though
            -- each passes on different (unread) values: the second check's
            -- branch goes where the first's does.
            name = "sharedfailure",
            text = identity
            .. [[
function %checks(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = iconst.i64 10
    v3 = icmp uge v0, v2
    brif v3, block1(v0), block2()
block1(v4: i64):
    v5 = iconst.i64 7
    v6 = call fn0(v5)
    return v6
block2():
    v7 = icmp uge v1, v2
    brif v7, block3(v0, v1), block4()
block3(v8: i64, v9: i64):
    v10 = iconst.i64 7
    v11 = call fn0(v10)
    return v11
block4():
    v12 = iadd v0, v1
    return v12
}
]],
            runs = {{args = {1, 2}, result = 3}, {args = {11, 2}, result = 7}, {args = {1, 12}, result = 7}},
            check = function(codes)
                assert(inspect.count(codes, "checks", inspect.isBranchLink) == 1, "the failing block is selected twice")
                assert(
                    inspect.count(codes, "checks", inspect.isConditionalCompare) == 1,
                    "the second check is not chained"
                )
            end
        },
        {
            -- An index bounded and then used (index + 1, twice) is computed
            -- once: the successor reuses what its sole predecessor made. Each
            -- `1` is a literal of its own.
            name = "common",
            text = [[
function %common(i64, i64) -> i64 tail {
    ss0 = explicit_slot 32, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    store v1, v2+16
    v3 = iconst.i64 1
    v4 = iadd v0, v3
    v5 = iconst.i64 4
    v6 = icmp uge v4, v5
    brif v6, block1(), block2()
block1():
    v7 = iconst.i64 0
    return v7
block2():
    v13 = iconst.i64 1
    v8 = iadd v0, v13
    v9 = iconst.i64 8
    v10 = imul v8, v9
    v11 = iadd v2, v10
    v12 = load.i64 v11
    return v12
}
]],
            runs = {{args = {1, 42}, result = 42}, {args = {3, 42}, result = 0}},
            check = function(codes)
                assert(inspect.count(codes, "common", inspect.isAddImmediateOne) == 1, "index + 1 is computed twice")
            end
        },
        {
            -- A small leaf returning from two places (a header check, as
            -- cellHeader makes) is inlined: no call, no saves around it.
            name = "inlined",
            inline = true,
            text = [[
function %header(i64) -> i64 tail {
block0(v0: i64):
    v1 = iconst.i64 -4
    v2 = band v0, v1
    v3 = icmp eq v2, v0
    brif v3, block1(), block2()
block1():
    v4 = iconst.i64 3
    v5 = band v0, v4
    v6 = iadd v0, v5
    return v6
block2():
    v7 = iconst.i64 0
    return v7
}
function %caller(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %header sig0
block0(v0: i64, v1: i64):
    v2 = call fn0(v0)
    v3 = iconst.i64 0
    v4 = icmp eq v2, v3
    brif v4, block1(), block2()
block1():
    return v1
block2():
    v5 = iadd v2, v1
    return v5
}
]],
            runs = {{args = {8, 1}, result = 9}, {args = {9, 5}, result = 5}, {args = {0, 7}, result = 7}},
            check = function(codes)
                assert(inspect.count(codes, "caller", inspect.isBranchLink) == 0, "the leaf is still called")
                -- The check's zero goes straight to the zero path.
                assert(inspect.count(codes, "caller", inspect.isBranch) == 0, "a known zero is tested again")
            end
        },
        {
            -- A mask with its high bits set (-4, ~3) is a logical immediate.
            name = "negativemask",
            text = [[
function %mask(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iconst.i64 -4
    v3 = band v0, v2
    v4 = iconst.i64 0x7fff000000000000
    v5 = band v1, v4
    v6 = iadd v3, v5
    return v6
}
]],
            runs = {{args = {7, 0}, result = 4}, {args = {-1, -1}, result = 0x7ffefffffffffffc}},
            check = function(codes)
                assert(inspect.count(codes, "mask", inspect.isMoveWide) == 0, "a mask is made in a register")
            end
        },
        {
            -- Values saved across a call where they are saved lazily (the
            -- function dispatches by a tail call) are saved and reloaded in
            -- pairs.
            name = "pairedsaves",
            text = identity
            .. [[
function %saves(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = iconst.i64 3
    v3 = iadd v0, v2
    v4 = call fn0(v1)
    v5 = iadd v4, v0
    v6 = iadd v5, v1
    v7 = iadd v6, v3
    return_call fn0(v7)
}
]],
            runs = {{args = {10, 20}, result = 63}},
            check = function(codes)
                assert(inspect.count(codes, "saves", inspect.isStorePair) == 1, "the saves are not paired")
            end
        },
        {
            -- A field loaded again with no store or call between is the
            -- first load's value; after a store it is loaded afresh.
            name = "loadagain",
            text = [[
function %again(i64, i64) -> i64 tail {
    ss0 = explicit_slot 16, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    store v0, v2
    v3 = load.i64 v2
    v4 = iconst.i64 6
    v5 = icmp eq v3, v4
    brif v5, block1(), block2()
block1():
    v6 = iconst.i64 1
    return v6
block2():
    v7 = load.i64 v2
    v8 = iconst.i64 9
    v9 = icmp eq v7, v8
    brif v9, block3(), block4()
block3():
    v10 = iconst.i64 2
    return v10
block4():
    store v1, v2
    v11 = load.i64 v2
    return v11
}
]],
            runs = {{args = {6, 0}, result = 1}, {args = {9, 0}, result = 2}, {args = {4, 33}, result = 33}},
            check = function(codes)
                assert(inspect.count(codes, "again", inspect.isLoad64) == 2, "a field is loaded again unchanged")
            end
        },
        {
            -- Saving where values are made (no tail call), a value reloaded
            -- after a call stays current through the blocks after it.
            name = "currentafter",
            text = identity
            .. [[
function %after(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = call fn0(v1)
    v3 = iconst.i64 1
    v4 = icmp eq v0, v3
    brif v4, block1(), block2()
block1():
    return v2
block2():
    v5 = iconst.i64 2
    v6 = icmp eq v0, v5
    brif v6, block3(), block4()
block3():
    v7 = iadd v2, v2
    return v7
block4():
    v8 = iconst.i64 3
    v9 = icmp eq v0, v8
    brif v9, block5(), block6()
block5():
    v10 = iadd v2, v0
    return v10
block6():
    return v0
}
]],
            runs = {
                {args = {1, 5}, result = 5},
                {args = {2, 5}, result = 10},
                {args = {3, 5}, result = 8},
                {args = {4, 5}, result = 4}
            },
            check = function(codes)
                assert(inspect.count(codes, "after", inspect.isFrameLoad) <= 2, "a value is reloaded in each block")
            end
        },
        {
            -- Saving where values are made, the parameters a call later
            -- crosses are stored on entry and stay current in the checks
            -- before the call: nothing reloads them there.
            name = "currentbefore",
            text = identity
            .. [[
function %before(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = iconst.i64 0
    v3 = icmp eq v0, v2
    brif v3, block1(), block2()
block1():
    return v2
block2():
    v4 = iconst.i64 8
    v5 = icmp ult v1, v4
    brif v5, block1(), block3()
block3():
    v6 = iconst.i64 100
    v7 = icmp ugt v1, v6
    brif v7, block1(), block4()
block4():
    v8 = call fn0(v1)
    v9 = iadd v8, v0
    v10 = iadd v9, v1
    return v10
}
]],
            runs = {
                {args = {0, 9}, result = 0},
                {args = {1, 3}, result = 0},
                {args = {1, 300}, result = 0},
                {args = {2, 9}, result = 20}
            },
            check = function(codes)
                assert(
                    inspect.count(codes, "before", inspect.isFrameLoad) <= 2,
                    "a parameter is reloaded before the call"
                )
            end
        },
        {
            -- Storing zero stores the zero register: no literal is made.
            name = "zerostore",
            text = [[
function %zeros(i64, i64) -> i64 tail {
    ss0 = explicit_slot 32, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    store v0, v2
    store v1, v2+8
    v3 = iconst.i64 0
    store v3, v2
    store v3, v2+16
    v4 = load.i64 v2
    v5 = load.i64 v2+8
    v6 = iadd v4, v5
    return v6
}
]],
            runs = {{args = {40, 2}, result = 2}},
            check = function(codes)
                assert(inspect.count(codes, "zeros", inspect.isMoveWide) == 0, "zero is made in a register to store")
            end
        },
        {
            -- A condition merged through a parameter that one way in passes a
            -- literal for goes straight where that literal sends it.
            name = "literalcondition",
            text = [[
function %merged(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iconst.i64 5
    v3 = icmp ult v0, v2
    brif v3, block1(), block2()
block1():
    v4 = iconst.i8 1
    jump block3(v4)
block2():
    v5 = icmp ult v1, v2
    jump block3(v5)
block3(v6: i8):
    brif v6, block4(), block5()
block4():
    return v0
block5():
    return v1
}
]],
            runs = {{args = {1, 9}, result = 1}, {args = {9, 1}, result = 9}, {args = {9, 9}, result = 9}},
            check = function(codes)
                assert(
                    inspect.count(codes, "merged", inspect.isMoveWide) == 0,
                    "a literal condition is made and tested"
                )
            end
        },
        {
            -- A value a reached block reads stays live though a block no
            -- branch reaches reads it too. The two `and not spread` tests
            -- merge into one, which leaves the other unreached: its use was
            -- once taken off a count it never added to, `spread` was
            -- dropped, and the test read whatever its slot held
            -- (guestcatalog.valid in spill mode).
            name = "unreachedreader",
            text = [[
function %unreached(i64, i64, i64) -> i64 tail {
block0(v0: i64, v1: i64, v2: i64):
    v3 = iconst.i64 1
    v4 = icmp eq v0, v3
    v5 = icmp eq v1, v3
    brif v5, block1(), block2()
block1():
    v6 = icmp ult v2, v3
    v20 = iconst.i8 0
    brif v6, block3(), block4(v20)
block2():
    v7 = icmp ne v2, v3
    v21 = iconst.i8 0
    brif v7, block5(), block6(v21)
block3():
    v8 = iconst.i8 0
    v9 = icmp eq v4, v8
    jump block4(v9)
block4(v10: i8):
    brif v10, block7(), block8()
block5():
    v11 = iconst.i8 0
    v12 = icmp eq v4, v11
    jump block6(v12)
block6(v13: i8):
    brif v13, block9(), block10()
block7():
    v14 = iconst.i64 0
    return v14
block8():
    jump block11()
block9():
    v15 = iconst.i64 0
    return v15
block10():
    jump block11()
block11():
    v16 = iconst.i64 1
    return v16
}
]],
            runs = {
                {args = {0, 1, 0}, result = 0},
                {args = {1, 1, 0}, result = 1},
                {args = {0, 1, 5}, result = 1},
                {args = {0, 0, 5}, result = 0},
                {args = {1, 0, 5}, result = 1},
                {args = {0, 0, 1}, result = 1}
            }
        },
        {
            -- LR is stored once however many calls follow, and loaded again
            -- once, where the calling path joins one that did not call.
            name = "linkonce",
            text = identity
            .. [[
function %link(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    brif v0, block1(), block2()
block1():
    v2 = call fn0(v1)
    v3 = call fn0(v2)
    v4 = call fn0(v3)
    jump block3(v4)
block2():
    jump block3(v1)
block3(v5: i64):
    v6 = iadd v5, v1
    return v6
}
]],
            runs = {{args = {1, 5}, result = 10}, {args = {0, 7}, result = 14}},
            check = function(codes)
                assert(inspect.count(codes, "link", inspect.isLinkSave) == 1, "LR is stored at each call")
                assert(inspect.count(codes, "link", inspect.isLinkLoad) == 1, "LR is loaded after each call")
            end
        },
        {
            -- A literal an edge passes is made where its parameter is: it
            -- holds no register of its own on the way, and is not moved.
            name = "edgeliteral",
            text = [[
function %pick(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = iconst.i64 7
    v3 = iconst.i64 9
    brif v0, block1(v2), block2()
block1(v4: i64):
    v5 = iadd v4, v1
    return v5
block2():
    brif v1, block1(v3), block3()
block3():
    return v0
}
]],
            runs = {{args = {1, 5}, result = 12}, {args = {0, 5}, result = 14}, {args = {0, 0}, result = 0}},
            check = function(codes)
                assert(inspect.count(codes, "pick", inspect.isMoveRegister) == 0, "a literal is made and then moved")
            end
        },
        {
            -- A loop that calls nothing, after a call (so its values are
            -- saved): they are made current once before it, not each time
            -- round it.
            name = "loopcurrent",
            text = identity
            .. [[
function %scan(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = call fn0(v0)
    v3 = iconst.i64 0
    jump block1(v3, v3)
block1(v4: i64, v5: i64):
    v6 = icmp ult v4, v1
    brif v6, block2(), block3()
block2():
    v7 = iadd v5, v2
    v8 = iadd v7, v0
    v9 = iconst.i64 1
    v10 = iadd v4, v9
    jump block1(v10, v8)
block3():
    v11 = call fn0(v5)
    return v11
}
]],
            runs = {{args = {2, 3}, result = 12}, {args = {5, 0}, result = 0}, {args = {1, 4}, result = 8}},
            check = function(codes)
                assert(inspect.count(codes, "scan", inspect.isFrameLoad) <= 2, "a saved value is loaded round the loop")
            end
        },
        {
            -- A literal a loop that calls nothing stores is made once before
            -- it, not each time round (a frame's registers filled with nil).
            name = "hoisted",
            text = [[
function %fill(i64, i64) -> i64 tail {
    ss0 = explicit_slot 64, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    v3 = iconst.i64 0
    jump block1(v3)
block1(v4: i64):
    v5 = icmp ult v4, v0
    brif v5, block2(), block3()
block2():
    v6 = iconst.i64 8
    v7 = imul v4, v6
    v8 = iadd v2, v7
    v9 = iconst.i64 0x7ff9000000000000
    store v9, v8
    v10 = iconst.i64 1
    v11 = iadd v4, v10
    jump block1(v11)
block3():
    v12 = load.i64 v2
    v13 = iadd v12, v1
    return v13
}
]],
            runs = {{args = {4, 1}, result = 0x7ff9000000000001}, {args = {8, 2}, result = 0x7ff9000000000002}},
            check = function(codes)
                local words = inspect.words(codes, "fill")
                -- The literal is made before the loop's back branch's target.
                local made, back = 0, 0
                for k, word in ipairs(words) do
                    if inspect.isMoveWide(word) then
                        made = k
                    end
                    if inspect.isBranch(word) then
                        back = k
                    end
                end
                assert(made > 0 and back > 0, "no literal or no loop")
                local target = back + ((words[back] & 0x3ffffff) | ((words[back] & 0x2000000) ~= 0 and ~0x3ffffff or 0))
                assert(made < target, "a literal is made inside the loop")
            end
        },
        {
            -- A select reads its comparison's flags, and a mask compared
            -- with zero is tested in place: neither is made a value.
            name = "selectflags",
            text = [[
function %extend(i64) -> i64 tail {
block0(v0: i64):
    v1 = iconst.i64 0x800000000000
    v2 = band v0, v1
    v3 = iconst.i64 0
    v4 = icmp ne v2, v3
    v5 = iconst.i64 -281474976710656
    v6 = bor v0, v5
    v7 = select v4, v6, v0
    return v7
}
]],
            runs = {
                {args = {0x800000000001}, result = -0x7fffffffffff},
                {args = {0x7fffffffffff}, result = 0x7fffffffffff}
            },
            check = function(codes)
                assert(inspect.count(codes, "extend", inspect.isConditionalSet) == 0, "the select's test is a value")
                assert(#inspect.words(codes, "extend") <= 5, "the mask is not tested in place")
            end
        },
        {
            -- Two selects of one comparison both read its flags, across
            -- the add of a literal between them: it is compared once and
            -- never made a value.
            name = "sharedselects",
            text = [[
function %both(i64, i64, i64, i64) -> i64 tail {
block0(v0: i64, v1: i64, v2: i64, v3: i64):
    v4 = icmp ult v0, v1
    v5 = select v4, v2, v3
    v6 = iconst.i64 100
    v7 = iadd v5, v6
    v8 = select v4, v3, v2
    v9 = iconst.i64 1000
    v10 = imul v7, v9
    v11 = iadd v10, v8
    return v11
}
]],
            runs = {
                {args = {1, 2, 3, 4}, result = 103004},
                {args = {2, 1, 3, 4}, result = 104003},
                {args = {-1, 1, 3, 4}, result = 104003}
            },
            check = function(codes)
                assert(inspect.count(codes, "both", inspect.isConditionalSet) == 0, "the selects' test is a value")
                assert(inspect.count(codes, "both", inspect.isConditionalSelect) == 2, "a select of each choice")
                assert(inspect.count(codes, "both", inspect.isCompare) == 1, "the selects compare once")
            end
        },
        {
            -- A word at a literal index, scaled by a shift or by a
            -- multiplication, is read and written at that offset from its
            -- base: the index is never made, shifted or added.
            name = "literalindex",
            text = [[
function %indexed(i64, i64) -> i64 tail {
    ss0 = explicit_slot 64, align = 16
block0(v0: i64, v1: i64):
    v2 = stack_addr.i64 ss0
    v3 = iconst.i64 5
    v4 = iconst.i64 3
    v5 = ishl v3, v4
    v6 = iadd v2, v5
    store v0, v6
    v7 = iconst.i64 2
    v8 = iconst.i64 8
    v9 = imul v7, v8
    v10 = iadd v2, v9
    store v1, v10
    store v1, v2+48
    store v0, v2+24
    v11 = load.i64 v2+40
    v12 = load.i64 v2+16
    v13 = iconst.i64 6
    v14 = ishl v13, v4
    v15 = iadd v2, v14
    v16 = load.i64 v15
    v17 = iconst.i64 3
    v18 = imul v17, v8
    v19 = iadd v2, v18
    v20 = load.i64 v19
    v21 = bxor v11, v20
    v22 = bxor v12, v16
    v23 = bor v21, v22
    v24 = isub v11, v12
    v25 = iadd v24, v23
    return v25
}
]],
            runs = {{args = {7, 3}, result = 4}, {args = {100, 1}, result = 99}},
            check = function(codes)
                assert(inspect.count(codes, "indexed", inspect.isShiftImmediate) == 0, "a literal index is shifted")
                assert(inspect.count(codes, "indexed", inspect.isMultiply) == 0, "a literal index is multiplied")
                assert(inspect.count(codes, "indexed", inspect.isAddShifted) == 0, "a literal index is added")
                assert(inspect.count(codes, "indexed", inspect.isMoveWide) == 0, "a literal index is made")
            end
        },
        {
            -- A branch on a comparison something else reads too still
            -- branches on its flags.
            name = "sharedflags",
            text = [[
function %shared(i64, i64) -> i64 tail {
block0(v0: i64, v1: i64):
    v2 = icmp ult v0, v1
    brif v2, block1(v2), block2(v2)
block1(v3: i8):
    v4 = uextend.i64 v3
    v5 = iconst.i64 10
    v6 = iadd v4, v5
    return v6
block2(v7: i8):
    v8 = uextend.i64 v7
    return v8
}
]],
            runs = {{args = {1, 2}, result = 11}, {args = {2, 1}, result = 0}},
            check = function(codes)
                -- cmp wN, #0
                local again = inspect.count(codes, "shared", function(word)
                    return word & 0xfffffc1f == 0x7100001f
                end)
                assert(again == 0, "the branch compares again")
            end
        },
        {
            -- An indirect target loaded for its call alone is loaded into x16.
            name = "dispatch",
            text = [[
function %dispatch(i64, i64) -> i64 tail {
    sig0 = (i64) -> i64 tail
block0(v0: i64, v1: i64):
    v2 = load.i64 v0
    return_call_indirect sig0, v2(v1)
}
]],
            runs = {},
            check = function(codes)
                assert(inspect.count(codes, "dispatch", inspect.isMoveToScratch) == 0, "moves the target into x16")
            end
        },
        {
            -- The registers a function preserves are kept past its stack
            -- slots: in a frame too large for a store's offset to reach them,
            -- their address is made first (one store once had no encoding).
            name = "deepframe",
            text = identity
            .. [[
function %deep(i64, i64) -> i64 tail {
    ss0 = explicit_slot 40000, align = 16
    sig0 = (i64) -> i64 tail
    fn0 = %identity sig0
block0(v0: i64, v1: i64):
    v2 = iconst.i64 0
    jump block1(v2, v2)
block1(v3: i64, v4: i64):
    v5 = icmp ult v3, v1
    brif v5, block2(), block3()
block2():
    v6 = call fn0(v0)
    v7 = iadd v4, v6
    v8 = iconst.i64 1
    v9 = iadd v3, v8
    jump block1(v9, v7)
block3():
    return v4
}
]],
            runs = {{args = {7, 3}, result = 21}, {args = {5, 0}, result = 0}},
            check = function(codes)
                assert(codes.deep.frameBytes > 32768, "the frame is in a store's reach")

                -- The preserved words follow the stack slot, eight scratch
                -- words and seventeen staging words: x24's first.
                local words = codes.deep.words
                local base = (codes.deep.stackOffsets[1] + 40000 + 7) // 8 * 8 + 64 + 17 * 8
                assert(base > 32760 and base + 5 * 8 <= codes.deep.frameBytes, "the preserved words' place")

                -- How many times `reg` is stored to (or loaded from) its
                -- word by exactly: keep x16, make the word's page address
                -- in it, reach the word from there, reload x16. Any other
                -- access to `reg` through x16 fails.
                local function accesses(reg, load)
                    local offset = base + (reg - 24) * 8
                    local form = load and arm.ldr or arm.str
                    local n = 0
                    for at, word in ipairs(words) do
                        if word & ~(0xfff << 10) == form(8, reg, 16, 0) then
                            assert(word == form(8, reg, 16, offset & 4095), "x" .. reg .. " is kept at another word")
                            assert(words[at - 2] == arm.str(8, 16, 23, 8), "x16 is not kept first")
                            assert(
                                words[at - 1] == arm.add_imm(64, 16, 23, offset >> 12, 1),
                                "x16 is not the page of x" .. reg .. "'s word"
                            )
                            assert(words[at + 1] == arm.ldr(8, 16, 23, 8), "x16 is not reloaded")
                            n = n + 1
                        end
                    end

                    return n
                end

                local stores = 0
                for reg = 24, 28 do
                    local stored = accesses(reg, false)
                    assert(stored <= 1, "x" .. reg .. " is stored twice")
                    -- The function returns at one place.
                    assert(accesses(reg, true) == stored, "x" .. reg .. " is not loaded as it was stored")
                    stores = stores + stored
                end
                assert(stores > 0, "no preserved register is stored through a made address")
            end
        },
        {
            -- A wrapping 64-bit sum, two lanes at a time (NUPP_S0_MEASURE=1
            -- times it against `ssum`). A vector has no slot to spill to.
            name = "vsum",
            text = sum("vsum", true),
            runs = sumRuns,
            spill = false,
            measure = {count = SUM_WORDS, result = summed},
            check = function(codes)
                assert(inspect.count(codes, "vsum", inspect.isVectorAdd) == 1, "no add.2d, or more than the loop's")
                assert(inspect.count(codes, "vsum", inspect.isVectorLoadIndexed) == 1, "no ldr q at a register offset")
                assert(inspect.count(codes, "vsum", inspect.isVectorPairSum) == 1, "the lanes are not summed by addp")
                -- The accumulator stays in one register round the loop.
                assert(inspect.count(codes, "vsum", inspect.isVectorMove) <= 1, "the accumulator moves in the loop")
            end
        },
        {
            -- The same sum by the scalar loop alone.
            name = "ssum",
            text = sum("ssum", false),
            runs = sumRuns,
            measure = {count = SUM_WORDS, result = summed},
            check = function(codes)
                assert(inspect.count(codes, "ssum", inspect.isVectorLoadIndexed) == 0, "the scalar twin loads a vector")
            end
        },
        {
            -- Two vectors a loop passes back crossed over move whole, all
            -- 128 bits of each, through the float scratch: a scalar move
            -- would clear the upper lane. Loaded at immediate offsets.
            name = "vswap",
            text = [[
function %vswap(i64) -> i64 tail {
    ss0 = explicit_slot 32, align = 16
block0(v0: i64):
    v1 = stack_addr.i64 ss0
    v2 = iconst.i64 5
    store v2, v1
    v3 = iconst.i64 7
    store v3, v1+8
    v4 = iconst.i64 11
    store v4, v1+16
    v5 = iconst.i64 0x1300000000
    store v5, v1+24
    v6 = vload.i64x2 v1
    v7 = vload.i64x2 v1+16
    jump block1(v0, v6, v7)
block1(v8: i64, v9: v128, v10: v128):
    v11 = iconst.i64 1
    v12 = isub v8, v11
    brif v12, block1(v12, v10, v9), block2(v9)
block2(v13: v128):
    v14 = vreduce.i64x2 add v13
    return v14
}
]],
            runs = {
                {args = {1}, result = 12},
                {args = {2}, result = 0x1300000000 + 11},
                {args = {3}, result = 12},
                {args = {4}, result = 0x1300000000 + 11}
            },
            spill = false,
            check = function(codes)
                assert(inspect.count(codes, "vswap", inspect.isVectorLoad) == 2, "no ldr q at an immediate offset")
                assert(inspect.count(codes, "vswap", inspect.isVectorMove) >= 3, "the swap is not three whole moves")
            end
        }
    }
end
