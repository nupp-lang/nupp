//! fannkuch-redux: flip prefixes of every permutation of `n` items, reporting
//! the most flips any permutation takes and a checksum over them all.

pub fn run(n: usize, _input: &[u8]) -> Vec<u8> {
    let mut perm = vec![0usize; n];
    let mut perm1: Vec<usize> = (0..n).collect();
    let mut count = vec![0usize; n];
    let mut max_flips = 0i64;
    let mut checksum = 0i64;
    let mut permutation = 0u64;
    let mut r = n;
    loop {
        while r != 1 {
            count[r - 1] = r;
            r -= 1;
        }

        perm.copy_from_slice(&perm1);
        let mut flips = 0i64;
        let mut k = perm[0];
        while k != 0 {
            perm[..=k].reverse();
            flips += 1;
            k = perm[0];
        }
        max_flips = max_flips.max(flips);
        checksum += if permutation % 2 == 0 { flips } else { -flips };

        loop {
            if r == n {
                return format!("{checksum}\nPfannkuchen({n}) = {max_flips}\n").into_bytes();
            }
            let first = perm1[0];
            for i in 0..r {
                perm1[i] = perm1[i + 1];
            }
            perm1[r] = first;
            count[r] -= 1;
            if count[r] > 0 {
                break;
            }
            r += 1;
        }
        permutation += 1;
    }
}
