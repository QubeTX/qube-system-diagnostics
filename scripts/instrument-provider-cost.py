from pathlib import Path
p=Path('src/collectors/command.rs')
s=p.read_text()
s += '''
pub(crate) struct Cost(String, u64, u64);
fn times() -> (u64, u64) {
    let mut u: libc::rusage = unsafe { std::mem::zeroed() };
    let ok = unsafe { libc::getrusage(libc::RUSAGE_CHILDREN, &mut u) };
    assert_eq!(ok,0);
    let mut t = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { assert_eq!(libc::clock_gettime(libc::CLOCK_THREAD_CPUTIME_ID, &mut t), 0); }
    let child = (u.ru_utime.tv_sec + u.ru_stime.tv_sec) as u64 * 1000_000
        + (u.ru_utime.tv_usec + u.ru_stime.tv_usec) as u64;
    (t.tv_sec as u64*1000_000+t.tv_nsec as u64/1000, child)
}
impl Cost {
    pub(crate) fn new(label: impl Into<String>) -> Self {
        let (a,b)=times(); Self(label.into(),a,b)
    }
    fn helper(prog: &OsStr) -> Self {
        let name=std::path::Path::new(prog).file_name().unwrap_or(prog).to_string_lossy();
        Self::new(format!("helper-{name}"))
    }
}
impl Drop for Cost {
    fn drop(&mut self) {
        let (a,b)=times();
        use std::io::Write;
        let path=std::env::var_os("SD300_PROVIDER_TRACE").unwrap();
        let mut f=std::fs::OpenOptions::new().create(true).append(true).open(path).unwrap();
        let line=format!("{} {} {} {}\\n",std::process::id(),self.0,a.saturating_sub(self.1),b.saturating_sub(self.2));
        f.write_all(line.as_bytes()).unwrap();
    }
}
'''
def inject(src, tag, line):
    assert src.count(tag)==1,tag
    return src.replace(tag,tag+'\n    '+line)
# Observe the existing routine around spawn, wait and capture, including early returns.
for fn, line in [('pub fn run_checked<P, I, S>','let _trace = Cost::helper(program.as_ref());'),('pub fn run_memory_command(','let _trace = Cost::helper(command.get_program());')]:
    start=s.index(fn);i=s.index('\n    ',s.index('{',start))+1
    s=s[:i]+'    '+line+'\n'+s[i:]
p.write_text(s)
for f,func,cost in [('src/collectors/probe.rs','fn collect(&mut self, topic: crate::cli::CollectorTopic) -> Envelope {','super::command::Cost::new(format!("topic-{topic:?}"))'),('src/collectors/mod.rs','pub fn refresh_fast(&mut self) {','command::Cost::new("fast")')]:
    p=Path(f);p.write_text(inject(p.read_text(),func,'let _trace = '+cost+';'))
