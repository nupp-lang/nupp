//! Martin Richards' operating system simulation. Ported from Are We Fast
//! Yet's Richards (MIT, see bench/awfy/notices/). Each task's work is a
//! variant of its data rather than a closure, which is how Rust spells a
//! closed set of behaviours.

use std::cell::{Cell, RefCell};
use std::rc::Rc;

use crate::benchmark::Simple;

const IDLER: usize = 0;
const WORKER: usize = 1;
const HANDLER_A: usize = 2;
const HANDLER_B: usize = 3;
const DEVICE_A: usize = 4;
const DEVICE_B: usize = 5;
const NUM_TYPES: usize = 6;

const DEVICE_PACKET_KIND: i32 = 0;
const WORK_PACKET_KIND: i32 = 1;

const DATA_SIZE: usize = 4;

type PacketRef = Option<Rc<RefCell<Packet>>>;
type TaskRef = Option<Rc<TaskControlBlock>>;

struct Packet {
    link: PacketRef,
    identity: usize,
    kind: i32,
    datum: i32,
    data: [i32; DATA_SIZE],
}

fn create_packet(link: PacketRef, identity: usize, kind: i32) -> PacketRef {
    Some(Rc::new(RefCell::new(Packet { link, identity, kind, datum: 0, data: [0; DATA_SIZE] })))
}

fn append(packet: Rc<RefCell<Packet>>, queue_head: PacketRef) -> PacketRef {
    packet.borrow_mut().link = None;
    let Some(head) = queue_head else {
        return Some(packet);
    };
    let mut mouse = head.clone();
    loop {
        let link = mouse.borrow().link.clone();
        match link {
            Some(next) => mouse = next,
            None => break,
        }
    }
    mouse.borrow_mut().link = Some(packet);
    Some(head)
}

#[derive(Clone, Copy, Default)]
struct TaskState {
    packet_pending: bool,
    task_waiting: bool,
    task_holding: bool,
}

impl TaskState {
    fn running() -> Self {
        TaskState { packet_pending: false, task_waiting: false, task_holding: false }
    }

    fn waiting() -> Self {
        TaskState { packet_pending: false, task_waiting: true, task_holding: false }
    }

    fn waiting_with_packet() -> Self {
        TaskState { packet_pending: true, task_waiting: true, task_holding: false }
    }

    fn packet_pending() -> Self {
        TaskState { packet_pending: true, task_waiting: false, task_holding: false }
    }

    fn is_task_holding_or_waiting(self) -> bool {
        self.task_holding || (!self.packet_pending && self.task_waiting)
    }

    fn is_waiting_with_packet(self) -> bool {
        self.packet_pending && self.task_waiting && !self.task_holding
    }
}

/// What each kind of task keeps between runs.
enum TaskData {
    Device { pending: PacketRef },
    Handler { work_in: PacketRef, device_in: PacketRef },
    Idle { control: i32, count: i32 },
    Worker { destination: usize, count: i32 },
}

struct TaskControlBlock {
    link: TaskRef,
    identity: usize,
    priority: i32,
    input: RefCell<PacketRef>,
    state: Cell<TaskState>,
    data: RefCell<TaskData>,
}

impl TaskControlBlock {
    fn set_task_holding(&self, holding: bool) {
        let mut state = self.state.get();
        state.task_holding = holding;
        self.state.set(state);
    }

    fn set_task_waiting(&self, waiting: bool) {
        let mut state = self.state.get();
        state.task_waiting = waiting;
        self.state.set(state);
    }

    fn set_packet_pending(&self, pending: bool) {
        let mut state = self.state.get();
        state.packet_pending = pending;
        self.state.set(state);
    }
}

fn add_input_and_check_priority(
    task: &Rc<TaskControlBlock>,
    packet: Rc<RefCell<Packet>>,
    old_task: &Rc<TaskControlBlock>,
) -> TaskRef {
    let mut input = task.input.borrow_mut();
    if input.is_none() {
        *input = Some(packet);
        task.set_packet_pending(true);
        if task.priority > old_task.priority {
            return Some(task.clone());
        }
    } else {
        *input = append(packet, input.take());
    }
    Some(old_task.clone())
}

