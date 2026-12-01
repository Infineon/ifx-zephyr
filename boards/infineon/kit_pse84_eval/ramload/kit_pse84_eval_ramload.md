<!--
SPDX-FileCopyrightText: Copyright (c) 2026 Infineon Technologies AG,
or an affiliate of Infineon Technologies AG. All rights reserved.

SPDX-License-Identifier: Apache-2.0
-->

# kit_pse84_eval — MCUboot mixed RAM-load (CM33) + XIP (CM55)

How to build a three-image MCUboot configuration where the two CM33 images are
copied into SRAM and executed from there (RAM-load), while the CM55 image
executes in place (XIP) from external QSPI flash:

- image 0 — TF-M Secure Processing Environment (SPE), RAM-loaded
- image 1 — CM33 Non-Secure application (NSPE), RAM-loaded
- image 2 — CM55 application, XIP from external flash

MCUboot validates all three images, copies images 0/1 into their SRAM windows,
and chainloads the SPE. TF-M hands off to the NSPE, and the NSPE releases the
CM55 over the SRF/IPC handshake; the CM55 then runs XIP from its flash slot.

> **Requires ifx-mcuboot per-image RAM load** (`CONFIG_BOOT_RAM_LOAD_IMAGES`,
> `CONFIG_BOOT_RAM_LOAD_IMAGE_MASK`): images in the mask are copied to RAM,
> the other images execute in place.

> Examples use the **EPC4** part (`pse846gps4dbzc4a`). For EPC2
> (`pse846gps2dbzc4a`) swap the board qualifier and use the `kit_pse84_eval`
> (non-`_epc4`) generated design headers.

## What this flow does

```
Extended Boot (ROM) → MCUboot (RRAM, 0x22011000)
    [BOOT_RAM_LOAD_IMAGES, BOOT_RAM_LOAD_IMAGE_MASK=0x3,
     UPDATEABLE_IMAGE_NUMBER=3, MULTIPLE_EXECUTABLE_RAM_REGIONS]
    → image 0 (SPE)  from flash 0x70100000 → SRAM m33s_code 0x34002000, validate
    → image 1 (NSPE) from flash 0x60340000 → SRAM m33_code  0x24058000, validate
    → image 2 (CM55) validated in place      (XIP, m55_xip 0x60580000)
    → jump to SPE (0x34002000)
        → TF-M configures TrustZone / SAU / MPC
        → launches NSPE at 0x24058000 (non-secure)
            → NSPE releases CM55 (SRF) → CM55 runs XIP from 0x60580400
            → *** Booting Zephyr OS ... *** / Hello World!
```

Images 0 and 1 use **separate** executable-RAM windows (secure `m33s_code` and
non-secure `m33_code`), so the bootloader is built with
`CONFIG_MULTIPLE_EXECUTABLE_RAM_REGIONS` and provides
`boot_get_image_exec_ram_info()` (in
`soc/infineon/edge/pse84/pse84_mcuboot_ramload.c`), which maps image 0 → the
`m33s_code` node and image 1 → the `m33_code` node. Image 2 is not in the
RAM-load mask, so MCUboot validates it from its flash slot and leaves it in place.

## Key addresses

| Image | Store (flash, program alias) | Execution |
| --- | --- | --- |
| 0 — TF-M SPE | `m33s_xip` (slot0), SAHB-S `0x70100000` | RAM `m33s_code`, SBUS-S `0x34002000` |
| 1 — NSPE | `m33_xip` (slot2), SAHB-NS `0x60340000` | RAM `m33_code`, SBUS-NS `0x24058000` |
| 2 — CM55 | `m55_xip` (slot4), SAHB `0x60580000` | XIP in place; vectors at `0x60580400` |

## Prerequisites

Run from your Zephyr tree inside the west workspace, with the Python environment
that provides `imgtool` active:

```shell
cd <workspace>/ifx-zephyr
source <workspace>/.venv/bin/activate
export ZEPHYR_BASE=$PWD
```

