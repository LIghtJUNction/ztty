# 三场景内存优化：阶段性验收

**最新验收见 [stage18 最终报告](stage18.zh-CN.md)：三场景中位数为 534 / 1854 / 902 KiB，全部低于各自原始基线的十分之一。** 正式依赖、完整原生门禁和 GUI 对照已验证；报告同时保留采样修正、失败轮次及偶发延迟长尾。下文保留 stage11b 历史检查点及当时未完成项。

日期：2026-12-07（Asia/Taipei）。此报告保存 stage11b 的可复查检查点，**目标尚未全部完成**。

## 固定目标与结果

用户要求 ASCII、中文和 emoji 三种场景分别降到原始内存的十分之一，同时保持性能。原始基线固定为提交 `13f93690ad06ea4be36c7424243ed8135e29d19e`，不随中间版本更新。

在相同的 80×24 X11 窗口中，验证可见标记后等待 750 ms，统计自有 broker、worker、view、watcher 全进程树的 PSS + SwapPSS。每个场景运行三轮并取中位数，绑定 CPU 2。Xvfb、测量驱动与终端内运行的命令不计入终端进程树。原始数据与单位定义见 [memory-stage11b.json](memory-stage11b.json)。

| 场景 | 固定原始基线（KiB） | 十分之一上限（KiB） | stage11b 三轮中位数（KiB） | 结果 |
| --- | ---: | ---: | ---: | --- |
| ASCII | 5429 | 542.9 | 651 | 未通过，仍超出 108.1 KiB |
| 中文 | 34165 | 3416.5 | 1987 | 通过 |
| emoji | 15929 | 1592.9 | 971 | 通过 |

本次样本的 SwapPSS 均为零。固定内存门禁正确返回失败；中文和 emoji 通过不能替代 ASCII 的独立验收。早先一次 ASCII 639 KiB 快照中的字体文件页 PSS 低于后续样本，本报告不把它作为稳定收益，也不据此宣称达标。

PSS 按共享页的映射数分摊物理内存；它不是 ELF 文件大小或 BSS 虚拟容量。文件页缓存状态、共享映射和调度会影响单次观测，因此保留逐轮原始数据，并区分布局证明与实际驻留页测量。

## 本检查点的改动

- 保留终端单元、历史、字形缓存和协议容量，通过逻辑空行、延迟物化及不重复写入零值，减少尚未使用的数据页。
- 将经常一起访问的小状态放在较少的可写页上，保留原有大缓冲区和链接布局边界；完整检查链接后的符号、段权限和偏移。
- 完整绘制后复用 X11 服务端 pixmap，并正确处理局部上传、短写、EINTR、EAGAIN 和异步发送。空闲时释放确实结束借用的 framebuffer 与解析、光栅、字体临时工作区，下一次使用重新构建。
- 对普通像素混合使用保持逐像素结果的 SSE2 路径；对字形与 Unicode 常用查询减少重复工作，保留彩色字形、组合文本和回退路径。
- 将不常与普通终端绘制一起使用的完整函数放入独立代码段。收益以完整 ELF 与实际进程页为依据，不把静态文件缩减直接算作 PSS。
- 修复 worker 环境引用的生命周期：热重载使用会话拥有的环境数据，不再引用可被后续 JSON 请求覆盖的临时空间。
- 修复会话创建失败的错误码宽度：负的 32 位错误必须正确扩展为 64 位，避免错误值被当作成功指针。错误目录后同名重试已覆盖 TCP 和 Unix 两种传输。
- 增加固定三场景内存门禁、稀疏状态、像素等价、发送恢复、工作区快照、环境热重载和失败恢复回归。

## 正确性验收

[完整 native 报告](native-stage11b.json)记录 **51 个套件通过、零失败、515 个 unittest 测试组**；另外一个可选套件未执行，三项检查按各自条件跳过。全套运行期间源码与二进制身份均保持一致。

可选的 `wayland-scale-native` 需要指定所连接 compositor 的缩放比例，本次未提供该参数。实际 X11、Wayland、XIM/Fcitx5、工作区、插件、SSH、Unix 会话等已启用门禁的结果逐项列在报告中。此前一次 XIM 初始按键检查曾超时，之后原始基线和候选的诊断复测均通过；本次原始断言和超时保持不变，全套也通过。未复现的首次超时不归因于未经证明的产品修复。

## 性能证据与尚未通过的部分

