//! Frame times in the buckets `gates.histogram` keeps, as `src/frame/latency.nupp`
//! writes them.

use std::collections::BTreeMap;

const EXACT_LIMIT: i64 = 2048;

fn width(value: i64) -> i64 {
    let mut size = 1;
    while value >= EXACT_LIMIT * size {
        size *= 2;
    }

    size
}

fn lowest(value: i64) -> i64 {
    value - value % width(value)
}

#[derive(Default)]
pub struct Latency {
    pub total: i64,
    pub largest: i64,
    counts: BTreeMap<i64, i64>,
}

impl Latency {
    pub fn record(&mut self, value: i64) {
        *self.counts.entry(lowest(value.max(0))).or_insert(0) += 1;
        self.total += 1;
        self.largest = self.largest.max(value);
    }

    pub fn percentile(&self, fraction: f64) -> i64 {
        let wanted = ((fraction * self.total as f64).ceil() as i64).max(1);
        let mut seen = 0;
        for (&bucket, &count) in &self.counts {
            seen += count;
            if seen >= wanted {
                return (bucket + width(bucket) - 1).min(self.largest);
            }
        }

        self.largest
    }

    pub fn rows(&self) -> String {
        let top = lowest(self.largest);
        let mut parts: Vec<String> = Vec::new();
        for (&bucket, &count) in &self.counts {
            let count = if bucket == top { count - 1 } else { count };
            if count > 0 {
                parts.push(format!("[{bucket},{count}]"));
            }
        }
        if self.total > 0 {
            parts.push(format!("[{},1]", self.largest));
        }

        format!("[{}]", parts.join(","))
    }
}

#[cfg(test)]
mod tests {
    use super::Latency;

    #[test]
    fn rows_match_the_nupp_version() {
        let mut times = Latency::default();
        for value in [5000, 5001, 100] {
            times.record(value);
        }
        assert_eq!(times.rows(), "[[100,1],[5000,1],[5001,1]]");
        assert_eq!(times.percentile(1.0), 5001);
        let mut large = Latency::default();
        large.record(16_000_000);
        large.record(16_001_234);
        assert_eq!(large.rows(), "[[15998976,1],[16001234,1]]");
    }
}
