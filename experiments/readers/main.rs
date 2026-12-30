// Standalone comparison. No dependencies or changes to the shipping engine.
unsafe extern "C" {
    fn trial_mode() -> i32;
    fn trial_pressure() -> i32;
    fn trial_network(i: u64, rx: &mut u64, tx: &mut u64) -> i32;
    fn trial_open(depth: u64) -> i32;
    fn trial_next(depth: u64, len: &mut u64, space: &mut u64) -> i32;
    fn trial_close(depth: u64) -> i32;
    fn trial_output(n: u64, a: u64, b: u64) -> i32;
}
fn walk(depth: u64, files: &mut u64, length: &mut u64, disk: &mut u64) -> bool {
    if depth >= 128 || unsafe { trial_open(depth) } != 0 {
        return false;
    }
    let mut ok = true;
    while ok {
        let (mut size, mut space) = (0, 0);
        match unsafe { trial_next(depth, &mut size, &mut space) } {
            0 => break,
            1 => {
                *length += size;
                *disk += space;
                *files += 1;
                if *files == 1 {
                    ok = unsafe { trial_output(*files, *length, *disk) } == 0;
                }
            }
            2 => ok = walk(depth + 1, files, length, disk),
            3 => (),
            _ => ok = false,
        }
    }
    (unsafe { trial_close(depth) } == 0) && ok
}
fn main() {
    let (mut count, mut a, mut b) = (0, 0, 0);
    unsafe {
        match trial_mode() {
            0 => assert!(walk(0, &mut count, &mut a, &mut b)),
            1 => {
                for _ in 0..20000 {
                    match trial_pressure() {
                        1 => (),
                        2 => a += 1,
                        4 => b += 1,
                        _ => panic!("pressure unavailable"),
                    }
                    count += 1;
                    if count == 1 {
                        assert_eq!(trial_output(count, a, b), 0);
                    }
                }
            }
            _ => {
                let (mut prev_rx, mut prev_tx) = (0, 0);
                for _ in 0..1000 {
                    let (mut rx, mut tx, mut index) = (0, 0, 0);
                    loop {
                        let (mut down, mut up) = (0, 0);
                        match trial_network(index, &mut down, &mut up) {
                            0 => break,
                            1 => {
                                rx += down;
                                tx += up;
                            }
                            2 => (),
                            _ => panic!("network unavailable"),
                        }
                        index += 1;
                    }
                    assert!(index > 0);
                    if count > 0 && rx >= prev_rx && tx >= prev_tx {
                        a += rx - prev_rx;
                        b += tx - prev_tx;
                    }
                    count += 1;
                    prev_rx = rx;
                    prev_tx = tx;
                    if count == 2 {
                        assert_eq!(trial_output(count, a, b), 0);
                    }
                }
            }
        }
        assert_eq!(trial_output(count, a, b), 0);
    }
}