同一组三轮数据还测量 VT 输入处理，包含进程启动和输入传输，并校验字节数与结果校验和。它不代表 GUI 延迟。以下是墙钟吞吐中位数；独立 CPU 时间和每轮数据见 [原始记录](memory-stage11b.json)。

| 语料 | 原始基线（MiB/s） | stage11b（MiB/s） |
| --- | ---: | ---: |
| ASCII | 350.474 | 401.524 |
| 滚动 | 257.941 | 275.663 |
| SGR 样式 | 142.920 | 142.893 |
| 光标移动 | 297.787 | 316.744 |
| UTF-8 | 76.798 | 78.059 |
| 滚动区域 | 88.085 | 89.689 |

SGR 的差异约为 −0.019%；三轮样本不能证明全部负载都更快。

最近一次完整 GUI 筛查来自**较早的 stage9**，不是 stage11b。其[原始记录](gui-stage9-intermediate.json)仅有一轮，包含 60 个活动帧、5 次空闲恢复及每场景 5 个新字形。所有比较的完整窗口像素相同。活动帧 view CPU 时间降低约 39%–44%，但新字形首次可见延迟的 p50 仍比原始基线慢约 0.45–0.56 ms。因此，**本检查点不宣称“性能不减”已经全面通过**。后续必须在同一新版本上复测 GUI 可见延迟、CPU 与内存，不能用不同版本最好的数字拼成验收结果。

## 可执行文件与依赖身份

| 产物 | 字节数 | SHA-256 |
| --- | ---: | --- |
| 固定原始基线 | 690432 | `b89c32d1e6d16cca2ff0747c4c609d82b9df9b515f33d383907f8e6d0afd3670` |
| stage11b | 643760 | `0eeb638c8ac8bd577e35bcaf249252d70995af60d6dbaeea29a1586fd0f40f4d` |
| GUI 中间版本 stage9 | 643760 | `9c9c6e1e37d3fc926f3051d1159abfa166721225336ee2e3c88dd7bce951377f` |

本检查点默认构建使用提交到仓库的 `asmr.toml` 与 `asmr.lock`：sfnt 0.1.3、unicode 0.1.1、xkb-lite 0.1.3，以及未变动的 imagecodecs 0.1.0 和 compound-text 0.1.0。所有锁定下载地址均为正式发布资产，未使用本地路径依赖。sfnt、unicode 和 xkb-lite 的相应源码、版本及索引已经发布；具体归档哈希由锁文件固定。

native 报告的 `source_sha256` 保存所有测试输入身份；报告中的旧 Git HEAD 是运行时尚未提交的父提交，不能单独代表本检查点。此提交保存这些已验证源码、锁文件和文字证据。GUI 测量脚本现保存为 `tools/benchmark_asm_gui.py`，其代码与生成 stage9 数据的脚本相同，仅整理了末尾空行；它不是新加的一项 native 产品测试。

## 复现

先从上述基线提交保留原始二进制，并核对 SHA-256；然后在本检查点按[构建指南](../../assembly.md#build-and-test)同步锁定依赖、构建。以下命令从仓库根目录执行；缺少原生服务或参考库时按原有门禁报错或显式跳过，不能视为通过。

```sh
python3 tools/benchmark_asm_memory.py \
  --binary build/ztty --baseline /path/to/verified-original-ztty \
  --accept-fixed-memory --rounds 3 --cpu 2 \
  --output artifacts/asm/memory-check.json

python3 tools/test_asm_all.py --binary build/ztty --strict --unix \
  --native --wayland-native --ssh \
  --plugins-dir /path/to/built-test-plugins --fcitx /usr/bin/fcitx5 \
  --output artifacts/asm/native-check

python3 tools/benchmark_asm_gui.py \
  --baseline /path/to/verified-original-ztty --candidate build/ztty \
  --trials 3 --frames 60 --warmup 4 --idle-trials 5 \
  --novel-glyphs --cpu 2 --output artifacts/asm/gui-check.json
```

本目录只保存文本报告；ELF、字体、截图、第三方工具与临时实验产物不进入 Git。没有修改系统安装的 `/usr/bin/ztty`。

后续经过完整原生门禁的 [stage16 布局与生命周期检查点](stage16.zh-CN.md) 将三场景中位数降至 565 / 1881 / 933 KiB。ASCII 与首次新字形延迟仍有未完成项，详见该报告。
