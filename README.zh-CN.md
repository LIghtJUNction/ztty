# ztty

<!-- readmeter:views -->
![README](https://github.com/LIghtJUNction/gh-readmeter/releases/download/portfolio-readmeters/repo-1461427790.gif)![README views (estimated)](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fapi.github.com%2Frepos%2FLIghtJUNction%2Fgh-readmeter%2Freleases%2Fassets%2F872076430&query=%24.download_count&label=README%20%E6%9F%A5%E7%9C%8B%E6%AC%A1%E6%95%B0%EF%BC%88%E4%BC%B0%E7%AE%97%EF%BC%89&style=flat-square&labelColor=24292f&color=087f70)
<!-- /readmeter:views -->

使用汇编编写、由 [ASMR](https://github.com/asmrsh/asmr) 构建的原生终端。

**现阶段仅支持 Linux x86-64，未来将支持更多操作系统和 CPU 架构。Release 可执行文件严格小于 1 MiB。**

[English](README.md) · [下载](https://github.com/LIghtJUNction/ztty/releases) · [运行时文档](docs/assembly.md)

## 安装

下载并校验官方发布版本：

    curl -fsSL https://raw.githubusercontent.com/LIghtJUNction/ztty/main/install.sh -o /tmp/ztty-install.sh
    sh /tmp/ztty-install.sh

或者在 Linux x86-64 上使用 ASMR 0.10.15（或兼容的更新版本）与 GNU binutils 构建：

    asmr sync
    asmr build --release
    sh install.sh --from-binary build/ztty

运行 `ztty` 即可启动。默认 `auto` 后端在 Wayland 会话中优先使用原生
Wayland，即使同时存在 XWayland 的 `DISPLAY`。可用 `--backend x11` 或
`--backend wayland` 显式选择。

在终端中右键会在指针旁打开紧凑菜单，依次提供复制、粘贴、查找和命令面板，
随后列出已注册的插件动作。菜单显示快捷键提示，支持方向键、Enter 和 Esc；
只读会话中禁用粘贴。

默认 Ink 配色采用暖深色背景、浅色文字和琥珀色强调。主字体缺失的汉字优先
回退到已安装的 CJK Regular 字体，用户选择的主字体仍优先。图片缩放采用
双线性插值和预乘 alpha。具体范围见[字体说明](docs/assembly.md#text-fonts-and-input)
与[图片说明](docs/assembly.md#images-clipboard-and-local-ui)。

## 远程会话

两端安装兼容的 ztty，客户端安装 OpenSSH 后，可以运行：

```sh
ztty ssh user@host work
ztty ssh --terminal user@host work
ztty ssh --terminal --observe user@host work
```

默认自动恢复会固定远端会话身份，不重放创建会话时的命令。每次中断最多退避
重试八次；`--no-reconnect` 可关闭恢复。Ctrl+] 可分离会话，也可取消重试等待。
恢复仍遵守输入所有权：旧 owner 尚活时，所有权冲突会使连接退出。传输使用
SSH/TCP，尚未实现本地输入预测。安装要求、退避间隔和失败处理见
[远程会话说明](docs/remote-sessions.md)。

## 架构

直接使用 Linux 系统调用并实现 X11、Wayland 协议。Release ELF 不链接任何
运行时库；内核、显示服务、字体和 Shell 由系统提供。当前采用 CPU 渲染；
可选原生插件在独立进程中运行。

Wayland 分数缩放需要合成器同时提供 `fractional-scale-v1` 和 `viewporter`。
帧缓冲和字形光栅化使用请求的像素密度；窗口布局、指针坐标和输入法矩形仍使用
逻辑坐标。缺少任一协议时，ztty 使用 1× 帧缓冲。坐标规则与当前验证范围见
[运行时文档](docs/assembly.md#wayland-coordinates-and-scaling)。

项目采用 ASMR 标准布局，src/ 存放汇编实现，include/ 存放定义和生成表，
scripts/ 存放构建脚本，tests/ 存放回归测试，tools/ 存放测试驱动。
asmr.toml 与 asmr.lock 负责声明和锁定依赖。

| 独立 ASMR 库 | 职责 |
| --- | --- |
| [imagecodecs](https://github.com/asmrsh/imagecodecs) | DEFLATE、PNG、Sixel 解码 |
| [compound-text](https://github.com/asmrsh/compound-text) | X11 COMPOUND_TEXT 转 UTF-8 |
| [xkb-lite](https://github.com/asmrsh/xkb-lite) | XKB 键盘映射与 keysym |
| [sfnt](https://github.com/asmrsh/sfnt) | OpenType 字体读取与光栅化 |
| [unicode](https://github.com/asmrsh/unicode) | Unicode 17 布局属性、规范化查询与双向文字排序 |
| [mcp-wire](https://github.com/asmrsh/mcp-wire) | 有界 JSON 编解码、精确 JSON-RPC 请求 ID 和响应编码 |

以上为构建期静态依赖，不引入动态库运行时依赖。

## 内存与性能测量

0.7.1 构建在固定 80×24 X11 空闲测试中的 ASCII、中文和 emoji 内存中位数为 **534 / 1922 / 906 KiB**，分别为原始基线的 **9.84% / 5.63% / 5.69%**。每场景三轮，统计四个终端角色的 PSS + SwapPSS，在像素回读前采集内存。

在实际桌面字体配置下，Hyprland 窗口 mapped 时间的三轮中位数从冷 broker 的 **3659 ms 降到 54 ms**、热 broker 的 **1245 ms 降到 76 ms**。自动后端选择下，0.7.0 使用 XWayland，0.7.1 使用原生 Wayland；此处不包含交互式 shell 初始化与显示器扫描输出。

[完整测量报告](docs/benchmarks/assembly-startup-20261207/README.zh-CN.md)保存全部样本、CPU 与可见延迟、保留的慢响应、功能验证和复测命令。

## 兼容性

从 0.7.0 起，主线只维护汇编实现。原有 Rust 源码、跨平台构建脚本和历史
文档通过 [rust-archive-20261206](https://github.com/LIghtJUNction/ztty/tree/rust-archive-20261206)
标签保留，不再参与新主线的构建。旧版会话不进行内存状态迁移，新版使用
独立的 @ztty-asm-UID 默认 socket。

详细功能与测试见 [运行时文档](docs/assembly.md)。

MIT 许可证。ztty 继续由 LIghtJUNction 维护。
