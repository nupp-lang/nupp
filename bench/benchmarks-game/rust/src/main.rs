//! Runs one program of the subset several times in one process.
//!
//!     bgame NAME N ITERATIONS OUTPUT [INPUT]
//!
//! Reads INPUT once, before the first iteration, writes the first iteration's
//! output to OUTPUT, and prints each iteration's wall time in seconds, one line
//! each. An iteration whose output differs in length from the first stops the run.
#![forbid(unsafe_code)]

mod binarytrees;
mod fannkuchredux;
mod fasta;
mod knucleotide;
mod mandelbrot;
mod nbody;
mod revcomp;
mod spectralnorm;

use std::io::Write;
use std::process::exit;
use std::time::Instant;

fn fail(message: &str) -> ! {
    eprintln!("bgame: {message}");
    exit(2)
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() < 4 || args.len() > 5 {
        fail("usage: bgame NAME N ITERATIONS OUTPUT [INPUT]");
    }
    let program: fn(usize, &[u8]) -> Vec<u8> = match args[0].as_str() {
        "binary-trees" => binarytrees::run,
        "fannkuch-redux" => fannkuchredux::run,
        "fasta" => fasta::run,
        "k-nucleotide" => knucleotide::run,
        "mandelbrot" => mandelbrot::run,
        "n-body" => nbody::run,
        "reverse-complement" => revcomp::run,
        "spectral-norm" => spectralnorm::run,
        name => fail(&format!("no program named {name}")),
    };
    let size: usize = args[1].parse().unwrap_or_else(|_| fail("N is not a count"));
    let iterations: usize = args[2].parse().unwrap_or_else(|_| fail("ITERATIONS is not a count"));
    let input = match args.get(4) {
        Some(path) => std::fs::read(path).unwrap_or_else(|_| fail(&format!("cannot read {path}"))),
        None => Vec::new(),
    };

    let mut length = 0;
    let stdout = std::io::stdout();
    for iteration in 1..=iterations {
        let started = Instant::now();
        let output = program(size, &input);
        let elapsed = started.elapsed().as_secs_f64();
        if iteration == 1 {
            std::fs::write(&args[3], &output).unwrap_or_else(|_| fail(&format!("cannot write {}", args[3])));
            length = output.len();
        } else if output.len() != length {
            fail(&format!("iteration {iteration} wrote {} bytes, not {length}", output.len()));
        }
        let mut out = stdout.lock();
        writeln!(out, "{elapsed:.9}").unwrap();
        out.flush().unwrap();
    }
}
