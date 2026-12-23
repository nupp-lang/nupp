//! Havlak's loop recognition over a synthetic control-flow graph. Ported from
//! Are We Fast Yet's Havlak (MIT, see bench/awfy/notices/). Union-find nodes
//! live in an array and refer to each other by index; a loop refers to its
//! parent weakly, and the graph unlinks its blocks when it is dropped, so no
//! reference cycle outlives an iteration.

use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};

use crate::benchmark::{no_answer, Benchmark};
use crate::som::{CustomHash, IdentityDictionary, Set, Vector};

struct BasicBlock {
    in_edges: RefCell<Vector<Block>>,
    out_edges: RefCell<Vector<Block>>,
    name: i32,
}

/// A basic block, compared by identity.
#[derive(Clone)]
struct Block(Rc<BasicBlock>);

impl PartialEq for Block {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}

impl CustomHash for Block {
    fn custom_hash(&self) -> i32 {
        self.0.name
    }
}

impl Block {
    fn new(name: i32) -> Block {
        Block(Rc::new(BasicBlock {
            in_edges: RefCell::new(Vector::with_capacity(2)),
            out_edges: RefCell::new(Vector::with_capacity(2)),
            name,
        }))
    }

    fn num_pred(&self) -> usize {
        self.0.in_edges.borrow().size()
    }
}

#[allow(dead_code)]
struct BasicBlockEdge {
    from: Block,
    to: Block,
}

struct ControlFlowGraph {
    basic_block_map: Vector<Block>,
    start_node: Option<Block>,
    edge_list: Vector<Rc<BasicBlockEdge>>,
}

impl Drop for ControlFlowGraph {
    fn drop(&mut self) {
        self.basic_block_map.for_each(|block| {
            block.0.in_edges.borrow_mut().remove_all();
            block.0.out_edges.borrow_mut().remove_all();
        });
    }
}

impl ControlFlowGraph {
    fn new() -> Self {
        ControlFlowGraph { basic_block_map: Vector::new(), start_node: None, edge_list: Vector::new() }
    }

    fn create_node(&mut self, name: i32) -> Block {
        let node = match self.basic_block_map.at(name as usize) {
            Some(node) => node.clone(),
            None => {
                let node = Block::new(name);
                self.basic_block_map.at_put(name as usize, node.clone());
                node
            }
        };
        if self.num_nodes() == 1 {
            self.start_node = Some(node.clone());
        }
        node
    }

    fn add_edge(&mut self, from_name: i32, to_name: i32) {
        let from = self.create_node(from_name);
        let to = self.create_node(to_name);
        from.0.out_edges.borrow_mut().append(to.clone());
        to.0.in_edges.borrow_mut().append(from.clone());
        self.edge_list.append(Rc::new(BasicBlockEdge { from, to }));
    }

    fn num_nodes(&self) -> usize {
        self.basic_block_map.size()
    }
}

#[allow(dead_code)]
struct SimpleLoop {
    basic_blocks: RefCell<Set<Block>>,
    children: RefCell<Set<Loop>>,
    parent: RefCell<Option<Weak<SimpleLoop>>>,
    header: Option<Block>,
    is_reducible: bool,
    is_root: Cell<bool>,
    nesting_level: Cell<i32>,
    counter: Cell<i32>,
    depth_level: Cell<i32>,
}

/// A loop, compared by identity.
#[derive(Clone)]
struct Loop(Rc<SimpleLoop>);

impl PartialEq for Loop {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}

impl Loop {
    fn new(bb: Option<Block>, is_reducible: bool) -> Loop {
        let mut basic_blocks = Set::new();
        if let Some(bb) = &bb {
            basic_blocks.add(bb.clone());
        }
        Loop(Rc::new(SimpleLoop {
            basic_blocks: RefCell::new(basic_blocks),
            children: RefCell::new(Set::new()),
            parent: RefCell::new(None),
            header: bb,
            is_reducible,
            is_root: Cell::new(false),
            nesting_level: Cell::new(0),
            counter: Cell::new(0),
            depth_level: Cell::new(0),
        }))
    }

    fn add_node(&self, bb: Block) {
        self.0.basic_blocks.borrow_mut().add(bb);
    }

    fn has_parent(&self) -> bool {
        self.0.parent.borrow().is_some()
    }

    fn set_parent(&self, parent: &Loop) {
        *self.0.parent.borrow_mut() = Some(Rc::downgrade(&parent.0));
        parent.0.children.borrow_mut().add(self.clone());
    }

