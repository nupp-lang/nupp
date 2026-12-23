//! John Maloney's DeltaBlue incremental constraint solver. Ported from Are We
//! Fast Yet's DeltaBlue (MIT, see bench/awfy/notices/).
//!
//! Variables and constraints point at each other, so each test unlinks its
//! variables once it is done, which a collector would have done for Java.

use std::cell::{Cell, RefCell};
use std::rc::Rc;

use crate::benchmark::Benchmark;
use crate::som::{CustomHash, IdentityDictionary, Vector};

#[derive(Clone, PartialEq)]
struct Sym {
    hash: i32,
}

impl CustomHash for Sym {
    fn custom_hash(&self) -> i32 {
        self.hash
    }
}

const ABSOLUTE_STRONGEST: Sym = Sym { hash: 0 };
const REQUIRED: Sym = Sym { hash: 1 };
const STRONG_PREFERRED: Sym = Sym { hash: 2 };
const PREFERRED: Sym = Sym { hash: 3 };
const STRONG_DEFAULT: Sym = Sym { hash: 4 };
const DEFAULT: Sym = Sym { hash: 5 };
const WEAK_DEFAULT: Sym = Sym { hash: 6 };
const ABSOLUTE_WEAKEST: Sym = Sym { hash: 7 };

#[derive(Clone, Copy)]
struct Strength {
    arithmetic_value: i32,
}

impl Strength {
    fn same_as(self, s: Strength) -> bool {
        self.arithmetic_value == s.arithmetic_value
    }

    fn stronger(self, s: Strength) -> bool {
        self.arithmetic_value < s.arithmetic_value
    }

    fn weaker(self, s: Strength) -> bool {
        self.arithmetic_value > s.arithmetic_value
    }

    fn weakest(self, s: Strength) -> Strength {
        if s.weaker(self) {
            s
        } else {
            self
        }
    }

    fn of(sym: &Sym) -> Strength {
        STRENGTHS.with(|s| s.constants.at(sym).expect("every symbol has a strength"))
    }

    fn absolute_weakest() -> Strength {
        STRENGTHS.with(|s| s.absolute_weakest)
    }

    fn required() -> Strength {
        STRENGTHS.with(|s| s.required)
    }
}

struct Strengths {
    constants: IdentityDictionary<Sym, Strength>,
    absolute_weakest: Strength,
    required: Strength,
}

impl Strengths {
    fn new() -> Self {
        let mut table: IdentityDictionary<Sym, i32> = IdentityDictionary::new();
        table.at_put(ABSOLUTE_STRONGEST, -10000);
        table.at_put(REQUIRED, -800);
        table.at_put(STRONG_PREFERRED, -600);
        table.at_put(PREFERRED, -400);
        table.at_put(STRONG_DEFAULT, -200);
        table.at_put(DEFAULT, 0);
        table.at_put(WEAK_DEFAULT, 500);
        table.at_put(ABSOLUTE_WEAKEST, 10000);
        let mut constants = IdentityDictionary::new();
        table.keys().for_each(|key| {
            let arithmetic_value = table.at(key).expect("a key has its value");
            constants.at_put(key.clone(), Strength { arithmetic_value });
        });
        let absolute_weakest = constants.at(&ABSOLUTE_WEAKEST).expect("the weakest strength");
        let required = constants.at(&REQUIRED).expect("the required strength");
        Strengths { constants, absolute_weakest, required }
    }
}

thread_local! {
    static STRENGTHS: Strengths = Strengths::new();
}

#[derive(Clone, Copy, PartialEq)]
enum Direction {
    Forward,
    Backward,
}

type Var = Rc<Variable>;

struct Variable {
    value: Cell<i32>,
    constraints: RefCell<Vector<Constraint>>,
    determined_by: RefCell<Option<Constraint>>,
    mark: Cell<i32>,
    walk_strength: Cell<Strength>,
    stay: Cell<bool>,
}

