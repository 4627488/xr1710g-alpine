# xr1710g-alpine

原生、标准化的 **Alpine Linux (`aarch64` / `edge`)** 移植方案，面向 **Gemtek / Brightspeed XR1710G**（Airoha AN7581 + MT7996E 三频 Wi-Fi 7 + NCT7802 风扇 + Winbond W25N04KV 512 MiB SLC SPI-NAND）。

所有硬件支持均以**标准 Alpine `aports` / `abuild` `.apk` 包**维护，保留原汁原味的 Alpine 体验（OpenRC、`apk upgrade`、原生 `nftables`、`lbu commit`）和完整硬件特性。

## 线上 APK 源（GitHub Pages 自动部署）
* **APK 源地址**：`https://4627488.github.io/xr1710g-alpine/aports`
* **CI 产物下载**：在 [GitHub Actions](https://github.com/4627488/xr1710g-alpine/actions) 下载 `xr1710g-alpine-aarch64`（含 `repo/`、`xr1710g-alpine-initramfs.itb`、`xr1710g-alpine-sysupgrade.itb`）。

## 标准 APK 包结构（`aports/`）

| 包名 | 职责 | 硬件特性覆盖 |
| :--- | :--- | :--- |
| **`linux-xr1710g`** | 仿官方 `linux-edge` 的主线 Linux 7.3 内核包 | Airoha AN7581 SoC/NPU/PPE、10G/2.5G USXGMII PCS + RTL826x、MT7530 DSA、MT7996E Wi-Fi 7 MLO、NCT7802 PWM、SLC SPI-NAND UBI/UBIFS (`zstd`) |
| **`xr1710g-firmware`** | 硬件二进制固件包（`noarch`） | `/usr/lib/firmware/{airoha,mediatek/mt7996,rtl_nic}` |
| **`hostapd-mlo`** | 上游 `hostapd` + `hostapd-mlo-openrc` | IEEE 802.11be 三频 MLO + WPA3 `SAE-EXT-KEY` / `GCMP-256` |
| **`xr1710g-base`** | 硬件启用元包 + OpenRC 服务 + `apk` Trigger | `xr1710g-fan`（NCT7802 硬件温控曲线）、`xr1710g-npu-offload`（动态 NPU 流表绑定 + PPPoE hook）、原生 `nftables.nft`（LAN + 隔离 IoT + 硬件卸载）、`/boot` 自动重打 U-Boot FIT 触发器 |

## 在另一台电脑上快速准备并刷入（推荐流程）

### 1. 克隆仓库并下载最新 CI 产物
```bash
git clone https://github.com/4627488/xr1710g-alpine.git
cd xr1710g-alpine
gh run download -R 4627488/xr1710g-alpine -n xr1710g-alpine-aarch64 -D dist
```

### 2. 本地注入私人上网配置（不推 Git！）
把从路由器备份出来的 `hostapd-phy0.{0,1,2}.conf`、你的 SSH 公钥和 PPPoE 账号本地打进 `initramfs.itb`：
```bash
sudo ./scripts/customize-personal-itb.sh \
  --itb dist/build/xr1710g-alpine-initramfs.itb \
  --hostapd-dir /path/to/xr1710g-backup/configs/hostapd \
  --ssh-key ~/.ssh/id_ed25519.pub \
  --pppoe-user "<你的宽带账号>" \
  --pppoe-pass "<你的宽带密码>" \
  --pppoe-service "<PPPoE服务名>" \
  --out dist/xr1710g-alpine-personal-initramfs.itb
```

### 3. 先 U-Boot TFTP 纯内存试跑（零变砖风险，不动 NAND）
网线接路由器 LAN 口，进 U-Boot 控制台：
```text
setenv serverip 192.168.1.100
setenv ipaddr 192.168.1.1
tftpboot 0x84000000 xr1710g-alpine-personal-initramfs.itb
bootm 0x84000000
```
启动后 SSH 登录 `root@192.168.1.1` 验证：
* `dmesg | grep -iE 'airoha|mt7996|nct7802|ubi'`（确认硬件和 `ubi0:factory` 射频卷加载正常）
* `rc-status`、`iw dev ap-mld0 info`、`nft list flowtables`、`cat /sys/kernel/debug/ppe/bind`

### 4. 验收通过后落盘到官方 UBI 布局（Diskless + `lbu`）
> **铁律：绝对不要对 `mtd2 (ubi)` 执行 `ubiformat`！** 无线射频校准数据（`ubi0:factory`）、`ubootenv` 与 UBI 磨损计数全在 `ubi0` 内部，只做卷级操作即可 100% 完整保留：
```bash
# 1) 缩容原 OpenWrt rootfs_data 卷，腾出空间给新 fit 卷（绝不动 ubi0_1/2/3！）
ubirsvol /dev/ubi0 -N rootfs_data -s 320MiB
ubirsvol /dev/ubi0 -N fit -s 80MiB

# 2) 将验证好的 Alpine initramfs FIT 写入 ubi0:fit
ubiupdatevol /dev/ubi0_0 /tmp/xr1710g-alpine-personal-initramfs.itb

# 3) 将 rootfs_data 格式化为 zstd UBIFS 挂载到 /media/ubi 供 lbu 与 apk cache 使用
mkdir -p /media/ubi
mount -t ubifs -o noatime,nodiratime,compr=zstd ubi0:rootfs_data /media/ubi
setup-apkcache /media/ubi/cache
apk cache sync
lbu commit
```

> 若日后想切回 OpenWrt，只需用 `ubiupdatevol /dev/ubi0_0 /path/to/ubi0_0-fit.bin` 写回备份的 OpenWrt FIT 卷即可秒回。
