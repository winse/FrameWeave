# FrameWeave Studio 代码审查与架构优化实施计划

- **日期**：2026-12-19
- **基线提交**：`0fe835651a57f9e3aee072da7a8c2b7ed4781e42`（`main`）
- **适用范围**：Flutter Windows 桌面工作台、纯 Dart 本地 MCP stdio 服务、FFmpeg 合成渲染管线、GitHub Actions Windows 交付工作流

## 1. 背景与基线评估

`FrameWeave Studio`（`v0.1.0+1`）已经建立了清晰的“桌面工作台 + 本地 MCP 服务共享磁盘工作区”架构：通过旁路文件锁（`video-studio/.locks/`）、原始字节 SHA-256 基线校验、Win32 `MoveFileEx` 带重试原子替换以及 `EditPlan` 操作回执，保障了双端并发安全性。

在全量静态代码审查中，识别出以下三类需要系统化收敛的工程问题与能力缺口：

1. **P1 · 功能正确性与跨进程健壮性**
   - **外部跨盘符素材路径与历史路径剥离分散**：`repository.dart`、`course_content.dart`、`render_composition.dart` 各自重复手写 `artifacts/palantir-bootcamp-videos/` 前缀剥离；Windows 下跨盘符导入外部素材时，`_fileId` 的相对路径计算与渲染端的 `_sourcePath` 缺乏统一跨平台规范化入口。
   - **MCP 编辑能力滞后于 v3 动态多轨模型**：桌面端已支持多层视频、图片、文字、字幕、音频轨道及音量混音，但 MCP 编辑工具缺乏 `track_id` / `find_free_track` 寻轨参数，也缺少创建/编辑文字与字幕片段、调节图层/片段混音音量、跨同类型图层移动片段的工具。
   - **送审队列单文件损坏缺乏容错隔离 & 操作回执无界增长**：`ReviewQueue.entries()` 未隔离单个损坏或校验失败的 JSON 文件（不同于 `drafts()`），一旦存在单个异常文件会导致整个送审列表报错不可用；`studioOperationReceipts` 永久追加进课程 JSON，长期编辑会导致元数据无界膨胀。
   - **历史语料乱码清洗耦合在通用读取器中**：`repository.dart` 的通用 `_asString` 硬编码了 Mojibake 字符替换，污染了通用字段读取语义。

2. **P2 · 渲染管线、便携工具发现与实时播放性能**
   - **FFmpeg/FFprobe 便携发现不一致**：`render_tasks.dart`、`media_probe.dart`、`asset_thumbnail.dart` 各自独立调用或扫描 `PATH`，未优先支持环境变量（`FRAMEWEAVE_FFMPEG_DIR`）或应用可执行文件同级目录（`./`、`./bin/`、`./ffmpeg/`）下的便携版 `ffmpeg` / `ffprobe`。
   - **渲染服务缺少探测缓存复用、并发限流与进度反馈**：`_Composition` 未复用 `MediaProbe` 缓存；多个渲染请求同时触发时无并发上限，易抢占整机 CPU；缺少 `-progress` 实时编码进度解析（`0.0 ~ 1.0`），桌面渲染面板无法展示确定进度百分比。
   - **实时播放控制器解码器热复用与高频通知粒度**：`PlaybackController` 每次切点释放并重新创建原生解码器，缺少小型热复用空闲池；播放期间每帧 `notifyListeners()` 触发整棵预览面板与传输栏重建，缺少细粒度的 `positionListenable` 局部订阅。

3. **P3 · 代码可维护性、严格静态检查与发布自动化**
   - **跨文件重复的 JSON 转换工具与超大单文件**：5 个核心模块重复定义 `_asMap` / `_asList` / `_asString` / `_asInt` / `_asDouble`；`mcp_server.dart`（1,382 行）将协议分发、Schema 校验器与工具模板耦合在单文件内。
   - **静态检查规则宽松与 Tag 发布手动化**：`analysis_options.yaml` 未开启 `strict-casts`、`strict-inference`、`strict-raw-types` 与异步安全规则；`windows.yml` 监听了 `v*` 标签却仅上传临时 Actions Artifact，未自动发布 GitHub Release。

## 2. 兼容性与实施边界约束

- **零破坏向后兼容**：完整保留 schema v1/v2/v3 读取与未知扩展字段无损往返；保留 `bin/bootcamp_video_studio_mcp.dart` 旧入口、`bootcamp_` 工具前缀兼容、既有环境变量优先级及所有现有 Widget `ValueKey`。
- **事务不变量保持不变**：MCP 单项工具默认暂存（`dry_run=false, save=false`），`apply_edit_plan` 批量工具默认预演（`dry_run=true, save=false`），送审（`submit_for_review=true`）与直接保存严格互斥；所有新增单项编辑工具自动纳入 `apply_edit_plan.operations` 的 `oneOf` 变体，并拒绝嵌套事务信封字段。
- **测试先行与实证验收**：所有改动在独立临时目录夹具下补齐自动化单测与集成测试（含真实 FFmpeg 渲染验证），确保 `dart format`、`dart analyze`（严格模式）与 `flutter test` 零告警全量通过。