The commands below use `../bootloader/mcuboot` for the MCUboot repository
(sibling of `ifx-zephyr/` in the workspace).

### CM55 release handshake (SRF)

The CM33-NS **and** CM55 images must both be built with
`-DCONFIG_PSOC_EDGE_M55_SRF_SUPPORT=y`. On the CM33-NS it compiles in
`Cy_SysEnableCM55()` (which releases the CM55) and the SRF relay, and drives
TF-M's `IFX_CM55_NS_PRESENT`/`IFX_MTB_MAILBOX`; on the CM55 it compiles in the
SRF client. Omit it on either image and the CM55 never starts.

### TF-M execution regions → SRAM

By default TF-M executes both CM33 images from NVM (`m33s_nvm`, `m33_nvm`).
When the CM33-NS image is built with `CONFIG_MCUBOOT_BOOTLOADER_MODE_RAM_LOAD=y`
(set by `kit_pse84_eval_ramload_ns.conf`), the SoC CMake passes
`-DIFX_RAM_LOAD=ON` to TF-M and the Zephyr TF-M board CMake defines
`IFX_RAM_LOAD` for the region definitions. The EPC4 hal header
`zephyr-ifx-cycfg/pse84/kit_pse84_eval_epc4/ifx_tfm_image_config.h` then
selects `m33s_code` (SBUS-S `0x34002000`) for the SPE and `m33_code`
(SBUS-NS `0x24058000`) for the NSPE. Only EPC4 defines the `m33s_code` region.

## Configuration fragments

The RAM-load fragments live in `boards/infineon/kit_pse84_eval/ramload/`; the
three-image MCUboot base and the CM55 fragment live in
`boards/infineon/kit_pse84_eval/`:

| Fragment | Applied to | Purpose |
| --- | --- | --- |
| `kit_pse84_eval_mcuboot.conf` | bootloader | three images, swap-using-move, no signature check |
| `kit_pse84_eval_mcuboot.overlay` | bootloader | RRAM boot device, `slot2..slot5` partition labels |
| `ramload/kit_pse84_eval_mcuboot_ramload_tfm.conf` | bootloader | RAM-load of images 0 and 1, multiple exec-RAM regions, code relocation off |
| `ramload/kit_pse84_eval_mcuboot_ramload_tfm.overlay` | bootloader | default exec-RAM window (`mcuboot,image-ram = &m33s_code`) |
| `ramload/kit_pse84_eval_ramload_ns.conf` | NSPE app | `XIP=n`, RAM-load signing, `CODE_DATA_RELOCATION=n` |
| `ramload/kit_pse84_eval_ramload_ns.overlay` | NSPE app | `zephyr,sram` → `m33_code` at `0x24058000` |
| `kit_pse84_eval_slot.conf` | CM55 app | MCUboot chain-load image (reserves the 0x400 header) |

## Step 1 — Build the bootloader (3 images)

```shell
BD=$ZEPHYR_BASE/boards/infineon/kit_pse84_eval
west build -p always -b kit_pse84_eval/pse846gps4dbzc4a/m33 \
    ../bootloader/mcuboot/boot/zephyr -d build_mcuboot_ramload_tfm \
    -- "-DEXTRA_CONF_FILE=$BD/kit_pse84_eval_mcuboot.conf;$BD/ramload/kit_pse84_eval_mcuboot_ramload_tfm.conf" \
       "-DEXTRA_DTC_OVERLAY_FILE=$BD/kit_pse84_eval_mcuboot.overlay;$BD/ramload/kit_pse84_eval_mcuboot_ramload_tfm.overlay"
```

Sanity check: the build report shows `M33SCODE: 0 B` and `M33CODE: 0 B` (the
bootloader places nothing in the RAM-load windows).

## Step 2 — Build the CM33 images (SPE + NSPE)

Building the `m33/ns` target builds TF-M as the SPE and the Zephyr NS app
together. Replace `samples/hello_world` with your NS application.

