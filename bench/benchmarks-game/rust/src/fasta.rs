//! fasta: write three DNA sequences, one repeating a fixed fragment and two
//! drawn from weighted alphabets by a linear congruential generator.

const LINE: usize = 60;
const IM: u32 = 139968;
const IA: u32 = 3877;
const IC: u32 = 29573;

const ALU: &[u8] = b"GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG\
GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA\
CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT\
ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA\
GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG\
AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC\
AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA";

const IUB: &[(u8, f64)] = &[
    (b'a', 0.27),
    (b'c', 0.12),
    (b'g', 0.12),
    (b't', 0.27),
    (b'B', 0.02),
    (b'D', 0.02),
    (b'H', 0.02),
    (b'K', 0.02),
    (b'M', 0.02),
    (b'N', 0.02),
    (b'R', 0.02),
    (b'S', 0.02),
    (b'V', 0.02),
    (b'W', 0.02),
    (b'Y', 0.02),
];

const HOMO_SAPIENS: &[(u8, f64)] =
    &[(b'a', 0.3029549426680), (b'c', 0.1979883004921), (b'g', 0.1975473066391), (b't', 0.3015094502008)];

struct Random {
    last: u32,
}

impl Random {
    fn next(&mut self, max: f64) -> f64 {
        self.last = (self.last * IA + IC) % IM;
        max * self.last as f64 / IM as f64
    }
}

fn repeated(out: &mut Vec<u8>, header: &str, source: &[u8], n: usize) {
    out.extend_from_slice(header.as_bytes());
    let doubled = [source, source].concat();
    let mut start = 0;
    let mut remaining = n;
    while remaining > 0 {
        let width = LINE.min(remaining);
        out.extend_from_slice(&doubled[start..start + width]);
        out.push(b'\n');
        start = (start + width) % source.len();
        remaining -= width;
    }
}

fn drawn(out: &mut Vec<u8>, header: &str, alphabet: &[(u8, f64)], n: usize, random: &mut Random) {
    out.extend_from_slice(header.as_bytes());
    let mut cumulative = Vec::with_capacity(alphabet.len());
    let mut total = 0.0;
    for &(_, weight) in alphabet {
        total += weight;
        cumulative.push(total);
    }
    let mut remaining = n;
    while remaining > 0 {
        let width = LINE.min(remaining);
        for _ in 0..width {
            let r = random.next(1.0);
            let chosen = cumulative.iter().position(|&c| r < c).unwrap_or(alphabet.len() - 1);
            out.push(alphabet[chosen].0);
        }
        out.push(b'\n');
        remaining -= width;
    }
}

pub fn run(n: usize, _input: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut random = Random { last: 42 };
    repeated(&mut out, ">ONE Homo sapiens alu\n", ALU, n * 2);
    drawn(&mut out, ">TWO IUB ambiguity codes\n", IUB, n * 3, &mut random);
    drawn(&mut out, ">THREE Homo sapiens frequency\n", HOMO_SAPIENS, n * 5, &mut random);
    out
}
