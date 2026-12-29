# Multicast Scout

**Why does sACN lighting, Dante/AES67 audio, or IPTV multicast work for four minutes and then suddenly die—or flood every switch port on your VLAN?** Almost always it comes down to a silent IGMP querier expiring at the **260-second RFC 2236 timeout**, misconfigured IGMP snooping tables, or unsubscribed multicast flooding. **Multicast Scout** lets you **test IGMP querier timeouts**, **verify switch IGMP snooping**, and **check sACN multicast streams on Windows, macOS, and Linux** as a standalone desktop app and headless CLI—with zero Docker containers or Linux VMs required.

> 📖 **Documentation**: See [**USER_MANUAL.pdf**](USER_MANUAL.pdf) for the complete offline, printable user manual.

![Multicast Scout live multi-stream receiver, DSCP QoS verification, gap counter, and IGMPv3 Querier Watchdog](docs/images/multicast-scout-monitor.png)

---

## Live Watchdog & Gap Detection Preview

![5-second demo of Multicast Scout live Rx telemetry, sequence gap detection, and IGMPv3 Querier Watchdog](docs/images/multicast-scout-watchdog.gif)

---

## Download & Network Suite Launcher

The easiest way to install and keep **Multicast Scout** updated alongside the rest of the Network Suite (**Service Scout**, **Packet Scout**, **Syslog Scout**, and **TShark Interface**) is through [**Scout Launcher**](https://github.com/Tom-McGuire/Net-App-Launcher):

- 🚀 **Recommended — All-in-One Suite**: Download [**Scout Launcher Releases**](https://github.com/Tom-McGuire/Net-App-Launcher/releases)
- 📦 **Standalone App + CLI**: Download [**Multicast Scout Releases**](https://github.com/Tom-McGuire/Multicast-Scout/releases) (`Windows x64`, `Linux x64`, `macOS Universal`)

### ⚠️ Note on Windows / macOS Security Prompts
These tools are free, open-source projects and are not yet code-signed with commercial certificates:
- **Windows**: If SmartScreen appears, click **"More info"** → **"Run anyway"**.
- **macOS**: Right-click the `.app` file, select **Open**, and confirm the prompt (or run `xattr -c multicast_scout.app` in Terminal).

---

## Dependencies & Zero-Dep Streaming

| Feature | External Dependencies |
| :--- | :--- |
| **Multi-Stream Tx / Rx, IGMP Join/Leave, Passive Raw UDP (`sACN` / `AES67`), Gap Analysis, DSCP QoS, Fast-Leave Probe, Syslog Alerting** | **None** — runs purely on native OS sockets out of the box. |
| **Raw IGMP Query Monitor (`ip.proto == 2`) & L2 Promiscuous Flooding Scan** | *(Optional)* **Wireshark / `tshark` / `dumpcap`** — uses **Npcap** on Windows and **`libpcap`** (`dumpcap` capabilities) on Linux/macOS. |

---

## Key Capabilities

### 1. How to Test IGMP Querier Timeout & Watchdog Cadence
- Sniffs live IGMPv1, IGMPv2, and IGMPv3 General Queries (`224.0.0.1`), Group-Specific Queries, Membership Reports, and Leaves when `tshark` is installed.
- Tracks real-time querier health: **Active** (`≤ 125s`), **Warning** (`125s–260s`), and **Critical** (`> 260s` — switch multicast pruning imminent).
- Streams real-time **RFC 5424 syslog alerts** directly into the shared Network Suite SQLite database (`shared_logs.db` for **Syslog Scout**) and/or over UDP to external SIEM collectors.

### 2. Verify Switch IGMP Snooping & Fast-Leave Pruning
- **No-Join Mode & Unjoined Flooding Scanner**: Bind UDP ports without sending IGMP Membership Reports (or run L2 promiscuous capture via `tshark`) to prove whether switches are flooding unsubscribed traffic onto your port.
- **IGMP Fast-Leave Probe**: Measures exact post-leave switch prune latency (`≤ 50 ms` Fast-Leave Active, `51–500 ms` Delayed Prune, `> 500 ms` Query Timeout).
- **ASM (`*, G`) & IGMPv3 SSM (`S, G`)** joins with automatic IGMPv2 querier compatibility warnings.

### 3. Check sACN Multicast Streams (Windows, macOS & Linux)
- **Passive Listener (Raw UDP) Mode**: Subscribe to live production sACN (ANSI E1.31), Art-Net, AES67, or Dante flows without requiring synthetic `"IGMPTEST"` headers—measuring real-time PPS, Mbps, and source IPs with zero false gap alarms.
- **One-Click `sACN Univ 1–20` Preset**: Instantly subscribes to `239.255.0.1`–`239.255.0.20` on UDP `5568` and demultiplexes E1.31 universes into per-universe rows.

### 4. Multi-Stream Saturation, DSCP QoS & Stream-Aware Gap Analysis
- **Batch Stream Generator**: Transmit 10, 20, 50, or 100+ concurrent `"IGMPTEST"` framed UDP streams with configurable PPS, MTU payload size, TTL, and **DSCP QoS tags** (`BE`, `AF11`, `AF41`, `EF`, `CS6`).
- **Exact Gap Detection**: Logs every dropped sequence range (e.g. `#104 – #128`), exact lost count, silence duration (ms), and RFC 3550 jitter, with 1-click CSV and JSON exports.

### 5. Headless CLI Worker (`multicast_scout_cli`) & Suite Control
Every release ships with the pure-Dart `multicast_scout_cli` worker for automated switch testing and CI pipelines:
```bash
# Receive and verify IGMPTEST continuity, DSCP, and leave latency as JSON
./multicast_scout_cli --json rx --group 239.255.0.1 --port 5004 --duration 10 --measure-leave

# Transmit DSCP EF (46) test traffic
./multicast_scout_cli --json tx --group 239.255.0.1 --port 5004 --pps 100 --dscp 46 --duration 10

# Scan for unjoined / flooded multicast traffic on sACN & Art-Net ports
./multicast_scout_cli --json scan-flooding --duration 5 --ports 5568,6454,5004
```

---

## Building from Source

### Prerequisites
- [Flutter SDK](https://flutter.dev) (`3.13+`)
- Native desktop toolchain (Visual Studio C++ on Windows, Xcode on macOS, `clang`/`cmake`/`ninja-build`/`libgtk-3-dev`/`libsqlite3-dev` on Linux)

### Run & Build
```bash
git clone https://github.com/Tom-McGuire/Multicast-Scout.git
cd Multicast-Scout
flutter pub get

# Run desktop GUI
flutter run -d linux   # or windows / macos

# Build standalone GUI + CLI worker
flutter build linux --release
dart build cli -t bin/multicast_scout_cli.dart -o build/cli_bundle
```

---

## Common Testing Scenarios

1. **Multi-Stream Switch Saturation**: On **Transmitter (Tx)**, click **Batch Generator** (`20` streams starting at `239.255.0.1`, `100 pps`, `1400 bytes` ≈ `22.4 Mbps`). On a second machine running **Receiver (Rx)**, click **Batch Join** for the same 20 groups, start both, and inspect per-group loss and **Gap Analysis**.
2. **Single-Machine Loopback Check**: Select your interface, keep **Loopback** enabled on both Tx and Rx, start Rx then Tx, and confirm `0.00%` loss and steady bitrate.

---

## License

This project is licensed under the MIT License.
