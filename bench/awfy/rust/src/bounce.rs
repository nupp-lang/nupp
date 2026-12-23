//! Balls bouncing in a box. Ported from Are We Fast Yet's Bounce (MIT, see
//! bench/awfy/notices/).

use crate::benchmark::Simple;
use crate::som::Random;

struct Ball {
    x: i32,
    y: i32,
    x_vel: i32,
    y_vel: i32,
}

impl Ball {
    fn new(random: &mut Random) -> Self {
        Ball {
            x: random.next() % 500,
            y: random.next() % 500,
            x_vel: (random.next() % 300) - 150,
            y_vel: (random.next() % 300) - 150,
        }
    }

    fn bounce(&mut self) -> bool {
        let x_limit = 500;
        let y_limit = 500;
        let mut bounced = false;
        self.x += self.x_vel;
        self.y += self.y_vel;
        if self.x > x_limit {
            self.x = x_limit;
            self.x_vel = -self.x_vel.abs();
            bounced = true;
        }
        if self.x < 0 {
            self.x = 0;
            self.x_vel = self.x_vel.abs();
            bounced = true;
        }
        if self.y > y_limit {
            self.y = y_limit;
            self.y_vel = -self.y_vel.abs();
            bounced = true;
        }
        if self.y < 0 {
            self.y = 0;
            self.y_vel = self.y_vel.abs();
            bounced = true;
        }
        bounced
    }
}

#[derive(Default)]
pub struct Bounce;

impl Simple for Bounce {
    type Result = i32;

    fn benchmark(&mut self) -> i32 {
        let mut random = Random::default();
        let ball_count = 100;
        let mut bounces = 0;
        let mut balls: Vec<Ball> = (0..ball_count).map(|_| Ball::new(&mut random)).collect();
        for _ in 0..50 {
            for ball in balls.iter_mut() {
                if ball.bounce() {
                    bounces += 1;
                }
            }
        }
        bounces
    }

    fn verify_result(&self, result: i32) -> bool {
        result == 1331
    }
}
