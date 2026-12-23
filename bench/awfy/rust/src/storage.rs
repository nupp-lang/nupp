//! A tree of arrays, for allocation. Ported from Are We Fast Yet's Storage
//! (MIT, see bench/awfy/notices/).

use crate::benchmark::Simple;
use crate::som::Random;

/// A leaf's empty slots or a node's four subtrees.
enum Tree {
    Leaf(#[allow(dead_code)] Vec<Option<Box<Tree>>>),
    Node(#[allow(dead_code)] Vec<Tree>),
}

#[derive(Default)]
pub struct Storage {
    count: i32,
    leaf_sum: i32,
}

impl Storage {
    fn build_tree_depth(&mut self, depth: i32, random: &mut Random) -> Tree {
        self.count += 1;
        if depth == 1 {
            let size = random.next() % 10 + 1;
            let mut leaf = Vec::with_capacity(size as usize);
            leaf.resize_with(size as usize, || None);
            self.leaf_sum += size;
            Tree::Leaf(leaf)
        } else {
            Tree::Node((0..4).map(|_| self.build_tree_depth(depth - 1, random)).collect())
        }
    }
}

impl Simple for Storage {
    type Result = i32;

    fn benchmark(&mut self) -> i32 {
        let mut random = Random::default();
        self.count = 0;
        self.leaf_sum = 0;
        std::hint::black_box(self.build_tree_depth(7, &mut random));
        self.leaf_sum
    }

    fn verify_result(&self, result: i32) -> bool {
        result == 22420 && self.count == 5461
    }
}