    fn set_nesting_level(&self, level: i32) {
        self.0.nesting_level.set(level);
        if level == 0 {
            self.0.is_root.set(true);
        }
    }
}

struct LoopStructureGraph {
    root: Loop,
    loops: Vector<Loop>,
    loop_counter: i32,
}

impl LoopStructureGraph {
    fn new() -> Self {
        let root = Loop::new(None, true);
        root.set_nesting_level(0);
        root.0.counter.set(0);
        let mut loops = Vector::new();
        loops.append(root.clone());
        LoopStructureGraph { root, loops, loop_counter: 1 }
    }

    fn create_new_loop(&mut self, bb: Option<Block>, is_reducible: bool) -> Loop {
        let new_loop = Loop::new(bb, is_reducible);
        new_loop.0.counter.set(self.loop_counter);
        self.loop_counter += 1;
        self.loops.append(new_loop.clone());
        new_loop
    }

    fn calculate_nesting_level(&self) {
        self.loops.for_each(|liter| {
            if !liter.0.is_root.get() && !liter.has_parent() {
                liter.set_parent(&self.root);
            }
        });
        Self::calculate_nesting_level_rec(&self.root, 0);
    }

    fn calculate_nesting_level_rec(current: &Loop, depth: i32) {
        current.0.depth_level.set(depth);
        current.0.children.borrow().for_each(|liter| {
            Self::calculate_nesting_level_rec(liter, depth + 1);
            current.set_nesting_level(current.0.nesting_level.get().max(1 + liter.0.nesting_level.get()));
        });
    }

    fn num_loops(&self) -> usize {
        self.loops.size()
    }
}

struct UnionFindNode {
    parent: usize,
    bb: Option<Block>,
    loop_: Option<Loop>,
    dfs_number: i32,
}

/// Finds the representative of `start`'s set, pointing the nodes on the way
/// at `start`'s parent, as the suite's version does.
fn find_set(nodes: &mut [UnionFindNode], start: usize) -> usize {
    let mut node_list = Vector::new();
    let mut node = start;
    while node != nodes[node].parent {
        let parent = nodes[node].parent;
        if parent != nodes[parent].parent {
            node_list.append(node);
        }
        node = parent;
    }
    let start_parent = nodes[start].parent;
    node_list.for_each(|&iter| nodes[iter].parent = start_parent);
    node
}

#[derive(Clone, Copy, PartialEq)]
enum BasicBlockClass {
    Top,
    NonHeader,
    Reducible,
    SelfLoop,
    Irreducible,
    Dead,
}

const UNVISITED: i32 = i32::MAX;
const MAXNONBACKPREDS: usize = 32 * 1024;

struct HavlakLoopFinder<'a> {
    cfg: &'a ControlFlowGraph,
    lsg: &'a mut LoopStructureGraph,
    non_back_preds: Vector<Set<i32>>,
    back_preds: Vector<Vector<i32>>,
    number: IdentityDictionary<Block, i32>,
    header: Vec<i32>,
    type_: Vec<BasicBlockClass>,
    last: Vec<i32>,
    nodes: Vec<UnionFindNode>,
}

impl<'a> HavlakLoopFinder<'a> {
    fn new(cfg: &'a ControlFlowGraph, lsg: &'a mut LoopStructureGraph) -> Self {
        HavlakLoopFinder {
            cfg,
            lsg,
            non_back_preds: Vector::new(),
            back_preds: Vector::new(),
            number: IdentityDictionary::new(),
            header: Vec::new(),
            type_: Vec::new(),
            last: Vec::new(),
            nodes: Vec::new(),
        }
    }

    fn is_ancestor(&self, w: i32, v: i32) -> bool {
        w <= v && v <= self.last[w as usize]
    }

    fn do_dfs(&mut self, current_node: &Block, current: i32) -> i32 {
        let node = &mut self.nodes[current as usize];
        node.parent = current as usize;
        node.bb = Some(current_node.clone());
        node.dfs_number = current;
        node.loop_ = None;
        self.number.at_put(current_node.clone(), current);
        let mut last_id = current;
        let outer_blocks = current_node.0.out_edges.borrow();
        for i in 0..outer_blocks.size() {
            let target = outer_blocks.at(i).expect("an out edge");
            if self.number.at(target) == Some(UNVISITED) {
                last_id = self.do_dfs(target, last_id + 1);
            }
        }
        self.last[current as usize] = last_id;
        last_id
    }

