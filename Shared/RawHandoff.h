#ifndef GDPI_RAW_HANDOFF_H
#define GDPI_RAW_HANDOFF_H

#include <stdbool.h>

// Fake packets need raw sockets, and only root may open one. The kernel checks that when the socket is
// created, not when it's used, so a short-lived root helper opens them and passes the descriptors on:
//
//   root helper --(stdin socket)--> app --(socket in the app group)--> tunnel extension

/// Two raw sockets; -1 where one couldn't be opened, with the errno that explains it.
struct gdpi_raw_sockets {
    int v4, v6;
    int v4_error, v6_error;
};

/// Sends the sockets over a connected Unix socket. The caller still owns its descriptors.
bool gdpi_handoff_send(int channel, const struct gdpi_raw_sockets *sockets);

/// Receives what gdpi_handoff_send sent. On failure returns false and leaves both sockets at -1.
bool gdpi_handoff_receive(int channel, struct gdpi_raw_sockets *sockets);

#endif
