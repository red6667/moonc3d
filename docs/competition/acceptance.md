# 工程验收方法

本文件给出可复现方法，不代替赛事官方审核。精确发布提交的远端结果以相应 GitHub Actions 和 Release 为准。

| 要求 | 文件/可复现验证 |
| --- | --- |
| MoonBit 主要实现，编译器不低于 1.0.0-rc1 | 根 *.mbt、moon.mod；CI 固定 1.0.0-rc3+59b6157b9 并打印版本 |
| 公开仓库与真实历史 | GitHub main、`git log --reverse`、`python scripts/audit.py` |
| 核心可用 | reader/writer/操作模块，四个 examples，独立兼容性脚本 |
| 完整中文 README | 根 README：目标、精确安装、完整可运行例子、API、命令、限制 |
| CI 检查/构建/测试 | .github/workflows/ci.yml 四后端矩阵，严格 warning gate |
| 可运行例子 | examples/ingest、edit、export、quickstart，均含实际断言 |
| 核心测试 | 根 *_test.mbt、*_wbtest.mbt，当前工作树共 78 个 test block（含多步刻度、锁标志、独立参数、模拟均值及残差溢出） |
| 模块发布与外部消费 | 对照精确版本的 MoonCakes manifest、源码包摘要与新建无凭据消费者；按下文命令安装、检查并运行 |
| OSI 许可证/归属 | LICENSE（MIT）、THIRD_PARTY.md、保留 py-c3d MIT 许可证 |

## 测试语义

正常/错误路径包括二进制边界、linked parameter 偏移、字节序、浮点/整数点、packed residual/camera、signed/unsigned 模拟校准、头部与参数冲突、同步裁剪、通道顺序、单位/刚体变换、CSV 引号和缺失值、JSON 错误、残差可表示性和保留元数据。640 次单字节变异回归要求不 panic，不作为随机安全证明。

`python scripts/differential.py` 固定 py-c3d 提交、校验每个文件 SHA256，以六组合成 fixture 对比读取和独立反读。包含非默认通道/全局 scale、offset、采样比、缺失点和原始帧号；有效数值容差 1e-6。MIPS 来自 Python 转换，不等于真实硬件样本。`python scripts/cli_smoke.py` 实际启动 Node：4 个成功操作、3 个非法 JSON 请求、1 个缺参数，检查上述 8 个进程的 JSON 与退出码；另以二进制参数变体检查部分标签、命名冲突、重复/空白名称、默认重写及反读。

## 源码量与提交审计

`scripts/audit.py` 只统计根非测试 *.mbt，排除 tests、examples、cmd、脚本、生成接口、文档、fixture。输出物理行及非空行。主要模块分别处理二进制、布局/参数、采样解码、写出、编辑、序列、质量、CSV 和宿主协议，不靠生成静态内容扩充。

历史按提交路径和差异人工复核：从有界二进制到规范写出、编辑、导出、独立验证、安全修复及 CI，每一步都有可区分工程作用。非空提交仅是自动筛查，不能机械视为有效提交。前 23 个提交均对应实际能力或回归修复；最终计数可从 audit 输出复现。

## 0.2.2 修复与验证（2026-12-05）

此节记录 0.2.2 的本地修复验证，不代表官方验收。远端发布状态须另行核对该版本的 GitHub Actions、Release 和 MoonCakes manifest；公开 0.2.1 的历史结果不能代替本版本验证。

49 个测试在 wasm-gc、wasm、JavaScript、Native 四后端各自全部通过，严格 check 与 build 通过；四个完整示例在四后端运行通过。Native 使用本机 WSL Ubuntu、GCC 13.3 与同版 Linux MoonBit 配套工具链；Windows MinGW 的官方运行时存在 SO_REUSE_MULTICASTPORT 头文件兼容问题，不宣称 Windows Native 通过。

针对模拟校准新增 9 个 test block，覆盖 Intel/DEC/MIPS、整型/浮点、unsigned OFFSET、分段数组、缺失/空/类型错误/NaN/零系数及零模拟通道。修复前独立二进制样本能在缺失校准时产生错误幅值，或在零通道保留闲置 RATE/子帧数时被错误拒绝；修复后要求有效校准，ANALOG:USED=0 时忽略闲置 ANALOG 参数，同时保留结构和通道计数校验。读取、验证、单帧和重写入口均有回归。


`python scripts/calibration_smoke.py` 通过独立 Python 二进制修改器构造 132 个变体，实际启动 546 次 CLI 子进程，检查 read、rewrite、points_csv、analog_csv 的 JSON 与退出码，验证缺失校准不再输出假成功、无模拟通道保留真实点数据且可重写。另行通过 6 组固定 py-c3d 差分及独立反读、8 个原有 CLI 进程契约、README 提取样例的外部消费者验证。

本轮再次对官方 Sample01 的 Intel/DEC/MIPS × int/float 六份样本（各 450 帧）逐帧与固定 py-c3d 比对；有效点坐标/残差/相机掩码、无效点残差标识与校准模拟数据通过（rtol=1e-6、atol=1e-4）。另由 py-c3d 独立读取本库六种 processor/storage 写出结果。官方样本仅在仓库外测试，未将许可不明确的原始数据加入发布包。这些本地实际样本对照不是 CI 中的六组合成 fixture 差分。

## 发布后验证

发布前执行全部本地严格门禁、文档快速开始、申报书与完整历史隐私扫描、真实 ZIP 内容清单；推送后要求相同提交的实际 CI 绿色，再创建匹配 tag/Release 并上传发布包。随后检查精确版本公开 manifest/README/源内容，并在无账号凭据、无旧依赖缓存的独立消费者目录执行精确安装、检查及运行。未完成这些不能报告全部交付完成。