```shell
west build -p always -b kit_pse84_eval/pse846gps4dbzc4a/m33/ns \
    samples/hello_world -d build_tfm_ns_ramload \
    -- -DEXTRA_CONF_FILE="$ZEPHYR_BASE/boards/infineon/kit_pse84_eval/ramload/kit_pse84_eval_ramload_ns.conf" \
       -DEXTRA_DTC_OVERLAY_FILE="$ZEPHYR_BASE/boards/infineon/kit_pse84_eval/ramload/kit_pse84_eval_ramload_ns.overlay" \
       -DCONFIG_PSOC_EDGE_M55_SRF_SUPPORT=y
```

Verify the SPE relinked into SRAM (entry and first LOAD segment in `0x34002xxx`):

```shell
arm-zephyr-eabi-readelf -l build_tfm_ns_ramload/tfm/api_ns/bin/tfm_s.elf | grep LOAD
```

## Step 3 — Build the CM55 image (XIP)

The CM55 consumes the CM33-NS build's TF-M PSA headers, so build it **after**
Step 2 and point `PSE84_CM33_BUILD_DIR` at that build. Replace
`samples/basic/blinky` with your CM55 application.

```shell
west build -p always -b kit_pse84_eval/pse846gps4dbzc4a/m55 \
    samples/basic/blinky -d build_cm55_blinky \
    -- -DEXTRA_CONF_FILE="$ZEPHYR_BASE/boards/infineon/kit_pse84_eval/kit_pse84_eval_slot.conf" \
       -DCONFIG_PSOC_EDGE_M55_SRF_SUPPORT=y \
       -DPSE84_CM33_BUILD_DIR=build_tfm_ns_ramload
```

`kit_pse84_eval_slot.conf` sets `CONFIG_BOOTLOADER_MCUBOOT=y`, reserving the
0x400 image header so the CM55 vectors land at `0x60580400` — where the CM33-NS
releases the core. Confirm (`hdr_size: 0x400`, payload at offset `0x400`):

```shell
python ../bootloader/mcuboot/scripts/imgtool.py dumpinfo \
    build_cm55_blinky/zephyr/zephyr.signed.hex
```

## Step 4 — Flash

Images 0/1 are signed for RAM load and merged into `tfm_merged.hex`; the CM55
image is signed into `zephyr.signed.hex`. `west flash` programs each at the
right slot — no manual `imgtool` step is needed. Set the `SW6` (`BOOT SW`) DIP
switch to **OFF** so extended boot jumps to MCUboot in RRAM.

```shell
west flash -d build_mcuboot_ramload_tfm   # bootloader → RRAM
west flash -d build_tfm_ns_ramload        # SPE + NSPE → ext flash
west flash -d build_cm55_blinky           # CM55 → m55_xip
```

## Expected boot log

```
I: Starting bootloader
...
I: Image 0 loaded to RAM at 0x34002000
I: Image 1 loaded to RAM at 0x24058000
I: Bootloader chainload RAM address: 0x34002000
I: Jumping to the first image slot
*** Booting Zephyr OS build ... ***
Hello World! kit_pse84_eval/pse846gps4dbzc4a/m33/ns
```

The CM55 LED starts blinking once the NSPE releases the core.

## Firmware update over MCUboot serial recovery

The bootloader can also host the SMP/mcumgr transport (serial recovery) on top
of the RAM-load configuration. Uploads are written directly into the target
image's primary slot; on the next boot MCUboot copies the RAM-loaded images
into SRAM as usual.

### Serial ports

With serial recovery, MCUboot logs on SCB1 (P9.2 TX, P9.3 RX) and serves
mcumgr on SCB2. The applications keep their console on SCB2.

- SCB2 is the on-board KitProg3 USB-UART: use it for mcumgr and for the
  application console.
- SCB1 has no on-board USB-UART. Wire a MiniProg4 (or another USB-UART at the
  board I/O voltage) to it: adapter RX to P9.2, adapter TX to P9.3, GND, and
  for the MiniProg4 also VTARG, which sets its I/O level.

The two adapters enumerate as `/dev/ttyACM*` in no fixed order. Identify them
by name instead of by number:

