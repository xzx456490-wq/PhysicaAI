# Physica AI — 沉浸式 AI 虚拟物理实验室

原生 Godot 4.5.2 + GDScript 桌面应用，Forward+ 渲染，Apple Silicon 使用原生 Metal；不使用浏览器、WebView 或 Python 后端。窗口铺满三维场景，**唯一界面是最下方的聊天框**。此发行只开放太阳系；数据、画质、模型连接、存档和报告都在底栏。旧实验源码与存档未删除，新版不加载其他实验。

## GitHub 与 dots 后续开发

此仓库保存源码、最长边不超过4096 px的源纹理、中文计划书、资源许可和精选验收证据。引擎、导出模板、缓存、安装包、个人设置和临时测试存档由`.gitignore`排除；已有本机应用仍保留在原项目的`builds/`，不会因上传而删除。

给 dots 或新的开发聊天：先读 [AGENTS.md](AGENTS.md) 和 [开发交接](docs/DOTS_HANDOFF.md)，再按新机器实际环境安装和验证。不要假设云电脑预装Godot或具有Metal。

```bash
python3 tools/bootstrap_godot.py
python3 tools/dev.py import
python3 tools/dev.py test
python3 tools/dev.py api-test
python3 tools/dev.py run
```

首次 4K 纹理导入需要生成高质量 GPU 压缩与 mipmap；请等待完成。也可用`GODOT_BIN`指定已有的Godot 4.5.2可执行文件。图形与M5验收要求见交接文档；云端headless结果不代替本机渲染验证。

## 启动

macOS：双击 `builds/Physica AI.app`。历史版本曾在 M5 MacBook Pro 24GB 运行；此太阳系版的 M5 和原生触控板验收尚未完成。此构建采用本地 ad-hoc 签名，未做 Apple 公证；分发给其他 Mac 后是否受系统下载隔离影响需要另行验证。

Windows：解压 `builds/PhysicaAI-Windows.zip` 后启动 `PhysicaAI.exe`，必须同时保留旁边的 `PhysicaAI.pck`。已实际导出并检查 PE x86-64 文件格式；**未在 Windows 机器上运行**。需要支持 Vulkan 的桌面显卡、驱动及中文字体。

开发：使用项目内 `.tools/Godot.app` 打开 `project.godot`，或运行 `tools/run.sh`。正式应用不需要安装 Godot、Python 或 Node。

## 视角操作

开场是太阳系总览。左键拖动旋转；Shift＋拖动或中键平移，必要时脱离当前天体；鼠标滚轮或触控板捏合缩放，双指 Pan 事件平移；单击选中，双击或 F 跟随选中天体。H 回总览，Esc 在聊天关闭时解除跟随。暂停时 Alt＋左拖才编辑实际位置。详见[视角操作报告](docs/太阳系视角操作报告.md)。

底栏左侧的小圆齿轮按钮会在聊天框内展开 API 地址、模型名和隐藏的本次会话密钥；只持久化地址和模型。原有 `/连接`、`/密钥`、`/清除密钥` 等命令仍可使用。

## 在唯一聊天框中使用

未连接模型时可以直接输入以下本地命令。它们执行真实工具，但不是大模型自然语言推理。配置模型后，普通自然语言会由模型通过同一工具白名单控制实验。

