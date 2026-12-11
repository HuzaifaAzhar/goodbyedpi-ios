#ifndef GDPI_ENGINE_H
#define GDPI_ENGINE_H

/// Runs byedpi's main loop with the given argv (argv[0] included). Blocks until stopped.
/// Returns byedpi's exit status (-1 on bad arguments or a failed listen).
int gdpi_byedpi_run(int argc, char **argv);

/// Makes gdpi_byedpi_run return by shutting down its listening socket.
void gdpi_byedpi_stop(void);

/// File descriptor of the extension's utun interface, or -1.
int gdpi_tun_fd(void);

#endif
