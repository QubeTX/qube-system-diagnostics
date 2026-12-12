use sd_300::{collectors::processes::GuiProcessSampler, types::ProcessSortKey};
fn cpu_ms() -> f64 {
    let mut t = libc::timespec { tv_sec: 0, tv_nsec: 0 };
    assert_eq!(unsafe {libc::clock_gettime(libc::CLOCK_THREAD_CPUTIME_ID,&mut t)},0);
    t.tv_sec as f64*1000.0+t.tv_nsec as f64/1e6
}
fn main() {
    let mut s=GuiProcessSampler::default();
    let mut num=0;
    let mut cpu=0.0;
    let mut visible=0;
    for round in 0..84 {
        let begin=cpu_ms();
        let d=s.collect(8<<30,usize::MAX,ProcessSortKey::Cpu);
        if round>=4 {cpu+=cpu_ms()-begin;num+=d.list.len();}
        let own=d.list.iter().find(|row|row.pid==std::process::id()).unwrap();
        assert!(d.total_count==d.list.len() && d.observation.is_available() && own.memory_bytes>0 && own.memory_observation.is_available() && own.start_time_unix_ms.is_some() && !own.name.is_empty());
        if round>0 {assert!(own.cpu_observation.is_available());}
        visible=d.list.iter().filter(|r|r.memory_observation.is_available()).count();
        assert!(d.list.windows(2).all(|w|w[0].cpu_percent>w[1].cpu_percent || (w[0].cpu_percent==w[1].cpu_percent && w[0].pid<w[1].pid)));
    }
    println!("{:.3} {} {}",cpu/80.0,num/80,visible);
}
