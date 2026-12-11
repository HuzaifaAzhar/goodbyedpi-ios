#define _GNU_SOURCE 1  // struct in6_pktinfo, when tested on Linux

#include "FakePackets.h"
#include "../Shared/RawHandoff.h"

#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <unistd.h>

#ifndef IPV6_PKTINFO
// Apple's headers only define it under __APPLE_USE_RFC_3542, which Xcode's modules don't see.
#define IPV6_PKTINFO 46
#endif

// From Vendor/byedpi: a ClientHello and an HTTP request, both for www.wikipedia.org.
extern char tls_data[517];
extern char http_data[43];
bool is_tls_chello(const char *buffer, size_t bsize);
bool is_http(const char *buffer, size_t bsize);
void randomize_tls(char *buffer, ssize_t n);

enum { IP_HEADER = 20, TCP_HEADER = 20, MAX_PAYLOAD = sizeof(tls_data) };

// Written by the handoff thread, read by byedpi's. The sockets are set before state becomes READY.
static atomic_int raw_v4 = -1, raw_v6 = -1;
static atomic_int state = GDPI_FAKE_OFF;
static atomic_int last_error;
static atomic_uint_fast64_t sent_count;

// MARK: - Connection

struct flow {
    int family;  // AF_INET or AF_INET6
    uint8_t source[16], destination[16];
    uint16_t source_port, destination_port;  // network order
    uint32_t seq, ack;
    uint16_t window;
    unsigned interface;
};

struct tcp_state {
    uint32_t seq, ack;
    uint16_t window;
    unsigned interface;
};

bool gdpi_tcp_state(int fd, struct tcp_state *out);

#ifdef __APPLE__
// TCP_INFO and the start of struct tcp_info from XNU's <netinet/tcp_private.h>, which the SDK leaves out.
// New fields are only ever added at the end.
#define GDPI_TCP_INFO 0x200
#define GDPI_TCPS_ESTABLISHED 4

struct tcp_info_start {
    uint8_t state, options, snd_wscale, rcv_wscale;
    uint32_t flags, rto, snd_mss, rcv_mss;
    uint32_t rttcur, srtt, rttvar, rttbest;
    uint32_t snd_ssthresh, snd_cwnd, rcv_space, snd_wnd;
    uint32_t snd_nxt, rcv_nxt;
    int32_t last_outif;
};
_Static_assert(sizeof(struct tcp_info_start) == 64, "must match the kernel's layout");

bool gdpi_tcp_state(int fd, struct tcp_state *out)
{
    struct tcp_info_start info;
    socklen_t length = sizeof(info);
    if (getsockopt(fd, IPPROTO_TCP, GDPI_TCP_INFO, &info, &length) < 0 || length < sizeof(info)) {
        return false;
    }
    // Without the interface the fake would be routed back into our own tunnel.
    if (info.state != GDPI_TCPS_ESTABLISHED || info.last_outif <= 0) return false;

    uint32_t window = info.rcv_space >> (info.rcv_wscale & 15);
    out->seq = info.snd_nxt;
    out->ack = info.rcv_nxt;
    out->window = window > 0xFFFF ? 0xFFFF : (uint16_t)window;
    out->interface = (unsigned)info.last_outif;
    return true;
}
#endif

/// Copies an address and port out; byedpi's IPv4 connections are IPv4-mapped IPv6 sockets. Returns the family or 0.
static int read_address(const struct sockaddr_storage *from, uint8_t address[16], uint16_t *port)
{
    if (from->ss_family == AF_INET) {
        const struct sockaddr_in *in = (const struct sockaddr_in *)from;
        memcpy(address, &in->sin_addr, 4);
        *port = in->sin_port;
        return AF_INET;
    }
    if (from->ss_family == AF_INET6) {
        const struct sockaddr_in6 *in6 = (const struct sockaddr_in6 *)from;
        *port = in6->sin6_port;
        if (IN6_IS_ADDR_V4MAPPED(&in6->sin6_addr)) {
            memcpy(address, (const uint8_t *)&in6->sin6_addr + 12, 4);
            return AF_INET;
        }
        if (IN6_IS_ADDR_LINKLOCAL(&in6->sin6_addr)) return 0;  // never an ISP's business
        memcpy(address, &in6->sin6_addr, 16);
        return AF_INET6;
    }
    return 0;
}

