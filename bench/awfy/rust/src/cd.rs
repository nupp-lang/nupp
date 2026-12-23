//! Collision detection between simulated aircraft, over red-black trees.
//! Ported from Are We Fast Yet's CD (MIT, see bench/awfy/notices/). The tree
//! keeps its nodes in an arena and links them by index, which is how safe
//! Rust spells a structure with parent pointers.

use crate::benchmark::{no_answer, Benchmark};
use crate::som::Vector;

const MIN_X: f64 = 0.0;
const MIN_Y: f64 = 0.0;
const MAX_X: f64 = 1000.0;
const MAX_Y: f64 = 1000.0;
const MIN_Z: f64 = 0.0;
const MAX_Z: f64 = 10.0;
const PROXIMITY_RADIUS: f64 = 1.0;
const GOOD_VOXEL_SIZE: f64 = PROXIMITY_RADIUS * 2.0;

/// A total order a tree key has.
trait Comparable {
    fn compare_to(&self, other: &Self) -> i32;
}

#[derive(Clone, Copy)]
struct Vector2D {
    x: f64,
    y: f64,
}

impl Vector2D {
    fn plus(self, other: Vector2D) -> Vector2D {
        Vector2D { x: self.x + other.x, y: self.y + other.y }
    }

    fn minus(self, other: Vector2D) -> Vector2D {
        Vector2D { x: self.x - other.x, y: self.y - other.y }
    }
}

fn compare_numbers(a: f64, b: f64) -> i32 {
    if a == b {
        return 0;
    }
    if a < b {
        return -1;
    }
    if a > b {
        return 1;
    }
    // One of them is NaN.
    if a == a {
        return 1;
    }
    -1
}

impl Comparable for Vector2D {
    fn compare_to(&self, other: &Self) -> i32 {
        let result = compare_numbers(self.x, other.x);
        if result != 0 {
            return result;
        }
        compare_numbers(self.y, other.y)
    }
}

#[derive(Clone, Copy)]
struct Vector3D {
    x: f64,
    y: f64,
    z: f64,
}

impl Vector3D {
    fn plus(self, other: Vector3D) -> Vector3D {
        Vector3D { x: self.x + other.x, y: self.y + other.y, z: self.z + other.z }
    }

    fn minus(self, other: Vector3D) -> Vector3D {
        Vector3D { x: self.x - other.x, y: self.y - other.y, z: self.z - other.z }
    }

    fn dot(self, other: Vector3D) -> f64 {
        self.x * other.x + self.y * other.y + self.z * other.z
    }

    fn squared_magnitude(self) -> f64 {
        self.dot(self)
    }

    fn magnitude(self) -> f64 {
        self.squared_magnitude().sqrt()
    }

