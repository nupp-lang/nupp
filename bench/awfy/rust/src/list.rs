//! Takeuchi's function over linked lists. Ported from Are We Fast Yet's List
//! (MIT, see bench/awfy/notices/).

use std::rc::Rc;

use crate::benchmark::Simple;

struct Element {
    val: i32,
    next: Option<Rc<Element>>,
}

impl Element {
    fn length(&self) -> i32 {
        match &self.next {
            None => 1,
            Some(next) => 1 + next.length(),
        }
    }

    fn sum(&self) -> i32 {
        match &self.next {
            None => self.val,
            Some(next) => self.val + next.sum(),
        }
    }
}

type List_ = Option<Rc<Element>>;

#[derive(Default)]
pub struct List {
    tak_count: i32,
}

impl List {
    fn make_list(&self, length: i32) -> List_ {
        if length == 0 {
            None
        } else {
            Some(Rc::new(Element { val: length, next: self.make_list(length - 1) }))
        }
    }

    fn is_shorter_than(&self, x: &List_, y: &List_) -> bool {
        let mut x_tail = x.as_deref();
        let mut y_tail = y.as_deref();
        while let Some(y_element) = y_tail {
            match x_tail {
                None => return true,
                Some(x_element) => x_tail = x_element.next.as_deref(),
            }
            y_tail = y_element.next.as_deref();
        }
        false
    }

    fn tak(&mut self, x: List_, y: List_, z: List_) -> List_ {
        self.tak_count += 1;
        if self.is_shorter_than(&y, &x) {
            let next = |list: &List_| list.as_ref().and_then(|e| e.next.clone());
            let a = self.tak(next(&x), y.clone(), z.clone());
            let b = self.tak(next(&y), z.clone(), x.clone());
            let c = self.tak(next(&z), x, y);
            self.tak(a, b, c)
        } else {
            z
        }
    }
}

impl Simple for List {
    type Result = i32;

    fn benchmark(&mut self) -> i32 {
        self.tak_count = 0;
        let (x, y, z) = (self.make_list(15), self.make_list(10), self.make_list(6));
        let result = self.tak(x, y, z).expect("tak answers a list");
        result.length() + result.sum()
    }

    fn verify_result(&self, result: i32) -> bool {
        result == 65 && self.tak_count == 2809
    }
}
