#include "RawHandoff.h"

#include <errno.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <unistd.h>

// The descriptors travel as SCM_RIGHTS, v4 first; an error of 0 means its descriptor is included.
struct message {
    int v4_error, v6_error;
};

union control {
    struct cmsghdr header;
    char bytes[CMSG_SPACE(2 * sizeof(int))];
};

bool gdpi_handoff_send(int channel, const struct gdpi_raw_sockets *sockets)
{
    struct message message = { sockets->v4_error, sockets->v6_error };
    int fds[2], count = 0;
    if (!message.v4_error) fds[count++] = sockets->v4;
    if (!message.v6_error) fds[count++] = sockets->v6;

    union control control;
    memset(&control, 0, sizeof(control));
    struct iovec iov = { &message, sizeof(message) };
    struct msghdr msg;
    memset(&msg, 0, sizeof(msg));
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    if (count) {
        msg.msg_control = control.bytes;
        msg.msg_controllen = CMSG_SPACE(count * sizeof(int));
        struct cmsghdr *header = CMSG_FIRSTHDR(&msg);
        header->cmsg_level = SOL_SOCKET;
        header->cmsg_type = SCM_RIGHTS;
        header->cmsg_len = CMSG_LEN(count * sizeof(int));
        memcpy(CMSG_DATA(header), fds, count * sizeof(int));
    }

    ssize_t sent;
    do sent = sendmsg(channel, &msg, 0); while (sent < 0 && errno == EINTR);
    return sent == sizeof(message);
}

bool gdpi_handoff_receive(int channel, struct gdpi_raw_sockets *sockets)
{
    sockets->v4 = sockets->v6 = -1;
    sockets->v4_error = sockets->v6_error = 0;

    struct message message;
    union control control;
    struct iovec iov = { &message, sizeof(message) };
    struct msghdr msg;
    memset(&msg, 0, sizeof(msg));
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = control.bytes;
    msg.msg_controllen = sizeof(control.bytes);

    ssize_t got;
    do got = recvmsg(channel, &msg, 0); while (got < 0 && errno == EINTR);
    if (got <= 0) return false;

    int fds[2], count = 0;
    struct cmsghdr *header = CMSG_FIRSTHDR(&msg);
    if (header && header->cmsg_level == SOL_SOCKET && header->cmsg_type == SCM_RIGHTS
        && header->cmsg_len >= CMSG_LEN(sizeof(int))) {
        count = header->cmsg_len >= CMSG_LEN(2 * sizeof(int)) ? 2 : 1;
        memcpy(fds, CMSG_DATA(header), count * sizeof(int));
    }

    int expected = got == sizeof(message) ? !message.v4_error + !message.v6_error : -1;
    bool valid = count == expected;
    for (int i = 0; i < count && valid; i++) {
        int type = 0;
        socklen_t len = sizeof(type);
        valid = getsockopt(fds[i], SOL_SOCKET, SO_TYPE, &type, &len) == 0 && type == SOCK_RAW;
    }
    if (!valid) {
        for (int i = 0; i < count; i++) close(fds[i]);
        errno = EBADMSG;
        return false;
    }

    int next = 0;
    sockets->v4_error = message.v4_error;
    sockets->v6_error = message.v6_error;
    if (!message.v4_error) sockets->v4 = fds[next++];
    if (!message.v6_error) sockets->v6 = fds[next++];
    return true;
}
