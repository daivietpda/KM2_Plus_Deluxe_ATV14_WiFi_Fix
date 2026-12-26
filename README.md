# MECOOL KM2 Plus Deluxe Android 14 — Bootloader Unlock & WiFi Fix

[Tiếng Việt](README.md) | [English](README.en.md)

Công cụ mở khóa bootloader (persistent) và vá lỗi mất WiFi trên **MECOOL KM2 Plus Deluxe** chạy **Android 14** (`HP4423-STRONG` / `YYC` hoặc `HP4414-MECOOL` / `YYC`, firmware `C1.3.5_20261111` hoặc tương đương).

## Bối cảnh

Sau khi cập nhật OTA lên bản `C1.3.5_20261111`, nhiều người dùng MECOOL KM2 Plus Deluxe gặp tình trạng mất hoàn toàn WiFi. Rất nhiều trường hợp tìm kiếm firmware Android 14 trước đó để flash lại, nhưng MECOOL đã gỡ bỏ toàn bộ các bản firmware cũ từng chia sẻ trên trang chủ.

Thiết bị dùng để nghiên cứu và kiểm chứng công cụ này là máy của một khách hàng gửi sửa do vị trí lắp đặt không thể kéo dây LAN, khiến box gần như không thể sử dụng trong khi chưa rõ khi nào MECOOL mới phát hành OTA khắc phục. Bộ công cụ và bản vá `dtbo` dưới đây được tạo ra để giải quyết trực tiếp lỗi này ngay trên firmware `C1.3.5_20261111`.

## Nguyên nhân lỗi mất WiFi sau OTA Android 14

Trên firmware Android 14 (`C1.3.5_20261111`), module kernel `aml_smmu.ko` đọc hai thuộc tính 64-bit (`u64`) là `swiotlb-size` và `atomic-size` từ node `/reserved-memory/linux,pcie_dma_ops` trong Device Tree. DTB mặc định của bản cập nhật thiếu hai thuộc tính này nên `aml_smmu` báo lỗi `-22` và không khởi tạo được vùng nhớ DMA bảo vệ (`80 MiB` tại `0x7a000000`).

Khi driver WiFi `8852be.ko` (`rtl8852be`) nạp và đọc efuse qua PCIe DMA, địa chỉ DMA rơi ra ngoài vùng cho phép và bị Amlogic DMC SEC chặn (`DMC SEC READ CHECK ERROR: port:PCIE`), khiến `wlan0` không được tạo ra.

Bản vá [km2_dtbo_a_wifi_fix.img](materialized/km2_dtbo_a_wifi_fix.img) bổ sung overlay vào phân vùng `dtbo`:
- Thêm `swiotlb-size = <0x0 0x04000000>` (`65536 KB`) và `atomic-size = <0x0 0x00100000>` (`1024 KB`) cho `/reserved-memory/linux,pcie_dma_ops` và `/aml_smmu`.
- Bổ sung `iommu-map` trên `/soc/pcie@f5000000` phủ cả bus 0 và bus 1.
- Không sửa `boot`, `vendor_boot` hay `super`; không cần root/Magisk.

## Chuẩn bị

1. Sao lưu dữ liệu cá nhân. Bước áp dụng unlock sẽ yêu cầu **Factory data reset** trên màn hình TV.
2. Cắm sẵn cáp USB dữ liệu từ PC vào **cổng USB cạnh khe thẻ nhớ** của box ngay từ đầu để Windows nhận diện ADB ngay khi bạn bật gỡ lỗi USB (cổng này cũng dùng cho `fastbootd` ở bước `05_FLASH_WIFI_FIX.bat`).
3. Bật **Tùy chọn nhà phát triển**, **Gỡ lỗi USB** và **Mở khóa OEM** trong Cài đặt Android, rồi chấp nhận hộp thoại cho phép gỡ lỗi USB trên màn hình TV.
4. Lấy serial của box bằng `adb shell getprop ro.serialno` (hoặc `adb devices`).

## Quy trình thực hiện

Ví dụ IP box là `192.168.10.55` và serial là `13502347700871`.

### 1. Kiểm tra chỉ đọc (Probe)

```bat
01_PROBE_READONLY.bat 192.168.10.55 13502347700871
```

Xác nhận `PROBE_OK=YES` và `lock='10101000'` (nếu `lock='10000000'`, hãy bật **Mở khóa OEM** trong Android trước).

### 2. Ghi trạng thái unlock persistent

```bat
02_PREPARE_UNLOCK.bat 192.168.10.55 13502347700871
```

Nhập `UNLOCK <serial>` khi được hỏi. Tool ghi `factory_flag=unlock` (unifykey) và `ubootenv.var.lock=10100000` (U-Boot env) qua SystemControl HAL rồi đọc lại xác nhận `PREPARE_OK=YES`.

### 3. Reboot để áp dụng unlock

```bat
03_REBOOT_APPLY.bat 192.168.10.55 13502347700871
```

Nhập `REBOOT <serial>` để gửi `adb reboot bootloader`. Trên màn hình TV, xác nhận **Factory data reset** khi hệ thống yêu cầu.

### 4. Xác minh trạng thái unlock sau khi reset

Sau khi thiết lập lại Android và bật lại **Gỡ lỗi USB**, chạy:

