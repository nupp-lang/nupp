//! The Mandelbrot set, summed as the Benchmarks Game's bitmap. Ported from
//! Are We Fast Yet's Mandelbrot (MIT, see bench/awfy/notices/).

use crate::benchmark::{no_answer, Benchmark};

#[derive(Default)]
pub struct Mandelbrot;

impl Mandelbrot {
    fn verify_result(result: i32, inner_iterations: i32) -> bool {
        let expected = match inner_iterations {
            1 => 128,
            30 => 13243,
            50 => 37233,
            80 => 84972,
            130 => 232154,
            220 => 639352,
            370 => 1785368,
            500 => 3233055,
            600 => 4605659,
            750 => 7201862,
            1000 => 12761391,
            1700 => 36933170,
            2800 => 99817673,
            _ => return no_answer(inner_iterations, result),
        };
        result == expected
    }

    fn mandelbrot(size: i32) -> i32 {
        let mut sum = 0;
        let mut byte_acc = 0;
        let mut bit_num = 0;
        let mut y = 0;
        while y < size {
            let ci = (2.0 * f64::from(y) / f64::from(size)) - 1.0;
            let mut x = 0;
            while x < size {
                let mut zrzr = 0.0;
                let mut zi = 0.0;
                let mut zizi = 0.0;
                let cr = (2.0 * f64::from(x) / f64::from(size)) - 1.5;
                let mut z = 0;
                let mut not_done = true;
                let mut escape = 0;
                while not_done && z < 50 {
                    let zr = zrzr - zizi + cr;
                    zi = 2.0 * zr * zi + ci;
                    zrzr = zr * zr;
                    zizi = zi * zi;
                    if zrzr + zizi > 4.0 {
                        not_done = false;
                        escape = 1;
                    }
                    z += 1;
                }
                byte_acc = (byte_acc << 1) + escape;
                bit_num += 1;
                if bit_num == 8 {
                    sum += byte_acc;
                    byte_acc = 0;
                    bit_num = 0;
                } else if x == size - 1 {
                    byte_acc <<= 8 - bit_num;
                    sum += byte_acc;
                    byte_acc = 0;
                    bit_num = 0;
                }
                x += 1;
            }
            y += 1;
        }
        sum
    }
}

impl Benchmark for Mandelbrot {
    fn inner_benchmark_loop(&mut self, inner_iterations: i32) -> bool {
        Self::verify_result(Self::mandelbrot(inner_iterations), inner_iterations)
    }
}