struct Scheduler {
    task_list: TaskRef,
    current_task: TaskRef,
    current_task_identity: usize,
    task_table: Vec<TaskRef>,
    queue_packet_count: i32,
    hold_count: i32,
}

impl Scheduler {
    fn new() -> Self {
        Scheduler {
            task_list: None,
            current_task: None,
            current_task_identity: 0,
            task_table: vec![None; NUM_TYPES],
            queue_packet_count: 0,
            hold_count: 0,
        }
    }

    fn create_task(&mut self, identity: usize, priority: i32, work: PacketRef, state: TaskState, data: TaskData) {
        let task = Rc::new(TaskControlBlock {
            link: self.task_list.take(),
            identity,
            priority,
            input: RefCell::new(work),
            state: Cell::new(state),
            data: RefCell::new(data),
        });
        self.task_list = Some(task.clone());
        self.task_table[identity] = Some(task);
    }

    fn start(&mut self) -> bool {
        self.create_task(IDLER, 0, None, TaskState::running(), TaskData::Idle { control: 1, count: 10000 });

        let mut work_q = create_packet(None, WORKER, WORK_PACKET_KIND);
        work_q = create_packet(work_q, WORKER, WORK_PACKET_KIND);
        self.create_task(
            WORKER,
            1000,
            work_q,
            TaskState::waiting_with_packet(),
            TaskData::Worker { destination: HANDLER_A, count: 0 },
        );

        work_q = create_packet(None, DEVICE_A, DEVICE_PACKET_KIND);
        work_q = create_packet(work_q, DEVICE_A, DEVICE_PACKET_KIND);
        work_q = create_packet(work_q, DEVICE_A, DEVICE_PACKET_KIND);
        self.create_task(
            HANDLER_A,
            2000,
            work_q,
            TaskState::waiting_with_packet(),
            TaskData::Handler { work_in: None, device_in: None },
        );

        work_q = create_packet(None, DEVICE_B, DEVICE_PACKET_KIND);
        work_q = create_packet(work_q, DEVICE_B, DEVICE_PACKET_KIND);
        work_q = create_packet(work_q, DEVICE_B, DEVICE_PACKET_KIND);
        self.create_task(
            HANDLER_B,
            3000,
            work_q,
            TaskState::waiting_with_packet(),
            TaskData::Handler { work_in: None, device_in: None },
        );

        self.create_task(DEVICE_A, 4000, None, TaskState::waiting(), TaskData::Device { pending: None });
        self.create_task(DEVICE_B, 5000, None, TaskState::waiting(), TaskData::Device { pending: None });

        self.schedule();
        self.queue_packet_count == 23246 && self.hold_count == 9297
    }

    fn find_task(&self, identity: usize) -> Rc<TaskControlBlock> {
        self.task_table[identity].clone().expect("findTask failed")
    }

    fn current(&self) -> &Rc<TaskControlBlock> {
        self.current_task.as_ref().expect("a task is running")
    }

    fn hold_self(&mut self) -> TaskRef {
        self.hold_count += 1;
        let current = self.current();
        current.set_task_holding(true);
        current.link.clone()
    }

    fn queue_packet(&mut self, packet: Rc<RefCell<Packet>>) -> TaskRef {
        let identity = packet.borrow().identity;
        let task = self.find_task(identity);
        self.queue_packet_count += 1;
        {
            let mut p = packet.borrow_mut();
            p.link = None;
            p.identity = self.current_task_identity;
        }
        add_input_and_check_priority(&task, packet, self.current())
    }

    fn release(&mut self, identity: usize) -> TaskRef {
        let task = self.find_task(identity);
        task.set_task_holding(false);
        if task.priority > self.current().priority {
            Some(task)
        } else {
            self.current_task.clone()
        }
    }

