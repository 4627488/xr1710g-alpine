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

## 在另一台电脑上快速准备并刷入（启动前务必核对实机内存和存储布局）

### 1. 克隆仓库并下载最新 CI 产物
```bash
git clone https://github.com/4627488/xr1710g-alpine.git
cd xr1710g-alpine
gh run download -R 4627488/xr1710g-alpine -n xr1710g-alpine-aarch64 -D dist
```

### 2. 本地注入私人上网配置（不推 Git！）
保留同目录下所有运行时引用的 .vlan、.sae 和 .psk 文件，包括空文件。把从路由器备份出来的 `hostapd-phy0.{0,1,2}.conf`、你的 SSH 公钥和 PPPoE 账号本地打进 `initramfs.itb`：
```bash
sudo ./scripts/customize-personal-itb.sh \
  --itb dist/build/xr1710g-alpine-initramfs.itb \
  --hostapd-dir /path/to/xr1710g-backup/configs/hostapd \
  --ssh-key ~/.ssh/id_ed25519.pub \
  --pppoe-user "<你的宽带账号>" \
  --pppoe-service "<PPPoE服务名>" \
  --diskless-ubi \
  --out dist/xr1710g-alpine-personal-initramfs.itb
```

密码在终端交互输入。`--diskless-ubi` 仅供已验证卷布局的常驻部署使用，会尝试挂载已有的 `ubi0:rootfs_data` 并从 `xr-config` 恢复本机的 Alpine 配置。纯内存测试请去掉该选项。系统启动后用 `lbu commit` 保存配置。该命令不负责重新生成内核或持久化所有已安装包。

### 3. 先验证内存启动

本次适配的实机是 Gemtek XR1710G (UBI)，2 GiB RAM，当前 U-Boot 为 XR1710G-2026-9-2-gf39d75bc85dc。其他机型和引导版本要单独核对。请使用本地修复版重新构建，旧 CI 镜像缺失以太网驱动。

- 先导出当前 OpenWrt 配置、overlay 上层、引导和 UBI 卷备份，校验散列并离机保存。备份和个人镜像包含敏感配置。
- 使用 dumpimage 检查内核加载和入口地址 0x80200000，配置 config-1 必须引用内核、设备树和 ramdisk。0x80000000 至 0x801fffff 为 ATF，0x84000000 起为 NPU 保留空间。下载地址还须避开内核展开区及其他保留内存。
- 串口可用时用 TFTP 加载到核实过的高地址，在当前会话中设置 bootargs 为 console=ttyS0,115200 earlycon panic=20 rdinit=/sbin/init。不要持久化试启动参数。
- 无串口时，仅在固件确实支持 UBIFS 文件加载且具备可靠回退机制的情况下使用一次性引导。检查引导程序实际使用的环境长度、冗余格式和两份原始内容。此设备的 OpenWrt 默认 fw_env.config 与实机引导程序不一致。
- Web Recovery 选择 firmware 会擦除并重建所选 UBI。不要用它试启动个人镜像。不要缩小已装载的 UBIFS，不要用 ubiformat 处理整个 ubi 分区。

### 4. 验收后再决定常驻方式

先检查物理 LAN 端口、DHCP、密钥登录、风扇、factory、无线校准、PPPoE、NAT 和 DNS，再从 LAN 客户端测试访问。硬件卸载可单独验证，失败时保留基本防火墙。确认断电重启、配置持久化和恢复路径后才可投入日常使用。

当前脚本生成的 SquashFS FIT 未提供独立的根文件系统启动验证，不要将它视为通过 OpenWrt sysupgrade 验证的发行镜像。原 initramfs 使用内存根文件系统，未配置持久化前所有手动修改都会在重启后丢失。

### 驱动来源及实机记录

- [OpenWrt 主线快照](https://github.com/openwrt/openwrt/tree/dad8b7a1014e362f79dc80c8f76438d6b224a28b/target/linux/airoha) 提供 DTS 和清单内补丁。两份本地补丁维护 Linux 7.3.10 的 phylink、PCS、RTL8261BE、PCIe 双通道及板级差异。具体来源见补丁开头。
- Realtek 固件使用 [OpenWrt 的 rtl826x-firmware 配方](https://github.com/openwrt/openwrt/tree/dad8b7a1014e362f79dc80c8f76438d6b224a28b/package/firmware/rtl826x-firmware) 和上游生成器。两份输出均校验 SHA256。
- 本地交叉编译的内核搭配 Alpine 用户空间已在 XR1710G UBI 验证有线 DHCP、SSH、PPPoE、IPv4 NAT、DNS、HTTPS、风扇和 2.4/5 GHz AP。6 GHz 遇到 NO_IR 时保持关闭。加载 flowtable 不代表已发生硬件转发。
- 该机从 UBIFS 卷根目录读取单独 FIT 文件，原 OpenWrt fit 保留。普通压缩文件读取失败，使用写入前已清除 FS_COMPR_FL 的文件成功。此经验仅适用于实测引导版本。不要将个人镜像、apkovl、配置备份或原始环境卷提交至 Git。
