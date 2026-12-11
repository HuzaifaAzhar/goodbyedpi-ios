# GoodbyeDPI for iPhone (personal build)

An unofficial, personal take on [GoodbyeDPI](https://github.com/ValdikSS/GoodbyeDPI) for iOS 17+, installed with TrollStore.
Not affiliated with the GoodbyeDPI project.

## How it works

```
apps -> utun (packet tunnel) -> hev-socks5-tunnel -> byedpi (local SOCKS5, 127.0.0.1:19080) -> network
```

- **byedpi** ([hufrea/byedpi](https://github.com/hufrea/byedpi), MIT) splits the first packet of each connection
  (`--split 2` by default), the same trick GoodbyeDPI's `-9` relies on. It runs in userspace sockets, so it needs no
  root or jailbreak; the packet tunnel's own sockets bypass the tunnel.
- **hev-socks5-tunnel** ([heiher/hev-socks5-tunnel](https://github.com/heiher/hev-socks5-tunnel), MIT) turns the
  tunnel's packets into SOCKS5 connections to byedpi.
- **DNS** goes over HTTPS (Cloudflare by default) through the same tunnel, which gets past DNS-based blocks.
- **Fake packets** (off by default) are GoodbyeDPI's `--wrong-chksum` and `--wrong-seq`. byedpi can't do them on Apple
  platforms, so `Tunnel/FakePackets.c` does: right before byedpi sends a connection's first request, two decoys for
  wikipedia.org go out with the same addresses and ports. The server drops both, one for its checksum and one for its
  old sequence number; a filter that doesn't check reads the wrong site name.
  - That takes raw sockets, which only root may open. The app runs a small root helper (`Helper/main.c`) that opens two
    and exits; they're passed to the tunnel, which stays sandboxed. The app itself is not sandboxed because of this.
  - The sequence number comes from XNU's private `TCP_INFO`.
  - Turning the VPN on from Settings starts it without fakes until the app is opened.
- `Block QUIC` is the equivalent of `-q`.

## Build

No Mac needed: push to `main` and GitHub Actions (`.github/workflows/build-ios.yml`) fetches and builds both engines
(`scripts/fetch-vendor.sh`), generates the project with XcodeGen, archives unsigned, ad hoc signs with the
Network Extension entitlements (`scripts/make-entitlements.sh`), and publishes:

- release `latest` with `GoodbyeDPI.ipa`
- a TrollApps / AltStore source at `https://huzaifaazhar.github.io/goodbyedpi-ios/apps.json`

## Install

Open `https://huzaifaazhar.github.io/goodbyedpi-ios/` on the iPhone and tap *Install with TrollStore*, or add the source
to TrollApps. On first connect iOS asks to allow the VPN configuration.
