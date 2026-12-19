# Bootcamp Video Studio

独立的 Flutter Windows 桌面课程编辑器。桌面端负责剪辑、预览和审核；本地 MCP stdio 服务可以查询同一工作区、提出候选编辑或显式保存。两者无需同时运行，不依赖 `foundry-client`，也不会自动把视频或 AI 请求发送到云端。

## 快速启动

需要 Flutter Windows 开发环境（Dart `^3.13.4`）。媒体探测使用本机 `ffprobe`；渲染需要 `PATH` 中的 `ffmpeg` 和 `ffprobe`，以及 `libx264`、AAC、`drawtext` 等相应功能。原生播放使用 media_kit。

在工程根目录运行：

```powershell
flutter pub get
flutter run -d windows
```

默认从当前目录或可执行文件目录向上查找 `data\palantir-bootcamp-videos\manifest.json`。本地 `data/` 不纳入 Git，单独检出源码后需指定课程工作区。**想试写时先复制课程工作区**，用环境变量指向包含 `manifest.json` 的副本，再启动程序：

```powershell
$env:BOOTCAMP_VIDEO_ROOT = 'D:\courses\review-copy'
flutter run -d windows
```

从零创建工作区时，在空目录新建 `manifest.json`，内容可用 `{"lessons":[{"number":1,"slug":"demo","title":"演示课程","videoPath":"videos/demo.mp4"}]}`，再将本地视频放在该目录的 `videos/demo.mp4`。

也可双击 [run.cmd](run.cmd)，或在允许执行脚本的环境中使用 [run.ps1](run.ps1)。脚本用 `-DataRoot` 选择工作区，不传时用项目下的 `data\palantir-bootcamp-videos`。直接使用 Flutter / Dart 命令无需修改 PowerShell 执行策略。

```powershell
.\run.ps1 -Action run -DataRoot D:\courses\review-copy
.\run.ps1 -Action mcp -DataRoot D:\courses\review-copy
.\run.ps1 -Action analyze
.\run.ps1 -Action test
.\run.ps1 -Action build-debug
.\run.ps1 -Action build-release
```

## 桌面工作台

- **模块 / 课程 + 时间**：从左侧选择课程或场景。总时间只累计已知时长；没有可用时长的新课仍有空白编辑空间。已有项目的时长、画布和帧率优先于重新探测的参数，源素材的可用长度单独计算。
- **播放**：点击标尺定位，支持逐帧、循环当前场景、跨课连播。时间码为本课时间，源位置为 `源入点 + 本课时间 − 片段起点`。片段和字幕按左闭右开区间生效，空隙不沿用上一个视频画面。
- **多轨编辑**：视频、图片、文字、字幕、音频轨道共用滚动和缩放。拖中部移动，拖两侧裁剪；按住 `Ctrl` 点击多选。工具栏可复制、锁定、隐藏、吸附、显示全部或聚焦当前场景。锁定防止误改；隐藏的片段不参与播放或渲染。拖动完成才记入一次历史。
- **字幕检索**：`Ctrl+F` 高亮关键词，查看来源文件、相邻字幕、场景与相交标注，点击结果定位。桌面和 MCP 共用同一 SRT / WebVTT 版本，优先读取明确绑定，再查索引和字幕、证据目录。
- **标注与 AI 请求**：在画面上框选，拖动调整位置，拖右下角缩放。检查器内的文字、时间和归一化区域须点击“应用修改”或“生成 AI 请求”才进入时间线。请求保存当时的区域和指令快照；删除标注默认不删除历史请求。

| 快捷键 | 作用 |
| --- | --- |
| `Ctrl+S` | 保存当前课程已应用的修改 |
| `Ctrl+Z` / `Ctrl+Y` 或 `Ctrl+Shift+Z` | 撤销 / 重做，每课独立，最多保留 60 步 |
| `Delete` | 删除选中且未锁定的片段；编辑文本时优先编辑文本 |
| `Ctrl+F` | 打开字幕检索 |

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
dart run bin/bootcamp_video_studio_mcp.dart --root=D:\courses\review-copy
```

`--root` 优先于 `BOOTCAMP_VIDEO_ROOT`。确保与桌面指向同一工作区。标准输出只传逐行 JSON-RPC；MCP Host 配置示例（替换为本机路径）：

```json
{
  "mcpServers": {
    "bootcamp-video-studio": {
      "command": "dart",
      "args": ["run", "bin/bootcamp_video_studio_mcp.dart", "--root=D:\\courses\\review-copy"],
      "cwd": "F:\\foundry\\bootcamp-video-studio"
    }
  }
}
```

**写入规则有变化**：单项编辑默认只暂存在当前 MCP 进程；`bootcamp_apply_edit_plan` 默认只预演。以下是该批量工具的参数示例，非完整 JSON-RPC 请求：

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

- FFmpeg 按任务创建时的时间线合成画面、源入出点、层级、位置、透明度、文字和混音。空隙为黑底。字幕烧录和审核标注需分别启用。缺少所用素材会失败，不会偷偷换回原片。
- 实时预览使用当前最上层视频和叠加元素；多视频叠放及独立音轨混音以渲染后的 MP4 为准。任务记录存于 `video-studio/render-tasks/`，只向 `video-studio/previews/` 写入新的 MP4，不覆盖已有输出。
- 面板关闭后任务继续，可刷新、取消、播放结果。退出桌面时会询问是否取消本窗口的活动任务，不会按其他进程记录中的 PID 强杀进程。渲染中断不等于成功；查看终态和错误后再决定是否重试。

## 验证

```powershell
dart analyze
flutter test --no-pub --reporter expanded
flutter build windows --debug --no-pub
```

Debug 程序位于 `build/windows/x64/runner/Debug/bootcamp_video_studio.exe`，Release 对应 `build/windows/x64/runner/Release/`。FFmpeg 集成测试会检查输出像素和音频，缺少工具时会标明跳过。另有真实 stdio 双进程测试，使用临时工作区。

Windows 实机回归请使用工作区副本：切换场景并播放 → 裁剪后核对源时间 → 缩放、多选、添加图片与标注 → 撤销/重做并检索字幕 → MCP 送审并渲染候选 → 采用、保存、重载。另测 MCP 先保存时桌面的冲突保护、关闭窗口的取消/放弃/保存，最后检查正式文件、草稿和历史是否符合选择。详见 [优化计划与实测记录](plans/studio-optimization-execution.md)。
