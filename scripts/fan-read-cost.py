"""Measure the actual read-only operations already used by SD-300."""
import ctypes as c,json,statistics,struct,time
io=c.CDLL('/System/Library/Frameworks/IOKit.framework/IOKit')
lib=c.CDLL('/usr/lib/libSystem.B.dylib')
io.IOServiceMatching.argtypes=[c.c_char_p];io.IOServiceMatching.restype=c.c_void_p
io.IOServiceGetMatchingService.argtypes=[c.c_uint,c.c_void_p]
io.IOServiceOpen.argtypes=[c.c_uint,c.c_uint,c.c_uint,c.POINTER(c.c_uint)]
io.IOConnectCallStructMethod.argtypes=[c.c_uint,c.c_uint,c.c_void_p,c.c_size_t,c.c_void_p,c.POINTER(c.c_size_t)]
io.IORegistryEntryGetRegistryEntryID.argtypes=[c.c_uint,c.POINTER(c.c_uint64)]
task=c.c_uint.in_dll(lib,'mach_task_self_').value
def timed(f):
 t=time.thread_time_ns();v=f();return v,(time.thread_time_ns()-t)/1e6
def connect():
 d=io.IOServiceGetMatchingService(0,io.IOServiceMatching(b'AppleSMC'));assert d
 port=c.c_uint();identity=c.c_uint64()
 try:
  assert io.IORegistryEntryGetRegistryEntryID(d,c.byref(identity))==0
  assert io.IOServiceOpen(d,task,0,c.byref(port))==0
 finally:io.IOObjectRelease(d)
 return port.value,identity.value
def read(port,key,command,size):
 incoming=c.create_string_buffer(80);out=c.create_string_buffer(80);length=c.c_size_t(80)
 struct.pack_into('=I',incoming,0,int.from_bytes(key,'big'));struct.pack_into('=I',incoming,28,size);incoming[42]=command
 rc=io.IOConnectCallStructMethod(port,2,incoming,80,out,c.byref(length));assert rc==0 and length.value==80 and out.raw[40]==0
 return out.raw
samples=[]
for trial in range(24):
 item={};(port,identity),item['open']=timed(connect)
 try:
  keys=[b'FNum',b'F0Ac',b'F0Mx']
  for key in keys:
   label=key.decode()
   raw,item[label+'.metadata']=timed(lambda:read(port,key,9,0))
   size,typ=struct.unpack_from('=II',raw,28);assert 0<size<=32
   raw,item[label+'.value']=timed(lambda:read(port,key,5,size))
   kind=typ.to_bytes(4,'big');value=raw[48:48+size]
   if key==b'FNum':assert len(value)==1 and value[0]>0
   else:assert kind in (b'flt ',b'fpe2') and size in (2,4)
  item['total']=sum(item.values())
 finally:
  result,item['close']=timed(lambda:io.IOServiceClose(port));assert result==0
 samples.append(item)
print(json.dumps({key:round(statistics.median(s[key] for s in samples[2:]),4) for key in samples[0]},sort_keys=True))