| 命令 | 用途 |
|---|---|
| `/帮助` | 在聊天框内查看帮助 |
| `/实验 太阳系` | 重置太阳系（不会删除存档） |
| `/聚焦 地球` / `太阳` / `火星` / `木星` / `土星` | 跟随近看天体表面；也可用从0开始的编号 |
| `/近轨` / `/近轨 黄昏` | 近看地球的弧形地平线或昼夜交界 |
| `/日缘` / `/跳过` | 太阳边缘特写 / 结束当前运镜并抵达目标 |
| `/总览` | 按真实天体与已采样轨迹取景，盘面尺寸为展示夸张；近景隐藏轨迹但继续采样 |
| `/画质 节能` / `高` / `超高` | 切换GPU画质，始终保持Forward+ |
| `/暂停` / `/继续` / `/重置` | 控制真实仿真 |
| `/撤销` | 回到最近一次有效实验更改前的状态；最多保留 8 步，仅本次运行 |
| `/速度 0.5` | 时间流速0.1–4倍 |
| `/参数 g_constant 39.4784` | 修改仿真引力常量 |
| `/添加` | 添加一个由引力模型计算的天体 |
| `/数据` | 返回当前实测统计，含单位 |
| `/图表 能量` / `速度` / `距离` | 图表作为聊天框内的实时回复 |
| `/对照 5 0.00001` | 克隆两个当前数值系统，返回真实分离序列、峰值和末态差，原场景不变 |
| `/保存 演示` / `/载入 演示` / `/存档` | JSON实验存档；同名保存会更新该实验文件 |
| `/报告` | 输出中文实测报告和CSV，路径在回复中显示 |
| `/取消` | 取消模型网络等待；已执行的物理操作保留 |

精确修改示例（仍然在同一个聊天框中）：

```text
/工具 {"name":"modify_property","arguments":{"id":1,"property":"mass","value":0.000006}}
/工具 {"name":"spawn_object","arguments":{"position":[0,6,0],"velocity":[1,0,0],"mass":2,"radius":0.35,"shape":"sphere"}}
```

空格暂停，R 重置仿真，F11 全屏，Enter 进入聊天输入；Tab 展开或收起历史。聊天回复在失焦后自动收起，只保留底部输入框。

启动即总览，聚焦运镜可用 /跳过 完成，拖动可接管。撤销恢复本次运行中的物理状态、采样、轨迹与相机；不撤回写出的报告、存档、远程请求或凭据。

## 配置模型（不在聊天外弹出任何界面）

```text
/连接 https://你的服务/v1/chat/completions 服务端模型ID
/密钥
```

`/密钥` 后输入框转为隐藏输入，下一次回车只把密钥放进内存，不回显到聊天、不写入文件；Esc取消。需要支持非流式Chat Completions、`tools`、`assistant.tool_calls` 和 `tool` 消息。地址必须是HTTPS或本机HTTP；例如本地服务可用 `http://127.0.0.1:端口/v1/chat/completions`，密钥可留空。输入完整接口路径，不自动猜测 `/v1`。

切换地址会清除旧内存密钥；`/清除密钥` 可手动清除。只持久化地址和模型名，不使用项目外已有密钥，不自建或购买API账户。

可对已连接的模型说：“先读取当前太阳系的数据，再把编号0的太阳质量改为2倍太阳质量，最后根据采样解释”。实际工具结果会返回模型，所有修改均经过本地白名单、类型、范围及数量校验；不支持执行任意脚本或系统命令。45秒超时、禁止重定向，每次提问最多6个网络轮次、12次工具调用。调用多步工具时，前面已成功执行的修改不会因后续错误自动回滚。

