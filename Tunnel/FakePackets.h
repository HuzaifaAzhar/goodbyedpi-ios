#ifndef GDPI_FAKE_PACKETS_H
#define GDPI_FAKE_PACKETS_H

#include <stddef.h>
#include <stdint.h>

// GoodbyeDPI's fake packets (--wrong-chksum and --wrong-seq). Just before byedpi sends a connection's first
// request, two decoy requests for a harmless site go out on the same connection. The server throws both away,
// one for its bad checksum and one for its old sequence number, but a filter that doesn't check reads those.

/// Starts waiting at `socket_path` for the raw sockets from the app. Until they come nothing is faked.
/// Returns 0 or an errno.
int gdpi_fake_start(const char *socket_path);

enum gdpi_fake_state {
    GDPI_FAKE_OFF = 0,
    GDPI_FAKE_WAITING = 1,
    GDPI_FAKE_READY = 2,
    GDPI_FAKE_FAILED = 3,
};

/// `sent` counts fake packets; `error` is the errno behind the failed state or the latest failed send, or 0.
void gdpi_fake_status(uint64_t *state, uint64_t *sent, uint64_t *error);

/// Called by byedpi (scripts/byedpi-fake-packets.patch) right before it sends `data` on `fd`.
void gdpi_fake_before_request(int fd, const char *data, size_t length);

#endif
