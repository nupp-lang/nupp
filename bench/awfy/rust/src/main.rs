//! Are We Fast Yet's harness for the Rust versions of its benchmarks:
//! `awfy BENCHMARK [NUM_ITERATIONS [INNER_ITERATIONS]]`, printing each
//! iteration's time in the suite's format. Ported from its Java `Harness`
//! and `Run` (MIT, see bench/awfy/notices/).

#![forbid(unsafe_code)]

mod benchmark;
mod bounce;
mod cd;
mod deltablue;
mod havlak;
mod json;
mod list;
mod mandelbrot;
mod nbody;
mod permute;
mod queens;
mod richards;
mod sieve;
mod som;
mod storage;
mod towers;

use std::process::ExitCode;
use std::time::Instant;

use benchmark::Benchmark;

fn suite(name: &str) -> Option<Box<dyn Benchmark>> {
    Some(match name {
        "Bounce" => Box::new(bounce::Bounce),
        "CD" => Box::new(cd::CD),
        "DeltaBlue" => Box::new(deltablue::DeltaBlue),
        "Havlak" => Box::new(havlak::Havlak),
        "Json" => Box::new(json::Json),
        "List" => Box::<list::List>::default(),
        "Mandelbrot" => Box::new(mandelbrot::Mandelbrot),
        "NBody" => Box::new(nbody::NBody),
        "Permute" => Box::<permute::Permute>::default(),
        "Queens" => Box::<queens::Queens>::default(),
        "Richards" => Box::new(richards::Richards),
        "Sieve" => Box::new(sieve::Sieve),
        "Storage" => Box::<storage::Storage>::default(),
        "Towers" => Box::<towers::Towers>::default(),
        _ => return None,
    })
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(name) = args.first() else {
        eprintln!("usage: awfy BENCHMARK [NUM_ITERATIONS [INNER_ITERATIONS]]");
        return ExitCode::from(2);
    };
    let count = |i: usize| -> Option<i32> {
        match args.get(i) {
            None => Some(1),
            Some(text) => text.parse().ok(),
        }
    };
    let (Some(num_iterations), Some(inner_iterations)) = (count(1), count(2)) else {
        eprintln!("awfy: iteration counts must be integers");
        return ExitCode::from(2);
    };
    let Some(mut bench) = suite(name) else {
        eprintln!("awfy: no benchmark named {name}");
        return ExitCode::from(2);
    };

    println!("Starting {name} benchmark ...");
    let mut total = 0u128;
    for _ in 0..num_iterations {
        let start = Instant::now();
        if !bench.inner_benchmark_loop(inner_iterations) {
            eprintln!("Benchmark failed with incorrect result");
            return ExitCode::FAILURE;
        }
        let run_time = start.elapsed().as_micros();
        total += run_time;
        println!("{name}: iterations=1 runtime: {run_time}us");
    }
    println!("{name}: iterations={num_iterations} average: {}us total: {total}us\n", total / num_iterations.max(1) as u128);
    println!("Total Runtime: {total}us");
    ExitCode::SUCCESS
}