```bat
04_VERIFY_AFTER_RESET.bat 13502347700871 13502347700871
```

Thành công khi in:

```text
ro.boot.flash.locked=0
ro.boot.vbmeta.device_state=unlocked
ro.boot.verifiedbootstate=orange
UNLOCK_VERIFIED=YES
```

### 5. Flash bản vá WiFi qua `fastbootd`

Nối cáp USB giữa PC và box, sau đó chạy (truyền USB ADB serial):

```bat
05_FLASH_WIFI_FIX.bat 13502347700871 13502347700871
```

Tool sẽ kiểm tra checksum SHA-256 của `km2_dtbo_a_wifi_fix.img`, đưa máy vào `fastbootd`, xác nhận `unlocked: yes`, flash vào `dtbo_<slot>` và tự động khởi động lại Android.

## Khắc phục sự cố

### Box chạy firmware `HP4414-MECOOL`
Một số KM2 Plus Deluxe đang chạy bản OTA đầy đủ `C1.3.5_20261111` do Google phân phối, với fingerprint `MECOOL/HP4414-MECOOL/YYC` (ví dụ sau khi cứu box khỏi lỗi bootloop). Công cụ chấp nhận tên sản phẩm này nhưng chỉ khi box có khoảng 4 GB RAM, vì KM2 Plus thường (2 GB) cũng dùng firmware này và bản vá không hỗ trợ dòng đó.

### Windows không nhận box qua USB
Dùng kết nối dữ liệu USB-A sang USB-A vào cổng cạnh khe microSD, cắm vào cổng USB phía sau PC (không qua hub, không dùng cổng USB-C của PC với cáp A-C). Nếu Windows vẫn không thấy thiết bị nào, cổng của box có thể đang ở chế độ host (`otg_device=0`). Khởi động box một lần với USB FAT32 chứa `skyworth/factory_mode/uboot/check_udisk.cfg` có duy nhất dòng `boot_mode="pc burning"` (USB cắm ở cổng còn lại) sẽ chuyển cổng sang chế độ device (`otg_device=1`). Rút USB sau khi Android đã khởi động. Chế độ này vẫn giữ sau các lần khởi động lại bình thường.

### Bước 05 không tìm thấy box trong `fastbootd`
Nếu `fastboot devices` trống trong khi TV đang hiển thị màn hình fastbootd, hãy cài Google USB Driver (https://developer.android.com/studio/run/win-usb) để Windows hiện "Android Bootloader Interface", rồi chạy lại bước 05. Có thể thoát fastbootd bằng "Reboot system now".

## Cập nhật OTA mới của MECOOL về sau

- Đa số bản cập nhật do MECOOL phát hành là **full OTA** (ghi đè toàn bộ phân vùng sang slot còn lại), nên vẫn có thể cập nhật OTA bình thường.
- Nếu sau khi lên bản OTA mới mà WiFi vẫn chưa hoạt động trở lại, hãy chạy lại `05_FLASH_WIFI_FIX.bat` để áp dụng bản vá cho slot đang hoạt động mới.
- Trong trường hợp hiếm gặp một bản OTA nhỏ (incremental OTA) báo lỗi lệch hash ở phân vùng `dtbo`, bạn có thể flash trả lại ảnh `dtbo` gốc của `C1.3.5_20261111` qua `fastbootd` trước khi cập nhật (cắm tạm cáp LAN trong lúc chạy OTA), sau đó flash lại bản vá nếu cần.

## Build lại Helper APK (tùy chọn)

Repo đã kèm sẵn [KM2_ATV14_Unlock_Helper.apk](materialized/KM2_ATV14_Unlock_Helper.apk) và checksum `.sha256`. Nếu muốn tự build lại từ mã nguồn Java:

1. Cài đặt Android SDK Platform 35, Build-Tools `35.0.1` và JDK.
2. Tạo keystore PKCS12 tại `android-client\signing\km2-atv14-local.p12` (alias `km2atv14`, password `changeit`).
3. Chạy `BUILD_HELPER.bat`.

## Phạm vi áp dụng

Chỉ dùng cho **MECOOL KM2 Plus Deluxe** (Android 14 / SDK 34):
- `HP4423-STRONG` / `YYC`.
- `HP4414-MECOOL` / `YYC`: KM2 Plus Deluxe đã cài lại bằng bản OTA đầy đủ `C1.3.5_20261111` do Google phân phối (fingerprint `MECOOL/HP4414-MECOOL/YYC`), được xác minh qua dung lượng RAM.

Không dùng cho các model khác, kể cả KM2 Plus thường (2 GB).

## Credits & License

- **Unlock mechanism:** Mở khóa bootloader persistent thông qua Amlogic `ISystemControl` HAL (`factory_flag=unlock`, `ubootenv.var.lock=10100000`).
- **Platform-Tools:** `adb.exe`, `fastboot.exe` và các thư viện đi kèm trong `resources/adb/` thuộc **Google Android SDK Platform-Tools** (xem [resources/adb/NOTICE.txt](resources/adb/NOTICE.txt)).
- **License:** Phần script và mã nguồn công cụ trong repo phát hành theo [LICENSE](LICENSE) (MIT License), sử dụng theo nguyên trạng (*as-is*), người dùng tự chịu trách nhiệm khi thao tác trên thiết bị.

