from pathlib import Path
import sys
p=Path('src/collectors/apple_inventory.rs')
src=p.read_text()
start=src.index('fn property_list(value: CfRef)')
end=src.index('struct StorageKeys',start)
part=src[start:end]
needle='CFPropertyListCreateData(ptr::null(), value, 100, 0'
assert part.count(needle)==1
if sys.argv[1]=='binary':
    after=part.replace(needle,needle.replace('100','200'))
else:
    after=part.replace('fn property_list(value: CfRef)', 'fn property_list_format(value: CfRef, format: isize)').replace(needle,needle.replace('100','format'))
    after += '''fn property_list(value: CfRef) -> Option<plist::Value> {
    let existing = property_list_format(value, 100);
    let trial = property_list_format(value, 200);
    assert_eq!(existing, trial, "XML and binary encodings changed a registry property");
    trial
}
'''
p.write_text(src[:start]+after+src[end:])
