# ztty

[English](README.md) · [文档](docs/README.md) · [下载](https://github.com/LIghtJUNction/ztty/releases)

ztty 是支持持久会话、标签页、分屏和 MCP 的原生终端。当前 **Linux x86_64
运行时由手写汇编实现**，使用 ASMR 和 GNU binutils 构建，直接调用 Linux
系统调用、X11 和 Wayland 协议。终端可执行文件不链接任何库。

源码构建版本为 **0.7.0-asm**。macOS、Windows 及较早安装包保留原有 Rust
实现；已发布的 **0.6.6** 归档仍然是原有版本。

## 构建与运行

安装 [ASMR](https://github.com/asmrsh/asmr)、GNU binutils 和系统字体。
验证使用的 ASMR 版本为 **0.10.15**。汇编版构建不需要 Cargo 包、C 编译器、
子模块或联网解析依赖。

```sh
git clone https://github.com/LIghtJUNction/ztty.git
cd ztty
asmr build --release
sh install.sh --from-binary ./build/ztty
./build/ztty --geometry 100x28 -e /bin/bash
```

Linux x86_64 上的 `make build`、`make install` 默认选择汇编版。安装器将指定
文件放入 `~/.local/bin`。系统仍需提供内核、显示服务、字体文件和子进程 Shell。
可选的 SSH 功能调用系统 OpenSSH；显式启用的原生插件在独立进程中运行，
可以有自己的依赖。

如果原有 Rust 会话仍在运行，新程序可使用独立的会话地址：
`ZTTY_SOCKET="@ztty-asm-$(id -u)" ./build/ztty -e /bin/bash`。
其 CLI 和 MCP 客户端使用相同变量，详见
[会话兼容说明](docs/assembly.md#launch-and-sessions)。

## 已实现的能力

- 流式 UTF-8、VT 状态、真彩色、扩展字符簇，以及主屏幕与历史的缩放重排。
- Unicode 17 双向文字、OpenType 排版、轮廓字体和颜色 emoji。
- 直接连接 X11/XWayland、Wayland，两种后端使用同一软件渲染器。
- 标签页、分屏中的独立 PTY，可分离视图与明确的输入控制权。
- Kitty 键盘协议、鼠标报告、括号粘贴、文字选择和异步剪贴板传输。
- X11 XIM 输入法、UTF-8/COMPOUND_TEXT 提交和 Wayland text-input-v3。
- Kitty 图片、Sixel、PNG/zlib 解码、动画和有界图片场景。
- 历史搜索、命令与会话面板、Shell 标记、字体缩放和配置热重载。
- ZUI/1 原生场景，以及显式选择的[文本插件](docs/text-plugins.zh-CN.md)。
- stdio、HTTP/SSE MCP，持久 SSH 会话，以及经过校验的程序热替换。

[汇编运行时说明](docs/assembly.md)列出架构、资源上限和测试范围。渲染由 CPU
完成，窗口保留像素缓存。`renderer=auto` 和 `renderer=software` 使用同一实现；
`renderer=gpu` 明确报错。本次汇编版的目标平台为 Linux x86_64。

## 会话与工作区

使用当前桌面支持的后端启动一个原生窗口：

```sh
ztty --backend x11 --name work -e /bin/bash &
```

原生 Wayland 窗口使用 `--backend wayland`。等待窗口和 Shell 就绪后，再添加
其他会话。下面的命令各自独立执行，每次都先确认目标面板已经显示：

| 已就绪的目标 | 命令 |
| --- | --- |
| `work` | `ztty --tab work --name logs -e /bin/bash &` |
| `work` | `ztty --split-right work --name build -e /bin/bash &` |
| 新打开的 `build` 面板 | `ztty --split-down build --name tests -e /bin/bash &` |

在另一个 Shell 中查看会话：

```sh
ztty list
```

附着命令每次选择一个执行。在已有终端中附着时，先按 Ctrl+] 分离，再执行
其他命令：

```sh
ztty attach work
```

`ztty attach --observe work` 打开观察视图，`ztty mux attach work` 则在当前终端
内附着会话。

每个工作进程持有真实 PTY、子进程、终端模型和有序输入队列。视图通过不可变
会话身份与附着令牌访问这些状态。同一原生窗口中的面板共用显示连接、字体缓存
和保留帧缓冲；隐藏的面板继续读取子进程输出。

MCP 创建的会话和显式分离的会话可以在视图断开后继续运行。普通非持久子进程
保留关闭窗口时的结束策略。观察视图可以搜索、复制，不会自动取得输入权。
关闭会话会等待子进程被实际回收。在已有终端中附着时，Ctrl+] 用于分离。

在原生窗口中执行新建标签页或分屏操作时，会使用来源会话保存的启动环境和
最新上报的工作目录；没有可用目录上报时，使用启动目录，再启动新的 Shell。
`--tab`、`--split-*` 启动命令等待原附着结束，返回已完成子进程的退出码；
显式分离或转移面板时，等待以状态 0 结束。会话槽位复用及兼容的程序热替换
不会覆盖原退出结果。

| 操作 | 默认快捷键 |
| --- | --- |
| 复制 / 粘贴 | Ctrl+Shift+C / V |
| 在捕获鼠标的应用中选择文字 | Shift+拖拽 |
| 搜索 / 命令面板 / 会话面板 | Ctrl+Shift+F / P / S |
| 新建标签页 / 向右分屏 / 向下分屏 | Ctrl+Shift+T / E / O |
| 下一个 / 上一个标签页 | Ctrl+Tab / Ctrl+Shift+Tab |
| 放大 / 缩小 / 恢复字体 | Ctrl+Plus / Minus / 0 |
| 浏览历史 | Shift+PageUp / PageDown 或滚轮 |
| 分离 / 显式接管输入 | Ctrl+Shift+D / G |
| 重载配置 | Ctrl+Shift+R |

## MCP 与 SSH

```sh
ztty mcp
ztty mcp --transport http --host 127.0.0.1 --port 8732

# 持久远端会话需要两台 Linux 机器都安装 ztty。
ztty ssh dev main
ztty ssh ssh://alice@host:2222 build
ztty ssh --list dev
ztty ssh --observe dev build
ztty ssh --terminal dev main
ztty ssh --close dev build
```

MCP 提供会话创建、读取、输入、尺寸调整、关闭和输入权管理。原始字节读取与
语义屏幕读取分别提供，避免工具为了读取文字而复制全部原始输出。
HTTP 监听非回环地址时需要令牌。公共工具参数见[会话协议](docs/sessions.md)。

SSH 使用独立参数传递，主机密钥和认证由 OpenSSH 处理。私有 ControlMaster
目录允许多个面板复用连接。重连访问原有远端工作进程，不会重新执行原始命令；
新建关联面板复用连接配置，创建独立会话。更多用法见[SSH 指南](docs/ssh-sessions.md)。

## 配置与程序热替换

默认配置为 `~/.config/ztty/ztty.conf`，也支持 `$XDG_CONFIG_HOME`。
`--config PATH` 可指定其他文件。

```ini
font = monospace:size=11
window-padding = 16
background = #161a23
foreground = #e1e7f0
background-opacity = 92
renderer = software
```

有效文件变更原子应用，错误配置保留当前状态，命令行字体和插件覆盖项继续生效。
Shell 集成需要主动启用：`ztty shell bash`、`ztty shell zsh`、`ztty shell fish`
或 `ztty shell nu` 输出对应脚本。详见[Shell 集成](shell/README.md)。

```sh
ztty reload --binary /absolute/path/to/new/ztty
```

兼容的汇编运行时可以替换会话进程、PTY 工作进程和原生视图的程序映像，同时
保留 PID、子进程、PTY、输入队列、终端状态、工作区与配置。显示连接和窗口会
重建。目标 ELF 与完整状态在交接前经过校验。运行中的旧 Rust 会话需要保留到
工作结束，不支持直接把 Rust 内存转换成汇编状态。布局快照引用仍然存在的会话，
不用于在重启机器后重新创建进程。
[热替换说明](docs/assembly.md#mcp-ssh-and-executable-reload)列出兼容边界。

活动中的 OSC 52 剪贴板事务需要先完成，再执行热替换。成功交接时，尚未接收
完整的 OSC 52 字符串会被丢弃。

## 测试与性能

```sh
asmr test
./tests/run_test.sh --help
```

先准备[开发测试依赖](docs/assembly.md#build-and-test)，包括带拼音引擎的
Fcitx5。将 `ZTTY_TEST_UCD17` 设为包含固定 Unicode 17 `BidiTest.txt` 和
`BidiCharacterTest.txt` 的目录，再运行完整原生验收：

```sh
./tests/run_test.sh --binary build/ztty --strict --unix --native \
  --wayland-native --ssh --build-plugin-fixtures \
  --fcitx /usr/bin/fcitx5 --unicode-dir "$ZTTY_TEST_UCD17" \
  --output artifacts/asm/acceptance
```

测试采用独立的 Unicode、字体、排版和图片参照，以及私有 Xvfb、Weston、真实
PTY、自有 SSH 测试服务和真实程序替换。测试工具的依赖不进入生产终端。

[2026-12-06 验收与性能报告](docs/benchmarks/assembly-runtime-20261206/README.zh-CN.md)
保存最终原生测试、可执行文件身份、实测数据和复现条件。

`tools/benchmark_asm.py` 在六种 VT 负载上与 `Cargo.lock` 锁定、未经修改的
zterm 比较；计时前逐格核对可见屏幕和光标，每次计时核对读取字节数与规范化
可见单元格的校验值。`tools/benchmark_asm_build.py`
记录完整构建、单对象重编译和无变更构建。报告包含源码与二进制身份，并说明
缓存条件和功能范围。

此前的 [Rust 性能报告](docs/benchmarks/performance-reload-2026-11-20.md)和
[汇编早期预览](docs/benchmarks/assembly-20261206/)保留为历史记录。
其中的体积、渲染器比较和时间数据对应各自的历史版本。

## 原有 Rust 运行时与安装包

原有跨平台实现使用 Rust **1.100.0**、对应平台的系统库及保存的依赖锁：

```sh
cargo run --locked --release --bin ztty -- --font 'monospace:size=12'
```

Rust 实现使用 [zterm](https://github.com/LIghtJUNction/zterm)、
[zgraphics](https://github.com/LIghtJUNction/zgraphics)、
[zinput](https://github.com/LIghtJUNction/zinput)、
[zpty](https://github.com/LIghtJUNction/zpty) 与
[zgpui](https://github.com/LIghtJUNction/zgpui) 等 Project Z 库；汇编目标不依赖这些库。
较早的[配置](docs/configuration.md)、[架构](docs/architecture.md)和
[打包](docs/releasing.md)文档保留 Rust 平台背景。

已发布的安装器和 Arch 包可能仍安装此前的 Rust 发行版。安装本次汇编版应使用
上面的源码构建命令，将生成的文件明确传给 `install.sh`。

MIT © LIghtJUNction
