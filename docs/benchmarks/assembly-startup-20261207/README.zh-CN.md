# ztty 0.7.1：启动、字体选择与最终验收

日期：2026-12-07（Asia/Taipei）。本页记录 Linux x86-64 汇编实现的本地验收，不把安装包版本号作为运行中进程已经升级的证据。

## 结论与测量对象

最终本地二进制为 **652,320 字节**，SHA-256 为 `ec10afc0bac3a7f00078bcb79137eb2e094f9c90979aca56e2c2dfa963954465`。固定三场景内存仍满足原始基线十分之一的目标。实际 Hyprland 桌面、现有字体配置下，启动到合成器报告窗口 mapped 的三轮中位数显著降低；完整样本包含较慢值，不承诺每次启动都达到中位数。

对照的已安装 0.7.0 为 686,320 字节，SHA-256 为 `38f9aa174d5f0383f33d065b73f155b3f881dd8bf8af5ca5aa5dac62272052e8`。这是桌面原本使用的 `/usr/bin/ztty`。本轮开始时的主线是 `072e17093c750b894ca2533f035be63500b88ef2`，该主线尚未安装；因此发布版对照同时包含此前已完成、尚未部署的改进。

## 启动慢的原因与修正

现有配置的字体字段为：

```ini
font = JetBrains Mono,JetBrainsMono Nerd Font,Caskaydia Mono,Cascadia Mono,monospace:size=13
```

旧路径把逗号连接的字体列表当作一个名称；找不到这个名称时，还会完整打开许多无关字体。读取一个名称不需要装入它的字形、轮廓和图像数据。本轮先读取有边界检查的字体目录和 name 表，按配置顺序选择候选，最后只为匹配的 face 建立完整、不可变的字体快照。

选择过程只遍历一次目录，配置顺序优先于目录顺序和 TTC 内 face 顺序；`monospace` 保留快速默认路径。常见名称表复用 16 KiB 栈缓冲，较大名称表才临时映射。TTC 数量上限为 4096；匹配 face 无效时继续检查同一集合中的其他有效 face。用户字体覆盖 `$XDG_DATA_HOME/fonts`，未设置时使用 `$HOME/.local/share/fonts`，并检查旧式 `$HOME/.fonts`。原有系统字体顺序保留。

新增测试核对实际选择的 family、独有字形及 advance，不把“成功回退并显示了字”当作选中了请求字体。它们也覆盖列表顺序、空项和空白、用户目录、非首个 TTC face、截断数据、越界名称表及无效首选 face。

## 实际桌面启动

[完整启动样本](startup.json)来自最终二进制，未使用 strace。每种条件三轮，交替两个版本的测试顺序；每次使用独立的私有 broker socket。计时为进程启动到 Hyprland 报告对应窗口 mapped，轮询之间休眠 5 ms。

| Broker 状态 | 已安装 0.7.0 三轮（ms） | 0.7.1 三轮（ms） | 中位数：旧 → 新 |
|---|---|---|---|
| cold | 4258.978、3658.824、1363.828 | 117.110、53.955、43.736 | **3658.824 → 53.955 ms** |
| warm | 2449.151、1244.751、1036.080 | 75.654、356.351、26.251 | **1244.751 → 75.654 ms** |

cold 表示没有已运行的该私有 broker，warm 表示预先启动 broker；没有清除文件系统缓存。自动选择后端时，旧版实际使用 XWayland，新版实际使用原生 Wayland，因此这张表是整体桌面升级对照，不能把全部差值只归因于字体扫描。

两版都加载上述实际配置，并运行受控 ASCII shell 工作负载。请求的初始 PTY 为 80×24；平铺合成器把窗口调整到约 980×1221 像素（一个旧版样本为 979×1221），每轮实际尺寸已记录。这不是固定几何内存测试，也不包含交互式 shell 配置初始化和显示器物理扫描输出。新版 warm 的 356.351 ms 样本保留，说明桌面调度和测量轮询仍有波动；三轮数据不足以声称尾延迟分位数。

## 固定三场景内存

[内存与 VT 原始报告](memory.json)沿用固定原始基线 `13f93690ad06ea4be36c7424243ed8135e29d19e`，上限不随本轮 baseline 样本波动改变。统计 broker、worker、view、watcher 四个 ztty 角色的 PSS + SwapPSS，排除终端内的工作负载和 Xvfb。共享页按份额计入 PSS，避免重复累加 RSS。

| 场景 | 原始基线（KiB） | 固定上限（KiB） | 最终三轮（KiB） | 中位数（KiB） | 占原始值 |
|---|---:|---:|---|---:|---:|
| ASCII | 5429 | 542.9 | 534、530、534 | **534** | **9.84%** |
| 中文 | 34165 | 3416.5 | 1922、1922、1918 | **1922** | **5.63%** |
| emoji | 15929 | 1592.9 | 906、906、902 | **906** | **5.69%** |

每轮确认末尾 marker 可见后等待 750 ms，再依次读取四个进程，最后校验窗口像素。实际 PTY 均为 80×24、窗口为 824×456；每个场景两个版本的全部完整窗口像素哈希一致。所有样本 Swap 和 SwapPSS 为零。