impl Variable {
    fn new() -> Var {
        Rc::new(Variable {
            value: Cell::new(0),
            constraints: RefCell::new(Vector::with_capacity(2)),
            determined_by: RefCell::new(None),
            mark: Cell::new(0),
            walk_strength: Cell::new(Strength::absolute_weakest()),
            stay: Cell::new(true),
        })
    }

    fn value(value: i32) -> Var {
        let v = Variable::new();
        v.value.set(value);
        v
    }

    fn add_constraint(&self, c: &Constraint) {
        self.constraints.borrow_mut().append(c.clone());
    }

    fn remove_constraint(&self, c: &Constraint) {
        self.constraints.borrow_mut().remove(c);
        let mut determined_by = self.determined_by.borrow_mut();
        if determined_by.as_ref() == Some(c) {
            *determined_by = None;
        }
    }

    /// Breaks the cycles through this variable's constraints.
    fn unlink(&self) {
        self.constraints.borrow_mut().remove_all();
        *self.determined_by.borrow_mut() = None;
    }
}

enum Shape {
    Unary { output: Var, satisfied: Cell<bool>, edit: bool },
    Binary { v1: Var, v2: Var, direction: Cell<Option<Direction>>, scale: Option<(Var, Var)> },
}

struct ConstraintData {
    strength: Strength,
    shape: Shape,
}

/// A constraint, compared by identity.
#[derive(Clone)]
struct Constraint(Rc<ConstraintData>);

impl PartialEq for Constraint {
    fn eq(&self, other: &Self) -> bool {
        Rc::ptr_eq(&self.0, &other.0)
    }
}

impl Constraint {
    fn unary(v: &Var, strength: &Sym, edit: bool, planner: &mut Planner) -> Constraint {
        let shape = Shape::Unary { output: v.clone(), satisfied: Cell::new(false), edit };
        Self::added(Strength::of(strength), shape, planner)
    }

    fn edit(v: &Var, strength: &Sym, planner: &mut Planner) -> Constraint {
        Self::unary(v, strength, true, planner)
    }

    fn stay(v: &Var, strength: &Sym, planner: &mut Planner) -> Constraint {
        Self::unary(v, strength, false, planner)
    }

    fn equality(v1: &Var, v2: &Var, strength: &Sym, planner: &mut Planner) -> Constraint {
        let shape = Shape::Binary { v1: v1.clone(), v2: v2.clone(), direction: Cell::new(None), scale: None };
        Self::added(Strength::of(strength), shape, planner)
    }

    fn scale(src: &Var, scale: &Var, offset: &Var, dest: &Var, strength: &Sym, planner: &mut Planner) -> Constraint {
        let shape = Shape::Binary {
            v1: src.clone(),
            v2: dest.clone(),
            direction: Cell::new(None),
            scale: Some((scale.clone(), offset.clone())),
        };
        Self::added(Strength::of(strength), shape, planner)
    }

    fn added(strength: Strength, shape: Shape, planner: &mut Planner) -> Constraint {
        let c = Constraint(Rc::new(ConstraintData { strength, shape }));
        c.add_to_graph();
        planner.incremental_add(&c);
        c
    }

    fn strength(&self) -> Strength {
        self.0.strength
    }

    fn is_input(&self) -> bool {
        matches!(self.0.shape, Shape::Unary { edit: true, .. })
    }

    fn is_satisfied(&self) -> bool {
        match &self.0.shape {
            Shape::Unary { satisfied, .. } => satisfied.get(),
            Shape::Binary { direction, .. } => direction.get().is_some(),
        }
    }

    fn add_to_graph(&self) {
        match &self.0.shape {
            Shape::Unary { output, satisfied, .. } => {
                output.add_constraint(self);
                satisfied.set(false);
            }
            Shape::Binary { v1, v2, direction, scale } => {
                v1.add_constraint(self);
                v2.add_constraint(self);
                if let Some((scale, offset)) = scale {
                    scale.add_constraint(self);
                    offset.add_constraint(self);
                }
                direction.set(None);
            }
        }
    }

