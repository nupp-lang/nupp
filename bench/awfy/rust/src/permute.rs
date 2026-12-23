//! Every permutation of seven elements. Ported from Are We Fast Yet's Permute
//! (MIT, see bench/awfy/notices/).

use crate::benchmark::Simple;

#[derive(Default)]
pub struct Permute {
    count: i32,
    checksum: i32,
    v: Vec<i32>,
}

impl Permute {
    fn permute(&mut self, n: usize) {
        self.count += 1;
        if n != 1 {
            self.permute(n - 1);
            for i in (0..n - 1).rev() {
                self.v.swap(n - 1, i);
                self.permute(n - 1);
                self.v.swap(n - 1, i);
            }
        } else {
            self.checksum = ((self.checksum * 31) + self.v[0]) & 65535;
        }
    }
}

impl Simple for Permute {
    type Result = i32;

    fn benchmark(&mut self) -> i32 {
        self.count = 0;
        self.checksum = 0;
        self.v = vec![0, 1, 2, 3, 4, 5, 6];
        self.permute(7);
        self.checksum
    }

    fn verify_result(&self, result: i32) -> bool {
        result == 720 && self.count == 8660
    }
}
