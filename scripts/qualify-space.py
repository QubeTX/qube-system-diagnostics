"""macOS PTY analyzer checks using a disposable folder. Requires pyte and psutil.
Run separately from resource measurements. No live user folder is scanned.
"""
import importlib.util
import json
import os
from pathlib import Path
import sys
import subprocess
import tempfile
import time

import psutil

spec = importlib.util.spec_from_file_location("pty_test", Path(__file__).with_name("qualify-tui-pty.py"))
pty_test = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pty_test)
contains = pty_test.contains


def fixture_components(folder):
    # Use the actual filesystem spelling on a case-insensitive startup volume.
    root = Path("/System/Volumes/Data")
    parts = [str(root)]
    current = root
    for expected in ("private", "tmp", folder.name, "storage"):
        names = [e.name for e in current.iterdir()
                 if e.name.casefold() == expected.casefold() and e.samefile(current / expected)]
        assert len(names) == 1, f"Expected one fixture component at depth {len(parts)}"
        parts.append(names[0])
        current = current / names[0]
    assert current.samefile(folder / "storage")
    return parts


def explain_selection(binary, lines, parts, depth):
    # Report only booleans, fixed labels and counters. Never print screen or folder contents.
    name = parts[depth]
    def browse(location):
        payload = json.dumps(dict(location=location, network=False, scan=False))
        response = subprocess.run([binary, 'analyze-worker'], input=payload.encode(),
                                  capture_output=True, timeout=10, check=True)
        return json.loads(response.stdout.splitlines()[-1])
    frame = browse(None)
    if depth:
        volume = next(item for item in frame["items"] if item["name"] == parts[0])
        frame = browse(dict(root=parts[0], identity=volume["mount"], relative="/".join(parts[1:depth])))
    return dict(depth=depth, listed=any(i["name"] == name for i in frame["items"]),
                matches=sum(name.casefold() in i["name"].casefold() for i in frame["items"]),
                skipped=frame["skip"], ready=contains("Choose a location")(lines),
                incomplete=contains("Incomplete")(lines), unavailable=contains("Unavailable")(lines),
                filter_seen=contains("Filter  " + name)(lines),
                visible=any("[+] " + name in line for line in lines))