ASCII 中位数比上限低 8.9 KiB。该结论适用于约定的空闲内容、字体和窗口，不是任意历史长度、图形内容、多窗口或原生 Wayland 的内存上界。与前一主线 stage18 的 534 / 1854 / 902 KiB 相比，本轮中文和 emoji 略有增加；保留新字体发现功能后仍满足固定目标，不将本轮描述为所有场景都继续降低内存。

VT 吞吐原始样本一并保留。本轮不修改 VT 核心，六类吞吐中存在小幅正负波动，不能将启动改善推广为所有吞吐指标都改善。更完整的持续绘制 CPU、交互响应及已知 ASCII 首次空闲长尾，见[此前 stage18 报告](../assembly-memory-20261207/stage18.zh-CN.md)；那些历史数据不冒充本轮新测数据。

## 功能与真实跨版本重载

最终严格原生门禁的 **55 个套件通过，0 失败、0 超时、0 阻塞**；目录中的原生实桌面 fractional-scale 套件未启用（需要显式提供 `--wayland-scale120`）；分数缩放的模拟协议测试通过；独立 compositor 的原生 Wayland 功能测试通过，其默认 scale=1，不算实机分数缩放验收。unittest 共统计 **568 项（含 3 项按既有条件跳过）**。字体栅格与选择套件的 30 项、Wayland 协议的 19 项全部通过。

[最终完整原生验收](native.json)记录套件结果、实际依赖、二进制身份和源码哈希；[跨版本重载报告](reload.json)使用实际 0.7.0 和最终 0.7.1 的精确内容，而非只给同一个文件追加不同标记。六项跨版本检查保留进程身份、PTY、连续输出、排队二进制输入、未完成的 UTF-8 / CSI / OSC / 图形 / UI 序列、启动环境以及已结束会话的状态；五个无效目标的拒绝也在预期内。

验收过程中修正了两个测试环境问题。共享库适配器不会经过真实程序的启动入口，因此需要显式把 `process_env` 绑定到 libc 的环境数组；缺失这一步曾使中文 fallback 测试在 `env_get` 崩溃。重载测试中的原始输出 cursor 和 screen/title 属于分别采集的状态；测试改为等待后缀中的可见解析标记，再精确比较结果，避免新 cursor 配旧画面造成误报。CSI 内容从包含检查收紧为完全相等，真正丢失控制序列前缀仍会失败。

## 复测方式

在依赖已按 `asmr.lock` 安装的仓库根目录：

```sh
LC_ALL=C sh scripts/build.sh --release
python3 tools/test_asm_raster.py
python3 tools/test_asm_all.py --binary build/ztty \
  --output artifacts/asm/startup-native-verified-20261207 \
  --unix --native --wayland-native --ssh \
  --plugins-dir artifacts/asm/plugin-tests --fcitx /usr/bin/fcitx5 --strict
python3 tools/benchmark_asm_memory.py --binary build/ztty \
  --baseline artifacts/asm/ztty-memory-baseline --accept-fixed-memory \
  --rounds 3 --cpu 2 --output artifacts/asm/startup-memory-20261207.json
```

启动脚本应从实际 Hyprland 桌面环境运行。将旧版路径换成上文给出的 0.7.0 SHA 对应文件；升级后的 `/usr/bin/ztty` 已不能再充当旧版基线。

```sh
python3 tools/benchmark_asm_startup.py \
  --baseline /path/to/ztty-0.7.0 --candidate build/ztty \
  --config /usr/share/oh-my-ztty/config/ztty/config \
  --rounds 3 --backend auto --output artifacts/asm/startup.json
python3 tools/test_asm_reload.py --binary build/ztty \
  --previous-binary /path/to/ztty-0.7.0 --unix \
  --report artifacts/asm/cross-version-reload.json
```

上述二进制哈希是本机 GNU 工具链构建身份。正式发布流水线和 AUR 可能使用不同工具链，应分别记录并检查产物哈希，不能凭源码 tag 相同就假定文件内容完全相同。发布压缩包固定文件模式、时间戳和所有者，并包含 LICENSE；二进制和截图不提交到 Git。

## 构建产物身份

正式 Ubuntu 24.04 发布工作流已成功，压缩包与随附 SHA-256 文件校验一致；Arch 系统包也已构建，并通过包内 62 项检查。两份构建使用相同源码标签，产物按各自内容核验。

| 构建 | 可执行文件字节数 | SHA-256 |
|---|---:|---|
| 正式 Linux 发布构建 | 652232 | `58406846fbb262fcae518064ddf221bb9735ed8648883bd340928c8f8dbde45f` |
| 本机验收及 Arch 系统包 | 652320 | `ec10afc0bac3a7f00078bcb79137eb2e094f9c90979aca56e2c2dfa963954465` |

本页启动、内存和完整原生验收数据对应第二行。正式工作流执行自身的 CLI、PTY、终端模型和 ELF 检查。压缩包与系统包的完整身份见[构建记录](distribution.json)，正式构建见[工作流记录](https://github.com/LIghtJUNction/ztty/actions/runs/47837561685)。此处记录构建与校验结果，安装和运行中进程的升级需要独立验证。
