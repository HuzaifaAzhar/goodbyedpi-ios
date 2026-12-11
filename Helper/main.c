// Runs as root, spawned by the app: opens two raw sockets, sends them up its stdin, and exits.
// Built and signed by the workflow into GoodbyeDPI.app/raw-helper.
#include "../Shared/RawHandoff.h"

#include <errno.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

static int open_raw(int family, int protocol, int *error)
{
    int fd = socket(family, SOCK_RAW, protocol);
    *error = fd < 0 ? errno : 0;
    return fd;
}

int main(void)
{
    struct gdpi_raw_sockets sockets;
    sockets.v4 = open_raw(AF_INET, IPPROTO_RAW, &sockets.v4_error);
    // IPv6 has no "include the header" mode: the kernel writes the IPv6 header, we write the TCP one.
    sockets.v6 = open_raw(AF_INET6, IPPROTO_TCP, &sockets.v6_error);
    return gdpi_handoff_send(STDIN_FILENO, &sockets) ? 0 : 1;
}
