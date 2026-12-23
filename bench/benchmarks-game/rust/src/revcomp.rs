//! reverse-complement: write each sequence of a fasta file reversed, with every
//! base replaced by its complement.

const LINE: usize = 60;

/// Every byte to itself, but for bases and IUPAC codes, which map to their
/// upper-case complements.
fn complements() -> [u8; 256] {
    let mut map = [0u8; 256];
    for (byte, slot) in map.iter_mut().enumerate() {
        *slot = byte as u8;
    }
    for (&from, &to) in b"ACGTUMRWSYKVHDBN".iter().zip(b"TGCAAKYWSRMBDHVN") {
        map[from as usize] = to;
        map[from.to_ascii_lowercase() as usize] = to;
    }
    map
}

fn flush(out: &mut Vec<u8>, header: Option<&[u8]>, sequence: &[u8], map: &[u8; 256]) {
    let Some(header) = header else { return };
    out.extend_from_slice(header);
    out.push(b'\n');
    let reversed: Vec<u8> = sequence.iter().rev().map(|&b| map[b as usize]).collect();
    for line in reversed.chunks(LINE) {
        out.extend_from_slice(line);
        out.push(b'\n');
    }
}

pub fn run(_n: usize, input: &[u8]) -> Vec<u8> {
    let map = complements();
    let mut out = Vec::with_capacity(input.len());
    let mut header: Option<&[u8]> = None;
    let mut sequence = Vec::new();
    for line in input.split(|&b| b == b'\n').filter(|line| !line.is_empty()) {
        if line[0] == b'>' {
            flush(&mut out, header, &sequence, &map);
            header = Some(line);
            sequence.clear();
        } else {
            sequence.extend_from_slice(line);
        }
    }
    flush(&mut out, header, &sequence, &map);
    out
}
