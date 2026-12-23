//! k-nucleotide: count every fragment of several lengths in the third sequence
//! of a fasta file, through a map keyed by fragment.

use std::collections::HashMap;
use std::fmt::Write;

const QUERIES: &[&str] = &["GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"];

fn third(input: &[u8]) -> Vec<u8> {
    let mut sequence = Vec::new();
    let mut inside = false;
    for line in input.split(|&b| b == b'\n').filter(|line| !line.is_empty()) {
        if line[0] == b'>' {
            if inside {
                break;
            }
            inside = line.starts_with(b">THREE");
        } else if inside {
            sequence.extend(line.iter().map(|b| b.to_ascii_uppercase()));
        }
    }
    sequence
}

fn counts(sequence: &[u8], length: usize) -> HashMap<&[u8], u32> {
    let mut found = HashMap::new();
    for fragment in sequence.windows(length) {
        *found.entry(fragment).or_insert(0) += 1;
    }
    found
}

fn frequencies(out: &mut String, sequence: &[u8], length: usize) {
    let found = counts(sequence, length);
    let mut fragments: Vec<(&[u8], u32)> = found.into_iter().collect();
    fragments.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(b.0)));
    let total = (sequence.len() - length + 1) as f64;
    for (fragment, count) in fragments {
        writeln!(out, "{} {:.3}", String::from_utf8_lossy(fragment), 100.0 * count as f64 / total).unwrap();
    }
    out.push('\n');
}

pub fn run(_n: usize, input: &[u8]) -> Vec<u8> {
    let sequence = third(input);
    let mut out = String::new();
    frequencies(&mut out, &sequence, 1);
    frequencies(&mut out, &sequence, 2);
    for query in QUERIES {
        let found = counts(&sequence, query.len());
        writeln!(out, "{}\t{query}", found.get(query.as_bytes()).copied().unwrap_or(0)).unwrap();
    }
    out.into_bytes()
}
