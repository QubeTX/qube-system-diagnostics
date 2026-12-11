from pathlib import Path
import json, os, subprocess, sys, time
def measure(executable, topic):
    start = time.monotonic()
    p = subprocess.Popen([str(Path(executable).resolve()), 'collect-server', topic], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    try:
        data = None
        for _ in range({'activity':70,'slow':10,'drivers':2}[topic]):
            p.stdin.write(b's\n')
            p.stdin.flush()
            header = p.stdout.read(8)
            assert len(header)==8 and header[:4]==b'SD4\0', (executable,topic,header)
            size = int.from_bytes(header[4:], 'little')
            assert 0<size<=8*1024*1024
            data=json.loads(p.stdout.read(size))['data']
        p.stdin.close()
        _, status, usage = os.wait4(p.pid,0)
        p.returncode=os.waitstatus_to_exitcode(status)
        assert p.returncode==0
        return {'role':topic,'variant':Path(executable).parent.name,'cpu_ms':round(1000*(usage.ru_utime+usage.ru_stime),2),'peak_mib':round(usage.ru_maxrss/1048576,2),'elapsed_ms':round((time.monotonic()-start)*1000,1),'keys':sorted(data.keys())}
    finally:
        if p.poll() is None: p.kill(); p.wait()
rows=[]
for topic in ['activity','slow','drivers']:
    for executable in sys.argv[1:]:
        row=measure(executable,topic)
        rows.append(row)
        print(row,flush=True)
    assert len({str(x['keys']) for x in rows if x['role']==topic})==1
Path('registry-trial.json').write_text(json.dumps(rows,indent=2)+'\n')
