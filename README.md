# FrameWeave Studio

**FrameWeave Studio**（简称 **FrameWeave**）是独立的 Flutter Windows 多轨视频编辑器，支持课程剪辑、分层合成、字幕和标注。桌面端负责剪辑、预览和审核；本地 MCP stdio 服务可以查询同一工作区、提出候选编辑或显式保存。两者无需同时运行，不依赖 `foundry-client`，也不会自动把视频或 AI 请求发送到云端。

## 下载 Windows x64 版

在 [Actions → Windows x64](https://github.com/winse/FrameWeave/actions/workflows/windows.yml) 选择一次成功的 `main` 构建，从 **Artifacts** 下载 `FrameWeave-Windows-x64-…`。解压外层文件后，里面是应用 ZIP 和配套的 `.zip.sha256` 文件。用 `Get-FileHash .\FrameWeave-*-windows-x64.zip -Algorithm SHA256` 核对校验值，再把应用 ZIP **完整解压**到新目录。不要单独移动 EXE，旁边的 DLL 和 `data/` 是必需的运行文件。

无需安装 Flutter 或 Dart。若提示缺少 `VCRUNTIME` 或 `MSVCP`，请安装 [Microsoft Visual C++ x64 运行库](https://aka.ms/vs/17/release/vc_redist.x64.exe)。安装包不含课程素材、FFmpeg 和 FFprobe。先按下文准备工作区，再在解压目录运行：

```powershell
$env:FRAMEWEAVE_ROOT = 'D:\courses\review-copy'
.\FrameWeaveStudio.exe
```

使用本地 MCP 时，把宿主的 `command` 设为解压目录中 `FrameWeaveMcp.exe` 的绝对路径，`args` 只需传入 `--root=D:\courses\review-copy`。桌面程序可独立使用。

## 从源码快速启动

需要 Flutter Windows 开发环境（Dart `^3.13.4`）。媒体探测使用本机 `ffprobe`；渲染需要 `PATH` 中的 `ffmpeg` 和 `ffprobe`，以及 `libx264`、AAC、`drawtext` 等相应功能。原生播放使用 media_kit。

在工程根目录运行：

```powershell
flutter pub get
flutter run -d windows
```

默认从当前目录或可执行文件目录向上查找 `data\palantir-bootcamp-videos\manifest.json`。本地 `data/` 不纳入 Git，单独检出源码后需指定课程工作区。**想试写时先复制课程工作区**，用环境变量指向包含 `manifest.json` 的副本，再启动程序：

```powershell
$env:FRAMEWEAVE_ROOT = 'D:\courses\review-copy'
flutter run -d windows
```

从零创建工作区时，在空目录新建 `manifest.json`，内容可用 `{"lessons":[{"number":1,"slug":"demo","title":"演示课程","videoPath":"videos/demo.mp4"}]}`，再将本地视频放在该目录的 `videos/demo.mp4`。

也可双击 [run.cmd](run.cmd)，或在允许执行脚本的环境中使用 [run.ps1](run.ps1)。脚本优先使用 `-DataRoot`，再依次读取 `FRAMEWEAVE_ROOT`、旧变量 `BOOTCAMP_VIDEO_ROOT`，最后使用项目下的 `data\palantir-bootcamp-videos`。直接使用 Flutter / Dart 命令无需修改 PowerShell 执行策略。

```powershell
.\run.ps1 -Action run -DataRoot D:\courses\review-copy
.\run.ps1 -Action mcp -DataRoot D:\courses\review-copy
.\run.ps1 -Action analyze
.\run.ps1 -Action test
.\run.ps1 -Action build-debug
.\run.ps1 -Action build-release
```

## 自动打包

[Windows 工作流](.github/workflows/windows.yml) 在推送到 `main`、推送 `v*` 标签、向 `main` 提交或更新 PR 时运行，也可在 Actions 页面选择 **Run workflow**。工作流使用 Flutter 3.47.5，校验锁文件、格式和静态分析，准备 FFmpeg 与 FFprobe 后运行测试，再构建 Release、编译独立 MCP 服务并检查压缩包。构建产物保留 30 天，不自动创建 GitHub Release。

在已配置 Windows 开发环境的项目根目录，可用 PowerShell 生成同样的 ZIP 和 SHA-256 文件，输出在 `build\dist\`：

```powershell
flutter pub get --enforce-lockfile
flutter build windows --release --no-pub
.\tool\package-windows.ps1
```

## 从旧版升级

- 源码包名为 `frameweave_studio`，更新后先运行 `flutter pub get`，再重新构建 Windows 程序。不要将旧版 EXE 和新版 `data/app.so` 混放。
- 课程 `manifest.json`、`video-studio/` 目录及时间线格式不变，无需重命名或转换课程。若新配置不存在，首次启动会读取旧版布局；调整布局时仅写入 `%LOCALAPPDATA%\FrameWeaveStudio\layout.json`。
- 旧 MCP 入口仍可使用。切换到 `bin/frameweave_studio_mcp.dart` 时，请同步更新宿主中的工具名和授权规则，详见[兼容说明](docs/ai-mcp-direction.md#连接与定位)。

## 桌面工作台

- **窗口与全屏**：双击标题栏或点击最大化按钮可铺满 Windows 工作区，保留任务栏。点击最小化左侧的全屏按钮，或按 `F11`，可让工作台占满当前显示器，隐藏标题栏和任务栏。退出后还原此前的窗口位置、大小或最大化状态。
- **全屏预览**：点击播放栏右端的“全屏预览”，只看当前时间线的合成画面、字幕和标注。按 `Esc` 回到打开预览时的工作台模式，播放进度不会重置。已渲染的 MP4 也可在播放窗口内双击切换全屏。
- **命令面板**：点击标题栏的命令按钮或按 `Ctrl+K`，用操作名、类别或快捷键检索，例如输入“新建 图层”。用 `↑` / `↓` 选择、`Enter` 执行、`Esc` 关闭。灰色命令显示不可用的原因。`F1` 只列出有快捷键的操作。
- **调整面板**：拖动课程栏、素材与属性栏或时间线与主区域之间的分隔线，双击恢复该面板默认大小。用 `Tab` 聚焦分隔线后，方向键每次移动 16 像素，`Home` 重置。拉高时间线可同时看到更多图层。
- **停靠与预设**：顶部四格布局菜单可交换左右面板、将时间线停靠到顶部或底部，单独显隐面板或恢复默认。**剪辑**保留全套面板，**字幕**将属性放左侧，**音频**将时间线移到顶部并加高，**审核**隐藏检查器。应用预设后可继续调整。停靠仅限同一窗口。
- **检查器**：切换“组合 / 素材 / 属性”，点击图层、片段、场景、标注等标题可单独折叠。折叠、换标签和换预设会保留未应用的标注输入，不等于保存。面板大小、显隐、停靠和标签保存在本机 `%LOCALAPPDATA%\FrameWeaveStudio\layout.json`，不写入课程，不占用剪辑撤销记录。
- **素材浏览器**：按名称、路径或类型搜索。可用图片和本地视频显示缩略图，视频取帧需要 `ffmpeg`，失败时回退为类型图标。点击添加到播放头；也可以拖到当前课的同类可见轨道，按提示线位置插入。缺失文件、类型不符和跨课放置不会创建片段。
- **右键操作**：右键素材可查看信息或添加；右键片段可复制、锁定、显隐或删除，点多选组中的片段保留整组选择；右键层名或空轨道可管理图层。
- **消息提示**：保存和导入后在窗口顶部反馈。开始渲染后可关闭任务面板，工作台仍会提示完成、取消或失败。重新打开“渲染预览与任务”查看详细记录。
- **课程搜索**：在左栏输入课号、课程名或场景名，按 `Enter` 打开第一项，或点击场景直接跳到对应课程的时间点。搜索框聚焦时按 `Esc` 清空搜索，不改变播放位置。
- **小屏幕与高缩放**：启动窗口不会超出当前显示器的工作区。空间不足时会收窄侧栏、降低轨道高度，播放栏的“框选标注”改用图标显示。
- **模块 / 课程 + 时间**：从左侧选择课程或场景。总时间只累计已知时长；没有可用时长的新课仍有空白编辑空间。已有项目的时长、画布和帧率优先于重新探测的参数，源素材的可用长度单独计算。
- **播放**：点击标尺定位，支持逐帧、循环当前场景、跨课连播。时间码为本课时间，源位置为 `源入点 + 本课时间 − 片段起点`。片段和字幕按左闭右开区间生效，空隙不沿用上一个视频画面。
- **多轨编辑**：视频、图片、文字、字幕、音频轨道共用滚动和缩放。拖中部移动，拖两侧裁剪；按住 `Ctrl` 点击多选。工具栏可复制、锁定、隐藏、吸附、显示全部或聚焦当前场景。锁定防止误改；隐藏的片段不参与播放或渲染。拖动完成才记入一次历史。
- **字幕检索**：`Ctrl+F` 高亮关键词，查看来源文件、相邻字幕、场景与相交标注，点击结果定位。桌面和 MCP 共用同一 SRT / WebVTT 版本，优先读取明确绑定，再查索引和字幕、证据目录。
- **标注与 AI 请求**：在画面上框选，拖动调整位置，拖右下角缩放。检查器内的文字、时间和归一化区域须点击“应用修改”或“生成 AI 请求”才进入时间线。请求保存当时的区域和指令快照；删除标注默认不删除历史请求。

| 快捷键 | 作用 |
| --- | --- |
| `F11` | 切换工作台全屏；在时间线全屏预览中按下则返回工作台 |
| `Esc` | 退出当前层的全屏预览或工作台全屏；打开对话框时优先关闭对话框 |
| `Ctrl+K` / `F1` | 命令面板 / 快捷键帮助 |
| `Space` | 播放或暂停 |
| `,` / `.` | 上一帧 / 下一帧 |
| `Ctrl+D` | 复制选中且未锁定的片段 |
| `Ctrl+L` / `Ctrl+H` | 切换选中片段的锁定 / 显隐，锁定片段不改变显隐 |
| `Ctrl+S` | 保存当前课程已应用的修改 |
| `Ctrl+Z` / `Ctrl+Y` 或 `Ctrl+Shift+Z` | 撤销 / 重做，每课独立，最多保留 60 步 |
| `Delete` | 删除选中且未锁定的片段；编辑文本时优先编辑文本 |
| `Ctrl+F` | 打开字幕检索 |

### 新建、排序和移动图层

1. 在时间线左上点 **新建图层**，选择视频、图片、文字、字幕或音频。每种都可以建多层；层数超过窗口高度时上下滚动查看。图层按课保存，包括没有片段的空层。
2. 拖动层名左边的六点手柄，或在右边 **⋮** 菜单中上移、下移。不同类型也可以穿插排序，**越靠上的画面越靠前**。可重命名、用眼睛图标隐藏整层，或删除多余空层。每种类型至少保留一层，删除前需先移走或删除片段。
3. 点击层名选定目标，在素材库点击素材即可放到播放头。未指定同类目标时优先使用空闲图层，必要时自动建层。选中已有片段，可在右侧 **所在图层** 切换到同类层；也可多选后用目标层的 **⋮ → 移入所选…片段**。
4. 素材库右上角 **＋** 可导入视频、图片，或新建文字、字幕片段。选中文字或字幕后可再次编辑内容。层序调整、音量修改和片段编辑均可撤销或重做。

### 原声、旁白和背景音乐

- **新课**：优先使用可用的独立旁白，否则识别视频内的音频流，显示为单独的“视频原声”片段。使用独立音频时视频片段自动静音，避免重复播放。已保存的剪辑（包括已清空的时间线）不会自动补回音频。
- **已有剪辑**：选中视频片段，在右侧点 **分离原声**。原声沿用当前时间和源入点，最多保留到音频流的末尾。再次点击 **定位已分离的原声** 可选中对应片段。分离后音频可以单独移动、裁剪、隐藏或删除，不会随画面一起移动。
- **加配乐**：新建并选中音频层，定位播放头，点 **导入音频** 选择 WAV、MP3、M4A、FLAC 等文件，或选择 MP4 等视频只使用声音。导入视频时则会同时加入画面和可用的原声。长素材按本课剩余时间裁切；无已知时长的新课以首次导入的音视频时长起步。
- **混音**：点击音频或视频层可调图层音量，选中片段还可单独调整片段音量。两个音量相乘（例如各 50% 得到 25%），静音任一项即无声。多条音轨会叠加播放；声音过大时可分别调低。隐藏整层也会关闭它的声音。纯音频课程可以直接播放，导出为黑底带声的 MP4。
- 导入与分离只引用本机源文件，不复制或改写素材，也不另存提取后的音频。保存后请保留源文件路径；自动探测音轨与时长需要 `ffprobe`。

## 保存、冲突与恢复

正式文件为 `video-studio/metadata/<两位课程号>-<slug>.json`。读取兼容旧版本和 JSON 尾逗号，写入标准 schema v3，并保留未知字段。每次保存冻结快照，在本课文件锁内检查原始字节的 SHA-256，再写入同目录临时文件、刷新并替换。`studioRevision` 是显示版本号，`studioEdit` 记录基线、来源和操作 ID。

| 工作区内位置 | 何时写入、怎样恢复 |
| --- | --- |
| `video-studio/drafts/<课程>/` | 已应用的编辑停止约 650 ms 后自动保存。重开可比较、恢复或放弃。恢复其他窗口的草稿使用本窗口的独立副本，不接管原文件。过期草稿只可比较。 |
| `video-studio/history/<课程>/` | 替换正式文件前备份旧字节，常规保留最近 10 份。通过“草稿与历史版本”比较，恢复为可撤销的草稿，确认后再保存为新版本。 |
| `video-studio/edit-plans/<课程>/` | 仅在 MCP 显式送审时创建。桌面“审核 MCP 计划”可比较、渲染候选、拒绝或采用为草稿。采用不等于保存。 |
| `video-studio/.locks/` | 桌面与 MCP 共同使用的旁路锁。锁文件存在不代表仍有人占用，不要在编辑时删除。 |

- 另一进程先保存时，旧副本不会覆盖磁盘。桌面可比较差异、保留本地草稿，或明确放弃并重载。没有自动合并；要保留两边的剪辑，先备份本地草稿，再从最新版本重新应用。
- 重载前检查本课，关闭窗口前检查所有未保存的课，可保存、放弃或取消。重载会清空该课的撤销历史。损坏或不支持的正式文件保持只读；保留原件，在工作区副本中恢复。

## 本地 MCP 服务

```powershell
dart run bin/frameweave_studio_mcp.dart --root=D:\courses\review-copy
```

`--root` 优先于 `FRAMEWEAVE_ROOT`。确保与桌面指向同一工作区。标准输出只传逐行 JSON-RPC；MCP Host 配置示例（将 `cwd` 替换为实际项目根目录，`--root` 替换为课程目录；[简版配置](mcp-config.example.json) 假设从项目根目录启动）：

```json
{
  "mcpServers": {
    "frameweave-studio": {
      "command": "dart",
      "args": ["run", "bin/frameweave_studio_mcp.dart", "--root=D:\\courses\\review-copy"],
      "cwd": "F:\\foundry\\frameweave-studio"
    }
  }
}
```

**写入规则有变化**：单项编辑默认只暂存在当前 MCP 进程；`frameweave_apply_edit_plan` 默认只预演。以下是该批量工具的参数示例，非完整 JSON-RPC 请求：

```json
{
  "lesson": 1,
  "operation_id": "review-intro-01",
  "operations": [
    {"type":"create_annotation","start_seconds":1,"end_seconds":3,"x":0.2,"y":0.1,"width":0.3,"height":0.4,"label":"检查对比度"}
  ]
}
```

检查 `before`、`after`、`changes` 和返回的 `plan_id`。若需人审，用同一工具传 `{"lesson":1,"plan_id":"<返回值>","submit_for_review":true}`，再到桌面处理。若已获准直接提交**未送审**的候选，改用 `{"lesson":1,"plan_id":"<返回值>","dry_run":false,"save":true}`。两条路径二选一，不要在传 `plan_id` 时重复传 `operations` 或 `operation_id`。

详见 [20 个 MCP 工具、会话与重试示例](docs/ai-mcp-direction.md)。

## 局部渲染

时间线工具栏按选中片段的最早起点到最晚终点确定范围；未选择时优先用当前场景。也可从标题栏打开“渲染预览与任务”，指定全课、当前场景或任意合法范围（`0 ≤ 起点 < 终点 ≤ 本课时长`）。范围限定的是时间，范围内所有可见轨道仍参与合成。

- 实时预览支持多视频叠放和独立音轨混音。FFmpeg 按创建任务时的图层顺序、源入出点、位置、透明度、文字与音量合成，后续修改不影响已启动的任务。空隙为黑底，缺少所用素材会失败，不会偷偷换回原片。
- 要把字幕片段与外挂字幕写进画面，请勾选“烧录字幕层和外挂字幕”；审核标注单独启用。任务记录存于 `video-studio/render-tasks/`，只向 `video-studio/previews/` 写入新的 MP4，不覆盖已有输出。
- 面板关闭后任务继续，可刷新、取消、播放结果。退出桌面时会询问是否取消本窗口的活动任务，不会按其他进程记录中的 PID 强杀进程。渲染中断不等于成功；查看终态和错误后再决定是否重试。

## 验证

```powershell
dart analyze
flutter test --no-pub --reporter expanded
flutter build windows --debug --no-pub
```

Debug 程序位于 `build/windows/x64/runner/Debug/FrameWeaveStudio.exe`，Release 对应 `build/windows/x64/runner/Release/FrameWeaveStudio.exe`。FFmpeg 集成测试会检查输出像素和音频，缺少工具时会标明跳过。另有真实 stdio 双进程测试，使用临时工作区。

Windows 实机回归请使用工作区副本：切换场景并播放 → 裁剪后核对源时间 → 缩放、多选、添加图片与标注 → 撤销/重做并检索字幕 → MCP 送审并渲染候选 → 采用、保存、重载。另测 MCP 先保存时桌面的冲突保护、关闭窗口的取消/放弃/保存，最后检查正式文件、草稿和历史是否符合选择。详见 [优化计划与实测记录](plans/studio-optimization-execution.md)。
