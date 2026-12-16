-- What the partial-evaluation spike (`spike-partial-evaluation`, head
-- bda878af7) recorded for its two fixtures, reproduced by running its
-- `src/nupp/compiler/pespike/compare.nupp` with `PE_FIXTURE` unset and set to
-- `fixture2`. Each entry is the evaluator's graph: instructions (terminators
-- excluded, constants included), blocks, and the instructions run over the
-- spike's six samples (terminators and callees included, constants not).
-- `bounds` is what no graph of the evaluator may pass: the same measures of a
-- direct lowering of the checked function, one block for each construct.
return {
    functions = {
        mul = {ops = 6, blocks = 4, ran = 264},
        sumTo = {ops = 7, blocks = 4, ran = 162},
        clamp = {ops = 2, blocks = 5, ran = 22},
        sign = {ops = 7, blocks = 5, ran = 28},
        gcd = {ops = 4, blocks = 7, ran = 402},
        run = {ops = 33, blocks = 28, ran = 157},
        inRange = {ops = 3, blocks = 1, ran = 24},
        exclusive = {ops = 5, blocks = 1, ran = 30},
        countIn = {ops = 10, blocks = 7, ran = 305},
        maxOf = {ops = 1, blocks = 3, ran = 18},
        spread = {ops = 4, blocks = 7, ran = 48},
        fib = {ops = 9, blocks = 3, ran = 2867}
    },
    bounds = {
        mul = {ops = 6, blocks = 4, ran = 264},
        sumTo = {ops = 7, blocks = 4, ran = 162},
        clamp = {ops = 2, blocks = 7, ran = 24},
        sign = {ops = 7, blocks = 5, ran = 28},
        gcd = {ops = 4, blocks = 7, ran = 402},
        run = {ops = 20, blocks = 16, ran = 295},
        inRange = {ops = 2, blocks = 3, ran = 22},
        exclusive = {ops = 2, blocks = 7, ran = 42},
        countIn = {ops = 8, blocks = 7, ran = 340},
        maxOf = {ops = 1, blocks = 4, ran = 22},
        spread = {ops = 4, blocks = 1, ran = 66},
        fib = {ops = 9, blocks = 4, ran = 3126},
        collatz = {ops = 32, blocks = 6, ran = 2426}
    },
    -- Specializations: the function, its known arguments ("?" unknown), and
    -- the graph, or the value when every argument is known.
    specialized = {
        {"mul", {"?", 5}, ops = 6, blocks = 1, ran = 36},
        {"sumTo", {10}, value = 385},
        {"clamp", {"?", 0, 100}, ops = 6, blocks = 5, ran = 28},
        {"gcd", {"?", 12}, ops = 5, blocks = 7, ran = 388},
        {"run", {1, 3, 2, "?"}, ops = 5, blocks = 1, ran = 24},
        {"run", {2, 2, "?", "?"}, ops = 15, blocks = 10, ran = 62},
        {"countIn", {"?", 3, 7}, ops = 12, blocks = 7, ran = 315},
        {"countIn", {10, "?", "?"}, ops = 70, blocks = 31, ran = 315},
        {"exclusive", {true, "?"}, ops = 2, blocks = 1, ran = 12},
        {"spread", {"?", 5, "?"}, ops = 6, blocks = 7, ran = 48},
        {"fib", {10}, value = 55},
        {"fib", {"?"}, ops = 9, blocks = 3, ran = 2867}
    }
}
