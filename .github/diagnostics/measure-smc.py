from pathlib import Path
p=Path('src/collectors/apple_smc.rs')
s=p.read_text()
idx=s.index('    if super::apple_inventory::is_mac18_1() {',s.index('pub fn collect(sensors:'))
s=s[:idx]+'''    read_sensors(&connection, sensors)
}

fn read_sensors(connection: &Connection, sensors: &mut Vec<SensorInfo>) -> (Vec<FanInfo>, Observation) {
'''+s[idx:]
s+='''
#[cfg(test)]
mod connection_cost {
    use super::*;
    #[test]
    fn compare_live_smc_connection_lifetimes() {
        let _pool=crate::collectors::apple_inventory::Pool::new();
        let mut expected=None;
        for shared in [false,true,true,false] {
            let start = std::time::Instant::now();
            let getcpu=|| { let mut t=libc::timespec {tv_sec:0,tv_nsec:0};assert_eq!(unsafe{libc::clock_gettime(libc::CLOCK_THREAD_CPUTIME_ID,&mut t)},0); t.tv_sec as f64*1000.0+t.tv_nsec as f64/1e6 };
            let initial=getcpu();
            let connection=if shared { Some(Connection::open(c"AppleSMC").unwrap()) } else { None };
            let mut fan_count=0;
            let mut source_count=0;
            for _ in 0..40 {
                let mut sensors=Vec::new();
                let (fans,observation)=match &connection {
                    Some(c)=>read_sensors(c,&mut sensors),
                    None=>collect(&mut sensors),
                };
                assert!(observation.is_available(),"{observation:?}");
                assert!(!fans.is_empty());
                let shape:Vec<_>=fans.iter().map(|f| (f.label.clone(),f.device_id.clone(),f.max_rpm,f.speed_percent.is_some())).collect();
                let ids:Vec<_>=sensors.iter().map(|s| (s.label.clone(),s.device_id.clone())).collect();
                fan_count=shape.len();
                source_count=ids.len();
                let signature=(shape,ids);
                if let Some(v)=&expected {assert_eq!(v,&signature)}else{expected=Some(signature)}
            }
            drop(connection);
            println!("SMC_TRIAL shared={} fan_count={} temperature_count={} ms_cpu_per_sample={:.4} ms_elapsed_per_sample={:.4}",shared,fan_count,source_count,(getcpu()-initial)/40.0,start.elapsed().as_secs_f64()*25.0);
        }
    }
}
'''
p.write_text(s)