兼容返回 `reasoning_content` 的工具协议：同次提问的多轮工具请求会原样续传该字段，但不会显示或持久化，结束或取消即清空。DeepSeek 的思考模式工具调用按[官方协议](https://api-docs.deepseek.com/guides/thinking_mode/)做了本机夹具测试。

**本次只验证了本机真实HTTP协议夹具，没有连接真实大模型服务。** 夹具是明确编排的测试响应，不冒充AI推理，也不发生收费调用。不同服务的协议兼容性和实际模型能力需要填写后再验证。

## 计算与视觉

以下列出保留的物理代码；除太阳系（行星轨道）外，其他引擎仅用于开发回归，发行版不可选。

- 五天体（太阳、地球、火星、木星、土星）：64位标量位置/速度，带Plummer软化的牛顿N体引力，Velocity Verlet，最大子步长0.002；AU、年、太阳质量。预设为近圆且共面的简化初值，不是天文历表。
- 八字三体：G=1约化单位、等质量近周期初值。
- 双摆：等长等质量、无摩擦点质量模型，RK4，长度1m、质量1kg。两组初始第一角差1e-5rad。
- Lorenz：RK4，无量纲，双轨迹初始x差1e-5；它没有机械能定义，图表展示真实x(t)或状态变化率/分离。
- 刚体：Godot Physics 3D，120Hz，球和立方体，真实碰撞、重力、摩擦、弹性；平动、转动和重力势能均计入。Godot会组合接触双方的弹性系数，因此单物体bounce不是最终碰撞恢复系数。
- 图表最多保留1800条样本，每0.1仿真时间采一次；编辑参数/对象会重新建立能量基线并清空此前统计。图表自动纵轴缩放，接近零的波动不代表物理量发生大幅变化。
- 发行纹理最长边不超过 4096 px，PBR海面/地表、自定义太阳动态表面、日冕、云层、近似单次Rayleigh散射大气、昼夜城市光、带几何遮挡和近似行星投影的土星环、银河、HDR/ACES/泛光，以及GPU面向相机的渐变轨迹带。轨迹顶点来自实际积分，不用预录动画或理想轨道替代物理。
- 星球半径经过夸大，视觉自转、云层和日冕动画是独立美术时钟。它们不改质量、位置、速度或积分结果。天体表面没有着陆级地形细分；大气、日冕和环阴影是渲染近似，不是光谱/磁流体模拟。
- 对照返回含起点与末点的最多11个实测积分节点；峰值在每个子步计算。高天体数量下会拒绝超出预算的同步对照，请缩短时长。
- 不处理天体材料破坏/接触合并、相对论、流体或任意未知物理。近距离引力遭遇不能保证当前固定上界步长始终足够准确；不能把短时能量测试推广为所有配置的精度证明。

## 数据位置

默认macOS：`~/Library/Application Support/PhysicaAI/`；Windows：`%APPDATA%/PhysicaAI/`。`experiments/` 为存档，`reports/` 为Markdown与CSV，`settings.cfg` 仅保存服务地址和模型。暂停的刚体保留用于继续的速度；JSON恢复动力学状态，不承诺恢复物理接触缓存或逐位相同回放；相机和美术时钟不属于动力学存档。

## 工程与复现

`scripts/simulation.gd`为独立计算，`lab.gd`桥接Godot物理与三维交互，`celestial.gd`和`shaders/`负责视觉，`tool_router.gd`验证工具，`ai_client.gd`处理HTTP闭环，`storage.gd`验证存档和输出报告，`main.gd`只建立三维视口与底部聊天框。

```bash
# 在项目根目录执行
.tools/Godot.app/Contents/MacOS/Godot --headless --path . --script tests/core_tests.gd -- --data-dir=res://records/test-user
python3 tools/run_api_tests.py
.tools/Godot.app/Contents/MacOS/Godot --path . -- --desktop-smoke --data-dir=res://records/desktop-user
.tools/Godot.app/Contents/MacOS/Godot --path . -- --visual-test --data-dir=res://records/visual-user
.tools/Godot.app/Contents/MacOS/Godot --headless --path . --export-release macOS
.tools/Godot.app/Contents/MacOS/Godot --headless --path . --export-release Windows
```

画质测试包含三档各6秒的物理暂停近景测量，再进行6秒超高画质+五天体完整仿真；另有原生窗口聊天操作测试。窗口测试会自行退出并在`records/`保存实际截图和JSON结果。`docs/测试与验收报告.md`汇总本机结果和未验证项。

视觉迭代说明：`docs/视觉迭代-v1.md`。图表轴和缺值回归：`python3 tools/dev.py chart-test`。中文原计划及追加要求：`docs/项目计划书.md`。资源署名与许可：`docs/资源与许可.md`。源码、4K 纹理与导出均在此作业目录，没有删除无关课程文件。