static bool read_flow(int fd, struct flow *flow)
{
    struct sockaddr_storage local, peer;
    socklen_t length = sizeof(local);
    if (getsockname(fd, (struct sockaddr *)&local, &length) < 0) return false;
    length = sizeof(peer);
    if (getpeername(fd, (struct sockaddr *)&peer, &length) < 0) return false;

    memset(flow, 0, sizeof(*flow));
    flow->family = read_address(&local, flow->source, &flow->source_port);
    if (!flow->family || read_address(&peer, flow->destination, &flow->destination_port) != flow->family) {
        return false;
    }
    struct tcp_state tcp;
    if (!gdpi_tcp_state(fd, &tcp)) return false;
    flow->seq = tcp.seq;
    flow->ack = tcp.ack;
    flow->window = tcp.window;
    flow->interface = tcp.interface;
    return true;
}

// MARK: - Packets

static void put16(uint8_t *at, uint16_t value)
{
    at[0] = (uint8_t)(value >> 8);
    at[1] = (uint8_t)value;
}

static void put32(uint8_t *at, uint32_t value)
{
    put16(at, (uint16_t)(value >> 16));
    put16(at + 2, (uint16_t)value);
}

static uint32_t add16(uint32_t sum, const uint8_t *bytes, size_t length)
{
    for (; length > 1; bytes += 2, length -= 2) sum += (uint32_t)(bytes[0] << 8 | bytes[1]);
    if (length) sum += (uint32_t)(bytes[0] << 8);
    return sum;
}

static uint16_t tcp_checksum(const struct flow *flow, const uint8_t *segment, size_t length)
{
    size_t address_length = flow->family == AF_INET ? 4 : 16;
    uint32_t sum = IPPROTO_TCP + (uint32_t)length;
    sum = add16(sum, flow->source, address_length);
    sum = add16(sum, flow->destination, address_length);
    sum = add16(sum, segment, length);
    while (sum >> 16) sum = (sum & 0xFFFF) + (sum >> 16);
    return (uint16_t)~sum;
}

enum fake { WRONG_CHECKSUM, WRONG_SEQ };

/// Writes a TCP segment carrying `payload`, spoiled the way GoodbyeDPI spoils it.
static size_t write_segment(uint8_t *out, const struct flow *flow, enum fake fake, const char *payload, size_t length)
{
    memset(out, 0, TCP_HEADER);
    memcpy(out, &flow->source_port, 2);
    memcpy(out + 2, &flow->destination_port, 2);
    // Far enough back that the server takes it for an old duplicate.
    put32(out + 4, fake == WRONG_SEQ ? flow->seq - 10000 : flow->seq);
    put32(out + 8, fake == WRONG_SEQ ? flow->ack - 66000 : flow->ack);
    out[12] = (TCP_HEADER / 4) << 4;
    out[13] = 0x18;  // PSH, ACK
    put16(out + 14, flow->window);
    memcpy(out + TCP_HEADER, payload, length);

    uint16_t checksum = tcp_checksum(flow, out, TCP_HEADER + length);
    // Not "- 1": 0x0000 and 0xFFFF both pass as the same checksum, and the server would accept the fake.
    if (fake == WRONG_CHECKSUM) checksum ^= 0x0101;
    put16(out + 16, checksum);
    return TCP_HEADER + length;
}

