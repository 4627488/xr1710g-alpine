# xr1710g-alpine

原生、标准化的 **Alpine Linux (`aarch64` / `edge`)** 移植方案，面向 **Gemtek / Brightspeed XR1710G**（Airoha AN7581 + MT7996E 三频 Wi-Fi 7 + NCT7802 风扇 + Winbond W25N04KV 512 MiB SLC SPI-NAND）。

所有硬件支持均以**标准 Alpine `aports` / `abuild` `.apk` 包**维护，不破坏原汁原味的 Alpine 体验（OpenRC、`apk upgrade`、原生 `nftables`、`lbu commit`），同时完整保留 XR1710G 全部硬件特性。

## 标准 APK 包结构（`aports/`）

| 包名 | 职责 | 硬件特性覆盖 |
| :--- | :--- | :--- |
| **`linux-xr1710g`** | 仿官方 `linux-edge` 的主线 Linux 7.x 内核包 | Airoha AN7581 SoC/NPU/PPE、10G/2.5G USXGMII PCS + RTL826x、MT7530 DSA、MT7996E Wi-Fi 7 MLO、NCT7802 PWM、SLC SPI-NAND UBI/UBIFS (`zstd`) |
| **`xr1710g-firmware`** | 硬件二进制固件包（`noarch`） | `/lib/firmware/{airoha,mediatek/mt7996,rtl_nic}` |
| **`hostapd-mlo`** | 上游 `hostapd` + `hostapd-mlo-openrc` | IEEE 802.11be 三频 MLO + WPA3 `SAE-EXT-KEY` / `GCMP-256` |
| **`xr1710g-base`** | 硬件启用元包 + OpenRC 服务 + `apk` Trigger | `xr1710g-fan`（NCT7802 硬件温控曲线）、`xr1710g-npu-offload`（动态 NPU 流表绑定 + PPPoE hook）、原生 `nftables.nft`（LAN + 隔离 IoT + 硬件卸载）、`/boot` 自动重打 U-Boot FIT 触发器 |

## 架构特点
* **纯主线内核思路**：上游 Linux 7.1+ 已合入绝大部分 Airoha AN7581 驱动，`scripts/sync-upstream.sh` 仅从 `4627488/openwrt`（`xr1710g` 分支）拉取约 10 个尚未上游化的关键补丁和 `an7581-gemtek_xr1710g-ubi.dts`。
* **原生 ARM64 CI 编译**：`.github/workflows/build.yml` 直接在 GitHub Actions 原生 ARM64 runner（`ubuntu-24.04-arm` + `alpine:edge` 容器）中无模拟编译全套 `.apk` 仓库与 FIT 镜像。
* **SLC NAND 零磨损设计**：`configs/fstab` 与 `configs/dnsmasq.conf` 将 `/tmp`、`/run`、`/var/log`、`/var/cache`、DHCP 租约全放 `tmpfs`，并内置 `alpine-conf` 支持 `lbu commit` Diskless 持久化。

## 使用流程

### 1. 构建 APK 仓库与镜像（推荐直接用 GitHub Actions，或在 ARM64 Alpine 容器本地跑）
```bash
./scripts/sync-upstream.sh
./scripts/build-apks.sh
./scripts/build-images.sh
```
产出：
* `repo/aports/aarch64/`：标准签名 Alpine APK 仓库（可直接加进路由器的 `/etc/apk/repositories`，后续直接 `apk upgrade`）
* `build/xr1710g-alpine-initramfs.itb`：U-Boot TFTP 纯内存试跑镜像（**零变砖风险**）
* `build/xr1710g-alpine-sysupgrade.itb`：持久化 FIT 镜像

### 2. 先 TFTP 内存试跑（不触碰 NAND）
```text
setenv serverip 192.168.1.100
setenv ipaddr 192.168.1.1
tftpboot 0x84000000 xr1710g-alpine-initramfs.itb
bootm 0x84000000
```
进入系统后将路由器原有的 `/var/run/hostapd-phy0.{0,1,2}.conf` 放到 `/etc/hostapd/`，执行 `rc-service hostapd-mlo start`，确认 MLO、NPU 硬件卸载（`nft list flowtables` / `/sys/kernel/debug/ppe/bind`）和风扇温控全部正常后，再刷入 NAND 并用 `lbu commit` 管理配置。
