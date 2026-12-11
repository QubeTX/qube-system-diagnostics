#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/storage/IOMedia.h>
#include <stdio.h>
int main(void){
  io_iterator_t it=0; IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching(kIOMediaClass),&it);
  for(io_service_t s;(s=IOIteratorNext(it));){
    CFTypeRef whole=IORegistryEntryCreateCFProperty(s,CFSTR(kIOMediaWholeKey),NULL,0);
    if(whole && CFEqual(whole,kCFBooleanTrue)){
      CFStringRef name=IORegistryEntryCreateCFProperty(s,CFSTR("BSD Name"),NULL,0);
      char id[40]={0}; if(name) {CFStringGetCString(name,id,sizeof(id),kCFStringEncodingUTF8);CFRelease(name);} printf("%s",id);
      io_service_t entry=s;IOObjectRetain(entry);
      for (int i=0;i<6 && entry;i++){
        io_name_t cls;IOObjectGetClass(entry,cls);printf(" %s",cls);
        io_service_t parent=0;IORegistryEntryGetParentEntry(entry,kIOServicePlane,&parent);IOObjectRelease(entry);entry=parent;
      }
      if(entry)IOObjectRelease(entry);puts("");
    }
    if(whole)CFRelease(whole);IOObjectRelease(s);
  }
  IOObjectRelease(it);
}