static void write_ip_header(uint8_t *out, const struct flow *flow, size_t total)
{
    memset(out, 0, IP_HEADER);
    out[0] = 0x45;
    uint16_t length = (uint16_t)total, offset = 0x4000;  // don't fragment
#ifdef __APPLE__
    // XNU wants these two in host order on raw sockets.
    memcpy(out + 2, &length, 2);
    memcpy(out + 6, &offset, 2);
#else
    put16(out + 2, length);
    put16(out + 6, offset);
#endif
    out[8] = 64;
    out[9] = IPPROTO_TCP;
    // The kernel fills in the identifier and the header checksum.
    memcpy(out + 12, flow->source, 4);
    memcpy(out + 16, flow->destination, 4);
}

// MARK: - Sending

/// Raw sockets have no connection to follow, so each one is pinned to the interface the real connection uses.
static bool pin_to_interface(int fd, const struct flow *flow)
{
#ifdef __APPLE__
    int on_v4 = flow->family == AF_INET;
    return setsockopt(fd, on_v4 ? IPPROTO_IP : IPPROTO_IPV6, on_v4 ? IP_BOUND_IF : IPV6_BOUND_IF,
                      &flow->interface, sizeof(flow->interface)) == 0;
#else
    (void)fd; (void)flow;
    return true;
#endif
}

static bool send_v4(int fd, const struct flow *flow, enum fake fake, const char *payload, size_t length)
{
    uint8_t packet[IP_HEADER + TCP_HEADER + MAX_PAYLOAD];
    size_t total = IP_HEADER + write_segment(packet + IP_HEADER, flow, fake, payload, length);
    write_ip_header(packet, flow, total);

    struct sockaddr_in to;
    memset(&to, 0, sizeof(to));
    to.sin_family = AF_INET;
#ifdef __APPLE__
    to.sin_len = sizeof(to);
#endif
    memcpy(&to.sin_addr, flow->destination, 4);
    return sendto(fd, packet, total, MSG_DONTWAIT, (struct sockaddr *)&to, sizeof(to)) == (ssize_t)total;
}

static bool send_v6(int fd, const struct flow *flow, enum fake fake, const char *payload, size_t length)
{
    uint8_t segment[TCP_HEADER + MAX_PAYLOAD];
    size_t total = write_segment(segment, flow, fake, payload, length);

    struct sockaddr_in6 to;
    memset(&to, 0, sizeof(to));
    to.sin6_family = AF_INET6;
#ifdef __APPLE__
    to.sin6_len = sizeof(to);
#endif
    memcpy(&to.sin6_addr, flow->destination, 16);

    // The kernel writes the IPv6 header; this tells it which of our addresses to put in it.
    struct in6_pktinfo source;
    memset(&source, 0, sizeof(source));
    memcpy(&source.ipi6_addr, flow->source, 16);
    union {
        struct cmsghdr header;
        char bytes[CMSG_SPACE(sizeof(source))];
    } control;
    memset(&control, 0, sizeof(control));

    struct iovec iov = { segment, total };
    struct msghdr msg;
    memset(&msg, 0, sizeof(msg));
    msg.msg_name = &to;
    msg.msg_namelen = sizeof(to);
    msg.msg_iov = &iov;
    msg.msg_iovlen = 1;
    msg.msg_control = control.bytes;
    msg.msg_controllen = sizeof(control.bytes);
    struct cmsghdr *header = CMSG_FIRSTHDR(&msg);
    header->cmsg_level = IPPROTO_IPV6;
    header->cmsg_type = IPV6_PKTINFO;
    header->cmsg_len = CMSG_LEN(sizeof(source));
    memcpy(CMSG_DATA(header), &source, sizeof(source));
    return sendmsg(fd, &msg, MSG_DONTWAIT) == (ssize_t)total;
}

