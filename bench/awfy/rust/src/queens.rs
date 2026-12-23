//! Eight queens on a chess board. Ported from Are We Fast Yet's Queens (MIT,
//! see bench/awfy/notices/).

use crate::benchmark::Simple;

#[derive(Default)]
pub struct Queens {
    free_maxs: Vec<bool>,
    free_rows: Vec<bool>,
    free_mins: Vec<bool>,
    queen_rows: Vec<i32>,
    count: i32,
    checksum: i32,
}

impl Queens {
    fn queens(&mut self) -> bool {
        self.free_rows = vec![true; 8];
        self.free_maxs = vec![true; 16];
        self.free_mins = vec![true; 16];
        self.queen_rows = vec![-1; 8];
        let result = self.place_queen(0);
        self.checksum = ((((self.checksum * 31) + self.queen_rows[0]) * 31) + self.queen_rows[7]) & 65535;
        result
    }

    fn place_queen(&mut self, c: i32) -> bool {
        self.count += 1;
        for r in 0..8 {
            if self.get_row_column(r, c) {
                self.queen_rows[r as usize] = c;
                self.set_row_column(r, c, false);
                if c == 7 {
                    return true;
                }
                if self.place_queen(c + 1) {
                    return true;
                }
                self.set_row_column(r, c, true);
            }
        }
        false
    }

    fn get_row_column(&self, r: i32, c: i32) -> bool {
        self.free_rows[r as usize] && self.free_maxs[(c + r) as usize] && self.free_mins[(c - r + 7) as usize]
    }

    fn set_row_column(&mut self, r: i32, c: i32, v: bool) {
        self.free_rows[r as usize] = v;
        self.free_maxs[(c + r) as usize] = v;
        self.free_mins[(c - r + 7) as usize] = v;
    }
}

impl Simple for Queens {
    type Result = bool;

    fn benchmark(&mut self) -> bool {
        self.count = 0;
        self.checksum = 0;
        let mut result = true;
        for _ in 0..10 {
            result = result && self.queens();
        }
        result
    }

    fn verify_result(&self, result: bool) -> bool {
        result && self.count == 1130 && self.checksum == 20884
    }
}
