# MECOOL KM2 Plus Deluxe Android 14 — Bootloader Unlock & WiFi Fix

[Tiếng Việt](README.md) | [English](README.en.md)

Persistent bootloader unlock tool and WiFi fix for **MECOOL KM2 Plus Deluxe** running **Android 14** (`HP4423-STRONG` / `YYC` or `HP4414-MECOOL` / `YYC`, firmware `C1.3.5_20261111` or equivalent).

## Background

After updating via OTA to `C1.3.5_20261111`, many MECOOL KM2 Plus Deluxe users lost WiFi completely. Many users have been looking for the previous Android 14 firmware to re-flash, but MECOOL has removed all previously shared firmware files from its website.

The device used to research and verify this tool was sent in by a customer who could not use Ethernet at the installation site, leaving the box unusable with no clear timeline on when MECOOL would release a fixed OTA. This toolkit and `dtbo` patch resolve the WiFi issue directly on `C1.3.5_20261111`.

## Root Cause of WiFi Loss on Android 14

On Android 14 (`C1.3.5_20261111`), the `aml_smmu.ko` kernel module reads two 64-bit (`u64`) properties, `swiotlb-size` and `atomic-size`, from `/reserved-memory/linux,pcie_dma_ops` in the Device Tree. The stock DTB in this update omits both properties, causing `aml_smmu` to fail with `-22` and skip initializing the protected `80 MiB` DMA pool at `0x7a000000`.

When the `8852be.ko` (`rtl8852be`) WiFi driver loads and reads efuse over PCIe DMA, the DMA buffer falls outside the allowed region and is blocked by Amlogic DMC SEC (`DMC SEC READ CHECK ERROR: port:PCIE`), preventing `wlan0` from being created.

The [km2_dtbo_a_wifi_fix.img](materialized/km2_dtbo_a_wifi_fix.img) patch adds an overlay to the `dtbo` partition:
- Adds `swiotlb-size = <0x0 0x04000000>` (`65536 KB`) and `atomic-size = <0x0 0x00100000>` (`1024 KB`) to `/reserved-memory/linux,pcie_dma_ops` and `/aml_smmu`.
- Updates `iommu-map` on `/soc/pcie@f5000000` to cover both bus 0 and bus 1.
- Does not modify `boot`, `vendor_boot`, or `super`; no root or Magisk required.

## Prerequisites

1. Back up your personal data. Applying the bootloader unlock requires a **Factory data reset** on the TV screen.
2. Connect a USB data cable from your PC to the **USB port next to the microSD card slot** right from the start so your PC detects USB debugging as soon as it is enabled (this same port is also required for `fastbootd` in `05_FLASH_WIFI_FIX.bat`).
3. Enable **Developer options**, **USB debugging**, and **OEM unlocking** in Android Settings, then accept the USB debugging authorization prompt on the TV screen.
4. Note your device serial via `adb shell getprop ro.serialno` (or `adb devices`).

## Usage

Example target IP `192.168.10.55` and serial `13502347700871`.

### 1. Read-only Probe

```bat
01_PROBE_READONLY.bat 192.168.10.55 13502347700871
```

Confirm `PROBE_OK=YES` and `lock='10101000'` (if `lock='10000000'`, enable **OEM unlocking** in Android first).

### 2. Write Persistent Unlock State

```bat
02_PREPARE_UNLOCK.bat 192.168.10.55 13502347700871
```

Enter `UNLOCK <serial>` when prompted. The tool writes `factory_flag=unlock` (unifykey) and `ubootenv.var.lock=10100000` (U-Boot env) via the SystemControl HAL and verifies `PREPARE_OK=YES`.

### 3. Reboot to Apply Unlock

```bat
03_REBOOT_APPLY.bat 192.168.10.55 13502347700871
```

Enter `REBOOT <serial>` to send `adb reboot bootloader`. Confirm **Factory data reset** on the TV screen if prompted.

### 4. Verify Unlock After Reset

After completing Android initial setup and re-enabling **USB debugging**, run:

```bat
04_VERIFY_AFTER_RESET.bat 13502347700871 13502347700871
```

Success prints:

