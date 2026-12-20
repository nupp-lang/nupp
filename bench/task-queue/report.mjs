import { existsSync, readFileSync } from "node:fs";

function percentile(values, fraction) {
  const order = [...values].sort((left, right) => left - right);
  return order[Math.ceil(order.length * fraction) - 1];
}

function idleSlots(jobs, capacity) {
  const events = [];
  for (const job of jobs) {
    events.push([job.submitted, 1, 0], [job.entered, -1, 1], [job.finished, 0, -1]);
  }
  events.sort(([left], [right]) => left - right);

  let pending = 0;
  let active = 0;
  let previous = events[0][0];
  let idleSlotMs = 0;
  let longestGapMs = 0;
  let currentGapMs = 0;
  for (const [time, queued, running] of events) {
    const interval = time - previous;
    if (interval > 0) {
      if (pending > 0 && active < capacity) {
        idleSlotMs += interval * (capacity - active);
        currentGapMs += interval;
        longestGapMs = Math.max(longestGapMs, currentGapMs);
      } else {
        currentGapMs = 0;
      }
    }
    pending += queued;
    active += running;
    previous = time;
  }
  return { idleSlotMs, longestGapMs };
}

function transportBytes(path) {
  const trace = `${path}.traffic`;
  if (!existsSync(trace)) return;
  const rows = readFileSync(trace, "utf8").split(/\r?\n/).filter(line => line.startsWith("worker-traffic\t"));
  if (rows.length !== 1) throw new Error(`${trace}: expected one worker traffic row`);
  const [request, reply] = rows[0].split("\t").slice(1).map(Number);
  if (![request, reply].every(bytes => Number.isSafeInteger(bytes) && bytes >= 0)) {
    throw new Error(`${trace}: invalid byte counts`);
  }
  return { request, reply };
}

function report(path, capacity) {
  const jobs = [];
  const cancellation = {};
  let parentWindow;
  let memory;
  let runnableDelayMs;
  let result;
  for (const line of readFileSync(path, "utf8").trim().split(/\r?\n/)) {
    const [kind, ...fields] = line.split("\t");
    switch (kind) {
      case "job": {
        const [id, tenant, submitted, entered, finished, observed] = fields.map(Number);
        if (!(submitted <= entered && entered <= finished && finished <= observed)) {
          throw new Error(`${path}: misordered job ${id}`);
        }
        jobs.push({ tenant, submitted, entered, finished, observed });
        break;
      }
      case "cancel": {
        const [state, milliseconds] = fields;
        cancellation[state] = Number(milliseconds);
        break;
      }
      case "parent": {
        const [started, finished, wakeups] = fields.map(Number);
        parentWindow = { started, finished, wakeups };
        break;
      }
      case "memory": {
        const [beforeKiB, afterKiB] = fields.map(Number);
        memory = { beforeKiB, afterKiB, deltaKiB: afterKiB - beforeKiB };
        break;
      }
      case "runnable":
        runnableDelayMs = Number(fields[0]);
        break;
      case "sample": {
        const [scenario, parent, count, elapsed, wakeups] = fields;
        result = { scenario, parent, count: Number(count), elapsedMs: Number(elapsed), wakeups: Number(wakeups) };
        break;
      }
      default:
        throw new Error(`${path}: unknown benchmark row ${kind}`);
    }
  }
  if (!result || !(result.elapsedMs > 0) || !(parentWindow?.started <= parentWindow?.finished)
    || !Number.isFinite(memory?.deltaKiB) || !(runnableDelayMs >= 0)) {
    throw new Error(`${path}: incomplete sample summary`);
  }
  const parentMs = parentWindow.finished - parentWindow.started;
  const sample = {
    ...result, parentMs, parentWakeups: parentWindow.wakeups, runnableDelayMs,
    managedMemory: memory, transportBytes: transportBytes(path),
  };
  if (result.scenario === "cancel") {
    if (!Number.isFinite(cancellation.queued) || !Number.isFinite(cancellation.running)) {
      throw new Error(`${path}: missing cancellation result`);
    }
    return { ...sample, jobsPerSecond: (result.count - 2) / result.elapsedMs * 1000, cancellationMs: cancellation };
  }
  if (jobs.length !== result.count) throw new Error(`${path}: incomplete job records`);

  const queueDelay = jobs.map(job => job.entered - job.submitted);
  const observationDelay = jobs.map(job => job.observed - job.finished);
  const bodyMs = jobs.reduce((sum, job) => sum + job.finished - job.entered, 0);
  const tenants = Map.groupBy(jobs, job => job.tenant);
  return {
    ...sample,
    jobsEnteringDuringParent: jobs.filter(job => job.entered >= parentWindow.started && job.entered < parentWindow.finished).length,
    jobsPerSecond: jobs.length / result.elapsedMs * 1000,
    queueDelayP50Ms: percentile(queueDelay, 0.5),
    queueDelayP95Ms: percentile(queueDelay, 0.95),
    observedAfterFinishP95Ms: percentile(observationDelay, 0.95),
    workerBodyUtilization: bodyMs / (capacity * result.elapsedMs),
    waitingIdle: idleSlots(jobs, capacity),
    tenantQueueDelayP95Ms: Object.fromEntries([...tenants].map(([tenant, rows]) => [
      tenant, percentile(rows.map(job => job.entered - job.submitted), 0.95),
    ])),
  };
}

const [slots, ...samples] = process.argv.slice(2);
const capacity = Number(slots);
if (!Number.isInteger(capacity) || capacity < 1 || samples.length === 0) {
  throw new Error("usage: node report.mjs WORKER_SLOTS SAMPLE.tsv ...");
}
for (const sample of samples) console.log(JSON.stringify(report(sample, capacity)));
