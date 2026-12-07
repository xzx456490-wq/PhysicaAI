# Physica AI 给 dots 的开发交接

本仓库是一份已经在用户 Mac 上运行和测试过的原生 Godot 桌面项目。后续修改以 AGENTS.md、用户新指令、中文计划书及实际测试报告为依据。不要假设 dots 的云电脑与原开发 Mac 具有相同的系统、GPU或应用安装状态。

## 当前项目

- Godot 4.5.2 标准版 + GDScript，无 Python / Web 后端运行依赖。
- 三维场景铺满窗口；唯一应用界面是最下方聊天框。设置、实验控制和图表均留在此框中。
- 真实五天体引力、八字三体、Godot刚体碰撞/摩擦、双摆、Lorenz；实际数据、存档和Markdown/CSV报告。
- Forward+、原生Metal优先、最高 4K 的天体及银河纹理、GPU压缩+mipmap、自定义太阳/日冕/大气/云层/星环/天空/轨迹Shader。
- 模型服务完全可配置，密钥只在当前进程内存。当前验证过的是本机HTTP工具协议夹具，尚未联调真实大模型。

## 用户必须保留的要求

1. 禁止改成网页或Web封装。
2. 不增加顶栏、侧栏、浮动参数/设置窗口或独立图表面板；只保留底部聊天框。
3. 画质是核心验收项，以Universe Sandbox的视觉表现力为参考。禁止以“学生作业”为理由降画质；禁止最终天体用简单纯色球替代。
4. 不把视觉动画当物理；轨迹必须来自真实积分。物理、GPU视觉层和数据统计保持分离。
5. 不购买资源，不硬编码/打印/上传密钥，不删除无关文件。
6. 报告具体运行环境、测试结果和未验证事项；不能把云端Vulkan、headless检查或历史M5数据冒充新的Mac/Metal验收。

## 新电脑准备

先检查系统、架构、GPU以及Godot版本。Godot必须为4.5.2标准版。仓库不携带引擎、导出模板、.godot缓存或builds安装包。

```bash
python3 tools/bootstrap_godot.py
python3 tools/dev.py import
python3 tools/dev.py test
python3 tools/dev.py api-test
```

此开发入口已在原Mac上通过核心和本地HTTP检查；Linux安装分支尚未实机执行，dots应在首次使用时实际验证。

安装脚本只下载官方固定版本到忽略的`.tools/`，使用固定SHA256校验；macOS与Linux x86_64/arm64受支持。若环境已有Godot，可用环境变量`GODOT_BIN`指定其可执行文件。Windows需要自行安装官方Godot并设置此变量。

初次导入最高 4K 的纹理时，会生成高质量BPTC/ASTC与mipmap，需要较多CPU时间。等待完成，不要通过删除贴图、关闭mipmap或换Compatibility来伪造成功。后续未改资源的导入会复用缓存。

网络使用环境配置的代理；仅在确认代理不可用时可显式使用bootstrap的`--direct`。不要读取其他项目的.env或模型密钥。

## 实际三维画面验证

检查实际渲染驱动和GPU支持后再执行：

```bash
python3 tools/dev.py run
python3 tools/dev.py desktop-test
python3 tools/dev.py visual-test
```

图形测试会打开原生窗口、保存截图并自行退出。应在具有实际绘制能力的环境运行；没有GPU或无法绘制时必须说明无法验证画质。帧率统计采用实际完成绘制的帧，而非仅逻辑更新频率。

最终Mac/Metal画质与M5性能，仍应在用户连接的M5 MacBook Pro 24GB复测。云端Linux的测试不能代替这一项。Windows当前只有导出与文件格式检查，未做实机验收。

## 导出

仅在需要构建时下载大体积的官方导出模板：

```bash
python3 tools/bootstrap_godot.py --templates
```

模板位于`.tools/templates/`，供export_presets.cfg使用，同时安装到当前系统Godot的4.5.2.stable标准模板目录，以满足导出器检查。已有不一致文件会保留并报错，不覆盖定制模板。仓库不会上传模板本身。

macOS `.app` 的本地签名/Metal运行检查应在Mac完成。完成修改后使用匹配模板重新导出，而不是把旧builds文件改名当作新版本。

## 代码修改流程

读取现有文档 → 建立针对本次修改的分支 → 实现小步修改 → 运行对应检查 → 提交并打开PR，说明实测结果及局限。后续PR不要自动合并，不强推main。当前首次上传的main是用户已授权的项目基线。

- 动到物理/参数/存档：运行核心测试。
- 动到HTTP/密钥/工具协议：另外运行本地API测试，无需真实密钥或收费服务。
- 动到渲染/界面：保存实际原生截图，检查只有底部聊天框，并重新测真实绘制帧率。
- 保留资源署名`assets/CREDITS.txt`和`docs/texture-manifest.json`。

## 如何描述验收结果

`records/`中的基线结果为2026-12-07本机测试。它们是历史证据，不代表之后改动也通过。新测试输出放在同目录的忽略临时数据中，必要时明确更新被版本管理的最终结果和截图。不要把真实密钥、个人运行设置、损坏存档夹具、缓存或大体积应用构建加入提交。
