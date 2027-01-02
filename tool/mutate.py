"""Run contract mutations in a disposable copy of the working tree."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile


# Production file, focused suite, unique fragment, replacement.
runner = "runtime/test_case_runner"
tests = "runtime/runner"


def precedence_mutations():
    """Reverse every direct override in CucumberOptions._merge."""
    path = Path(__file__).resolve().parents[1] / "packages/cucumber/lib/src/options.dart"
    fields = re.findall(r"(\w+): other\.\1 \?\? \1,", path.read_text(encoding="utf8"))
    if not fields:
        raise RuntimeError("No option overrides found")
    for field in fields:
        yield ("options", "options", f"other.{field} ?? {field}", f"{field} ?? other.{field}")
    # The factory now has its own type check before options are constructed.
    yield ("options", "options", "other.world ?? world", "world ?? other.world")


cases = {
    "cucumber_core": [
        ("status", "runtime/foundations", "other.index > index", "other.index < index"),
        ("runtime/message_bus", "runtime/foundations", "queue.length >=", "queue.length >"),
        ("runtime/message_bus", "runtime/foundations", "await plugin.close();", ""),
        ("glue/support_code_library", "glue/support_code_library", "selected.reversed", "selected"),
        ("data/table_converter", "data/data_table", "cell.isEmpty && null is R", "cell.isEmpty || null is R"),
        ("data/table_converter", "data/data_table", "return anyContent.single", "return types.last"),
        ("expressions/tree_regexp", "expressions/tree_regexp", "outer.length - last.length", "outer.length"),
        ("expressions/tree_regexp", "expressions/tree_regexp", "_walkAlternation(layout, match.start", "_walkAlternation(layout, 0"),
        (runner, tests, "status == Status.failed && attempt", "attempt"),
        (runner, tests, "attempt < retry", "attempt <= retry"),
        (runner, tests, "attempts: attempt + 1", "attempts: attempt"),
        (runner, tests, "parameters: copyWorldParameters(worldParameters)", "parameters: worldParameters"),
        (runner, tests, "testCaseId: testCase.message.id", "testCaseId: testCaseStartedId"),
        (runner, tests, "testStepId: Zone.current[this] as String? ?? currentStepId", "testStepId: testCaseStartedId"),
        (runner, tests, "if (step.matches.isEmpty) {", "if (step.matches.isEmpty) {\n      if (dryRun)"),
        (runner, tests, "if (!context.active || context.stopped != null) return;", ""),
        ("runtime/user_code_runner", tests, "onLateError?.call(error, stackTrace!);", "return;"),
        (runner, "plan/suite_plan", "if (stopped != null) return;", ""),
    ],
    "cucumber": [
        ("buffered_sink", "buffered_sink", "_buffer.write(object);\n    if (_buffer.length >=", "_buffer.write(object);\n    if (_buffer.length >"),
        *precedence_mutations(),
        ("configuration", "configuration", "options.dryRun ?? false", "options.dryRun ?? true"),
        ("merge_command", "merge_command", "expected < 1", "expected < 0"),
        ("merge_command", "merge_command", "_validateLifecycle(file.path, envelopes);", ""),
        ("merge_command", "merge_command", "if (envelopes.isEmpty)", "if (false)"),
        ("merge_command", "merge_command", "return mergeExitUsage;", "return mergeExitSuccess;"),
        ("merge_command", "merge_command", "file.revision != null &&", "file.revision != null ||"),
        ("merge_lock", "merge_lock", "await file.lock(FileLock.blockingExclusive);", ""),
        ("merge_lock", "merge_lock", "_delete(_guard);", ""),
    ],
    "cucumber_flutter": [
        ("widget_suite", "cucumber_widgets", "await tester.pumpWidget(const SizedBox.shrink());", ""),
        ("widget_suite", "cucumber_widgets", "await reset(tester);", ""),
        ("widget_suite", "cucumber_widgets", "scenario.attempt == 0", "scenario.attempt != 0"),
        ("widget_suite", "cucumber_widgets", "reportTestException = previous;", ""),
        ("widget_suite", "end_to_end", "afterUserCode: throwTakenException,", ""),
    ],
}


def run(directory, flutter, suites):
    cmd = ["flutter", "test", "--no-pub", "--machine"] if flutter else [
        "dart", "test", "--reporter=json"
    ]
    cmd += ["--test-randomize-ordering-seed=731", *sorted(suites)]
    cmd[0] = shutil.which(cmd[0])
    # A leaked guard can block a subsequent acquisition in the same process.
    if suites == ["test/merge_lock_test.dart"]:
        cmd += ["--name", "creates the lock file|OS lock failure"]
    process = subprocess.Popen(
        cmd, cwd=directory, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        start_new_session=os.name != "nt",
    )
    try:
        output = process.communicate(timeout=180)[0]
    except BaseException as error:
        if os.name == "nt":
            subprocess.run(["taskkill", "/PID", str(process.pid), "/T", "/F"])
        else:
            os.killpg(process.pid, signal.SIGKILL)
        process.wait()
        if isinstance(error, subprocess.TimeoutExpired):
            return "timeout", error.output or b""
        raise

    events = [json.loads(line) for line in output.splitlines() if line.startswith(b'{"')]
    errors = [e for e in events if e.get("type") == "error"]
    done = [e["success"] for e in events if e.get("type") == "done"]
    if any(b in output for b in (b"Compilation failed", b"Failed to load", b"Error: Couldn't resolve")):
        return "invalid", output
    if b"TimeoutException after" in output:
        return "timeout", output
    if process.returncode == 0 and done == [True] and not errors and any(
        e.get("type") == "testDone" and not e.get("hidden") and not e.get("skipped")
        for e in events
    ):
        return "passed", output
    if process.returncode != 0 and done == [False] and any(e["isFailure"] for e in errors):
        return "assertion", output
    return "review", output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", choices=cases)
    args = parser.parse_args()
    package = args.package
    flutter = package == "cucumber_flutter"
    root = Path(__file__).resolve().parents[1]
    logs = root / "coverage" / "mutation" / package
    logs.mkdir(parents=True, exist_ok=True)
    for file in [*logs.glob("*.log"), logs / "results.json"]:
        file.unlink(missing_ok=True)
    results = {}
    with tempfile.TemporaryDirectory(prefix="cucumber-") as tmp:
        files = subprocess.check_output(
            ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
            cwd=root,
        )
        for name in files.decode().split("\0"):
            if name and (root / name).is_file():
                target = Path(tmp, name)
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(root / name, target)
        directory = Path(tmp, "packages", package)
        subprocess.run([shutil.which("dart"), "pub", "get", "--enforce-lockfile"], cwd=tmp, check=True)
        if flutter:
            subprocess.run([shutil.which("flutter"), "pub", "get"], cwd=directory, check=True)
        suites = {f"test/{suite}_test.dart" for _, suite, _, _ in cases[package]}
        status, output = run(directory, flutter, suites)
        (logs / "control.log").write_bytes(output)
        if status != "passed":
            raise SystemExit(f"Control failed: {status}; see {logs}")
        for index, (file, suite, old, new) in enumerate(cases[package], 1):
            source = directory / "lib" / "src" / f"{file}.dart"
            original = source.read_bytes()
            text = original.decode().replace("\r\n", "\n")
            if text.count(old) != 1:
                raise SystemExit(f"Mutation {index} needs review: {old}")
            try:
                source.write_text(text.replace(old, new), encoding="utf8")
                status, output = run(directory, flutter, [f"test/{suite}_test.dart"])
            finally:
                source.write_bytes(original)
                if source.read_bytes() != original:
                    raise RuntimeError(f"Failed to restore {source}")
            if status == "passed":
                status = "survived"
            results[index] = dict(file=file, old=old, new=new, outcome=status)
            print(package, index, file, old, status, flush=True)
            (logs / f"{index}.log").write_bytes(output)
            (logs / "results.json").write_text(json.dumps(results, indent=2))
    if any(result["outcome"] != "assertion" for result in results.values()):
        raise SystemExit(f"Review outcomes in {logs}")


if __name__ == "__main__":
    main()
