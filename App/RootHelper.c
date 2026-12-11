#include "RootHelper.h"
#include "../Shared/RawHandoff.h"

#include <dlfcn.h>
#include <errno.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

#define PERSONA_ROOT 99
#define PERSONA_FLAGS_OVERRIDE 1

/// Asks for uid/gid 0, the way TrollStore's spawnRoot does. Needs com.apple.private.persona-mgmt.
/// The calls aren't in the iOS SDK headers, so they're looked up at run time.
static int run_as_root(posix_spawnattr_t *attr)
{
    int (*set_persona)(posix_spawnattr_t *, uid_t, uint32_t) = dlsym(RTLD_DEFAULT, "posix_spawnattr_set_persona_np");
    int (*set_uid)(posix_spawnattr_t *, uid_t) = dlsym(RTLD_DEFAULT, "posix_spawnattr_set_persona_uid_np");
    int (*set_gid)(posix_spawnattr_t *, gid_t) = dlsym(RTLD_DEFAULT, "posix_spawnattr_set_persona_gid_np");
    if (!set_persona || !set_uid || !set_gid) return ENOSYS;

    int error = set_persona(attr, PERSONA_ROOT, PERSONA_FLAGS_OVERRIDE);
    if (!error) error = set_uid(attr, 0);
    if (!error) error = set_gid(attr, 0);
    return error;
}

static int spawn_helper(const char *path, int channel, pid_t *pid)
{
    posix_spawnattr_t attr;
    int error = posix_spawnattr_init(&attr);
    if (error) return error;
    posix_spawn_file_actions_t actions;
    error = posix_spawn_file_actions_init(&actions);
    if (error) {
        posix_spawnattr_destroy(&attr);
        return error;
    }

    error = run_as_root(&attr);
    // The helper gets its channel as stdin and nothing else of ours.
    if (!error) error = posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (!error) error = posix_spawn_file_actions_adddup2(&actions, channel, STDIN_FILENO);
    if (!error) {
        char *argv[] = { (char *)path, NULL };
        char *envp[] = { NULL };
        error = posix_spawn(pid, path, &actions, &attr, argv, envp);
    }
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    return error;
}

static bool hand_to_tunnel(const char *socket_path, const struct gdpi_raw_sockets *sockets)
{
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    if (strlen(socket_path) >= sizeof(address.sun_path)) {
        errno = ENAMETOOLONG;
        return false;
    }
    strcpy(address.sun_path, socket_path);

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return false;
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    bool sent = connect(fd, (struct sockaddr *)&address, sizeof(address)) == 0 && gdpi_handoff_send(fd, sockets);
    int error = errno;
    close(fd);
    errno = error;
    return sent;
}

int gdpi_set_up_raw_sockets(const char *helper_path, const char *socket_path, char *message, size_t size)
{
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair) < 0) {
        snprintf(message, size, "%s", strerror(errno));
        return -1;
    }

    pid_t pid = 0;
    int error = spawn_helper(helper_path, pair[1], &pid);
    close(pair[1]);
    if (error) {
        close(pair[0]);
        snprintf(message, size, "couldn't run the helper as root (%s)", strerror(error));
        return -1;
    }

    struct timeval timeout = { 5, 0 };
    setsockopt(pair[0], SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    struct gdpi_raw_sockets sockets;
    bool received = gdpi_handoff_receive(pair[0], &sockets);
    close(pair[0]);
    // It exits right after answering. If it didn't answer, don't hang waiting for it.
    waitpid(pid, NULL, received ? 0 : WNOHANG);

    int result = -1;
    if (!received) {
        snprintf(message, size, "the helper stopped without answering");
    } else if (sockets.v4 < 0) {
        snprintf(message, size, "iOS refused a raw socket (%s)", strerror(sockets.v4_error));
    } else if (!hand_to_tunnel(socket_path, &sockets)) {
        snprintf(message, size, "couldn't reach the tunnel (%s)", strerror(errno));
    } else {
        result = 0;
    }
    if (sockets.v4 >= 0) close(sockets.v4);
    if (sockets.v6 >= 0) close(sockets.v6);
    return result;
}
