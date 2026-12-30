// Identical host ABI for the two experimental clients. Only use the generated
// local fixture. This deliberately omits production presentation and retries.
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <net/route.h>
#include <dirent.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

int trial_mode(void) {
    const char *mode = getenv("SD_TRIAL");
    if (!mode) return -1;
    return strcmp(mode,"scan")==0 ? 0 : (strcmp(mode,"pressure")==0 ? 1 : 2);
}
int trial_pressure(void) {
    int p;
    size_t n = sizeof(p);
    return sysctlbyname("kern.memorystatus_vm_pressure_level",&p,&n,NULL,0)==0 && n==sizeof(p) ? p : -1;
}
static struct if_nameindex *names;
static unsigned char data[65536];
static size_t end,offset;
int trial_network(uint64_t index, uint64_t *rx, uint64_t *tx) {
    if (strcmp(getenv("SD_TRIAL"),"batch")==0) {
        if (!index) {
            int mib[]={CTL_NET,PF_ROUTE,0,0,NET_RT_IFLIST2,0};
            end=sizeof(data);
            offset=0;
            if (sysctl(mib,6,data,&end,NULL,0)) return -1;
        }
        while (offset<end) {
            struct if_msghdr2 h;
            uint16_t size;
            if (end-offset<4) return -1;
            memcpy(&size,data+offset,2);
            if (size<4 || size>end-offset) return -1;
            offset+=size;
            if (data[offset-size+3]!=RTM_IFINFO2) continue;
            if (size<sizeof(h)) return -1;
            memcpy(&h,data+offset-size,sizeof(h));
            *rx=h.ifm_data.ifi_ibytes;
            *tx=h.ifm_data.ifi_obytes;
            return h.ifm_flags & IFF_LOOPBACK ? 2 : 1;
        }
        return 0;
    }
    if (!index && !names) names=if_nameindex();
    if (!names) return -1;
    if (!names[index].if_index) return 0;
    struct ifmibdata m;
    int mib[]={CTL_NET,PF_LINK,NETLINK_GENERIC,IFMIB_IFDATA,names[index].if_index,IFDATA_GENERAL};
    size_t size=sizeof(m);
    if (sysctl(mib,6,&m,&size,NULL,0) || size!=sizeof(m) || strcmp(m.ifmd_name,names[index].if_name)) return -1;
    *rx=m.ifmd_data.ifi_ibytes;
    *tx=m.ifmd_data.ifi_obytes;
    return m.ifmd_flags & IFF_LOOPBACK ? 2 : 1;
}

static DIR *dirs[128];
static char child[256];
int trial_open(uint64_t depth) {
    if (depth>=128) return -1;
    int fd=openat(depth ? dirfd(dirs[depth-1]) : AT_FDCWD,depth ? child : "fixture",O_NOFOLLOW|O_DIRECTORY|O_RDONLY);
    if (fd<0) return -1;
    dirs[depth]=fdopendir(fd);
    if (!dirs[depth]) {close(fd);return -1;}
    return 0;
}
int trial_next(uint64_t depth, uint64_t *length, uint64_t *space) {
    errno=0;
    struct dirent *e=readdir(dirs[depth]);
    if (!e) return errno ? -1 : 0;
    if (!strcmp(e->d_name,".") || !strcmp(e->d_name,"..")) return 3;
    struct stat st;
    if (fstatat(dirfd(dirs[depth]),e->d_name,&st,AT_SYMLINK_NOFOLLOW)) return -1;
    if (S_ISDIR(st.st_mode)) {
        if (strlcpy(child,e->d_name,sizeof(child))>=sizeof(child)) return -1;
        return 2;
    }
    if (!S_ISREG(st.st_mode)) return 3;
    if (st.st_nlink>1 || st.st_size<0 || st.st_blocks<0) return -1;
    *length=st.st_size;
    *space=st.st_blocks*512;
    return 1;
}
int trial_close(uint64_t depth) {return closedir(dirs[depth]);}
int trial_output(uint64_t count,uint64_t a,uint64_t b) {
    printf("%llu %llu %llu\n",count,a,b);
    return fflush(stdout);
}