    fn init_all_nodes(&mut self) {
        self.cfg.basic_block_map.for_each(|bb| self.number.at_put(bb.clone(), UNVISITED));
        let start = self.cfg.start_node.clone().expect("the graph has a start");
        self.do_dfs(&start, 0);
    }

    fn identify_edges(&mut self, size: usize) {
        for w in 0..size {
            self.header[w] = 0;
            self.type_[w] = BasicBlockClass::NonHeader;
            match self.nodes[w].bb.clone() {
                None => self.type_[w] = BasicBlockClass::Dead,
                Some(node_w) => self.process_edges(&node_w, w),
            }
        }
    }

    fn process_edges(&mut self, node_w: &Block, w: usize) {
        if node_w.num_pred() > 0 {
            node_w.0.in_edges.borrow().for_each(|node_v| {
                let v = self.number.at(node_v).expect("every block is numbered");
                if v != UNVISITED {
                    if self.is_ancestor(w as i32, v) {
                        self.back_preds.at_mut(w).expect("a block's back predecessors").append(v);
                    } else {
                        self.non_back_preds.at_mut(w).expect("a block's other predecessors").add(v);
                    }
                }
            });
        }
    }

    fn find_loops(&mut self) {
        if self.cfg.start_node.is_none() {
            return;
        }
        let size = self.cfg.num_nodes();
        self.non_back_preds.remove_all();
        self.back_preds.remove_all();
        self.number.remove_all();
        self.header = vec![0; size];
        self.type_ = vec![BasicBlockClass::Top; size];
        self.last = vec![0; size];
        self.nodes = Vec::with_capacity(size);
        for i in 0..size {
            self.non_back_preds.append(Set::new());
            self.back_preds.append(Vector::new());
            self.nodes.push(UnionFindNode { parent: i, bb: None, loop_: None, dfs_number: 0 });
        }
        self.init_all_nodes();
        self.identify_edges(size);
        self.header[0] = 0;

        for w in (0..size).rev() {
            let mut node_pool = Vector::new();
            let Some(node_w) = self.nodes[w].bb.clone() else {
                continue;
            };
            self.step_d(w, &mut node_pool);
            let mut work_list = Vector::new();
            node_pool.for_each(|&niter| work_list.append(niter));
            if node_pool.size() != 0 {
                self.type_[w] = BasicBlockClass::Reducible;
            }
            while let Some(x) = work_list.remove_first() {
                let non_back_size = self.non_back_preds.at(self.nodes[x].dfs_number as usize).map_or(0, Set::size);
                if non_back_size > MAXNONBACKPREDS {
                    return;
                }
                self.step_e_process_non_back_preds(w, &mut node_pool, &mut work_list, x);
            }
            if node_pool.size() > 0 || self.type_[w] == BasicBlockClass::SelfLoop {
                let new_loop = self.lsg.create_new_loop(Some(node_w), self.type_[w] != BasicBlockClass::Irreducible);
                self.set_loop_attributes(w, &node_pool, new_loop);
            }
        }
    }

    fn step_e_process_non_back_preds(
        &mut self,
        w: usize,
        node_pool: &mut Vector<usize>,
        work_list: &mut Vector<usize>,
        x: usize,
    ) {
        let x_dfs = self.nodes[x].dfs_number as usize;
        // The set may grow as it is walked, when it is `w`'s own.
        let mut k = 0;
        while let Some(&iter) = self.non_back_preds.at(x_dfs).and_then(|preds| preds.at(k)) {
            let ydash = find_set(&mut self.nodes, iter as usize);
            let ydash_dfs = self.nodes[ydash].dfs_number;
            if !self.is_ancestor(w as i32, ydash_dfs) {
                self.type_[w] = BasicBlockClass::Irreducible;
                self.non_back_preds.at_mut(w).expect("a block's other predecessors").add(ydash_dfs);
            } else if ydash_dfs != w as i32 && !node_pool.has_some(|&e| e == ydash) {
                work_list.append(ydash);
                node_pool.append(ydash);
            }
            k += 1;
        }
    }

    fn set_loop_attributes(&mut self, w: usize, node_pool: &Vector<usize>, new_loop: Loop) {
        self.nodes[w].loop_ = Some(new_loop.clone());
        node_pool.for_each(|&node| {
            self.header[self.nodes[node].dfs_number as usize] = w as i32;
            self.nodes[node].parent = w;
            match &self.nodes[node].loop_ {
                Some(inner) => inner.set_parent(&new_loop),
                None => new_loop.add_node(self.nodes[node].bb.clone().expect("a pooled node has a block")),
            }
        });
    }

