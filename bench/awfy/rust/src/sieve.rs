//! The sieve of Eratosthenes up to 5,000. Ported from Are We Fast Yet's Sieve
//! (MIT, see bench/awfy/notices/).

use crate::benchmark::Simple;

#[derive(Default)]
pub struct Sieve;

impl Sieve {
    fn sieve(flags: &mut [bool], size: usize) -> i32 {
        let mut prime_count = 0;
        for i in 2..=size {
            if flags[i - 1] {
                prime_count += 1;
                let mut k = i + i;
                while k <= size {
                    flags[k - 1] = false;
                    k += i;
                }
            }
        }
        prime_count
    }
}

impl Simple for Sieve {
    type Result = i32;

    fn benchmark(&mut self) -> i32 {
        let mut flags = vec![true; 5000];
        Self::sieve(&mut flags, 5000)
    }

    fn verify_result(&self, result: i32) -> bool {
        result == 669
    }
}
