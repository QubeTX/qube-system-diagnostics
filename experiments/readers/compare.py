"""Paired macOS workload trials. Run with paths to both optimized clients and sd300."""
import json
import os
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time

clients = [Path(p).resolve() for p in sys.argv[1:]]
assert sys.platform == 'darwin' and len(clients) == 3
samples = []


def run(exe, mode, cwd, request=None):
    t = time.monotonic_ns()
    with subprocess.Popen([exe] + (['analyze-worker'] if request else []),
                          cwd=cwd, env=dict(os.environ, SD_TRIAL=mode),
                          stdout=subprocess.PIPE, stdin=subprocess.PIPE) as p:
        if request:
            p.stdin.write(json.dumps(request).encode())
        p.stdin.close()
        first = None
        result = None
        for line in p.stdout:
            if request:
                frame = json.loads(line)
                if frame['files'] == 0:
                    continue
                result = [frame['files'], frame['total']['logical'], frame['total']['allocated']]
            else:
                result = list(map(int, line.split()))
            first = first or time.monotonic_ns()
        _, status, usage = os.wait4(p.pid, 0)
        p.returncode = os.waitstatus_to_exitcode(status)
        end = time.monotonic_ns()
        assert p.returncode == 0 and first and result
        if request:
            assert frame['done'] and not frame['skip']['errors']
        if mode == 'scan':
            assert result == expected, (result, expected)
        else:
            assert result[0] == (20000 if mode == 'pressure' else 1000)
        return dict(mode=mode, client=exe.name, first_ms=(first-t)/1e6, wall_ms=(end-t)/1e6,
                    cpu_ms=(usage.ru_utime+usage.ru_stime)*1000, peak_mib=usage.ru_maxrss/2**20,
                    result=result)


with tempfile.TemporaryDirectory() as d:
    root = Path(d).resolve() / 'fixture'
    root.mkdir()
    expected = [0, 0, 0]
    for i in range(60):
        folder = root / str(i) / 'nested'
        folder.mkdir(parents=True)
        for j in range(100):
            file = folder / str(j)
            with file.open('wb') as f:
                f.write(b'x' * ((i+j)*23))
                if j == 3:
                    f.truncate(2**28)
            st = file.stat()
            expected[0] += 1
            expected[1] += st.st_size
            expected[2] += st.st_blocks*512
    (root / 'loop').symlink_to(root)
    base = dict(location=None, network=False, scan=False)
    mounts = json.loads(subprocess.check_output([clients[2], 'analyze-worker'],
                                              input=json.dumps(base).encode()))['items']
    data = next(v for v in mounts if v['name'] == '/System/Volumes/Data')
    location = dict(root=data['name'], identity=data['mount'], relative=str(root)[1:])
    for mode in ['pressure', 'network', 'batch', 'scan']:
        group = clients if mode == 'scan' else clients[:2]
        for i in range(13):
            order = group[i % len(group):] + group[:i % len(group)]
            if i % 2 and len(group) == 3:
                order.reverse()
            for exe in order:
                r = run(exe, mode, d, dict(base, location=location, scan=True) if exe == clients[2] else None)
                if i:
                    samples.append(r)
        for exe in group:
            rows = [s for s in samples if s['mode'] == mode and s['client'] == exe.name]
            print(mode, exe.name, {k: round(statistics.median(s[k] for s in rows), 3)
                                   for k in ('first_ms','wall_ms','cpu_ms','peak_mib')}, file=sys.stderr)
print(json.dumps(samples, indent=2))