```text
ro.boot.flash.locked=0
ro.boot.vbmeta.device_state=unlocked
ro.boot.verifiedbootstate=orange
UNLOCK_VERIFIED=YES
```

### 5. Flash WiFi Fix via `fastbootd`

Connect the USB cable between your PC and the box, then run (using the USB ADB serial):

```bat
05_FLASH_WIFI_FIX.bat 13502347700871 13502347700871
```

The tool verifies the SHA-256 checksum of `km2_dtbo_a_wifi_fix.img`, reboots into `fastbootd`, confirms `unlocked: yes`, flashes `dtbo_<slot>`, and reboots into Android.

## Troubleshooting

### Box running the `HP4414-MECOOL` firmware
Some KM2 Plus Deluxe units end up on the full Google-hosted OTA `C1.3.5_20261111` with fingerprint `MECOOL/HP4414-MECOOL/YYC` (for example after recovering from a bootloop). The tool accepts this product name, but only if the box has about 4 GB of RAM, because the same firmware is used by the non-Deluxe KM2 Plus (2 GB), which this patch does not support.

### Windows does not detect the box over USB
Use a USB-A to USB-A data connection to the port next to the microSD slot, on a rear USB port of the PC (no hub, not the PC's USB-C port with an A-to-C cable). If Windows still shows no device at all, the box port may be in host mode (`otg_device=0`). Booting once with a FAT32 USB stick containing `skyworth/factory_mode/uboot/check_udisk.cfg` with the single line `boot_mode="pc burning"` (stick in the other USB port) switched the port to device mode (`otg_device=1`). Remove the stick once Android has started. The mode persisted across normal reboots.

### Step 05 cannot find the box in `fastbootd`
If `fastboot devices` is empty while the TV shows the fastbootd screen, install the Google USB Driver (https://developer.android.com/studio/run/win-usb) so Windows shows "Android Bootloader Interface", then run step 05 again. You can leave fastbootd with "Reboot system now".

## Future MECOOL OTA Updates

- Most MECOOL OTA releases are **full OTAs** (writing full partition images to the inactive slot), so normal OTA updates should continue to work.
- If a future OTA switches slots and WiFi is still broken, re-run `05_FLASH_WIFI_FIX.bat` to apply the patch to the newly active slot.
- In the rare case an **incremental OTA** fails with a hash mismatch on `dtbo`, flash back the stock `C1.3.5_20261111` `dtbo` image via `fastbootd` before applying the OTA (using Ethernet temporarily during the update), then re-flash the fix if needed.

## Rebuilding the Helper APK (Optional)

The repository includes a prebuilt [KM2_ATV14_Unlock_Helper.apk](materialized/KM2_ATV14_Unlock_Helper.apk) and its `.sha256` sidecar. To rebuild from source:

1. Install Android SDK Platform 35, Build-Tools `35.0.1`, and a JDK.
2. Create a PKCS12 keystore at `android-client\signing\km2-atv14-local.p12` (alias `km2atv14`, password `changeit`).
3. Run `BUILD_HELPER.bat`.

## Scope

Strictly for **MECOOL KM2 Plus Deluxe** (Android 14 / SDK 34):
- `HP4423-STRONG` / `YYC`.
- `HP4414-MECOOL` / `YYC`: KM2 Plus Deluxe reinstalled with the full Google-hosted OTA `C1.3.5_20261111` (fingerprint `MECOOL/HP4414-MECOOL/YYC`), verified by RAM size.

Do not use on other models, including the non-Deluxe KM2 Plus (2 GB).

## Credits & License

- **Unlock mechanism:** Persistent bootloader unlock via Amlogic `ISystemControl` HAL (`factory_flag=unlock`, `ubootenv.var.lock=10100000`).
- **Platform-Tools:** `adb.exe`, `fastboot.exe`, and bundled DLLs in `resources/adb/` are from **Google Android SDK Platform-Tools** (see [resources/adb/NOTICE.txt](resources/adb/NOTICE.txt)).
- **License:** Scripts and tool source code are licensed under [LICENSE](LICENSE) (MIT License), provided *as-is* at your own risk.
