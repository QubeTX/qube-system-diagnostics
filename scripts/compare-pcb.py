import socket, subprocess, statistics, resource, pathlib
with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as tcp, socket.socket(socket.AF_INET6,socket.SOCK_DGRAM) as udp:
    tcp.bind(('127.0.0.1',0))
    tcp.listen()
    udp.bind(('::1',0))
    ports=[s.getsockname()[1] for s in [tcp,udp]]
    def netstat():
        before=resource.getrusage(resource.RUSAGE_CHILDREN)
        lines=subprocess.check_output(['/usr/sbin/netstat','-an'],text=True).splitlines()
        after=resource.getrusage(resource.RUSAGE_CHILDREN)
        ms=1000*((after.ru_utime+after.ru_stime)-(before.ru_utime+before.ru_stime))
        out=[]
        for kind,port in zip(['tcp','udp'],ports):
            rows=[l.split() for l in lines if l.split() and l.split()[0] in {kind+'4',kind+'6',kind+'46'}]
            out.append((len(rows),sum(l[3].endswith('.'+str(port)) for l in rows)))
        return ms,out
    ms,pre=netstat()
    run=subprocess.run([str(pathlib.Path('pcb-probe').resolve()),*map(str,ports)],text=True,capture_output=True,check=True)
    trials=[netstat() for _ in range(5)]
    print('netstat TCP/UDP system rows and owned matches before/after',pre,trials[-1][1])
    print('netstat median child CPU ms',round(statistics.median(x[0] for x in trials),3))
    lines=[l.split() for l in run.stdout.splitlines() if l.startswith('probe ')]
    print('native TCP and UDP system rows and owned matches first/last',lines[:2],lines[-2:])
    print('native median in-process CPU ms',statistics.median(float(l.split()[1]) for l in run.stdout.splitlines() if l.startswith('cpu_ms ')))
