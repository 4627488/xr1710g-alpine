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
| **`xr1710g-base`** | 硬件启用元包 + OpenRC 服务 + `apk` Trigger | `xr1710g-fan`（NCT7802 硬件温控曲线）、`xr1710g-npu-offload`（在防火墙启动后绑定物理端口）、原生 `nftables.nft`（LAN + 隔离 IoT + 硬件卸载）、`/boot` 自动重打 U-Boot FIT 触发器 |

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

- [OpenWrt 主线快照](https://github.com/openwrt/openwrt/tree/dad8b7a1014e362f79dc80c8f76438d6b224a28b/target/linux/airoha) 提供 DTS 和清单内补丁。本地补丁维护 Linux 7.3.10 的 phylink、PCS、RTL8261BE、PCIe 双通道及板级差异。具体来源见补丁开头。
- Realtek 固件使用 [OpenWrt 的 rtl826x-firmware 配方](https://github.com/openwrt/openwrt/tree/dad8b7a1014e362f79dc80c8f76438d6b224a28b/package/firmware/rtl826x-firmware) 和上游生成器。两份输出均校验 SHA256。
- 本地交叉编译的内核搭配 Alpine 用户空间已在 XR1710G UBI 验证有线 DHCP、SSH、PPPoE、IPv4 NAT、DNS、HTTPS、风扇和 2.4/5 GHz AP。6 GHz 遇到 NO_IR 时保持关闭。加载 flowtable 不代表已发生硬件转发。
- 该机从 UBIFS 卷根目录读取单独 FIT 文件，本机清理旧系统后仅保留 Alpine 和 U-Boot 的 HTTP 恢复入口。普通压缩文件读取失败，使用写入前已清除 FS_COMPR_FL 的文件成功。此经验仅适用于实测引导版本。不要将个人镜像、apkovl、配置备份或原始环境卷提交至 Git。

### 2 GiB UBI 板型的硬件验收

- Linux 7.3.10 使用 AN7581 内置千兆 PHY 控制 LAN3/4 指示灯。EIP93 以普通硬中断配合 tasklet 工作。USB PHY 来自 OpenWrt 快照的 263-03，沿用 7.3 的 PHY 目录布局。控制器按上游板级 DTS 保持关闭。
- 两个 U-Boot 环境卷的有效记录在本机均为 16 KiB。刷入其他引导程序后要重新确认长度和冗余格式。DTS 中的 env-size 只控制 Linux 解析，不能修正用户空间工具的写入偏移。
- NPU 固件在高地址返回成功却未写回版本，低地址实测返回 0.1111。本板的 dma-ranges 使用验证过的低 1 GiB DMA 窗口，保留完整的 2 GiB 内存。该窗口是保守配置，可能增加 SWIOTLB 复制开销。不要在启动参数里添加 mem=1024M。
- 0.1111 固件拒绝 PPE 可选统计命令，导致流表初始化失败。该板关闭 NET_AIROHA_FLOW_STATS。保持默认防火墙和软件转发路径可用。
- 在 LAN 客户端持续下载时，以 root 在路由器执行 `sh scripts/check-hardware.sh`。检查内核 HW_OFFLOAD 和 PPE bind 两个计数。连接结束后表项可过期，空闲读数不能用来判断吞吐。脚本只读，基本检查失败返回非零。
- 四核共享 CPUFreq 策略，默认使用 schedutil。可用频率从 500 MHz 到 1200 MHz，步进 50 MHz。上游 DTS 未指定 PSCI 深度空闲状态。
- AN7581 早期版本的 USXGMII 接收校准优先选择跨过目标且变化最缓的下降区间，从低端 IDAC 开始细调。找不到合适区间时沿用原粗调选择。保留原硬件锁定判断和重试上限。
- LAN2 实测通过空口重开、热插及接线重启。接千兆网卡时，DHCP、DNS 和 HTTPS 正常，下载 Alpine 软件包索引时观察到对应客户端的双向 PPE BND 表项。复测时请同时检查网桥转发、收发计数和内核日志。仅看到电脑端协商速率不能确认 PCS 已锁定。尚未验证 2.5/5/10 Gb/s 对端。
- 对 OpenWrt 的 310-10 逐函数移植，确保 phylink 在关闭网口时解除绑定，修改 MAC 时保持连接。通过 LAN4 下载 Alpine 软件包索引时，在连接跟踪中观察到 HW_OFFLOAD，在 PPE 中观察到该客户端的双向 BND 表项。该测试不代表万兆吞吐。

### XR1710G UBI 旧固件的 CPU 调频

参考 [Jimmie Nguyen 的 OpenWrt PR 27661](https://github.com/openwrt/openwrt/pull/27661)，适配 Linux 7.3.10。保留原生 SMC 接口优先。仅在 XR1710G UBI 的 GET_FREQ 返回零时尝试使用设备树提供的 MCUCFG 与 chip SCU。驱动检查当前时钟源、分频器与 PLL 编码，遇到未知配置停止初始化。所有档位沿用设备树频率表，不写电压、ATF 或 U-Boot。

调频与温控驱动共用 SCU 写保护锁。切换期间用 PLL2 临时供时，写入新值后读回检查。若写入和回滚都失败，保留 PLL2 并报告错误。此故障路径未做实机注入测试。

实机检查可读取 `/sys/devices/system/cpu/cpufreq/policy0/` 下的 `related_cpus`、`cpuinfo_cur_freq`、`scaling_governor`、`stats/time_in_state`。连续两次读取在动态调频下可能不同。使用只读检查脚本核对时钟档位和 CPU cooling device。不要把空闲频率或瞬时温度换算为节电比例。

### 透明代理内核支持

内置 TUN、IPv4/IPv6 策略路由与连接标记。nftables 的 REDIRECT、TPROXY、socket、FIB、NFQUEUE 以及 IFB、HTB、CAKE 等按需加载。两个构建入口都会检查 Kconfig 最终结果。升级时使用同一轮构建的内核和模块，保留已有的 nftables 和 PPE 转发配置。

在路由器以 root 执行 `sh scripts/check-proxy-kernel.sh`。依赖 unshare、iproute2、tc 和 nftables。脚本在独立网络命名空间创建双栈策略路由、TUN 和临时规则，退出时由内核清理，已加载的模块可能保留。检查覆盖规则安装和路由查找，实际代理连通性需另行验证。本补丁不会自动接管流量，也不包含用户订阅。

## 网关策略与持久化

- 内核默认 BBR 和 fq，保留 CUBIC。BBR 控制本机发起或终止的 TCP，纯 NAT 转发由两端控制。fq 是默认队列，多队列和虚拟接口可显示 mq 或 noqueue。
- 先由 xr1710g-ports 准备 lan2、lan3、lan4、wan，再由 nftables 加载规则并开启转发。旧系统升级时请同步更新 /etc/nftables.nft，在 /etc/conf.d/nftables 设置 enable_forwarding="yes"，并核对网段、管理地址和可选 TUN 接口 sbtun0。单独升级 APK 不会迁移用户配置。
- input 和 forward 默认丢弃。IoT 可用 DHCP、DNS 和外网，不能主动连接 LAN。管理 SSH 限 LAN。PPE 仅处理外网返回的已建立连接，代理和跨区流量不参与。
- 先运行 `nft -c -f /etc/nftables.nft`，通过后执行 `rc-service nftables reload`。只替换 inet fw4，保留其他服务的表。避免 stop/start 清空整个规则集。
- 无盘系统用 `lbu status` 核对 /etc 变化，必要时用 `lbu include` 指定文件，再执行 `lbu commit`。临时 nft 或 sysctl 命令不会自动变成配置文件。

## PPPoE 前缀委派和无线验收

IPv6CP 完成时，`/etc/ppp/ipv6-up` 在 ppp0 接收运营商 RA 并启动按需服务 xr-pd。BusyBox udhcpc6 只申请 IA_PD。事件脚本使用 Alpine 3.25 上实测的八组完整十六进制格式，按租期设置地址。首个 /64 用于 br-lan，下一个用于 br-iot。只有 /64 时仅给 LAN。dnsmasq 通过接口地址构造 RA，发布 SLAAC、DNS 和 PPPoE MTU。IPv4 保留 masquerade，IPv6 由运营商路由。IPv6CP 断开时撤销地址。此方案要求运营商支持 PD，未实现 IPv6 中继。

升级已有系统时，请先合并本仓库的 dnsmasq 和 nftables 配置，并按 scripts/build-images.sh 的路径安装 xr-pd 和三个 PPP 脚本，保留原有运营商设置。不要将 xr-pd 加入 default。无盘安装注意 lbu include 及 lbu commit。检查 `rc-service xr-pd status`、`ip -6 route show default dev ppp0`、`ip -6 addr show dev br-lan scope global`，再从客户端检查新地址和外网。运行 `sh scripts/test-pd.sh` 可离线测试事件处理。

本板无线使用原生 mt76 PCIe DMA。启用可选 MT7996_NPU 曾出现 tx_free 警告，在测试接收队列和中断修复后仍观察到 SER、PCIe 超时及固件恢复失败。保留 NET_AIROHA_NPU 和有线 PPE。不要将这个选择推广为所有硬件或固件的结论。内核与模块须一起升级。

可选的 `sh scripts/hostapd-radio-profile.sh 0 < original.conf > candidate.conf` 处理本板的 hostapd 备份格式。索引 0、1、2 分别对应 2.4、5、6 GHz。请在权限受限目录执行并设置 umask 077。脚本给 HE 无线电添加 BSS Color，为启用 SAE 和强制 PMF 的 MLO BSS 补充 802.11k、BSS Transition 和 MBO，保留显式设置。信道应按实测选取。6 GHz 若标为 no IR，请保留双频配置。检查 hostapd_cli 的各链路状态和客户端实际收发。

在客户端持续下载直连资源时，路由器运行 `sh scripts/check-ppe.sh CLIENT_IP CLIENT_TCP_SOURCE_PORT`。检查原方向的 HW_OFFLOAD 和全局 PPE 绑定数是否同时非零。空闲表、代理终止的连接和不足以触发卸载的短流无法证明故障。全局计数不能单独证明特定流的双向匹配，也不能作为吞吐率。
