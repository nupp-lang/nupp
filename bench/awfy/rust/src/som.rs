//! The collections every benchmark shares, as Are We Fast Yet's SOM core
//! library defines them (MIT, see bench/awfy/notices/). Storage is a
//! fixed-size array grown by copying, as the suite's rules say. It carries
//! the library's whole interface, used or not.

#![allow(dead_code)]

pub const INITIAL_SIZE: usize = 10;
const INITIAL_CAPACITY: usize = 16;

/// A growable array over fixed-size storage.
pub struct Vector<E> {
    storage: Vec<Option<E>>,
    first_idx: usize,
    last_idx: usize,
}

/// `size` empty slots.
fn empty<E>(size: usize) -> Vec<Option<E>> {
    let mut storage = Vec::with_capacity(size);
    storage.resize_with(size, || None);
    storage
}

impl<E> Default for Vector<E> {
    fn default() -> Self {
        Self::new()
    }
}

impl<E> Vector<E> {
    pub fn new() -> Self {
        Self::with_capacity(INITIAL_SIZE)
    }

    pub fn with_capacity(size: usize) -> Self {
        Vector { storage: empty(size), first_idx: 0, last_idx: 0 }
    }

    pub fn with(elem: E) -> Self {
        let mut v = Self::with_capacity(1);
        v.append(elem);
        v
    }

    pub fn at(&self, idx: usize) -> Option<&E> {
        self.storage.get(idx).and_then(Option::as_ref)
    }

    pub fn at_mut(&mut self, idx: usize) -> Option<&mut E> {
        self.storage.get_mut(idx).and_then(Option::as_mut)
    }

    pub fn at_put(&mut self, idx: usize, val: E) {
        if self.storage.is_empty() {
            self.storage = empty((idx + 1).max(INITIAL_SIZE));
        } else if idx >= self.storage.len() {
            let mut new_length = self.storage.len();
            while new_length <= idx {
                new_length *= 2;
            }
            self.grow(new_length);
        }
        self.storage[idx] = Some(val);
        if self.last_idx < idx + 1 {
            self.last_idx = idx + 1;
        }
    }

    pub fn append(&mut self, elem: E) {
        if self.storage.is_empty() {
            self.storage = empty(INITIAL_SIZE);
        } else if self.last_idx >= self.storage.len() {
            self.grow(2 * self.storage.len());
        }
        self.storage[self.last_idx] = Some(elem);
        self.last_idx += 1;
    }

    /// Copies the storage into a larger array; moving each element is how
    /// Rust copies the reference Java's `Arrays.copyOf` would.
    fn grow(&mut self, length: usize) {
        let mut copy = Vec::with_capacity(length);
        copy.append(&mut self.storage);
        copy.resize_with(length, || None);
        self.storage = copy;
    }

    pub fn is_empty(&self) -> bool {
        self.last_idx == self.first_idx
    }

    pub fn for_each(&self, mut fn_: impl FnMut(&E)) {
        for slot in &self.storage[self.first_idx..self.last_idx] {
            fn_(slot.as_ref().expect("a vector slot below its end is filled"));
        }
    }

    pub fn has_some(&self, mut fn_: impl FnMut(&E) -> bool) -> bool {
        self.storage[self.first_idx..self.last_idx]
            .iter()
            .any(|slot| fn_(slot.as_ref().expect("a vector slot below its end is filled")))
    }

    pub fn get_one(&self, mut fn_: impl FnMut(&E) -> bool) -> Option<&E> {
        self.storage[self.first_idx..self.last_idx].iter().flatten().find(|e| fn_(e))
    }

    pub fn first(&self) -> Option<&E> {
        if self.is_empty() {
            None
        } else {
            self.storage[self.first_idx].as_ref()
        }
    }

    pub fn remove_all(&mut self) {
        self.first_idx = 0;
        self.last_idx = 0;
        self.storage = empty(self.storage.len());
    }

    pub fn size(&self) -> usize {
        self.last_idx - self.first_idx
    }

    pub fn capacity(&self) -> usize {
        self.storage.len()
    }

}

impl<E: Clone> Vector<E> {
    pub fn remove_first(&mut self) -> Option<E> {
        if self.is_empty() {
            return None;
        }
        self.first_idx += 1;
        self.storage[self.first_idx - 1].clone()
    }