void gdpi_fake_before_request(int fd, const char *data, size_t length)
{
    if (atomic_load(&state) != GDPI_FAKE_READY) return;

    char payload[MAX_PAYLOAD];
    size_t payload_length;
    if (is_tls_chello(data, length)) {
        payload_length = sizeof(tls_data);
        memcpy(payload, tls_data, payload_length);
        randomize_tls(payload, (ssize_t)payload_length);
    } else if (is_http(data, length)) {
        payload_length = sizeof(http_data);
        memcpy(payload, http_data, payload_length);
    } else {
        return;
    }

    int saved = errno;  // byedpi looks at errno after its own sends
    struct flow flow;
    if (read_flow(fd, &flow)) {
        bool v4 = flow.family == AF_INET;
        int raw = atomic_load(v4 ? &raw_v4 : &raw_v6);
        if (raw >= 0) {
            bool pinned = pin_to_interface(raw, &flow);
            if (!pinned) atomic_store(&last_error, errno);
            for (int fake = WRONG_CHECKSUM; pinned && fake <= WRONG_SEQ; fake++) {
                bool ok = (v4 ? send_v4 : send_v6)(raw, &flow, (enum fake)fake, payload, payload_length);
                atomic_store(&last_error, ok ? 0 : errno);
                if (ok) atomic_fetch_add(&sent_count, 1);
            }
        }
    }
    errno = saved;
}

// MARK: - Setup

static void prepare(int fd)
{
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
}

static void *wait_for_sockets(void *context)
{
    int listener = (int)(intptr_t)context;
    for (;;) {
        int channel = accept(listener, NULL, NULL);
        if (channel < 0) {
            if (errno == EINTR || errno == ECONNABORTED) continue;
            atomic_store(&last_error, errno);
            atomic_store(&state, GDPI_FAKE_FAILED);
            break;
        }
        struct timeval timeout = { 5, 0 };
        setsockopt(channel, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        struct gdpi_raw_sockets sockets;
        bool received = gdpi_handoff_receive(channel, &sockets);
        close(channel);
        if (!received) continue;

        int on = 1;
        if (sockets.v4 >= 0 && setsockopt(sockets.v4, IPPROTO_IP, IP_HDRINCL, &on, sizeof(on)) == 0) {
            prepare(sockets.v4);
            if (sockets.v6 >= 0) prepare(sockets.v6);
            atomic_store(&raw_v4, sockets.v4);
            atomic_store(&raw_v6, sockets.v6);
            atomic_store(&state, GDPI_FAKE_READY);
            break;
        }
        if (sockets.v4 >= 0) close(sockets.v4);
        if (sockets.v6 >= 0) close(sockets.v6);
    }
    close(listener);
    return NULL;
}

static int start(const char *socket_path)
{
    struct sockaddr_un address;
    memset(&address, 0, sizeof(address));
    address.sun_family = AF_UNIX;
    if (strlen(socket_path) >= sizeof(address.sun_path)) return ENAMETOOLONG;
    strcpy(address.sun_path, socket_path);

    int listener = socket(AF_UNIX, SOCK_STREAM, 0);
    if (listener < 0) return errno;
    unlink(socket_path);
    int error = 0;
    if (bind(listener, (struct sockaddr *)&address, sizeof(address)) < 0 || listen(listener, 1) < 0) {
        error = errno;
    } else {
        atomic_store(&state, GDPI_FAKE_WAITING);
        pthread_t thread;
        error = pthread_create(&thread, NULL, wait_for_sockets, (void *)(intptr_t)listener);
        if (!error) pthread_detach(thread);
    }
    if (error) close(listener);
    return error;
}

int gdpi_fake_start(const char *socket_path)
{
    int error = start(socket_path);
    if (error) {
        atomic_store(&last_error, error);
        atomic_store(&state, GDPI_FAKE_FAILED);
    }
    return error;
}

void gdpi_fake_status(uint64_t *out_state, uint64_t *out_sent, uint64_t *out_error)
{
    *out_state = (uint64_t)atomic_load(&state);
    *out_sent = atomic_load(&sent_count);
    *out_error = (uint64_t)atomic_load(&last_error);
}
