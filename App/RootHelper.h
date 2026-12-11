#ifndef GDPI_ROOT_HELPER_H
#define GDPI_ROOT_HELPER_H

#include <stddef.h>

/// Runs the helper at `helper_path` as root, and passes the raw sockets it opens to the tunnel listening at
/// `socket_path`. Blocks for a moment. Returns 0, or -1 with a message for the user in `message`.
int gdpi_set_up_raw_sockets(const char *helper_path, const char *socket_path, char *message, size_t size);

#endif