```shell
ls -l /dev/serial/by-id/
# usb-Cypress_Semiconductor_KitProg3_CMSIS-DAP_<serial>-if02     -> SCB2 (mcumgr, apps)
# usb-Cypress_Semiconductor_Cypress_MiniProg4__CMSIS-DAP__<serial>-if02 -> SCB1 (MCUboot)
```

Both are CMSIS-DAP probes, so select the KitProg3 for flashing with
`west flash -d <build> --serial <KitProg3 serial>`.

### Build the bootloader with serial recovery

Add the serial recovery fragments after the RAM-load ones:

```shell
BD=$ZEPHYR_BASE/boards/infineon/kit_pse84_eval
west build -p always -b kit_pse84_eval/pse846gps4dbzc4a/m33 \
    ../bootloader/mcuboot/boot/zephyr -d build_mcuboot_ramload_serial \
    -- "-DEXTRA_CONF_FILE=$BD/kit_pse84_eval_mcuboot.conf;$BD/ramload/kit_pse84_eval_mcuboot_ramload_tfm.conf;$BD/kit_pse84_eval_mcuboot_serial.conf" \
       "-DEXTRA_DTC_OVERLAY_FILE=$BD/kit_pse84_eval_mcuboot.overlay;$BD/ramload/kit_pse84_eval_mcuboot_ramload_tfm.overlay;$BD/kit_pse84_eval_mcuboot_serial.overlay"
```

Recovery mode is entered by holding SW2 (P8.3) while resetting. Optionally add
`-DCONFIG_BOOT_SERIAL_WAIT_FOR_DFU=y -DCONFIG_BOOT_SERIAL_WAIT_FOR_DFU_TIMEOUT=4000`:
MCUboot then waits 4 s on every boot and stays in recovery mode if an mcumgr
command arrives in that window, so no button press is needed.

### Prepare the update image

The upload must be signed for RAM load, so use the RAM-load hex of the new
build (Step 2) converted to a binary, not the stock `zephyr.signed.bin`:

| Image | mcumgr image number | Hex to convert |
| --- | --- | --- |
| TF-M SPE | 0 | `zephyr/tfm_s_signed.hex` |
| NSPE | 1 | `zephyr/ramload_nspe.hex` |
| CM55 (XIP) | 2 | `zephyr/zephyr.signed.hex` |

```shell
python -c "from intelhex import IntelHex; IntelHex('build_tfm_ns_ramload_new/zephyr/ramload_nspe.hex').tobinfile('nspe_update.bin')"
```

### Upload and reboot

With MCUboot in recovery mode, upload over the KitProg3 port (SCB2). The
examples use `smpmgr` from the Python environment; the Go `mcumgr` client works
the same way (`image upload -e -n 1 nspe_update.bin`).

```shell
SMP="smpmgr --port <KitProg3 tty> --baudrate 115200 --line-length 128 --line-buffers 16"
$SMP image state-read
$SMP image upload --slot 1 nspe_update.bin
$SMP os reset
```

`--slot` is the image number from the table above. After the reset the SCB1
console shows the image loaded to RAM again, and the SCB2 console runs the new
NSPE:

```
I: Image index: 1, Swap type: none
I: Image 0 loaded to RAM at 0x34002000
I: Image 1 loaded to RAM at 0x24058000
I: Jumping to the first image slot
```

## Notes and limitations

- `UPDATEABLE_IMAGE_NUMBER=3` with swap-using-move; RAM-loaded images are copied
  from their primary slot after any upgrade.
- Images are signed during the build, so `west build -p always` regenerates the
  signed/merged hexes automatically.
- MCUboot validates (hashes) every image; images are unsigned by default
  (`CONFIG_MCUBOOT_GENERATE_UNSIGNED_IMAGE=y`). Enable a signature type in the
  bootloader and each image for cryptographic verification.
- Each RAM-loaded CM33 image must fit its window (`m33s_code` 212 kB,
  `m33_code` 404 kB). The TF-M `m33s_code` region is `0x36000`; the Zephyr
  devicetree window is `0x35000` (212 kB).