    fn times(self, amount: f64) -> Vector3D {
        Vector3D { x: self.x * amount, y: self.y * amount, z: self.z * amount }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Color {
    Red,
    Black,
}

struct Node<K, V> {
    key: K,
    value: V,
    left: Option<usize>,
    right: Option<usize>,
    parent: Option<usize>,
    color: Color,
}

enum InsertResult<V> {
    New(usize),
    Existing(V),
}

struct RedBlackTree<K, V> {
    nodes: Vec<Node<K, V>>,
    free: Vec<usize>,
    root: Option<usize>,
}

impl<K: Comparable, V> RedBlackTree<K, V> {
    fn new() -> Self {
        RedBlackTree { nodes: Vec::new(), free: Vec::new(), root: None }
    }

    fn left(&self, n: usize) -> Option<usize> {
        self.nodes[n].left
    }

    fn right(&self, n: usize) -> Option<usize> {
        self.nodes[n].right
    }

    fn parent(&self, n: usize) -> Option<usize> {
        self.nodes[n].parent
    }

    fn color(&self, n: usize) -> Color {
        self.nodes[n].color
    }

    fn set_color(&mut self, n: usize, color: Color) {
        self.nodes[n].color = color;
    }

    fn is_black(&self, n: Option<usize>) -> bool {
        n.is_none_or(|n| self.color(n) == Color::Black)
    }

    fn tree_minimum(&self, x: usize) -> usize {
        let mut current = x;
        while let Some(left) = self.left(current) {
            current = left;
        }
        current
    }

    fn successor(&self, x: usize) -> Option<usize> {
        if let Some(right) = self.right(x) {
            return Some(self.tree_minimum(right));
        }
        let mut x = x;
        let mut y = self.parent(x);
        while let Some(yn) = y {
            if Some(x) != self.right(yn) {
                break;
            }
            x = yn;
            y = self.parent(yn);
        }
        y
    }

    fn put(&mut self, key: K, value: V) -> Option<V> {
        let mut x = match self.tree_insert(key, value) {
            InsertResult::Existing(old_value) => return Some(old_value),
            InsertResult::New(node) => node,
        };
        while Some(x) != self.root {
            let p = self.parent(x).expect("a node below the root has a parent");
            if self.color(p) != Color::Red {
                break;
            }
            let g = self.parent(p).expect("a red node has a parent");
            if Some(p) == self.left(g) {
                match self.right(g).filter(|&y| self.color(y) == Color::Red) {
                    Some(y) => {
                        self.set_color(p, Color::Black);
                        self.set_color(y, Color::Black);
                        self.set_color(g, Color::Red);
                        x = g;
                    }
                    None => {
                        if Some(x) == self.right(p) {
                            x = p;
                            self.left_rotate(x);
                        }
                        let p = self.parent(x).expect("a rotated node has a parent");
                        let g = self.parent(p).expect("its parent has a parent");
                        self.set_color(p, Color::Black);
                        self.set_color(g, Color::Red);
                        self.right_rotate(g);
                    }
                }
            } else {
                match self.left(g).filter(|&y| self.color(y) == Color::Red) {
                    Some(y) => {
                        self.set_color(p, Color::Black);
                        self.set_color(y, Color::Black);
                        self.set_color(g, Color::Red);
                        x = g;
                    }
                    None => {
                        if Some(x) == self.left(p) {
                            x = p;
                            self.right_rotate(x);
                        }
                        let p = self.parent(x).expect("a rotated node has a parent");
                        let g = self.parent(p).expect("its parent has a parent");
                        self.set_color(p, Color::Black);
                        self.set_color(g, Color::Red);
                        self.left_rotate(g);
                    }
                }
            }
        }
        let root = self.root.expect("an inserted tree has a root");
        self.set_color(root, Color::Black);
        None
    }

    fn remove(&mut self, key: &K) {
        let Some(z) = self.find_node(key) else {
            return;
        };
        let y = if self.left(z).is_none() || self.right(z).is_none() {
            z
        } else {
            self.successor(z).expect("a node with two children has a successor")
        };
        let x = if self.left(y).is_some() { self.left(y) } else { self.right(y) };
        let x_parent = match x {
            Some(x) => {
                self.nodes[x].parent = self.parent(y);
                self.parent(x)
            }
            None => self.parent(y),
        };
        match self.parent(y) {
            None => self.root = x,
            Some(yp) => self.replace_child(yp, y, x),
        }
        if y != z {
            if self.color(y) == Color::Black {
                self.remove_fixup(x, x_parent);
            }
            self.nodes[y].parent = self.parent(z);
            self.nodes[y].color = self.color(z);
            self.nodes[y].left = self.left(z);
            self.nodes[y].right = self.right(z);
            if let Some(left) = self.left(z) {
                self.nodes[left].parent = Some(y);
            }
            if let Some(right) = self.right(z) {
                self.nodes[right].parent = Some(y);
            }
            match self.parent(z) {
                Some(zp) => self.replace_child(zp, z, Some(y)),
                None => self.root = Some(y),
            }
        } else if self.color(y) == Color::Black {
            self.remove_fixup(x, x_parent);
        }
        self.free.push(z);
    }

    fn get(&self, key: &K) -> Option<&V> {
        self.find_node(key).map(|n| &self.nodes[n].value)
    }

    fn get_mut(&mut self, key: &K) -> Option<&mut V> {
        self.find_node(key).map(|n| &mut self.nodes[n].value)
    }

    fn for_each<'a>(&'a self, mut fn_: impl FnMut(&'a K, &'a V)) {
        let Some(root) = self.root else {
            return;
        };
        let mut current = Some(self.tree_minimum(root));
        while let Some(n) = current {
            fn_(&self.nodes[n].key, &self.nodes[n].value);
            current = self.successor(n);
        }
    }

    fn find_node(&self, key: &K) -> Option<usize> {
        let mut current = self.root;
        while let Some(n) = current {
            let comparison_result = key.compare_to(&self.nodes[n].key);
            if comparison_result == 0 {
                return Some(n);
            }
            current = if comparison_result < 0 { self.left(n) } else { self.right(n) };
        }
        None
    }

    fn tree_insert(&mut self, key: K, value: V) -> InsertResult<V> {
        let mut y = None;
        let mut x = self.root;
        while let Some(n) = x {
            y = Some(n);
            let comparison_result = key.compare_to(&self.nodes[n].key);
            if comparison_result < 0 {
                x = self.left(n);
            } else if comparison_result > 0 {
                x = self.right(n);
            } else {
                return InsertResult::Existing(std::mem::replace(&mut self.nodes[n].value, value));
            }
        }
        let goes_left = y.is_some_and(|y| key.compare_to(&self.nodes[y].key) < 0);
        let node = Node { key, value, left: None, right: None, parent: y, color: Color::Red };
        let z = match self.free.pop() {
            Some(slot) => {
                self.nodes[slot] = node;
                slot
            }
            None => {
                self.nodes.push(node);
                self.nodes.len() - 1
            }
        };
        match y {
            None => self.root = Some(z),
            Some(y) if goes_left => self.nodes[y].left = Some(z),
            Some(y) => self.nodes[y].right = Some(z),
        }
        InsertResult::New(z)
    }

    fn replace_child(&mut self, parent: usize, old: usize, new: Option<usize>) {
        if Some(old) == self.left(parent) {
            self.nodes[parent].left = new;
        } else {
            self.nodes[parent].right = new;
        }
    }

    fn left_rotate(&mut self, x: usize) -> usize {
        let y = self.right(x).expect("a left rotation has a right child");
        self.nodes[x].right = self.left(y);
        if let Some(yl) = self.left(y) {
            self.nodes[yl].parent = Some(x);
        }
        self.nodes[y].parent = self.parent(x);
        match self.parent(x) {
            None => self.root = Some(y),
            Some(xp) => self.replace_child(xp, x, Some(y)),
        }
        self.nodes[y].left = Some(x);
        self.nodes[x].parent = Some(y);
        y
    }

    fn right_rotate(&mut self, y: usize) -> usize {
        let x = self.left(y).expect("a right rotation has a left child");
        self.nodes[y].left = self.right(x);
        if let Some(xr) = self.right(x) {
            self.nodes[xr].parent = Some(y);
        }
        self.nodes[x].parent = self.parent(y);
        match self.parent(y) {
            None => self.root = Some(x),
            Some(yp) => self.replace_child(yp, y, Some(x)),
        }
        self.nodes[x].right = Some(y);
        self.nodes[y].parent = Some(x);
        x
    }

    fn remove_fixup(&mut self, mut x: Option<usize>, mut x_parent: Option<usize>) {
        while x != self.root && self.is_black(x) {
            let xp = x_parent.expect("a node below the root has a parent");
            if x == self.left(xp) {
                let mut w = self.right(xp).expect("a black node has a sibling");
                if self.color(w) == Color::Red {
                    self.set_color(w, Color::Black);
                    self.set_color(xp, Color::Red);
                    self.left_rotate(xp);
                    w = self.right(xp).expect("a black node has a sibling");
                }
                if self.is_black(self.left(w)) && self.is_black(self.right(w)) {
                    self.set_color(w, Color::Red);
                    x = Some(xp);
                    x_parent = self.parent(xp);
                } else {
                    if self.is_black(self.right(w)) {
                        let wl = self.left(w).expect("a red child");
                        self.set_color(wl, Color::Black);
                        self.set_color(w, Color::Red);
                        self.right_rotate(w);
                        w = self.right(xp).expect("a black node has a sibling");
                    }
                    self.set_color(w, self.color(xp));
                    self.set_color(xp, Color::Black);
                    if let Some(wr) = self.right(w) {
                        self.set_color(wr, Color::Black);
                    }
                    self.left_rotate(xp);
                    x = self.root;
                    x_parent = x.and_then(|x| self.parent(x));
                }
            } else {
                let mut w = self.left(xp).expect("a black node has a sibling");
                if self.color(w) == Color::Red {
                    self.set_color(w, Color::Black);
                    self.set_color(xp, Color::Red);
                    self.right_rotate(xp);
                    w = self.left(xp).expect("a black node has a sibling");
                }
                if self.is_black(self.right(w)) && self.is_black(self.left(w)) {
                    self.set_color(w, Color::Red);
                    x = Some(xp);
                    x_parent = self.parent(xp);
                } else {
                    if self.is_black(self.left(w)) {
                        let wr = self.right(w).expect("a red child");
                        self.set_color(wr, Color::Black);
                        self.set_color(w, Color::Red);
                        self.left_rotate(w);
                        w = self.left(xp).expect("a black node has a sibling");
                    }
                    self.set_color(w, self.color(xp));
                    self.set_color(xp, Color::Black);
                    if let Some(wl) = self.left(w) {
                        self.set_color(wl, Color::Black);
                    }
                    self.right_rotate(xp);
                    x = self.root;
                    x_parent = x.and_then(|x| self.parent(x));
                }
            }
        }
        if let Some(x) = x {
            self.set_color(x, Color::Black);
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
struct CallSign {
    value: i32,
}

impl Comparable for CallSign {
    fn compare_to(&self, other: &Self) -> i32 {
        if self.value == other.value {
            0
        } else if self.value < other.value {
            -1
        } else {
            1
        }
    }
}

#[derive(Clone, Copy)]
struct Aircraft {
    callsign: CallSign,
    position: Vector3D,
}

#[derive(Clone, Copy)]
#[allow(dead_code)]
struct Collision {
    aircraft_a: CallSign,
    aircraft_b: CallSign,
    position: Vector3D,
}

#[derive(Clone, Copy)]
struct Motion {
    callsign: CallSign,
    pos_one: Vector3D,
    pos_two: Vector3D,
}

impl Motion {
    fn delta(&self) -> Vector3D {
        self.pos_two.minus(self.pos_one)
    }

    fn find_intersection(&self, other: &Motion) -> Option<Vector3D> {
        let init1 = self.pos_one;
        let init2 = other.pos_one;
        let vec1 = self.delta();
        let vec2 = other.delta();
        let radius = PROXIMITY_RADIUS;
        let a = vec2.minus(vec1).squared_magnitude();
        if a != 0.0 {
            let b = 2.0 * init1.minus(init2).dot(vec1.minus(vec2));
            let c = -radius * radius + init2.minus(init1).squared_magnitude();
            let discr = b * b - 4.0 * a * c;
            if discr < 0.0 {
                return None;
            }
            let v1 = (-b - discr.sqrt()) / (2.0 * a);
            let v2 = (-b + discr.sqrt()) / (2.0 * a);
            if v1 <= v2 && ((v1 <= 1.0 && 1.0 <= v2) || (v1 <= 0.0 && 0.0 <= v2) || (0.0 <= v1 && v2 <= 1.0)) {
                let v = if v1 <= 0.0 { 0.0 } else { v1 };
                let result1 = init1.plus(vec1.times(v));
                let result2 = init2.plus(vec2.times(v));
                let result = result1.plus(result2).times(0.5);
                if result.x >= MIN_X
                    && result.x <= MAX_X
                    && result.y >= MIN_Y
                    && result.y <= MAX_Y
                    && result.z >= MIN_Z
                    && result.z <= MAX_Z
                {
                    return Some(result);
                }
            }
            return None;
        }
        let dist = init2.minus(init1).magnitude();
        if dist <= radius {
            return Some(init1.plus(init2).times(0.5));
        }
        None
    }
}

const HORIZONTAL: Vector2D = Vector2D { x: GOOD_VOXEL_SIZE, y: 0.0 };
const VERTICAL: Vector2D = Vector2D { x: 0.0, y: GOOD_VOXEL_SIZE };

type VoxelMap = RedBlackTree<Vector2D, Vector<Motion>>;

struct CollisionDetector {
    state: RedBlackTree<CallSign, Vector3D>,
}

impl CollisionDetector {
    fn new() -> Self {
        CollisionDetector { state: RedBlackTree::new() }
    }

    fn handle_new_frame(&mut self, frame: &Vector<Aircraft>) -> Vector<Collision> {
        let mut motions = Vector::new();
        let mut seen: RedBlackTree<CallSign, bool> = RedBlackTree::new();
        frame.for_each(|aircraft| {
            let old_position = self.state.put(aircraft.callsign, aircraft.position);
            let new_position = aircraft.position;
            seen.put(aircraft.callsign, true);
            let old_position = old_position.unwrap_or(new_position);
            motions.append(Motion { callsign: aircraft.callsign, pos_one: old_position, pos_two: new_position });
        });

        let mut to_remove = Vector::new();
        self.state.for_each(|key, _| {
            if seen.get(key) != Some(&true) {
                to_remove.append(*key);
            }
        });
        to_remove.for_each(|key| self.state.remove(key));

        let mut voxel_map = VoxelMap::new();
        motions.for_each(|motion| Self::draw_motion_on_voxel_map(&mut voxel_map, motion));
        let all_reduced = Self::reduce_collision_set(&voxel_map);
        let mut collisions = Vector::new();
        all_reduced.for_each(|reduced| {
            for i in 0..reduced.size() {
                let motion1 = reduced.at(i).expect("a motion");
                for j in i + 1..reduced.size() {
                    let motion2 = reduced.at(j).expect("a motion");
                    if let Some(collision) = motion1.find_intersection(motion2) {
                        collisions.append(Collision {
                            aircraft_a: motion1.callsign,
                            aircraft_b: motion2.callsign,
                            position: collision,
                        });
                    }
                }
            }
        });
        collisions
    }

    fn is_in_voxel(voxel: Vector2D, motion: &Motion) -> bool {
        if voxel.x > MAX_X || voxel.x < MIN_X || voxel.y > MAX_Y || voxel.y < MIN_Y {
            return false;
        }
        let init = motion.pos_one;
        let fin = motion.pos_two;
        let v_s = GOOD_VOXEL_SIZE;
        let r = PROXIMITY_RADIUS / 2.0;
        let v_x = voxel.x;
        let x0 = init.x;
        let xv = fin.x - init.x;
        let v_y = voxel.y;
        let y0 = init.y;
        let yv = fin.y - init.y;
        let mut low_x = (v_x - r - x0) / xv;
        let mut high_x = (v_x + v_s + r - x0) / xv;
        if xv < 0.0 {
            std::mem::swap(&mut low_x, &mut high_x);
        }
        let mut low_y = (v_y - r - y0) / yv;
        let mut high_y = (v_y + v_s + r - y0) / yv;
        if yv < 0.0 {
            std::mem::swap(&mut low_y, &mut high_y);
        }
        ((xv == 0.0 && v_x <= x0 + r && x0 - r <= v_x + v_s)
            || (low_x <= 1.0 && 1.0 <= high_x)
            || (low_x <= 0.0 && 0.0 <= high_x)
            || (0.0 <= low_x && high_x <= 1.0))
            && ((yv == 0.0 && v_y <= y0 + r && y0 - r <= v_y + v_s)
                || ((low_y <= 1.0 && 1.0 <= high_y)
                    || (low_y <= 0.0 && 0.0 <= high_y)
                    || (0.0 <= low_y && high_y <= 1.0)))
            && (xv == 0.0
                || yv == 0.0
                || (low_y <= high_x && high_x <= high_y)
                || (low_y <= low_x && low_x <= high_y)
                || (low_x <= low_y && high_y <= high_x))
    }

    fn put_into_map(voxel_map: &mut VoxelMap, voxel: Vector2D, motion: &Motion) {
        match voxel_map.get_mut(&voxel) {
            Some(array) => array.append(*motion),
            None => {
                let mut array = Vector::new();
                array.append(*motion);
                voxel_map.put(voxel, array);
            }
        }
    }

    fn recurse(
        voxel_map: &mut VoxelMap,
        seen: &mut RedBlackTree<Vector2D, bool>,
        next_voxel: Vector2D,
        motion: &Motion,
    ) {
        if !Self::is_in_voxel(next_voxel, motion) {
            return;
        }
        if seen.put(next_voxel, true) == Some(true) {
            return;
        }
        Self::put_into_map(voxel_map, next_voxel, motion);
        Self::recurse(voxel_map, seen, next_voxel.minus(HORIZONTAL), motion);
        Self::recurse(voxel_map, seen, next_voxel.plus(HORIZONTAL), motion);
        Self::recurse(voxel_map, seen, next_voxel.minus(VERTICAL), motion);
        Self::recurse(voxel_map, seen, next_voxel.plus(VERTICAL), motion);
        Self::recurse(voxel_map, seen, next_voxel.minus(HORIZONTAL).minus(VERTICAL), motion);
        Self::recurse(voxel_map, seen, next_voxel.minus(HORIZONTAL).plus(VERTICAL), motion);
        Self::recurse(voxel_map, seen, next_voxel.plus(HORIZONTAL).minus(VERTICAL), motion);
        Self::recurse(voxel_map, seen, next_voxel.plus(HORIZONTAL).plus(VERTICAL), motion);
    }

    fn reduce_collision_set(voxel_map: &VoxelMap) -> Vector<&Vector<Motion>> {
        let mut result = Vector::new();
        voxel_map.for_each(|_, value| {
            if value.size() > 1 {
                result.append(value);
            }
        });
        result
    }

    fn voxel_hash(position: Vector3D) -> Vector2D {
        let x_div = (position.x / GOOD_VOXEL_SIZE) as i32;
        let y_div = (position.y / GOOD_VOXEL_SIZE) as i32;
        let mut x = GOOD_VOXEL_SIZE * f64::from(x_div);
        let mut y = GOOD_VOXEL_SIZE * f64::from(y_div);
        if position.x < 0.0 {
            x -= GOOD_VOXEL_SIZE;
        }
        if position.y < 0.0 {
            y -= GOOD_VOXEL_SIZE;
        }
        Vector2D { x, y }
    }

    fn draw_motion_on_voxel_map(voxel_map: &mut VoxelMap, motion: &Motion) {
        let mut seen = RedBlackTree::new();
        Self::recurse(voxel_map, &mut seen, Self::voxel_hash(motion.pos_one), motion);
    }
}

struct Simulator {
    aircraft: Vector<CallSign>,
}

impl Simulator {
    fn new(num_aircraft: i32) -> Self {
        let mut aircraft = Vector::new();
        for i in 0..num_aircraft {
            aircraft.append(CallSign { value: i });
        }
        Simulator { aircraft }
    }

    fn simulate(&self, time: f64) -> Vector<Aircraft> {
        let mut frame = Vector::new();
        let mut i = 0;
        while i < self.aircraft.size() {
            let offset = f64::from(i as i32 * 3);
            frame.append(Aircraft {
                callsign: *self.aircraft.at(i).expect("a call sign"),
                position: Vector3D { x: time, y: time.cos() * 2.0 + offset, z: 10.0 },
            });
            frame.append(Aircraft {
                callsign: *self.aircraft.at(i + 1).expect("a call sign"),
                position: Vector3D { x: time, y: time.sin() * 2.0 + offset, z: 10.0 },
            });
            i += 2;
        }
        frame
    }
}

#[derive(Default)]
pub struct CD;

impl CD {
    fn benchmark(num_aircrafts: i32) -> i32 {
        let num_frames = 200;
        let simulator = Simulator::new(num_aircrafts);
        let mut detector = CollisionDetector::new();
        let mut actual_collisions = 0;
        for i in 0..num_frames {
            let time = f64::from(i) / 10.0;
            let collisions = detector.handle_new_frame(&simulator.simulate(time));
            actual_collisions += collisions.size() as i32;
        }
        actual_collisions
    }

    fn verify_result(actual_collisions: i32, num_aircrafts: i32) -> bool {
        let expected = match num_aircrafts {
            1000 | 500 => 14484,
            250 => 10830,
            200 => 8655,
            100 => 4305,
            10 => 390,
            2 => 42,
            _ => return no_answer(num_aircrafts, actual_collisions),
        };
        actual_collisions == expected
    }
}

impl Benchmark for CD {
    fn inner_benchmark_loop(&mut self, inner_iterations: i32) -> bool {
        Self::verify_result(Self::benchmark(inner_iterations), inner_iterations)
    }
}
