from pathlib import Path
root=Path('src/collectors')
p=root/'mod.rs';p.write_text(p.read_text()+'''
pub(crate) fn measure_intel<T>(label: &str, run: impl FnOnce() -> T) -> T {
    fn cpu() -> u64 {
        let mut t = libc::timespec { tv_sec: 0, tv_nsec: 0 };
        unsafe { assert_eq!(libc::clock_gettime(libc::CLOCK_THREAD_CPUTIME_ID, &mut t), 0); }
        t.tv_sec as u64 * 1_000_000_000 + t.tv_nsec as u64
    }
    let begin = cpu();
    let value = run();
    let cost = cpu() - begin;
    eprintln!("PROVIDER {label} {cost}");
    value
}
''')
p=root/'thermals.rs';s=p.read_text()
for name,expression in [('components','components.refresh(true)'),('smc','super::apple_smc::collect(&mut sensors)'),('battery','collect_battery()'),('pressure','super::apple_inventory::thermal_pressure()')]:
 if name=='battery':s=s.replace('= collect_battery();','= super::measure_intel("battery", collect_battery);',1)
 else:
  assert s.count(expression)==1
  s=s.replace(expression,'super::measure_intel("'+name+'", || '+expression+')')
s=s.replace('    (data, warnings)\n}', '    eprintln!("CHANNELS {} {} {}", data.sensors.len(), data.fans.len(), data.battery.is_some());\n    (data, warnings)\n}',1)
p.write_text(s)
p=root/'disk.rs';s=p.read_text()
for label,expression in [('list','visible.refresh_specifics(true, sysinfo::DiskRefreshKind::nothing().with_kind())'),('capacity','disk.refresh_specifics(storage)'),('fallback','disks.refresh_specifics(true, storage.with_kind())')]:
 assert s.count(expression)==1
 s=s.replace(expression,'super::measure_intel("disk.'+label+'", || '+expression+')')
p.write_text(s)
