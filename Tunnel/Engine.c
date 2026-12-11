#include "Engine.h"

#include <getopt.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

// From Vendor/byedpi (main.c is compiled with -Dmain=byedpi_main).
int byedpi_main(int argc, char **argv);
extern int server_fd;

int gdpi_byedpi_run(int argc, char **argv)
{
    // byedpi parses with getopt_long; reset its globals in case this isn't the first run.
    optind = 1;
    optreset = 1;
    server_fd = -1;
    return byedpi_main(argc, argv);
}

void gdpi_byedpi_stop(void)
{
    if (server_fd > 0) {
        shutdown(server_fd, SHUT_RDWR);
    }
}

// SYSPROTO_CONTROL / UTUN_OPT_IFNAME from <net/if_utun.h>, which the iOS SDK doesn't ship.
#define GDPI_SYSPROTO_CONTROL 2
#define GDPI_UTUN_OPT_IFNAME 2

int gdpi_tun_fd(void)
{
    char name[32];
    for (int fd = 0; fd < 1024; fd++) {
        socklen_t len = sizeof(name);
        memset(name, 0, sizeof(name));
        if (getsockopt(fd, GDPI_SYSPROTO_CONTROL, GDPI_UTUN_OPT_IFNAME, name, &len) == 0
            && strncmp(name, "utun", 4) == 0) {
            return fd;
        }
    }
    return -1;
}
