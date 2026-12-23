//! What every benchmark is: a body the harness times and a check of its
//! answer. Ported from Are We Fast Yet's `Benchmark` (MIT, see
//! bench/awfy/notices/).

/// What the harness runs.
pub trait Benchmark {
    fn inner_benchmark_loop(&mut self, inner_iterations: i32) -> bool;
}

/// A benchmark whose body answers a value its own check accepts or refuses.
pub trait Simple {
    type Result;

    fn benchmark(&mut self) -> Self::Result;

    fn verify_result(&self, result: Self::Result) -> bool;
}

impl<T: Simple> Benchmark for T {
    fn inner_benchmark_loop(&mut self, inner_iterations: i32) -> bool {
        for _ in 0..inner_iterations {
            let result = self.benchmark();
            if !self.verify_result(result) {
                return false;
            }
        }
        true
    }
}

/// Reports a size the suite has no answer for, as its harnesses do.
pub fn no_answer(inner_iterations: i32, result: impl std::fmt::Display) -> bool {
    println!("No verification result for {inner_iterations} found");
    println!("Result is: {result}");
    false
}
