# HP 256R G9 Mute LED Fix (Realtek ALC236)

DKMS patch enabling the speaker mute LED (`F6` / `KEY_MUTE`, evdev code `113`) on the **HP 256R 15.6 inch G9 Notebook PC** under Linux.

![HP 256R G9 F6 mute LED demonstration](assets/mute_led_animation.gif)

*Illustrative demonstration of the `F6` mute LED state synchronized with the desktop audio OSD.*

## Tested Environment & Versions

- **Distribution:** Debian 13 (Trixie)
- **Kernel:** `6.12.122+deb13-amd64` (`linux-source-6.12` `6.12.122-1`)
- **DKMS:** `3.2.2-1~deb13u1`
- **SOF Driver / Machine Driver:** `sof-audio-pci-intel-tgl` / `skl_hda_dsp_generic`
- **SOF Firmware:** `intel/sof/sof-rpl.ri` `2:2:0-57864` (ABI `3:22:1`, Kernel ABI `3:23:1`)
- **SOF Topology:** `intel/sof-tplg/sof-hda-generic-2ch.tplg`
- **Secure Boot:** Enabled (module signed via `/var/lib/dkms/mok.key` and enrolled via `/var/lib/dkms/mok.pub`)

## Hardware Identification

- **DMI Product Name:** `HP 256R 15.6 inch G9 Notebook PC`
- **DMI Board Name:** `8CCE`
- **Product SKU:** `AN1A2LA`
- **Audio PCI Device:** Intel Raptor Lake-P/U/H cAVS (`8086:51ca`, rev `01`, PCI SSID `103c:8cce`)
- **HDA Codec:** Realtek ALC236 (`0x10ec0236`, Codec SSID `0x103c8d67`, rev `0x100002`)

## Root Cause & Fix

- Neither `103c:8cce` nor `103c:8d67` is present in `alc269_fixup_tbl[]` in `sound/pci/hda/patch_realtek.c`.
- Hardware probing with `hda-verb` confirmed:
  - Codec GPIOs (`Node 0x01`, bits `0x1`, `0x2`, `0x4`) do not drive the LED.
  - Unconnected pin `Node 0x1a` (`Pin Default 0x411111f0`) controls the mute LED via `VREF` (`0x24` / `VREF_80` = on; `0x00`, `0x20` / `VREF_HIZ`, `0x22` / `VREF_GRD` = off).
  - Existing `hda_model` presets `hp-mute-led-mic1/2/3` target `0x18`, `0x19`, and `0x1b` respectively, missing `0x1a`.
  - `hp-line1-mic1` (`ALC269_FIXUP_HP_LINE1_MIC1_LED`) drives `0x1a`, but also registers a non-existent mic-mute LED (`hda::micmute`) on `0x18`.
- The patch adds `alc269_fixup_hp_mute_led_line1()` (`ALC269_FIXUP_HP_MUTE_LED_LINE1`), calling `alc269_fixup_hp_mute_led_micx(codec, fix, action, 0x1a)` only (exposing `/sys/class/leds/hda::mute` without `hda::micmute`), and matches the codec via:

```c
HDA_CODEC_QUIRK(0x103c, 0x8d67, "HP 256R 15.6 inch G9 Notebook PC", ALC269_FIXUP_HP_MUTE_LED_LINE1)
```

## Installation (Debian 13 / Kernel 6.12)

1. Install build tools and kernel sources/headers:

```bash
sudo apt update
sudo apt install -y build-essential dkms mokutil linux-headers-$(uname -r) linux-source
```

2. Extract `sound/pci/hda/` and prepare `/usr/src/snd-hda-codec-realtek-6.12/`:

```bash
mkdir -p ~/src-hda
tar -xf /usr/src/linux-source-6.12.tar.xz -C ~/src-hda --strip-components=1 --wildcards '*/sound/pci/hda/*'
sudo mkdir -p /usr/src/snd-hda-codec-realtek-6.12
sudo cp ~/src-hda/sound/pci/hda/*.h \
  ~/src-hda/sound/pci/hda/patch_realtek.c \
  ~/src-hda/sound/pci/hda/hp_x360_helper.c \
  ~/src-hda/sound/pci/hda/ideapad_s740_helper.c \
  ~/src-hda/sound/pci/hda/thinkpad_helper.c \
  /usr/src/snd-hda-codec-realtek-6.12/
```

3. Apply the patch and copy DKMS files:

```bash
sudo patch -d /usr/src/snd-hda-codec-realtek-6.12 -p1 < patches/0001-alc236-hp-256r-g9-mute-led.patch
sudo cp dkms/Makefile dkms/dkms.conf /usr/src/snd-hda-codec-realtek-6.12/
```

4. Build and install via DKMS:

```bash
sudo dkms add -m snd-hda-codec-realtek -v 6.12
sudo dkms build -m snd-hda-codec-realtek -v 6.12
sudo dkms install -m snd-hda-codec-realtek -v 6.12
sudo update-initramfs -u
```

5. If Secure Boot is enabled and the DKMS MOK key is not yet enrolled:

```bash
sudo mokutil --import /var/lib/dkms/mok.pub
```

Reboot and enroll the key in MokManager.

## Verification

```bash
modinfo -n snd_hda_codec_realtek
ls -la /sys/class/leds/
```

Expected: module loaded from `/lib/modules/.../updates/dkms/snd_hda_codec_realtek.ko.xz` and `hda::mute` present in `/sys/class/leds/` (without `hda::micmute`).

### Automated Acceptance Test
Run inside your active desktop session (without `sudo`):
```bash
./tests/test_mute_led.sh
```
Exit codes: `0` (all scenarios passed), `1` (failure/regression), `77` (skipped — unsupported hardware or missing user PipeWire session).

## Troubleshooting: LED stops working after a BIOS/UEFI firmware update
Confirmed on firmware update **`F.19 Rev.A` -> `F.20 Rev.A`** (running kernel `6.12.124+deb13-amd64`):
- The firmware update did **not** change the codec Subsystem ID (`0x103c8d67`) or `Node 0x1a` behavior — the patch itself remains valid and DKMS rebuilds across kernel updates automatically.
- However, the UEFI update cleared the enrolled MOK key from NVRAM. With Secure Boot enabled, the kernel rejected the DKMS-signed `snd-hda-codec-realtek.ko.xz` and fell back to `Realtek Generic` (causing `hda::mute` to disappear).
- To restore it without rebuilding DKMS, re-enroll the existing MOK key and reboot:
```bash
  sudo mokutil --import /var/lib/dkms/mok.pub
  sudo reboot
```
Complete **Enroll MOK -> Continue -> Yes** in MokManager.

## Upstream Status
- **Patch submission (`linux-sound`):** https://lore.kernel.org/linux-sound/20261230135620.81040-1-victor.gustavo.c@proton.me/T/#u
- **Status:** Submitted (pending maintainer review). Once merged into mainline/stable kernels, this DKMS workaround will no longer be required on updated kernels.
