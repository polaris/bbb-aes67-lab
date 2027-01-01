# AES67 on the BeagleBone Black

An AES67 audio-over-IP stack in C++17, and the Yocto image it runs on. The board receives AES67 streams, plays them through a USB audio adapter at a fixed delay to PTP time, and sends its own stream. The other end is a Dante AVIO USB adapter in AES67 mode, which is also the PTP grandmaster.

```mermaid
flowchart LR
    PC[PC] -- USB audio --> AVIO[Dante AVIO USB<br/>PTP grandmaster]
    AVIO <-- "PTP, SAP, RTP" --> SW[Switch]
    SW <-- "PTP, SAP, RTP" --> BBB[BeagleBone Black]
    BBB -- USB audio --> DAC[USB audio adapter]
```

This is a lab project. The BeagleBone is the Linux reference; the core of the stack is kept free of operating system code so that it can move to Zephyr on an STM32 later.

## What works

- **Receive:** find a stream through SAP/SDP, count losses, measure jitter and the age of each packet against PTP time, write a WAV file.
- **Play:** output a stream through ALSA with a fixed latency (10 ms by default). A resampler follows the drift between the PTP clock and the clock of the audio adapter.
- **Send:** generate a sine stream timed by PTP and announce it through SAP. It shows up in Dante Controller, and the AVIO plays it.
- **Image:** Yocto 6.0 with a PREEMPT_RT kernel, `ptp4l` with hardware timestamps, and A/B updates with SWUpdate that fall back to the old system if the new one does not boot.

Measured on the board:

| Measurement | Result |
| --- | --- |
| Playback for 11 h 55 min, 10 ms latency | 42,916,007 packets, no late packets, underruns or resyncs |
| Sending for 5.9 h (standard kernel) | 21,392,533 packets, no send errors |
| Latest packet handed to the network driver, with `scp` running (RT kernel) | 0.62 ms after its due time |
| PTP offset to the grandmaster, no stream subscribed | 38 ns rms |
| PTP offset while subscribed to a stream | about 2 µs rms (median) |

## Limits

The stack covers the part of AES67 that Dante uses in AES67 mode, not the whole standard:

- Playback at 48 kHz, L16 or L24, with packet times of 1 ms or 4 ms. The sender and rtp-rx also handle 96 kHz and packet times down to 250 µs. Only L24 at 48 kHz and 1 ms is tested with the AVIO, the rest with the stack's own sender.
- Multicast only, no unicast and no SIP. Discovery through SAP only. No RTCP.
- Playback is 2 channels at 16 bit, because of the adapter used here.
- Tested only against a Dante AVIO USB and its own sender.
- The image contains the programs and starts `rtp-play` at boot as a service, with its settings in `/etc/default/rtp-play` and your own values in `/data/rtp-play.conf`. The other programs, including `rtp-tx`, are started by hand.

The image is meant for development. If you follow the guide, root has no password and updates are not signed. Do not use it on an untrusted network.

## Try the stack on a PC

The stack lives in its own repository, [polenta-aes67](https://github.com/polaris/polenta-aes67), included here as a Git submodule under `aes67/`. Clone with `git clone --recurse-submodules`, or run `git submodule update --init` in an existing clone.

You need Linux, a C++17 compiler, CMake 3.22 or newer, Ninja and the ALSA headers (`libasound2-dev` on Debian and Ubuntu).

```bash
cd aes67
cmake --preset native
cmake --build --preset native
ctest --preset native
```

The tests run without a board. They use packets captured from the AVIO.

## Build for the board

Hardware used here: a BeagleBone Black, a Dante AVIO USB, a Cisco SG250-08 switch that prioritizes by DSCP, and a Behringer UCA202 for playback. Power the board through the barrel jack: on a USB port the supply dropped under load, and the audio adapter disconnected.

1. **Image.** [docs/anleitung.md](docs/anleitung.md) describes every step, from setting up Yocto to booting the board (in German). The layers here need `meta-oe` and `meta-swupdate`, both on the `wrynose` branch. `bitbake bbb-image` builds the SD card image, `bitbake update-image` builds the update file for SWUpdate.

2. **SDK.** `bitbake bbb-image -c populate_sdk` builds an installer in `tmp/deploy/sdk/`. Run it, then load the environment it installs.

3. **Stack.** `bbb-image` already contains the programs in `/usr/bin`, built from a fixed commit. To try a newer version, build it with the SDK and copy it to `/data`, which survives updates:

   ```bash
   . ~/sdk/bbb-6.0.4/environment-setup-cortexa8hf-neon-poky-linux-gnueabi
   cd aes67
   cmake --preset bbb
   cmake --build --preset bbb
   scp build/bbb/apps/{sap-list,rtp-rx,rtp-tx,rtp-play} root@<board-ip>:/data/
   ```

Then, on the board. Without a path the programs come from the image, with `/data/` your own copies run:

```bash
sap-list                                # list announced streams (Ctrl-C ends)
rtp-rx -d 10 -o /tmp/rtp-rx.wav         # record 10 s and print statistics
/etc/init.d/rtp-play status             # rtp-play runs as a service: state and last status line
/data/rtp-tx -r 60                      # your own build: send 440 Hz left, 880 Hz right
```

`rtp-play` already runs as a service and holds the audio adapter. To play with your own build, put `RTP_PLAY_BIN=/data/rtp-play` into `/data/rtp-play.conf` and run `/etc/init.d/rtp-play restart`.

`-h` lists the options of each program.

## Repository

| Path | Content |
| --- | --- |
| [aes67/](https://github.com/polaris/polenta-aes67) | Submodule [polenta-aes67](https://github.com/polaris/polenta-aes67): the stack, with its conformance list in `docs/` |
| `aes67/core/` | Portable core: SAP, SDP, RTP, L16/L24, time calculation, playout buffer, resampler. No operating system headers, no memory allocation in the packet path. |
| `aes67/platform/linux/` | Sockets, clocks and ALSA |
| `aes67/apps/` | The programs: `sap-list`, `rtp-rx`, `rtp-tx`, `rtp-play`, `clock-info` |
| `aes67/tests/` | Tests for the core, with captured packets |
| [meta-bbb/](meta-bbb/) | Yocto layer: image, kernel configuration, PTP services, network queues, IRQ priorities |
| [meta-bbb-swupdate/](meta-bbb-swupdate/) | Yocto layer: A/B partitions, U-Boot script, SWUpdate |
| [conf/local.inc](conf/local.inc) | Build settings, included from `local.conf` |

## Documentation

The documentation is in German.

- [docs/anleitung.md](docs/anleitung.md): step-by-step guide for the image, PTP and SWUpdate
- [docs/aes67.md](docs/aes67.md): lab notes on the stack, with all measurements
- [docs/handbuch/](docs/handbuch/): handbook that explains the design as a whole. Build the PDF with [Typst](https://typst.app): `typst compile docs/handbuch/handbuch.typ`
- [PLAN-aes67.md](PLAN-aes67.md) and [PLAN-swupdate.md](PLAN-swupdate.md): the plans, including what is still open

## Next steps

1. A service for `rtp-tx`, with its own configuration like `rtp-play`, which already starts at boot.
2. Fill the mandatory gap against the AES67 standard: unicast with SIP.
3. Port the core to Zephyr on an STM32 with Ethernet and PTP timestamps.

## License

[MIT](LICENSE)
