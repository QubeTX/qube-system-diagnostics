// Convert the SDK's socket union to a small value owned by the Rust caller.
#include <arpa/inet.h>
#include <libproc.h>
#include <stdint.h>
#include <string.h>

struct sd_endpoint {
    uint8_t local[16], remote[16];
    uint16_t local_port, remote_port;
    uint8_t address_bytes, tcp, state;
};

int sd_mac_socket(int pid, int fd, struct sd_endpoint *out) {
    struct socket_fdinfo info;
    if (proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info)) != sizeof(info)) {
        return 0; // Sockets can disappear between descriptor enumeration and inspection.
    }
    const struct socket_info *socket = &info.psi;
    const struct in_sockinfo *inet;
    if (socket->soi_kind == SOCKINFO_TCP && socket->soi_protocol == IPPROTO_TCP) {
        inet = &socket->soi_proto.pri_tcp.tcpsi_ini;
        out->tcp = 1;
        out->state = socket->soi_proto.pri_tcp.tcpsi_state;
    } else if (socket->soi_kind == SOCKINFO_IN && socket->soi_protocol == IPPROTO_UDP) {
        inet = &socket->soi_proto.pri_in;
        out->tcp = 0;
        out->state = 0;
    } else {
        return 0;
    }
    if (socket->soi_family == AF_INET) {
        out->address_bytes = 4;
        memcpy(out->local, &inet->insi_laddr.ina_46.i46a_addr4, 4);
        memcpy(out->remote, &inet->insi_faddr.ina_46.i46a_addr4, 4);
    } else if (socket->soi_family == AF_INET6) {
        out->address_bytes = 16;
        memcpy(out->local, &inet->insi_laddr.ina_6, 16);
        memcpy(out->remote, &inet->insi_faddr.ina_6, 16);
    } else {
        return 0;
    }
    out->local_port = ntohs((uint16_t)inet->insi_lport);
    out->remote_port = ntohs((uint16_t)inet->insi_fport);
    return 1;
}