    fn destroy_constraint(&self, planner: &mut Planner) {
        if self.is_satisfied() {
            planner.incremental_remove(self);
        }
        self.remove_from_graph();
    }

    fn remove_from_graph(&self) {
        match &self.0.shape {
            Shape::Unary { output, satisfied, .. } => {
                output.remove_constraint(self);
                satisfied.set(false);
            }
            Shape::Binary { v1, v2, direction, scale } => {
                v1.remove_constraint(self);
                v2.remove_constraint(self);
                if let Some((scale, offset)) = scale {
                    scale.remove_constraint(self);
                    offset.remove_constraint(self);
                }
                direction.set(None);
            }
        }
    }

    fn choose_method(&self, mark: i32) {
        let strength = self.strength();
        match &self.0.shape {
            Shape::Unary { output, satisfied, .. } => {
                satisfied.set(output.mark.get() != mark && strength.stronger(output.walk_strength.get()));
            }
            Shape::Binary { v1, v2, direction, .. } => {
                let chosen = if v1.mark.get() == mark {
                    (v2.mark.get() != mark && strength.stronger(v2.walk_strength.get())).then_some(Direction::Forward)
                } else if v2.mark.get() == mark {
                    (v1.mark.get() != mark && strength.stronger(v1.walk_strength.get())).then_some(Direction::Backward)
                } else if v1.walk_strength.get().weaker(v2.walk_strength.get()) {
                    strength.stronger(v1.walk_strength.get()).then_some(Direction::Backward)
                } else {
                    strength.stronger(v2.walk_strength.get()).then_some(Direction::Forward)
                };
                direction.set(chosen);
            }
        }
    }

    fn execute(&self) {
        if let Shape::Binary { v1, v2, direction, scale } = &self.0.shape {
            let forward = direction.get() == Some(Direction::Forward);
            match scale {
                None if forward => v2.value.set(v1.value.get()),
                None => v1.value.set(v2.value.get()),
                Some((scale, offset)) if forward => {
                    v2.value.set(v1.value.get() * scale.value.get() + offset.value.get())
                }
                Some((scale, offset)) => v1.value.set((v2.value.get() - offset.value.get()) / scale.value.get()),
            }
        }
    }

    fn inputs_do(&self, mut fn_: impl FnMut(&Var)) {
        if let Shape::Binary { v1, v2, direction, scale } = &self.0.shape {
            if direction.get() == Some(Direction::Forward) {
                fn_(v1);
            } else {
                fn_(v2);
            }
            if let Some((scale, offset)) = scale {
                fn_(scale);
                fn_(offset);
            }
        }
    }

    fn inputs_has_one(&self, fn_: impl Fn(&Var) -> bool) -> bool {
        match &self.0.shape {
            Shape::Unary { .. } => false,
            Shape::Binary { v1, v2, direction, .. } => {
                if direction.get() == Some(Direction::Forward) {
                    fn_(v1)
                } else {
                    fn_(v2)
                }
            }
        }
    }

    fn inputs_known(&self, mark: i32) -> bool {
        !self.inputs_has_one(|v| !(v.mark.get() == mark || v.stay.get() || v.determined_by.borrow().is_none()))
    }

    fn mark_unsatisfied(&self) {
        match &self.0.shape {
            Shape::Unary { satisfied, .. } => satisfied.set(false),
            Shape::Binary { direction, .. } => direction.set(None),
        }
    }

    fn output(&self) -> Var {
        match &self.0.shape {
            Shape::Unary { output, .. } => output.clone(),
            Shape::Binary { v1, v2, direction, .. } => {
                if direction.get() == Some(Direction::Forward) {
                    v2.clone()
                } else {
                    v1.clone()
                }
            }
        }
    }

