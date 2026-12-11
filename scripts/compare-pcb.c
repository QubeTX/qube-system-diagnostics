#include <arpa/inet.h>
#include <sys/socketvar.h>
#include <netinet/in_systm.h>
#include <netinet/ip.h>
#include <netinet/in_pcb.h>
#include <netinet/tcp.h>
#include <netinet/tcp_fsm.h>
#include <netinet/tcp_var.h>
#include <sys/sysctl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <string.h>
int main(int argc, char **argv) {
  if(argc!=3) return 6;
  for (unsigned attempt=0;attempt<12;attempt++) {
  clock_t start=clock();
  for (int tcp=0;tcp<2;tcp++) {
    size_t bytes=0; const char *name=tcp ? "net.inet.tcp.pcblist64" : "net.inet.udp.pcblist64";
    if(sysctlbyname(name,NULL,&bytes,NULL,0) || bytes>16777216) return 1;
    printf("expected %zu ",bytes); bytes+=65536; void *memory=calloc(1,bytes);
    if(!memory || sysctlbyname(name,memory,&bytes,NULL,0)) return 2;
    size_t offset=0, rows=0, zero=0, masks[8]={0},maxlen=0,owned=0;
    while(offset<bytes) {
      uint32_t n; if(bytes-offset<sizeof n)return 3;
      memcpy(&n,(char*)memory+offset,sizeof n);
      if(n>bytes-offset || n<4) return 4;
      if(n!=sizeof(struct xinpgen)){
        size_t expected=tcp?sizeof(struct xtcpcb64):sizeof(struct xinpcb64);
        if(n!=expected) {printf("length %u vs %zu\n",n,expected);return 5;}
        const struct xinpcb64 *in=tcp? &((struct xtcpcb64*)((char*)memory+offset))->xt_inpcb : (struct xinpcb64*)((char*)memory+offset);
        if(ntohs(in->inp_lport)==atoi(argv[tcp?1:2])) ++owned;
        ++rows; ++masks[in->inp_vflag&7]; if(in->xi_socket.xso_protocol==0)++zero;
      }
      if(n>maxlen)maxlen=n;offset+=n;
    }
    printf("%s %zu rows %zu bytes width %zu zeros %zu ipv4 %zu ipv6 %zu dual %zu\n",name,rows,bytes,maxlen,zero,masks[1],masks[2],masks[3]);
    printf("probe %d %zu %zu\n",tcp,rows,owned);
    free(memory);
  }
  printf("cpu_ms %.3f\n", 1000.*(clock()-start)/CLOCKS_PER_SEC);
  }
}
