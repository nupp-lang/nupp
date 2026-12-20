import assert from 'node:assert/strict';
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';

const [executable, requested = '12'] = process.argv.slice(2);
const pairs = Number(requested);
assert(executable && Number.isSafeInteger(pairs) && pairs > 0,
    'usage: node measure.mjs EXECUTABLE [PAIRS]');
assert(process.env.NUPP_WGPU_LIBRARY, 'select the pinned provider in NUPP_WGPU_LIBRARY');
const program = resolve(executable);

const control = JSON.parse(readFileSync(new URL('./tecs-control.json', import.meta.url)));
assert(control.source.Tecs && control.source.Nupp && control.executionTier && control.callMechanism);
assert.equal(control.tecsBenchmark.samples, control.tecsBenchmark.samples_ms.length);
assert.equal(control.renderPacketAllocations.length, control.probeBenchmark.samples);
assert.equal(control.crossingsPerFrame, 1);
assert.equal(control.submissionsPerFrame, 1);

const fixtures = ['tecs-shapes', 'vertex-triangle'];
const turns = ['direct', 'packet'];
const executionTier = 'Core guest interpreter';
const callMechanism = 'libffi';
const env = {...process.env};
for (const name of ['NUPP_CORE_JIT', 'GC_STATS', 'NUPP_ALLOCATION_STATS', 'NUPP_ALLOCATION_SITES']) {
    delete env[name];
}

function operation(fixture, transport, mode, variables = env) {
    const run = spawnSync(program, [fixture, transport, mode],
        {env: variables});
    assert.ifError(run.error);
    assert.equal(run.status, 0, `${fixture} ${transport} ${mode}: ${run.stderr}`);
    return run;
}

function readFrame(fixture, transport, mode) {
    const {stdout} = operation(fixture, transport, mode);
    const newline = stdout.indexOf(10);
    assert(newline >= 0, 'native harness did not return a result');
    const observation = JSON.parse(stdout.subarray(0, newline).toString('utf8'));
    const pixels = stdout.subarray(newline + 1);
    assert.equal(pixels.length, 160 * 90 * 4, 'unexpected readback size');
    return {...observation, readback: createHash('sha256').update(pixels).digest('hex')};
}

function allocationCounters(log) {
    const stderr = log.toString('utf8');
    let allocations = 0;
    let requestedBytes = 0;
    const counts = [...stderr.matchAll(/^gc obj\d\dcnt (\d+)$/gm)];
    const sizes = [...stderr.matchAll(/^gc obj\d\dreq (\d+)$/gm)];
    assert(counts.length > 0 && sizes.length > 0, 'guest allocation metrics missing');
    for (const count of counts) allocations += Number(count[1]);
    for (const size of sizes) requestedBytes += Number(size[1]);
    return {allocations, requestedBytes};
}

function frameAllocations(fixture, transport) {
    const metrics = {...env, GC_STATS: '1', NUPP_ALLOCATION_STATS: '1'};
    const zero = allocationCounters(operation(fixture, transport, 'allocation-zero', metrics).stderr);
    const one = allocationCounters(operation(fixture, transport, 'allocation-one', metrics).stderr);
    assert(one.allocations >= zero.allocations && one.requestedBytes >= zero.requestedBytes);
    return {allocations: one.allocations - zero.allocations, requestedBytes: one.requestedBytes - zero.requestedBytes};
}

const results = {};
for (const fixture of fixtures) {
    const counters = {};
    for (const transport of turns) {
        const observation = readFrame(fixture, transport, 'crossings');
        assert.equal(observation.submissions, 1);
        const total = Object.values(observation.crossingCalls).reduce((sum, count) => sum + count, 0);
        assert.equal(total, observation.crossings);
        counters[transport] = {
            crossings: total,
            crossingCalls: observation.crossingCalls,
            submissions: observation.submissions,
            packetBytes: observation.packetBytes,
            readback: observation.readback,
            managedAllocationDelta: frameAllocations(fixture, transport),
        };
    }
    assert.equal(counters.direct.readback, counters.packet.readback);
    assert.deepEqual(counters.direct.crossingCalls, counters.packet.crossingCalls);
    assert.equal(counters.direct.packetBytes, 0);
    assert(counters.packet.packetBytes > 0);

    const timing = [];
    for (let pair = 0; pair < pairs; pair++) {
        for (const transport of pair % 2 === 0 ? turns : turns.toReversed()) {
            const observation = readFrame(fixture, transport, 'timing');
            assert.equal(observation.submissions, counters[transport].submissions);
            assert.equal(observation.packetBytes, counters[transport].packetBytes);
            assert.equal(observation.readback, counters[transport].readback);
            const stages = observation.buildMilliseconds + observation.decodeMilliseconds
                + observation.replayMilliseconds + observation.submitMilliseconds;
            assert(Math.abs(stages - observation.cpuFrameMilliseconds) < 1e-9);
            assert(observation.queueCompletionMilliseconds >= 0);
            timing.push({pair: pair + 1, transport, executionTier, callMechanism, ...observation});
        }
    }
    results[fixture] = {counters, timing};
}
console.log(JSON.stringify({control, results}, null, 2));