    fn recalculate(&self) {
        let strength = self.strength();
        match &self.0.shape {
            Shape::Unary { output, edit, .. } => {
                output.walk_strength.set(strength);
                output.stay.set(!edit);
            }
            Shape::Binary { v1, v2, direction, scale } => {
                let (input, out) = if direction.get() == Some(Direction::Forward) { (v1, v2) } else { (v2, v1) };
                out.walk_strength.set(strength.weakest(input.walk_strength.get()));
                let stay = match scale {
                    None => input.stay.get(),
                    Some((scale, offset)) => input.stay.get() && scale.stay.get() && offset.stay.get(),
                };
                out.stay.set(stay);
                if stay {
                    self.execute();
                }
            }
        }
    }

    fn satisfy(&self, mark: i32, planner: &mut Planner) -> Option<Constraint> {
        self.choose_method(mark);
        if !self.is_satisfied() {
            if self.strength().same_as(Strength::required()) {
                panic!("Could not satisfy a required constraint");
            }
            return None;
        }
        self.inputs_do(|input| input.mark.set(mark));
        let out = self.output();
        let overridden = out.determined_by.borrow().clone();
        if let Some(overridden) = &overridden {
            overridden.mark_unsatisfied();
        }
        *out.determined_by.borrow_mut() = Some(self.clone());
        if !planner.add_propagate(self, mark) {
            panic!("Cycle encountered");
        }
        out.mark.set(mark);
        overridden
    }
}

struct Plan(Vector<Constraint>);

impl Plan {
    fn execute(&self) {
        self.0.for_each(Constraint::execute);
    }
}

struct Planner {
    current_mark: i32,
}

impl Planner {
    fn new() -> Self {
        Planner { current_mark: 1 }
    }

    fn incremental_add(&mut self, c: &Constraint) {
        let mark = self.new_mark();
        let mut overridden = c.satisfy(mark, self);
        while let Some(o) = overridden {
            overridden = o.satisfy(mark, self);
        }
    }

    fn incremental_remove(&mut self, c: &Constraint) {
        let out = c.output();
        c.mark_unsatisfied();
        c.remove_from_graph();
        let unsatisfied = self.remove_propagate_from(&out);
        unsatisfied.for_each(|u| self.incremental_add(u));
    }

    fn extract_plan_from_constraints(&mut self, constraints: &Vector<Constraint>) -> Plan {
        let mut sources = Vector::new();
        constraints.for_each(|c| {
            if c.is_input() && c.is_satisfied() {
                sources.append(c.clone());
            }
        });
        self.make_plan(sources)
    }

    fn make_plan(&mut self, sources: Vector<Constraint>) -> Plan {
        let mark = self.new_mark();
        let mut plan = Vector::with_capacity(15);
        let mut todo = sources;
        while let Some(c) = todo.remove_first() {
            let output = c.output();
            if output.mark.get() != mark && c.inputs_known(mark) {
                plan.append(c);
                output.mark.set(mark);
                Self::add_constraints_consuming_to(&output, &mut todo);
            }
        }
        Plan(plan)
    }

    fn add_constraints_consuming_to(v: &Var, coll: &mut Vector<Constraint>) {
        Self::constraints_consuming(v, |c| coll.append(c.clone()));
    }

    fn add_propagate(&mut self, c: &Constraint, mark: i32) -> bool {
        let mut todo = Vector::with(c.clone());
        while let Some(d) = todo.remove_first() {
            if d.output().mark.get() == mark {
                self.incremental_remove(c);
                return false;
            }
            d.recalculate();
            Self::add_constraints_consuming_to(&d.output(), &mut todo);
        }
        true
    }

    fn change(&mut self, var: &Var, new_value: i32) {
        let edit_c = Constraint::edit(var, &PREFERRED, self);
        let edit_v = Vector::with(edit_c.clone());
        let plan = self.extract_plan_from_constraints(&edit_v);
        for _ in 0..10 {
            var.value.set(new_value);
            plan.execute();
        }
        edit_c.destroy_constraint(self);
    }