    fn mark_waiting(&mut self) -> TaskRef {
        let current = self.current();
        current.set_task_waiting(true);
        Some(current.clone())
    }

    fn schedule(&mut self) {
        self.current_task = self.task_list.clone();
        while let Some(current) = self.current_task.clone() {
            if current.state.get().is_task_holding_or_waiting() {
                self.current_task = current.link.clone();
            } else {
                self.current_task_identity = current.identity;
                self.current_task = self.run_task(&current);
            }
        }
    }

    fn run_task(&mut self, task: &Rc<TaskControlBlock>) -> TaskRef {
        let message = if task.state.get().is_waiting_with_packet() {
            let mut input = task.input.borrow_mut();
            let message = input.take().expect("a waiting task has a packet");
            *input = message.borrow().link.clone();
            task.state.set(if input.is_none() { TaskState::running() } else { TaskState::packet_pending() });
            Some(message)
        } else {
            None
        };
        let mut data = task.data.borrow_mut();
        match &mut *data {
            TaskData::Device { pending } => self.run_device(message, pending),
            TaskData::Handler { work_in, device_in } => self.run_handler(message, work_in, device_in),
            TaskData::Idle { control, count } => self.run_idler(control, count),
            TaskData::Worker { destination, count } => self.run_worker(message, destination, count),
        }
    }

    fn run_device(&mut self, work: PacketRef, pending: &mut PacketRef) -> TaskRef {
        match work {
            None => match pending.take() {
                None => self.mark_waiting(),
                Some(function_work) => self.queue_packet(function_work),
            },
            Some(work) => {
                *pending = Some(work);
                self.hold_self()
            }
        }
    }

    fn run_handler(&mut self, work: PacketRef, work_in: &mut PacketRef, device_in: &mut PacketRef) -> TaskRef {
        if let Some(work) = work {
            let kind = work.borrow().kind;
            if kind == WORK_PACKET_KIND {
                *work_in = append(work, work_in.take());
            } else {
                *device_in = append(work, device_in.take());
            }
        }
        let Some(work_packet) = work_in.clone() else {
            return self.mark_waiting();
        };
        let count = work_packet.borrow().datum;
        if count as usize >= DATA_SIZE {
            *work_in = work_packet.borrow().link.clone();
            return self.queue_packet(work_packet);
        }
        let Some(device_packet) = device_in.clone() else {
            return self.mark_waiting();
        };
        *device_in = device_packet.borrow().link.clone();
        {
            let mut work = work_packet.borrow_mut();
            device_packet.borrow_mut().datum = work.data[count as usize];
            work.datum = count + 1;
        }
        self.queue_packet(device_packet)
    }

    fn run_idler(&mut self, control: &mut i32, count: &mut i32) -> TaskRef {
        *count -= 1;
        if *count == 0 {
            return self.hold_self();
        }
        if *control & 1 == 0 {
            *control /= 2;
            self.release(DEVICE_A)
        } else {
            *control = (*control / 2) ^ 53256;
            self.release(DEVICE_B)
        }
    }

    fn run_worker(&mut self, work: PacketRef, destination: &mut usize, count: &mut i32) -> TaskRef {
        let Some(work) = work else {
            return self.mark_waiting();
        };
        *destination = if *destination == HANDLER_A { HANDLER_B } else { HANDLER_A };
        {
            let mut packet = work.borrow_mut();
            packet.identity = *destination;
            packet.datum = 0;
            for i in 0..DATA_SIZE {
                *count += 1;
                if *count > 26 {
                    *count = 1;
                }
                packet.data[i] = 65 + *count - 1;
            }
        }
        self.queue_packet(work)
    }
}

#[derive(Default)]
pub struct Richards;

impl Simple for Richards {
    type Result = bool;

    fn benchmark(&mut self) -> bool {
        Scheduler::new().start()
    }

    fn verify_result(&self, result: bool) -> bool {
        result
    }
}
