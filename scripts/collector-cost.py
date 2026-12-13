"""Measure collector CPU after the unmodified 45-second terminal test.
Only totals and counts leave this process, never raw inventory fields."""
import hashlib
import json
import os
from pathlib import Path
import platform
import resource
import subprocess
import sys
import tempfile
import time

import psutil


def measure(args, payload):
    def total():
        usage = resource.getrusage(resource.RUSAGE_CHILDREN)
        return usage.ru_utime + usage.ru_stime
    before = total()
    start = time.monotonic()
    task = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, env=env)
    proc = psutil.Process(task.pid)
    readings = []
    lengths = []
    initial = None
    for i in range(payload):
        task.stdin.write(b's\n')
        task.stdin.flush()
        header = task.stdout.read(8)
        assert header[:4] == b'SD4\0'
        n = int.from_bytes(header[4:], 'little')
        assert 0 < n < 16 * 1024 * 1024
        body = task.stdout.read(n)
        cpu = proc.cpu_times()
        readings.append(round(1000 * (cpu.user + cpu.system), 4))
        lengths.append(n)
        if not i:
            initial = json.loads(body)['data']['data']
            if isinstance(initial, list):
                initial = initial[0]
    task.stdin.close()
    if not payload:
        initial = task.stdout.read()
    assert task.wait(timeout=15) == 0
    cost = round(1000 * (total() - before), 4)
    stats = dict(wall_ms=round(1000 * (time.monotonic()-start), 3), family_ms=cost)
    if payload:
        stats.update(count=payload, own_ms=readings, max_bytes=max(lengths))
    return stats, initial


exe = Path(sys.argv[1]).resolve(strict=True)
result = dict(arch=platform.machine(), sha256=hashlib.sha256(exe.read_bytes()).hexdigest(), workers={})
with tempfile.TemporaryDirectory() as home:
    env = dict(os.environ, HOME=home, XDG_CONFIG_HOME=home, TERM="xterm-256color")
    for topic, count in [('static',1),('activity',45),('slow',9),('health',1),('drivers',1),('connections',15),('diagnostics',3)]:
        stats, first = measure([exe,'collect-server',topic], count)
        if topic == 'slow':
            stats['counts'] = [len(first['disk']['partitions']), len(first['gpu']['adapters']),
                               len(first['thermals']['sensors']),len(first['thermals']['fans'])]
        if topic == 'health':
            stats['drive_count'] = len(first['drives'])
            stats['nvme'] = sum(d.get('health_source') == "IOKit NVMe SMART health log" for d in first['drives'])
        if topic == 'activity':
            stats['counter_devices'] = len(first['devices'])
        if topic == 'drivers':
            stats['providers'] = [str(r.get('source','')).split()[0] for r in first.get('observations',[]) if r.get('source')]
        result['workers'][topic] = stats
    result['diskutil_list'],raw=measure(['/usr/sbin/diskutil','list','-plist','physical'],0)
    import plistlib
    names=[d['DeviceIdentifier'] for d in plistlib.loads(raw)['AllDisksAndPartitions']]
    result['physical_count']=len(names)
    if names and names[0].startswith('disk') and names[0][4:].isdigit():
        result['diskutil_info'],info=measure(['/usr/sbin/diskutil','info','-plist',names[0]],0)
        props=plistlib.loads(info)
        result['has_smart_status']='SMARTStatus' in props
        result['has_solid_state']='SolidState' in props
        result['is_virtual']=props.get('VirtualOrPhysical')=='Virtual'
Path(sys.argv[2]).write_text(json.dumps(result,indent=2)+'\n')
print([(k,v['family_ms']) for k,v in result['workers'].items()])