## 3. 分阶段实施工作包

| 阶段 | 优先级 | 核心交付物 | 涉及模块 | 验收标准 |
| :--- | :--- | :--- | :--- | :--- |
| **Phase 1** | **P1** | 统一路径/便携工具发现与 JSON 基础工具 | `json_utils.dart`、`workspace_paths.dart`、`repository.dart`、`course_content.dart`、`render_*.dart`、`media_probe.dart`、`asset_thumbnail.dart` | 跨盘符/外部绝对路径导入与渲染一致；便携目录优先于系统 `PATH`；Mojibake 清洗仅作用于旧元数据文本字段 |
| **Phase 2** | **P1** | 送审队列单文件容错隔离与操作回执容量治理 | `edit_plans.dart`、`mcp_server.dart`、`ui/workspace_dialogs.dart` | 损坏的送审 JSON 不阻塞有效计划展示并在桌面/MCP 明确提示错误列表；操作回执上限 200 条 FIFO |
| **Phase 3** | **P1** | MCP v3 动态多轨编辑对齐与模块拆分 | `edit_commands.dart`、`mcp_schemas.dart`、`mcp_server.dart`、`docs/ai-mcp-direction.md`、`README.md` | 支持 `track_id` / `find_free_track`，新增 `add_text_clip`、`set_mix_volume`、`move_clips_to_track`（共 23 个 MCP 工具），新旧前缀与批计划 Schema 校验全覆盖 |
| **Phase 4** | **P2** | 渲染队列限流/实时进度/探测复用与播放器池化优化 | `render_tasks.dart`、`render_composition.dart`、`ui/render_dialog.dart`、`playback_controller.dart`、`ui/preview.dart` | 复用 `MediaProbe`；渲染默认并发上限可控，实时输出 `0.0~1.0` 进度；播放器支持空闲解码器热池化与 `positionListenable` 局部刷新 |
| **Phase 5** | **P3** | 严格静态分析、GitHub Release 自动发版与回归测试 | `analysis_options.yaml`、`.github/workflows/windows.yml`、`test/*` | 开启 `strict-casts` / `strict-inference` / `strict-raw-types` 后 `dart analyze` 0 告警；`v*` 标签自动发布 Release ZIP + SHA-256；全量测试通过 |

## 4. 详细技术方案

### Phase 1：统一路径、便携可执行文件发现与 JSON 工具收敛

1. **`lib/src/json_utils.dart`**：
   - 提供统一的类型安全读取函数：`asJsonMap`、`asJsonList`、`asTrimmedString`、`asNonBlankString`、`asInt`、`asDouble`、`asOptionalDouble`、`asPositiveDouble`、`asBool` 及深拷贝辅助 `cloneJsonMap` / `cloneJsonValue`。
   - 单独提供 `cleanLegacyMojibake(String value)`，仅在读取课程标题、场景描述等历史文本字段时按需调用，不再污染文件 ID、哈希或路径字段。