    fn constraints_consuming(v: &Var, mut fn_: impl FnMut(&Constraint)) {
        let determining = v.determined_by.borrow().clone();
        v.constraints.borrow().for_each(|c| {
            if determining.as_ref() != Some(c) && c.is_satisfied() {
                fn_(c);
            }
        });
    }

    fn new_mark(&mut self) -> i32 {
        self.current_mark += 1;
        self.current_mark
    }

    fn remove_propagate_from(&mut self, out: &Var) -> Vector<Constraint> {
        let mut unsatisfied = Vector::new();
        *out.determined_by.borrow_mut() = None;
        out.walk_strength.set(Strength::absolute_weakest());
        out.stay.set(true);
        let mut todo = Vector::with(out.clone());
        while let Some(v) = todo.remove_first() {
            v.constraints.borrow().for_each(|c| {
                if !c.is_satisfied() {
                    unsatisfied.append(c.clone());
                }
            });
            Self::constraints_consuming(&v, |c| {
                c.recalculate();
                todo.append(c.output());
            });
        }
        unsatisfied.sort(|c1, c2| c1.strength().stronger(c2.strength()));
        unsatisfied
    }

    fn chain_test(n: usize) {
        let mut planner = Planner::new();
        let vars: Vec<Var> = (0..=n).map(|_| Variable::new()).collect();
        for i in 0..n {
            Constraint::equality(&vars[i], &vars[i + 1], &REQUIRED, &mut planner);
        }
        Constraint::stay(&vars[n], &STRONG_DEFAULT, &mut planner);
        let edit_c = Constraint::edit(&vars[0], &PREFERRED, &mut planner);
        let edit_v = Vector::with(edit_c.clone());
        let plan = planner.extract_plan_from_constraints(&edit_v);
        for i in 0..100 {
            vars[0].value.set(i);
            plan.execute();
            if vars[n].value.get() != i {
                panic!("Chain test failed!");
            }
        }
        edit_c.destroy_constraint(&mut planner);
        vars.iter().for_each(|v| v.unlink());
    }

    fn projection_test(n: i32) {
        let mut planner = Planner::new();
        let mut dests: Vector<Var> = Vector::new();
        let mut sources: Vec<Var> = Vec::new();
        let scale = Variable::value(10);
        let offset = Variable::value(1000);
        let mut src = None;
        let mut dst = None;
        for i in 1..=n {
            let s = Variable::value(i);
            let d = Variable::value(i);
            dests.append(d.clone());
            Constraint::stay(&s, &DEFAULT, &mut planner);
            Constraint::scale(&s, &scale, &offset, &d, &REQUIRED, &mut planner);
            sources.push(s.clone());
            src = Some(s);
            dst = Some(d);
        }
        let src = src.expect("the test has a source");
        let dst = dst.expect("the test has a destination");
        planner.change(&src, 17);
        if dst.value.get() != 1170 {
            panic!("Projection test 1 failed!");
        }
        planner.change(&dst, 1050);
        if src.value.get() != 5 {
            panic!("Projection test 2 failed!");
        }
        planner.change(&scale, 5);
        for i in 0..(n - 1) as usize {
            if dests.at(i).expect("a destination").value.get() != (i as i32 + 1) * 5 + 1000 {
                panic!("Projection test 3 failed!");
            }
        }
        planner.change(&offset, 2000);
        for i in 0..(n - 1) as usize {
            if dests.at(i).expect("a destination").value.get() != (i as i32 + 1) * 5 + 2000 {
                panic!("Projection test 4 failed!");
            }
        }
        scale.unlink();
        offset.unlink();
        sources.iter().for_each(|v| v.unlink());
        dests.for_each(|v| v.unlink());
    }
}

#[derive(Default)]
pub struct DeltaBlue;

impl Benchmark for DeltaBlue {
    fn inner_benchmark_loop(&mut self, inner_iterations: i32) -> bool {
        Planner::chain_test(inner_iterations as usize);
        Planner::projection_test(inner_iterations);
        true
    }
}
