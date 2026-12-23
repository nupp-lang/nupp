//! mandelbrot: plot the Mandelbrot set on an `n` by `n` grid as a portable
//! bitmap.

const ITERATIONS: usize = 50;
const LIMIT_SQUARED: f64 = 4.0;

pub fn run(n: usize, _input: &[u8]) -> Vec<u8> {
    let mut out = format!("P4\n{n} {n}\n").into_bytes();
    for y in 0..n {
        let ci = 2.0 * y as f64 / n as f64 - 1.0;
        let mut bits: u8 = 0;
        let mut filled = 0;
        for x in 0..n {
            let cr = 2.0 * x as f64 / n as f64 - 1.5;
            let (mut zr, mut zi, mut tr, mut ti) = (0.0f64, 0.0f64, 0.0f64, 0.0f64);
            let mut i = 0;
            while i < ITERATIONS && tr + ti <= LIMIT_SQUARED {
                zi = 2.0 * zr * zi + ci;
                zr = tr - ti + cr;
                tr = zr * zr;
                ti = zi * zi;
                i += 1;
            }
            bits <<= 1;
            if tr + ti <= LIMIT_SQUARED {
                bits |= 1;
            }
            filled += 1;
            if filled == 8 {
                out.push(bits);
                bits = 0;
                filled = 0;
            } else if x == n - 1 {
                bits <<= 8 - n % 8;
                out.push(bits);
                bits = 0;
                filled = 0;
            }
        }
    }
    out
}