    /// Sorts in place; `precedes(a, b)` says whether `a` may come first.
    pub fn sort(&mut self, precedes: impl Fn(&E, &E) -> bool) {
        if self.size() > 0 {
            self.sort_range(self.first_idx, self.last_idx - 1, &precedes);
        }
    }

    fn get(&self, i: usize) -> E {
        self.storage[i].clone().expect("a vector slot below its end is filled")
    }

    fn sort_range(&mut self, i: usize, j: usize, precedes: &impl Fn(&E, &E) -> bool) {
        let n = j + 1 - i;
        if n <= 1 {
            return;
        }
        let mut di = self.get(i);
        let mut dj = self.get(j);
        if !precedes(&di, &dj) {
            self.storage.swap(i, j);
            std::mem::swap(&mut di, &mut dj);
        }
        if n > 2 {
            let ij = (i + j) / 2;
            let mut dij = self.get(ij);
            if precedes(&di, &dij) {
                if !precedes(&dij, &dj) {
                    self.storage.swap(j, ij);
                    dij = dj;
                }
            } else {
                self.storage.swap(i, ij);
                dij = di;
            }
            if n > 3 {
                let mut k = i;
                let mut l = j - 1;
                loop {
                    while k <= l && precedes(&dij, &self.get(l)) {
                        l -= 1;
                    }
                    k += 1;
                    while k <= l && precedes(&self.get(k), &dij) {
                        k += 1;
                    }
                    if k > l {
                        break;
                    }
                    self.storage.swap(k, l);
                }
                self.sort_range(i, l, precedes);
                self.sort_range(k, j, precedes);
            }
        }
    }
}

impl<E: Clone + PartialEq> Vector<E> {
    pub fn remove(&mut self, obj: &E) -> bool {
        if self.is_empty() {
            return false;
        }
        let mut new_array = empty(self.capacity());
        let mut new_last = 0;
        let mut found = false;
        self.for_each(|it| {
            if it == obj {
                found = true;
            } else {
                new_array[new_last] = Some(it.clone());
                new_last += 1;
            }
        });
        self.storage = new_array;
        self.last_idx = new_last;
        self.first_idx = 0;
        found
    }
}

/// A set of distinct elements, kept in the order they were added. Callers
/// choose identity or value equality by what `PartialEq` their element has.
pub struct Set<E> {
    items: Vector<E>,
}

impl<E: Clone + PartialEq> Default for Set<E> {
    fn default() -> Self {
        Self::new()
    }
}

impl<E: Clone + PartialEq> Set<E> {
    pub fn new() -> Self {
        Set { items: Vector::with_capacity(INITIAL_SIZE) }
    }

    pub fn size(&self) -> usize {
        self.items.size()
    }

    pub fn for_each(&self, fn_: impl FnMut(&E)) {
        self.items.for_each(fn_);
    }

    pub fn has_some(&self, fn_: impl FnMut(&E) -> bool) -> bool {
        self.items.has_some(fn_)
    }

    /// The element added `idx`th, counting from zero, for walking a set
    /// that grows while it is walked.
    pub fn at(&self, idx: usize) -> Option<&E> {
        self.items.at(idx)
    }

    pub fn add(&mut self, obj: E) {
        if !self.contains(&obj) {
            self.items.append(obj);
        }
    }

    pub fn contains(&self, obj: &E) -> bool {
        self.has_some(|it| it == obj)
    }

    pub fn remove_all(&mut self) {
        self.items.remove_all();
    }
}

/// What a dictionary key hashes by.
pub trait CustomHash {
    fn custom_hash(&self) -> i32;
}

struct Entry<K, V> {
    hash: i32,
    key: K,
    value: V,
    next: Option<Box<Entry<K, V>>>,
}

/// A hash table keyed by identity, with buckets split as it grows. Keys
/// compare by whatever `PartialEq` the caller gives them, which for the
/// suite's keys is identity.
pub struct IdentityDictionary<K, V> {
    buckets: Vec<Option<Box<Entry<K, V>>>>,
    size: usize,
}

impl<K: CustomHash + PartialEq + Clone, V: Clone> Default for IdentityDictionary<K, V> {
    fn default() -> Self {
        Self::new()
    }
}

