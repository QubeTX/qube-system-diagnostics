"""Attribute Linux navigation samples on the VM that qualified the artifact."""
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time

binary = Path(sys.argv[1]).resolve(strict=True)
perf = str(Path(sys.argv[2]).resolve(strict=True))
def xdo(*args):
    return subprocess.check_output(["xdotool", *map(str, args)], text=True, timeout=7).strip()

with tempfile.TemporaryDirectory() as work:
    home = Path(work)
    config = home / "config/sd300/settings.json"
    config.parent.mkdir(parents=True)
    config.write_text(json.dumps({"schema_version": 1, "gui": {"audience_mode":"user","last_section":0,"tray_enabled":False}}))
    runtime = home / "run"
    runtime.mkdir(mode=0o700)
    env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / "config"), XDG_RUNTIME_DIR=str(runtime))
    app = subprocess.Popen([str(binary)], env=env, cwd=binary.parent)
    try:
        window = xdo("search", "--sync", "--onlyvisible", "--pid", app.pid).splitlines()[0]
        xdo("windowsize", window, 1180, 760)
        time.sleep(3)
        def selected():
            return json.loads(config.read_text())["gui"]["last_section"]
        def click(y):
            xdo("mousemove", "--window", window, 100, y, "click", "--delay", 50, 1)
        positions = {}
        for y in range(82, 670, 8):
            click(y)
            time.sleep(.07)
            key = selected()
            positions.setdefault(key, []).append(y)
        # A transition while sweeping validates the click target. Skip the first
        # and last values in a band's span to avoid edges and inactive gaps.
        centers = {k: ys[0]+6 for k,ys in positions.items() if k in (1,6,7,8)}
        print("Located sidebar sections", centers, flush=True)
        if centers.keys() != {1,6,7,8}:
            raise RuntimeError("Could not identify all four navigation destinations")
        order = (1,6,7,8)
        for k in order:
            click(centers[k])
            time.sleep(.08)
            if selected() != k:
                raise RuntimeError(f"Section {k} did not activate")
        data = str(home / "perf.data")
        sampler = subprocess.Popen(["sudo","-n",perf,"record","-q","--no-inherit","--call-graph","dwarf,8192","-e","cpu-clock:u","-F","499","-p",str(app.pid),"-o",data,"--","sleep","16"])
        time.sleep(.35)
        def cpu_ticks():
            fields = Path(f"/proc/{app.pid}/stat").read_text().rsplit(")",1)[1].split()
            return int(fields[11])+int(fields[12])
        start_ticks=cpu_ticks()
        completed = 0
        while sampler.poll() is None:
            k = order[completed % len(order)]
            click(centers[k])
            deadline = time.monotonic()+1
            while selected()!=k:
                if time.monotonic()>deadline:
                    raise RuntimeError(f"Section {k} was not presented")
                time.sleep(.015)
            completed += 1
        cpu_ms=(cpu_ticks()-start_ticks)*1000/os.sysconf("SC_CLK_TCK")
        if sampler.returncode != 0 or completed < 12:
            raise RuntimeError(f"Only {completed} transitions; perf exit {sampler.returncode}")
        print("Observed transitions",completed,flush=True)
        report = subprocess.check_output(["sudo","-n",perf,"report","--stdio","--no-children","--sort","dso,symbol","--percent-limit","0.50","-i",data],text=True)
        stacks = subprocess.check_output(["sudo","-n",perf,"script","-i",data,"--no-inline"],text=True)
        from collections import Counter
        chains = Counter()
        leaves = Counter()
        for event in stacks.split("\n\n"):
            frames = [ln.strip() for ln in event.splitlines()[1:] if ln.startswith(("\t"," "))]
            if not frames:
                continue
            symbols = [f.split(" ", 1)[-1].split("+0x")[0].split(" (")[0][:190] for f in frames]
            if symbols:
                chains[tuple(symbols[:6])] += 1
                leaves[symbols[0]] += 1
        lines = ["LEAF " + str(v) + " " + k for k,v in leaves.most_common()]
        lines.extend(str(v) + " " + " <- ".join(k) for k,v in chains.most_common(45))
        report = "\n".join(lines) + "\n" + report
        print(report[:6500])
        Path("navigation-profile.txt").write_text(f"Observed {completed} transitions, CPU ms per transition {cpu_ms/completed:.3f}\n"+report)
    finally:
        try:
            with socket.socket(socket.AF_UNIX) as sock:
                sock.settimeout(2)
                sock.connect(str(runtime/"sd300/gui.sock"))
                sock.sendall(b"quit\n")
            app.wait(timeout=10)
        except (OSError,subprocess.TimeoutExpired):
            app.terminate()
            app.wait(timeout=5)
