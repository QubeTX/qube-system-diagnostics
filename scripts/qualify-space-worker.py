"""Exercise the shipped analyzer subprocess with known metadata, never user data."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def request(binary, network, location=None, scan=False, *, reject=False):
    payload = dict(network=network, location=location, scan=scan)
    run = subprocess.run([binary, "analyze-worker"], input=json.dumps(payload).encode(),
                         capture_output=True, timeout=20)
    if reject:
        assert run.returncode == 1 and not run.stdout and not run.stderr, run
        return
    run.check_returncode()
    frames = [json.loads(line) for line in run.stdout.splitlines()]
    assert frames and frames[-1]["done"] and not any(f["done"] for f in frames[:-1])
    return frames[-1]


def exercise(binary, base, remote=None):
    network = remote is not None
    folder = base / "test space"
    sub = folder / "nested"
    sub.mkdir(parents=True)
    (sub / "first").write_bytes(b"x" * 4097)
    (folder / "second").write_bytes(b"y" * 45)
    if not network:
        os.link(sub / "first", sub / "duplicate")
    if network:
        folder = Path(remote) / folder.name
    elif sys.platform == "darwin":
        folder = Path("/System/Volumes/Data") / folder.relative_to("/")
    roots = request(binary, network)["items"]
    root = max((item for item in roots if folder.is_relative_to(item["name"])),
               key=lambda item: len(item["name"]), default=None)
    assert root, f"Fixture volume missing from {len(roots)} available locations"
    location = dict(root=root["name"], identity=root["mount"],
                    relative=str(folder.relative_to(root["name"])))
    if network:
        assert not any(Path(i["name"]) == Path(root["name"])
                       for i in request(binary, False)["items"])
    listed = request(binary, network, location)
    assert listed["files"] == 0 and [i["name"] for i in listed["items"]] == ["nested"], listed
    if not network:
        capacity = listed["capacity"]
        assert capacity and capacity["total"] > 0 and 0 <= capacity["free"] <= capacity["total"]
    result = request(binary, network, location, True)
    assert result["files"] == 2 and result["total"]["logical"] == 4142, result
    assert result["skip"]["errors"] == 0 and result["skip"]["duplicate"] == int(not network), result
    if not network:
        assert result["total"]["allocated"] is not None, result
    assert {i["name"]: i["size"]["logical"] for i in result["items"]} == {
        "nested": 4097, "second": 45}, result
    request(binary, network, dict(location, identity=root["mount"] ^ 1), True, reject=True)
    request(binary, network, dict(location, relative=".."), True, reject=True)
    print("Passed browse, scan, byte counts, invalid path and changed mount checks",
          "on connected storage" if network else "on local storage")
    return location


if __name__ == "__main__":
    exe = sys.argv[1]
    if len(sys.argv) == 2:
        with tempfile.TemporaryDirectory(dir="/private/tmp" if sys.platform == "darwin" else None) as d:
            exercise(exe, Path(d).resolve())
    elif sys.argv[2] == "connected":
        source, mount, state = sys.argv[3:]
        location = exercise(exe, Path(source), mount)
        Path(state).write_text(json.dumps(location))
    elif sys.argv[2] == "detached":
        request(exe, True, json.loads(Path(sys.argv[3]).read_text()), True, reject=True)
        print("Passed detached share check")
    else:
        raise SystemExit("Unexpected test mode")