impl<K: CustomHash + PartialEq + Clone, V: Clone> IdentityDictionary<K, V> {
    pub fn new() -> Self {
        Self::with_capacity(INITIAL_CAPACITY)
    }

    pub fn with_capacity(size: usize) -> Self {
        let mut buckets = Vec::with_capacity(size);
        buckets.resize_with(size, || None);
        IdentityDictionary { buckets, size: 0 }
    }

    fn hash(key: &K) -> i32 {
        let hash = key.custom_hash();
        hash ^ ((hash as u32) >> 16) as i32
    }

    pub fn size(&self) -> usize {
        self.size
    }

    pub fn is_empty(&self) -> bool {
        self.size == 0
    }

    fn bucket_idx(&self, hash: i32) -> usize {
        ((self.buckets.len() - 1) as i32 & hash) as usize
    }

    pub fn at(&self, key: &K) -> Option<V> {
        let hash = Self::hash(key);
        let mut e = self.buckets[self.bucket_idx(hash)].as_deref();
        while let Some(entry) = e {
            if entry.hash == hash && entry.key == *key {
                return Some(entry.value.clone());
            }
            e = entry.next.as_deref();
        }
        None
    }

    pub fn contains_key(&self, key: &K) -> bool {
        self.at(key).is_some()
    }

    pub fn at_put(&mut self, key: K, value: V) {
        let hash = Self::hash(&key);
        let i = self.bucket_idx(hash);
        let mut slot = &mut self.buckets[i];
        loop {
            match slot {
                None => {
                    *slot = Some(Box::new(Entry { hash, key, value, next: None }));
                    self.size += 1;
                    break;
                }
                Some(entry) if entry.hash == hash && entry.key == key => {
                    entry.value = value;
                    break;
                }
                Some(entry) => slot = &mut entry.next,
            }
        }
        if self.size > self.buckets.len() {
            self.resize();
        }
    }

    fn resize(&mut self) {
        let old_length = self.buckets.len();
        let mut old_storage = std::mem::take(&mut self.buckets);
        self.buckets.resize_with(old_length * 2, || None);
        for i in 0..old_length {
            if let Some(head) = old_storage[i].take() {
                if head.next.is_none() {
                    let index = (head.hash & (self.buckets.len() as i32 - 1)) as usize;
                    self.buckets[index] = Some(head);
                } else {
                    self.split_bucket(old_length, i, head);
                }
            }
        }
    }

    fn split_bucket(&mut self, old_length: usize, i: usize, head: Box<Entry<K, V>>) {
        let mut lo: Vec<Box<Entry<K, V>>> = Vec::new();
        let mut hi: Vec<Box<Entry<K, V>>> = Vec::new();
        let mut current = Some(head);
        while let Some(mut entry) = current {
            current = entry.next.take();
            if (entry.hash & old_length as i32) == 0 {
                lo.push(entry);
            } else {
                hi.push(entry);
            }
        }
        self.buckets[i] = Self::chain(lo);
        self.buckets[i + old_length] = Self::chain(hi);
    }

    fn chain(entries: Vec<Box<Entry<K, V>>>) -> Option<Box<Entry<K, V>>> {
        let mut head = None;
        for mut entry in entries.into_iter().rev() {
            entry.next = head;
            head = Some(entry);
        }
        head
    }

    pub fn remove_all(&mut self) {
        let length = self.buckets.len();
        self.buckets.clear();
        self.buckets.resize_with(length, || None);
        self.size = 0;
    }

    pub fn keys(&self) -> Vector<K> {
        let mut keys = Vector::with_capacity(self.size);
        for bucket in &self.buckets {
            let mut current = bucket.as_deref();
            while let Some(entry) = current {
                keys.append(entry.key.clone());
                current = entry.next.as_deref();
            }
        }
        keys
    }
}

/// The suite's deterministic pseudo-random sequence.
pub struct Random {
    seed: i32,
}

impl Default for Random {
    fn default() -> Self {
        Random { seed: 74755 }
    }
}

impl Random {
    pub fn next(&mut self) -> i32 {
        self.seed = ((self.seed * 1309) + 13849) & 65535;
        self.seed
    }
}
