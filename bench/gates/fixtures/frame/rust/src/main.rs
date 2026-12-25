//! Runs the frame fixture's Rust version once and writes its frame times, as
//! `src/nupp/internal/framefixture.nupp` does for Nupp.
//!
//!     frame update OUT     time each frame's update, paced to 60 Hz
//!     frame snapshot OUT   time writing out the whole world after each frame
//!
//! The environment sets the same sizes the Nupp version reads.

mod latency;
mod world;

use latency::Latency;
use std::time::{Duration, Instant};
use world::World;

fn setting(name: &str, default: i64) -> i64 {
    std::env::var(name).ok().and_then(|value| value.parse().ok()).unwrap_or(default)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 3 || (args[1] != "update" && args[1] != "snapshot") {
        eprintln!("usage: frame update|snapshot OUT");
        std::process::exit(2);
    }
    let configuration = args[1].as_str();
    let entities = setting("FRAME_ENTITIES", 10_000);
    let scripts = setting("FRAME_SCRIPTS", 10);
    let frames = setting("FRAME_FRAMES", 36_000);
    let warmup = setting("FRAME_WARMUP", 600);
    let pace = setting("FRAME_PACE", 1) != 0;
    let (frames, warmup) = if configuration == "snapshot" {
        (setting("FRAME_SNAPSHOT_FRAMES", 600), setting("FRAME_SNAPSHOT_WARMUP", 30))
    } else {
        (frames, warmup)
    };
    let frame_time = Duration::from_secs_f64(1.0 / 60.0);

    let mut world = World::build(entities, scripts);
    let mut times = Latency::default();
    let mut captured = 0usize;
    let mut due = Instant::now();
    for index in 1..=warmup + frames {
        let started = Instant::now();
        world.frame();
        let mut elapsed = started.elapsed();
        if configuration == "snapshot" {
            let capturing = Instant::now();
            captured = std::hint::black_box(world.capture()).len();
            elapsed = capturing.elapsed();
        }
        if index > warmup {
            times.record(elapsed.as_nanos() as i64);
        }
        due += frame_time;
        let now = Instant::now();
        if !pace {
            due = now;
        } else if due > now {
            std::thread::sleep(due - now);
        }
    }

    let checksum = if configuration == "update" { world.checksum().to_string() } else { "null".to_string() };
    let summary = format!(
        "p50 {} ns, p99 {} ns, p999 {} ns, max {} ns, checksum {checksum}",
        times.percentile(0.5),
        times.percentile(0.99),
        times.percentile(0.999),
        times.largest
    );
    let json = format!(
        "{{\"configuration\": \"{configuration}\", \"frames\": {}, \"p50\": {}, \"p99\": {}, \"p999\": {}, \"max\": {}, \"checksum\": {checksum}, \"rows\": {}}}\n",
        times.total,
        times.percentile(0.5),
        times.percentile(0.99),
        times.percentile(0.999),
        times.largest,
        times.rows()
    );
    std::fs::write(&args[2], json).expect("write the result");
    eprintln!("frame {configuration} (rust): {summary}{}", if captured > 0 { format!(", {captured} bytes") } else { String::new() });
}