def qualify(binary, stall=False):
    if sys.platform != 'darwin':
        raise SystemExit('This fixture uses the macOS startup Data mount.')
    with tempfile.TemporaryDirectory(dir='/private/tmp', prefix='sd-space-') as d:
        folder = Path(d)
        data = folder / 'storage'
        inner = data / 'nested'
        inner.mkdir(parents=True)
        (inner / 'one').write_bytes(b'x' * 103)
        (data / 'second').write_bytes(b'y' * 42)
        (data / 'loop').symlink_to(data)
        os.link(inner / 'one', inner / 'duplicate')
        env = dict(os.environ, HOME=d, TERM="xterm-256color")
        term = pty_test.Terminal(binary, env)
        timings = {}

        def step(label, keys, ready):
            timings[label] = round(term.action(keys, ready, label), 2)

        def workers():
            # macOS can briefly reject argv inspection during a child exec.
            # A persistent inability to see a child fails the check.
            for attempt in range(10):
                out = []
                try:
                    for p in psutil.Process(term.pid).children():
                        try:
                            if 'analyze-worker' in p.cmdline():
                                out.append(p)
                        except psutil.NoSuchProcess:
                            continue
                    return out
                except psutil.AccessDenied:
                    if attempt == 9:
                        raise
                    time.sleep(.005)

        try:
            term.wait(contains("Select a diagnostic mode"), "chooser")
            step('user', '1', contains("User Mode"))
            step('pressure_row', '3', contains('OS memory pressure'))
            step('disk', '4', contains("D Analyze space"))
            assert not workers()
            step('open', 'D', contains("Choose Local or Network"))
            assert not workers()
            step('local', 'l', contains("[+] /System/Volumes/Data"))
            parts = fixture_components(folder)
            path = ""
            for i, name in enumerate(parts):
                def target(lines):
                    return next((n for n, line in enumerate(lines[5:13])
                                 if "[+] " in line and line.split("[+] ", 1)[1].rstrip(" │|") == name), None)

                def selected(lines):
                    index = target(lines)
                    return index is not None and ">" in lines[5 + index]

                try:
                    step("filter" + str(i), "/" + name + "\r",
                         lambda lines: ("Filter  " + name) == lines[3].strip(" │|")
                         and target(lines) is not None)
                    # The filter is a substring search. Another matching folder may be selected.
                    for _ in range(8):
                        lines = term.lines()
                        if selected(lines):
                            break
                        old = next(n for n, line in enumerate(lines[5:13]) if ">" in line)
                        step("select" + str(i), "j" if target(lines) > old else "k",
                             lambda rows: ">" not in rows[5 + old])
                    assert selected(term.lines())
                    path = path + "/" + name if path else name
                    step("browse" + str(i), "\r",
                         lambda lines: lines[1].strip(" │|").rstrip("/") == path and "Choose a location" in lines[2]
                         and lines[3].strip(" │|") == "Filter")
                except (AssertionError, StopIteration):
                    print(json.dumps(explain_selection(binary, term.lines(), parts, i)), flush=True)
                    raise
            assert not contains('2 files')(term.lines())
            step('inspect', 'p', contains('Location and details'))
            step('return', 'p', contains('P Full path'))
            step('cancel', 'sx', contains('Canceled'))
            step('retry', 'r', lambda lines: contains('Complete')(lines) and contains('2 files')(lines))
            assert contains('duplicates 1')(term.lines()) and contains('links 1')(term.lines())
            step('narrow', '/nested\r', contains('1 of 1'))
            step('drill', '\r', lambda lines: 'nested' in lines[1] and contains('No accessible subfolders')(lines))
            step('back', '\x7f', lambda lines: contains('2 files')(lines) and contains('Filter  nested')(lines))
            if stall:
                # Delay only the child owned by this PTY, after the first count.
                # This models a stalled provider without connecting to a share.
                for i in range(100):
                    part = inner / str(i)
                    part.mkdir()
                    for j in range(300):
                        (part / str(j)).touch()
                step('first', 's', lambda lines: contains('Scanning')(lines) and contains('files')(lines))
                children = workers()
                assert len(children) == 1 and Path(children[0].exe()).samefile(binary)
                child = children[0]
                child.suspend()
                try:
                    step('filter_under_load', '/nested\r', contains('Filter  nested'))
                    started = time.monotonic()
                    term.wait(contains('Incomplete'), 'stalled child timeout', 18)
                    timings['timeout'] = round(1000 * (time.monotonic()-started), 2)
                    assert contains('files')(term.lines()) and not contains('0 files')(term.lines())
                finally:
                    if child.is_running() and child.status() == psutil.STATUS_STOPPED:
                        child.resume()
                step('reconnect', 'r', lambda lines: contains('Complete')(lines) and contains('30002 files')(lines))
            step('close', 'q', contains('D Analyze space'))
            time.sleep(.2)
            assert not workers()
            term.write("q")
            term.wait(lambda _: term.closed or not term.reader.is_alive(), "clean terminal exit")
        finally:
            # Let the monitor join owned workers and restore the terminal.
            for i in range(150):
                if os.waitpid(term.pid, os.WNOHANG)[0]:
                    term.reaped = True
                    break
                if i == 25:
                    term.write("\x03")
                time.sleep(.02)
            term.close()
        assert term.reaped
        print(json.dumps({'passed': True, 'elapsed_ms': timings}, indent=2))


if __name__ == '__main__':
    qualify(Path(sys.argv[1]).resolve(strict=True), '--stall' in sys.argv[2:])
