//! The frame fixture's world, the same world `src/frame/world.nupp` builds,
//! updated the same way and allocating as it does: a `String` for each name
//! and each script key written, a `Vec` where Nupp holds an array and a
//! `HashMap` where it holds a map.

use std::collections::HashMap;

pub struct Entity {
    pub id: i64,
    pub name: String,
    pub x: f64,
    pub y: f64,
    pub vx: f64,
    pub vy: f64,
    pub health: i64,
    pub tags: Vec<String>,
}

/// A suspended script: Nupp's coroutine keeps its step count on its stack.
pub struct Script {
    index: i64,
    steps: i64,
}

pub struct World {
    pub entities: Vec<Entity>,
    pub xs: Vec<f64>,
    pub ys: Vec<f64>,
    pub speeds: Vec<f64>,
    pub masses: Vec<f64>,
    pub scripts: Vec<Script>,
    pub tick: i64,
    /// The module globals Nupp's world keeps.
    pub spawned: i64,
    pub scores: HashMap<String, i64>,
}

impl World {
    pub fn build(entities: i64, scripts: i64) -> World {
        let mut world = World {
            entities: Vec::new(),
            xs: Vec::new(),
            ys: Vec::new(),
            speeds: Vec::new(),
            masses: Vec::new(),
            scripts: Vec::new(),
            tick: 0,
            spawned: 0,
            scores: HashMap::new(),
        };
        for id in 1..=entities {
            world.spawned += 1;
            world.entities.push(Entity {
                id,
                name: format!("entity{id}"),
                x: id as f64 * 0.5,
                y: id as f64 * 0.25,
                vx: 1.0,
                vy: -1.0,
                health: 100,
                tags: vec!["actor".to_string(), if id % 2 == 0 { "even" } else { "odd" }.to_string()],
            });
            world.xs.push(id as f64 * 1.0);
            world.ys.push(id as f64 * 2.0);
            world.speeds.push(1.5);
            world.masses.push(3.0);
        }
        for index in 1..=scripts {
            world.scripts.push(Script { index, steps: 0 });
        }
        for script in 0..world.scripts.len() {
            world.resume(script);
        }

        world
    }

    fn resume(&mut self, script: usize) {
        let running = &mut self.scripts[script];
        running.steps += 1;
        self.scores.insert(format!("script{}", running.index % 16), running.steps);
    }

    pub fn frame(&mut self) {
        self.tick += 1;
        let count = self.entities.len() as i64;
        let first = (self.tick * 1000) % count;
        for offset in 1..=count / 10 {
            let id = ((first + offset) % count) as usize;
            let moved = &mut self.entities[id];
            moved.x += moved.vx;
            moved.y += moved.vy;
            self.xs[id] = moved.x;
            self.ys[id] = moved.y;
        }
        for script in 0..self.scripts.len() {
            self.resume(script);
        }
    }

    pub fn checksum(&self) -> i64 {
        let quarters = |value: f64| (value * 4.0) as i64;
        let mut total = self.tick + self.spawned;
        for (id, moved) in self.entities.iter().enumerate() {
            total += quarters(moved.x) + quarters(moved.y) + quarters(self.xs[id]) + quarters(self.ys[id]);
        }

        total + self.scores.values().sum::<i64>()
    }

    /// The whole world written out, the counterpart of a full capture.
    pub fn capture(&self) -> Vec<u8> {
        let mut out = Vec::new();
        let number = |out: &mut Vec<u8>, value: f64| out.extend_from_slice(&value.to_le_bytes());
        let integer = |out: &mut Vec<u8>, value: i64| out.extend_from_slice(&value.to_le_bytes());
        let text = |out: &mut Vec<u8>, value: &str| {
            out.extend_from_slice(&(value.len() as u32).to_le_bytes());
            out.extend_from_slice(value.as_bytes());
        };
        for entity in &self.entities {
            integer(&mut out, entity.id);
            text(&mut out, &entity.name);
            for value in [entity.x, entity.y, entity.vx, entity.vy] {
                number(&mut out, value);
            }
            integer(&mut out, entity.health);
            for tag in &entity.tags {
                text(&mut out, tag);
            }
        }
        for column in [&self.xs, &self.ys, &self.speeds, &self.masses] {
            for &value in column {
                number(&mut out, value);
            }
        }
        for script in &self.scripts {
            integer(&mut out, script.index);
            integer(&mut out, script.steps);
        }
        integer(&mut out, self.tick);
        integer(&mut out, self.spawned);
        for (key, steps) in &self.scores {
            text(&mut out, key);
            integer(&mut out, *steps);
        }

        out
    }
}

#[cfg(test)]
mod tests {
    use super::World;

    fn played(entities: i64, scripts: i64, frames: i64) -> i64 {
        let mut world = World::build(entities, scripts);
        for _ in 0..frames {
            world.frame();
        }

        world.checksum()
    }

    // `tests/worldtest.nupp` holds the Nupp version to the same numbers.
    #[test]
    fn the_checksum_matches_the_nupp_version() {
        assert_eq!(played(20, 2, 3), 3136);
        assert_eq!(played(100, 3, 7), 75296);
    }
}