    fn step_d(&mut self, w: usize, node_pool: &mut Vector<usize>) {
        let nodes = &mut self.nodes;
        let type_ = &mut self.type_;
        self.back_preds.at(w).expect("a block's back predecessors").for_each(|&v| {
            if v != w as i32 {
                node_pool.append(find_set(nodes, v as usize));
            } else {
                type_[w] = BasicBlockClass::SelfLoop;
            }
        });
    }
}

struct LoopTesterApp {
    cfg: ControlFlowGraph,
    lsg: LoopStructureGraph,
}

impl LoopTesterApp {
    fn new() -> Self {
        let mut cfg = ControlFlowGraph::new();
        cfg.create_node(0);
        LoopTesterApp { cfg, lsg: LoopStructureGraph::new() }
    }

    fn build_diamond(&mut self, start: i32) -> i32 {
        let bb0 = start;
        self.cfg.add_edge(bb0, bb0 + 1);
        self.cfg.add_edge(bb0, bb0 + 2);
        self.cfg.add_edge(bb0 + 1, bb0 + 3);
        self.cfg.add_edge(bb0 + 2, bb0 + 3);
        bb0 + 3
    }

    fn build_connect(&mut self, start: i32, end: i32) {
        self.cfg.add_edge(start, end);
    }

    fn build_straight(&mut self, start: i32, n: i32) -> i32 {
        for i in 0..n {
            self.build_connect(start + i, start + i + 1);
        }
        start + n
    }

    fn build_base_loop(&mut self, from: i32) -> i32 {
        let header = self.build_straight(from, 1);
        let diamond1 = self.build_diamond(header);
        let d11 = self.build_straight(diamond1, 1);
        let diamond2 = self.build_diamond(d11);
        let footer = self.build_straight(diamond2, 1);
        self.build_connect(diamond2, d11);
        self.build_connect(diamond1, header);
        self.build_connect(footer, from);
        self.build_straight(footer, 1)
    }

    fn main(
        &mut self,
        num_dummy_loops: i32,
        find_loop_iterations: i32,
        par_loops: i32,
        ppar_loops: i32,
        pppar_loops: i32,
    ) -> (usize, usize) {
        self.construct_simple_cfg();
        self.add_dummy_loops(num_dummy_loops);
        self.construct_cfg(par_loops, ppar_loops, pppar_loops);
        HavlakLoopFinder::new(&self.cfg, &mut self.lsg).find_loops();
        for _ in 0..find_loop_iterations {
            HavlakLoopFinder::new(&self.cfg, &mut LoopStructureGraph::new()).find_loops();
        }
        self.lsg.calculate_nesting_level();
        (self.lsg.num_loops(), self.cfg.num_nodes())
    }

    fn construct_cfg(&mut self, par_loops: i32, ppar_loops: i32, pppar_loops: i32) {
        let mut n = 2;
        for _ in 0..par_loops {
            self.cfg.create_node(n + 1);
            self.build_connect(2, n + 1);
            n += 1;
            for _ in 0..ppar_loops {
                let top = n;
                n = self.build_straight(n, 1);
                for _ in 0..pppar_loops {
                    n = self.build_base_loop(n);
                }
                let bottom = self.build_straight(n, 1);
                self.build_connect(n, top);
                n = bottom;
            }
            self.build_connect(n, 1);
        }
    }

    fn add_dummy_loops(&mut self, num_dummy_loops: i32) {
        for _ in 0..num_dummy_loops {
            HavlakLoopFinder::new(&self.cfg, &mut self.lsg).find_loops();
        }
    }

    fn construct_simple_cfg(&mut self) {
        self.cfg.create_node(0);
        self.build_base_loop(0);
        self.cfg.create_node(1);
        self.cfg.add_edge(0, 2);
    }
}

#[derive(Default)]
pub struct Havlak;

impl Havlak {
    fn verify_result(r: (usize, usize), inner_iterations: i32) -> bool {
        let expected = match inner_iterations {
            15000 => (46602, 5213),
            1500 => (6102, 5213),
            150 => (2052, 5213),
            15 => (1647, 5213),
            1 => (1605, 5213),
            _ => return no_answer(inner_iterations, format!("{}, {}", r.0, r.1)),
        };
        r == expected
    }
}

impl Benchmark for Havlak {
    fn inner_benchmark_loop(&mut self, inner_iterations: i32) -> bool {
        let result = LoopTesterApp::new().main(inner_iterations, 50, 10, 10, 5);
        Self::verify_result(result, inner_iterations)
    }
}
