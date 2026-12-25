//! binary-trees: allocate and walk perfect binary trees of many depths, keeping
//! one long-lived tree alive throughout.

use std::fmt::Write;

const MIN_DEPTH: usize = 4;

struct Node {
    children: Option<(Box<Node>, Box<Node>)>,
}

fn bottom_up(depth: usize) -> Box<Node> {
    if depth == 0 {
        return Box::new(Node { children: None });
    }
    Box::new(Node { children: Some((bottom_up(depth - 1), bottom_up(depth - 1))) })
}

fn check(node: &Node) -> u64 {
    match &node.children {
        None => 1,
        Some((left, right)) => 1 + check(left) + check(right),
    }
}

pub fn run(n: usize, _input: &[u8]) -> Vec<u8> {
    let max_depth = (MIN_DEPTH + 2).max(n);
    let mut out = String::new();
    let stretch = max_depth + 1;
    writeln!(out, "stretch tree of depth {stretch}\t check: {}", check(&bottom_up(stretch))).unwrap();

    let long_lived = bottom_up(max_depth);
    let mut depth = MIN_DEPTH;
    while depth <= max_depth {
        let iterations: u64 = 1 << (max_depth - depth + MIN_DEPTH);
        let mut total = 0;
        for _ in 0..iterations {
            total += check(&bottom_up(depth));
        }
        writeln!(out, "{iterations}\t trees of depth {depth}\t check: {total}").unwrap();
        depth += 2;
    }
    writeln!(out, "long lived tree of depth {max_depth}\t check: {}", check(&long_lived)).unwrap();
    out.into_bytes()
}