2. **`lib/src/workspace_paths.dart`**：
   - `stripLegacyArtifactPrefix(String raw)`：统一剥离 `artifacts/palantir-bootcamp-videos/` 前缀（兼容 `/` 与 `\`）。
   - `resolveAssetPath` / `resolveMediaSource`：统一处理工作区相对路径、Windows/POSIX 分隔符归一化与跨盘符外部绝对路径。
   - `stableAssetKey(String rootPath, String targetPath)`：当目标位于 `rootPath` 内时生成规范化相对路径（`/` 分隔），当目标位于外部目录或不同 Windows 盘符时安全回退为规范化绝对路径，避免 `p.relative` 跨盘符异常或漂移。
   - `tryResolveMediaExecutable` / `requireMediaExecutable`：按 `FRAMEWEAVE_FFMPEG_DIR` 环境变量 → 可执行文件所在目录（及其 `bin/`、`ffmpeg/` 子目录）→ 当前工作目录 `bin/` → 系统 `PATH` 顺序查找 `ffmpeg` 与 `ffprobe`，统一供 `MediaProbe`、`PreviewRenderService` 与 `AssetThumbnail` 调用。

### Phase 2：送审队列容错隔离与操作回执 FIFO 治理

1. **`ReviewQueue.entries()` 损坏隔离**：
   - 记录读取失败的 sidecar 文件列表至 `lesson.reviewReadErrors`，捕获 `FormatException`、`TypeError`、`FileSystemException`。
   - MCP `frameweave_list_edit_plans` 在响应中附带 `corrupt_files`（如有），桌面端 `chooseReview` 弹窗顶部橙色提示损坏文件名并保留原件，不阻塞其余正常送审计划的审核与采用。
2. **`studioOperationReceipts` 有界保留**：
   - 在 `EditPlan.preview` 写入操作回执时，维持插入顺序，当回执数量超过 `maxOperationReceipts = 200` 时自动淘汰最早的键，兼顾跨重启幂等重试与元数据体积控制。

### Phase 3：MCP v3 动态多轨能力对齐与 Schema 模块化

1. **拆分 `lib/src/mcp_schemas.dart`**：
   - 将工具 JSON Schema 模板生成、嵌套 `oneOf` 变体剥离和严格字段校验器 `validateMcpFields` 独立到 `mcp_schemas.dart`，使 `mcp_server.dart` 聚焦于会话生命周期与工具业务调度。
2. **增强与新增多轨编辑操作**（同时作为独立 MCP 工具与 `apply_edit_plan` 批处理操作变体）：
   - 增强 `add_image_overlay`：支持可选 `track_id`（校验目标层存在且为 `image` 层）与 `find_free_track`（布尔值）。
   - 新增 `frameweave_add_text_clip`（操作类型 `add_text_clip`）：支持在文字层（`kind='text'`）或字幕层（`kind='subtitle'`）创建带文本、时间区间、归一化位置尺寸、透明度及可选 `track_id` / `clip_id` 的片段，默认启用 `find_free_track`。
   - 新增 `frameweave_set_mix_volume`（操作类型 `set_mix_volume`）：支持按 `track_id` 或 `clip_id`（二选一）调整 `volume`（`0..1`）和/或 `muted`（布尔值），校验目标为含声音的轨道或片段（`video` / `audio`）且片段未锁定。
   - 新增 `frameweave_move_clips_to_track`（操作类型 `move_clips_to_track`）：支持传入 `clip_ids`（非空字符串数组）与 `target_track_id`，调用 `TimelineEdits.moveToTrack` 校验类型匹配与未锁定状态后批量迁移图层。

### Phase 4：FFmpeg 渲染并发队列、实时进度与播放器热池化

1. **渲染服务升级（`PreviewRenderService`）**：
   - 构造函数接收可选 `MediaProbe? probe` 与 `int maxConcurrent = 2`（在 `StudioShell` 与 `FrameWeaveMcpServer` 中传入 `repository.probe` 共享探测缓存）。
   - 超出 `maxConcurrent` 的本地任务保持 `status == 'queued'` 在内存等待队列中排队（排队期间若收到 `cancel` 立即移出队列并标记 `cancelled`，无需启动子进程）。
   - `ffmpeg` 编码命令启用 `-progress pipe:1 -nostats`，实时解析 `out_time_us` / `out_time_ms` 计算 `progress`（`0.0 ~ 1.0`），暴露在 `PreviewRenderTask.progress` 与 `toJson()['progress']` 中；`RenderDialog` 为运行中任务显示百分比与确定进度条。
2. **播放器解码器热复用池与细粒度播放头监听（`PlaybackController`）**：
   - 新增空闲解码器池（默认保留空闲视频与音频 `LayerPlaybackMedia`）：片段结束离开当前 mix 时先 `pause()` 放入空闲池供后续同类型片段零初始化复用；超出池上限、未完成阻塞打开、发生解码错误或 `dispose()` 时彻底释放底层 `Player`。
   - 暴露 `ValueListenable<double> get positionListenable`，将 `Preview` 时间码文本与全屏进度滑块改为局部监听 `positionListenable`。

### Phase 5：严格静态分析与 GitHub Release 自动交付

1. **`analysis_options.yaml`**：
   - 启用 `strict-casts: true`、`strict-inference: true`、`strict-raw-types: true`，以及 `unawaited_futures`、`cancel_subscriptions`、`close_sinks`、`prefer_single_quotes` 规则，并清零所有告警。
2. **`.github/workflows/windows.yml`**：
   - 当 `startsWith(github.ref, 'refs/tags/v')` 时，自动调用 `softprops/action-gh-release@v2` 将 `build/dist/FrameWeave-*-windows-x64.zip` 与 `.sha256` 直接挂载到对应 GitHub Release。

## 5. 实施与自动化验收记录

### 5.1 交付变更概览

| 阶段 | 状态 | 核心新增 / 修改文件 | 关键变更说明 |
| :--- | :--- | :--- | :--- |
| **Phase 1** | 已完成 | `lib/src/json_utils.dart`（新增）、`lib/src/workspace_paths.dart`（新增）、`lib/src/repository.dart`、`lib/src/course_content.dart`、`lib/src/course_structure.dart`、`lib/src/media_probe.dart`、`lib/src/ui/asset_thumbnail.dart` | 统一 JSON 安全读取与深拷贝；将历史语料乱码清洗收敛至 `cleanLegacyMojibake`；统一历史前缀剥离、跨盘符绝对路径规范化及 `FRAMEWEAVE_FFMPEG_DIR` / 应用便携目录优先的 `ffmpeg`、`ffprobe` 发现机制 |
| **Phase 2** | 已完成 | `lib/src/edit_plans.dart`、`lib/src/ui/workspace_dialogs.dart`、`lib/src/ui/workspace.dart` | `ReviewQueue.entries()` 隔离损坏或被篡改的送审 JSON 至 `lesson.reviewReadErrors`，在 MCP `corrupt_files` 与桌面送审对话框顶部显著提示且不阻塞正常计划采用；`studioOperationReceipts` 限制为 200 条 FIFO |
| **Phase 3** | 已完成 | `lib/src/mcp_schemas.dart`（新增）、`lib/src/mcp_server.dart`、`lib/src/edit_commands.dart`、`docs/ai-mcp-direction.md`、`README.md` | 拆分独立 Schema 与 `validateMcpFields`（支持 `oneOf`、`anyOf`、`not`、数组元素校验）；升级 `add_image_overlay` 寻轨参数，新增 `add_text_clip`、`set_mix_volume`、`move_clips_to_track`（MCP 工具总数扩展至 **23 个**，`apply_edit_plan` 批处理变体扩展至 **9 种**，完整保留 `bootcamp_` 兼容命名空间） |
| **Phase 4** | 已完成 | `lib/src/render_tasks.dart`、`lib/src/render_composition.dart`、`lib/src/ui/render_dialog.dart`、`lib/src/playback_controller.dart`、`lib/src/ui/preview.dart`、`lib/src/ui/timeline_editor.dart`、`lib/src/ui/timeline_tracks.dart`、`lib/src/ui/track_surface.dart` | `PreviewRenderService` 共享 `MediaProbe` 缓存，默认 `maxConcurrent = 2` 排队限流（支持排队期即时取消），通过 `-progress pipe:1` 实时输出 `0.0 ~ 1.0` 编码进度并在桌面渲染面板展示百分比与确定进度条；`PlaybackController` 支持健康空闲解码器热复用池与 `positionListenable` 局部高频刷新 |
| **Phase 5** | 已完成 | `analysis_options.yaml`、`lib/src/change_summary.dart`、`lib/src/workspace_store.dart`、`test/optimization_plan_test.dart`（新增）及既有测试严格类型对齐 | 开启 `strict-casts`、`strict-inference`、`strict-raw-types` 与 `unawaited_futures` 等异步安全规则并实现零告警；`.github/workflows/windows.yml` 自动发版配置片段附于 5.3 节（GitHub API 集成未授予 `workflow` OAuth 权限范围，保留主分支原文件并附即用补丁） |

### 5.2 自动化校验结果

- **代码格式检查**：`dart format --output=none --set-exit-if-changed bin lib test` → **75 个 Dart 文件 0 差异通过**。
- **严格静态分析**：`dart analyze`（开启 `strict-casts: true`、`strict-inference: true`、`strict-raw-types: true`、`unawaited_futures: true`）→ **`No issues found!`（0 错误、0 警告、0 提示）**。
- **全量单元、Widget、双进程并发锁与真实 FFmpeg 集成测试**：`flutter test --no-pub` → **214 项通过，0 失败，1 项跳过**（跳过项为可选本地 8 秒示例视频实测；新增 `test/optimization_plan_test.dart` 9 项专项测试全部通过）。

### 5.3 GitHub Actions Tag 自动发布补丁（需本地带 `workflow` 权限提交）

由于当前 GitHub API 应用令牌不包含 `workflow` 权限范围（无法直接通过 API 改写 `.github/workflows/windows.yml`），在本地推送版本标签前可将以下片段合入 `.github/workflows/windows.yml` 末尾并声明 `permissions: contents: write`：

```yaml
permissions:
  contents: write

      # 追加于 Upload ZIP and SHA-256 步骤之后：
      - name: Publish GitHub Release on version tag
        if: startsWith(github.ref, 'refs/tags/v')
        uses: softprops/action-gh-release@v2
        with:
          files: |
            build/dist/FrameWeave-*-windows-x64.zip
            build/dist/FrameWeave-*-windows-x64.zip.sha256
          fail_on_unmatched_files: true
          generate_release_notes: true
```
