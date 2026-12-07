"""Measure replacement tables and backing charges for native Set union."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
from textwrap import indent


WORKLOADS = {"steady": 1000, "prebuilt": 8, "provisioned": 8, "growing": 256}
DYNAMIC_RIGHT = {"provisioned", "growing"}
FORMS = {"direct": "left = left | right", "compound": "left |= right"}
COUNTERS = ("obj02cnt", "extgrow")


def program(name, workload, form, aliased=False, right_only=False):
    if workload == "steady":
        prefix = "local right = table.createset(1, 4)\n"
        declaration = ""
        size = "4"
    elif workload == "prebuilt":
        prefix = "local right = table.createset(5, 6, 7, 8, 9, 10, 11, 12)\n"
        declaration = ""
        size = "(steps > 0 and 12 or 4)"
    else:
        prefix = ""
        declaration = "    local right = table.createset(index + 4)\n"
        size = "steps + 4"

    if workload in {"prebuilt", "provisioned"}:
        prefix += 'local first = assert(tonumber("1")) as integer\n'
        initial = "first, 2, 3, 4, first, first, first, first, first, first, first, first"
    else:
        initial = "1, 2, 3, 4"

    if right_only:
        work = "    assert(#right == 1 and table.contains(right, index + 4))\n"
        size = "4"
    elif aliased:
        previous_size = {"steady": "4", "prebuilt": "(index == 1 and 4 or 12)"}.get(workload, "index + 3")
        work = f"""    local previous = left
    {FORMS[form]}
    assert(not rawequal(previous, left) and #previous == {previous_size})
"""
        if workload in DYNAMIC_RIGHT:
            work += "    assert(not table.contains(previous, index + 4))\n"
        elif workload == "prebuilt":
            work += "    assert(table.contains(previous, 5) == (index > 1))\n"
    else:
        work = f"    {FORMS[form]}\n"

    loop_index = "_" if workload == "steady" else "index"
    body = f"""assert(steps >= 0 and steps <= {WORKLOADS[workload]})
{prefix}local left = table.createset({initial})
for {loop_index} = 1, steps do
{declaration}{work}end

assert(#left == {size})
local key: integer? = nil
for expected = 1, {size} do
    key = next(left, key)
    assert(key == expected and table.contains(left, expected))
end
assert(next(left, key) == nil)
"""
    return f"local function {name}(steps: integer): nil\n{indent(body, '    ')}end\n"


def fixture(cases):
    header = '''module nupp.bench.setstorage.workloads

local steps = assert(tonumber(os.getenv("NUPP_SET_BENCH_STEPS") or "0")) as integer
local name = assert(os.getenv("NUPP_SET_BENCH_CASE"))

'''
    branches = [f'name == "{name}" then\n    {name}(steps)\n' for name in cases]
    return (
        header + "\n".join(cases.values()) + "\nif " + "elseif ".join(branches)
        + 'else\n    error("unknown benchmark case")\nend\nprint("Set union membership and order verified")\n'
    )


def counters(stderr):
    values = {}
    for line in stderr.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[0] == "gc" and fields[1] in COUNTERS:
            values[fields[1]] = int(fields[2])
    return tuple(values[name] for name in COUNTERS)


def measure(runtime, directory, name, steps):
    output = directory / (name + ".result")
    command = [runtime, directory / "workloads.bundle", "/dev/null", output]
    results = []
    for count in (0, steps):
        env = dict(
            os.environ,
            NUPP_SET_BENCH_STEPS=str(count),
            NUPP_SET_BENCH_CASE=name,
            NUPP_ALLOCATION_STATS="1",
        )
        completed = subprocess.run(command, env=env, capture_output=True, text=True)
        if completed.returncode != 0:
            raise RuntimeError(f"{name} at {count} steps:\n{completed.stderr}")
        if completed.stdout.strip() != "Set union membership and order verified":
            raise RuntimeError(f"{name} at {count} steps produced unexpected output")
        results.append((output.read_bytes(), counters(completed.stderr)))
    baseline, measured = results
    if not measured[0] or baseline[0] != measured[0]:
        raise RuntimeError(f"{name} changed its result bytes")
    return measured[0], subtract(measured[1], baseline[1])


def subtract(measured, baseline):
    return tuple(value - control for value, control in zip(measured, baseline))


def run(root, package, directory, workloads, forms):
    cases = {}
    for workload in workloads:
        for form in forms:
            cases[workload + "_" + form] = program(workload + "_" + form, workload, form)
            name = workload + "_" + form + "_aliased"
            cases[name] = program(name, workload, form, aliased=True)
        if workload in DYNAMIC_RIGHT:
            name = workload + "_right_only"
            cases[name] = program(name, workload, "direct", right_only=True)
    (directory / "workloads.nupp").write_text(fixture(cases))

    runtime, compiler = package / "runtime", package / "compiler.bundle"
    env = dict(
        os.environ,
        NUPP_COMPILER_ROOT=str(root),
        NUPP_CORE_RUNTIME=str(runtime),
        NUPP_CORE_COMPILER=str(compiler),
        NUPP_CORE_RUNTIME_FACTS=str(package / "catalog-facts"),
        NUPP_CORE_CATALOG="1",
        NUPP_CORE_BUILD_JOBS="1",
        NUPP_SET_BENCH_DIR=str(directory.relative_to(root)),
    )
    subprocess.run(
        [runtime, compiler, "/dev/null", "/dev/null", "run", Path(__file__).with_name("emit.lua").resolve()],
        cwd=root,
        env=env,
        check=True,
    )

    report = []
    for workload in workloads:
        steps = WORKLOADS[workload]
        control = (0, 0)
        if workload in DYNAMIC_RIGHT:
            _, control = measure(runtime, directory, workload + "_right_only", steps)
        for form in forms:
            name = workload + "_" + form
            owned_result, owned = measure(runtime, directory, name, steps)
            aliased_result, aliased = measure(runtime, directory, name + "_aliased", steps)
            if owned_result != aliased_result:
                raise RuntimeError(f"{name} changed the result with an observable alias")
            owned_tables, owned_backing = subtract(owned, control)
            aliased_tables, aliased_backing = subtract(aliased, control)
            report.append({
                "workload": workload,
                "form": form,
                "steps": steps,
                "owned_tables": owned_tables,
                "owned_backing_bytes": owned_backing,
                "aliased_tables": aliased_tables,
                "aliased_backing_bytes": aliased_backing,
            })
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, help="native compiler package with matching runtime and catalog facts")
    parser.add_argument("--workload", choices=WORKLOADS)
    parser.add_argument("--form", choices=FORMS)
    parser.add_argument("--report-only", action="store_true", help="allow the original functional compiler as a baseline")
    args = parser.parse_args()
    root = Path.cwd()
    package = args.package.resolve()
    workloads = [args.workload] if args.workload else WORKLOADS
    forms = [args.form] if args.form else FORMS
    build = root / "build"
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="set-union-", dir=build) as directory:
        report = run(root, package, Path(directory), workloads, forms)
    print(json.dumps(report, indent=2))
    if not args.report_only:
        for row in report:
            if row["owned_tables"] != 0 or row["aliased_tables"] != row["steps"]:
                raise RuntimeError(f"unexpected replacement table count: {row}")
            if row["workload"] != "growing" and row["owned_backing_bytes"] != 0:
                raise RuntimeError(f"unexpected backing growth with spare capacity: {row}")


if __name__ == "__main__":
    main()
