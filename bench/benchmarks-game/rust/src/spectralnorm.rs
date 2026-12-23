//! spectral-norm: the spectral norm of an infinite matrix, by ten rounds of the
//! power method on its `n` by `n` corner.

fn entry(i: usize, j: usize) -> f64 {
    1.0 / ((i + j) * (i + j + 1) / 2 + i + 1) as f64
}

fn times(v: &[f64], out: &mut [f64]) {
    for (i, slot) in out.iter_mut().enumerate() {
        let mut sum = 0.0;
        for (j, value) in v.iter().enumerate() {
            sum += entry(i, j) * value;
        }
        *slot = sum;
    }
}

fn times_transposed(v: &[f64], out: &mut [f64]) {
    for (i, slot) in out.iter_mut().enumerate() {
        let mut sum = 0.0;
        for (j, value) in v.iter().enumerate() {
            sum += entry(j, i) * value;
        }
        *slot = sum;
    }
}

fn times_both(v: &[f64], out: &mut [f64], scratch: &mut [f64]) {
    times(v, scratch);
    times_transposed(scratch, out);
}

pub fn run(n: usize, _input: &[u8]) -> Vec<u8> {
    let mut u = vec![1.0; n];
    let mut v = vec![0.0; n];
    let mut scratch = vec![0.0; n];
    for _ in 0..10 {
        times_both(&u, &mut v, &mut scratch);
        times_both(&v, &mut u, &mut scratch);
    }
    let mut v_bv = 0.0;
    let mut vv = 0.0;
    for i in 0..n {
        v_bv += u[i] * v[i];
        vv += v[i] * v[i];
    }
    format!("{:.9}\n", (v_bv / vv).sqrt()).into_bytes()
}
