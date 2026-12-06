# ztty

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

运行 ztty 即可启动；使用 ztty --backend wayland 可明确选择原生 Wayland。

## 架构

直接使用 Linux 系统调用并实现 X11、Wayland 协议。Release ELF 不链接任何
运行时库；内核、显示服务、字体和 Shell 由系统提供。当前采用 CPU 渲染；
可选原生插件在独立进程中运行。

项目采用 ASMR 标准布局，src/ 存放汇编实现，include/ 存放定义和生成表，
scripts/ 存放构建脚本，tests/ 存放回归测试，tools/ 存放测试驱动。
asmr.toml 与 asmr.lock 负责声明和锁定依赖。

| 独立 ASMR 库 | 职责 |
| --- | --- |
| [imagecodecs](https://github.com/asmrsh/imagecodecs) | DEFLATE、PNG、Sixel 解码 |
| [compound-text](https://github.com/asmrsh/compound-text) | X11 COMPOUND_TEXT 转 UTF-8 |
| [xkb-lite](https://github.com/asmrsh/xkb-lite) | XKB 键盘映射与 keysym |

以上为构建期静态依赖，不引入动态库运行时依赖。

## 兼容性

从 0.7.0 起，主线只维护汇编实现。原有 Rust 源码、跨平台构建脚本和历史
文档通过 [rust-archive-20261206](https://github.com/LIghtJUNction/ztty/tree/rust-archive-20261206)
标签保留，不再参与新主线的构建。旧版会话不进行内存状态迁移，新版使用
独立的 @ztty-asm-UID 默认 socket。

详细功能与测试见 [运行时文档](docs/assembly.md)。

MIT 许可证。ztty 继续由 LIghtJUNction 维护。
