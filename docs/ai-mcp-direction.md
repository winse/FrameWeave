# FrameWeave Studio｜本地 MCP 编辑与审核

桌面端和 MCP 服务读写同一个课程工作区，但各自保留编辑会话。**读到的时间线、预演候选、桌面草稿和正式版本不是同一份状态。** 推荐先读取课程，预演修改，检查差异和局部视频，再选择送审或直接提交。试写请使用工作区副本，启动方式见 [README](../README.md#本地-mcp-服务)。

## 连接与定位

服务名为 `frameweave-studio`。新入口公布 23 个 `frameweave_` 工具。旧入口 `bin/bootcamp_video_studio_mcp.dart` 仍公布对应的 `bootcamp_` 名称，适用于保留旧工具授权列表的宿主。两者使用相同的参数校验、操作回执和存储格式；新入口也接受旧工具调用。工作区优先级为 `--root` → `FRAMEWEAVE_ROOT` → `BOOTCAMP_VIDEO_ROOT` → 本地默认目录。

- 从项目根目录运行 `dart run bin/frameweave_studio_mcp.dart --root=D:\courses\review-copy`。`--root` 优先于 `FRAMEWEAVE_ROOT`，指向包含 `manifest.json` 的目录。用 `frameweave_list_lessons` 返回的 `workspace` 核对路径。
- stdio 每行一个 UTF-8 JSON-RPC 对象。`initialize` 支持 `2025-11-25` 和 `2026-07-28`，未指定或不支持时回退到前者。可用 `server/discover`、`ping`、`tools/list` 和 `tools/call`。以 `tools/list` 的 `inputSchema` 为参数依据。
- 下文示例均为 `tools/call` 的 `params.arguments`，不是整条报文。读取 `result.structuredContent`，同时检查 `result.isError`；工具报错不一定是 JSON-RPC 协议错误。
- `lesson` 支持编号、数字字符串、slug、完整标题或文件名主干（如 `01-smoke`）。编辑前调用 `frameweave_get_course_timeline`，核对 `lesson.read_only`、`dirty`、`base_revision` 和可用的素材、片段、标注 ID。`duration_seconds=null` 表示没有可信时长，不能把空白编辑区当作真实视频长度。
- 时间使用**本课秒数**，区间为 `[start, end)`；`源时间 = 源入点 + 本课时间 − 片段起点`。矩形采用画布左上角为原点的归一化坐标，不能越界。标注宽高至少 `0.01`，图片宽高至少 `0.05`。

`frameweave_get_course_timeline` 的 `timeline.tracks` 从上到下排列，允许多个同类层。`clips[].trackId` 关联图层 ID，不能用类型或数组下标代替；`zIndex` 只在同层内决定叠放顺序。一个 MP4 可以同时提供静音视频和独立音频片段，不能仅按路径合并素材。预演的 `before` / `after` 摘要中，`track` 表示类型，`track_id` 表示具体图层；视频和音频片段的 `audio_gain` 是计入图层和片段的隐藏、静音和音量后的有效增益。

## 当前工具（23 个）

| 工具 | 用途 |
| --- | --- |
| `frameweave_list_lessons` | 核对工作区，按 `query`、`limit` 查找课程 |
| `frameweave_get_course_timeline` | 读取会话中的时间线和素材，`include_assets=false` 可省略素材 |
| `frameweave_find_assets` | 按类型、关键词过滤素材，默认仅列出存在的文件 |
| `frameweave_search_transcript` | 检索 SRT / WebVTT，返回来源、时间码、邻句和匹配方式 |
| `frameweave_locate_course_content` | 根据字幕上下文、脚本和场景对齐信息给出候选区间 |
| `frameweave_list_edit_plans` | 查询已送审的计划和磁盘修订，不重载会话 |
| `frameweave_apply_edit_plan` | 预演多步操作，或按 `plan_id` 送审、暂存、提交 |
| `frameweave_trim_clip` | 按绝对边界或 `left_by`、`right_by` 裁剪未锁定片段 |
| `frameweave_add_image_overlay` | 用现有图片素材创建带位置、层级、透明度及可选 `track_id` / `find_free_track` 的片段 |
| `frameweave_add_text_clip` | 在文字层或字幕层（`kind=text\|subtitle`）创建带文本、区域、透明度的片段，默认自动寻轨 |
| `frameweave_set_mix_volume` | 按 `track_id` 或 `clip_id` 调节音量（`0..1`）和/或静音状态（`muted`） |
| `frameweave_move_clips_to_track` | 将一个或多个未锁定片段批量迁移到目标同类图层（`target_track_id`） |
| `frameweave_create_annotation` | 创建带时间范围和矩形的标注 |
| `frameweave_update_annotation` | 修改时间、区域、标签、说明、指令或状态 |
| `frameweave_delete_annotation` | 删除标注，默认保留请求；仅 `cascade=true` 同时删除关联请求 |
| `frameweave_create_ai_request` | 记录标注当时的时间、区域和优化指令，不调用远程模型 |
| `frameweave_save_timeline` | 明确保存该课在当前 MCP 会话中的全部编辑 |
| `frameweave_reload_timeline` | 从正式文件重载本课，保护未保存修改 |
| `frameweave_start_preview_render` | 从当前会话或预演候选启动本机 FFmpeg 任务 |
| `frameweave_get_render_task` | 按 `task_id` 查询进度状态、结果路径或错误 |
| `frameweave_list_render_tasks` | 查询工作区渲染历史，支持按 `lesson` 过滤 |
| `frameweave_cancel_render_task` | 按 `task_id` 请求取消，随后查询终态 |
| `frameweave_get_change_summary` | 比较会话基线和当前时间线；`set_baseline=true` 在比较后更新基线 |

字幕检索与桌面共用字幕来源和时间码。默认先做不区分大小写的短语匹配，未命中时才尝试多词或中文词项重叠；`case_sensitive=true` 不做该回退。自然语言定位还会结合 `scriptScenes` 与 `alignmentReview.scenes`，`confidence=heuristic` 只表示候选，不是已确认的剪辑点。

## 一次编辑会改哪里？

| 模式 | `dry_run` | `save` | 影响 |
| --- | --- | --- | --- |
| 预演（批量默认） | `true` | `false` | 在副本上执行，返回候选；不改会话、正式文件或审核队列 |
| 暂存（单项默认） | `false` | `false` | 只改本进程中该课的编辑状态，进程结束后丢失未保存的修改 |
| 提交 | `false` | `true` | 校验版本并保存整份候选；如先前有暂存内容，也包含在内 |

`submit_for_review=true` 是预演时的**显式送审**选项，额外写审核文件，不写正式 metadata。单项工具送审也要传 `dry_run=true`。不能边预演边保存，不能边暂存或提交边送审。旧客户端若依赖单项默认写盘，须改成显式保存。

### 1. 预演批量计划

先确认第 1 课至少有 4 秒，且示例标注 ID 未被占用。调用 `frameweave_apply_edit_plan`：

```json
{
  "lesson": 1,
  "operation_id": "review-intro-01",
  "operations": [
    {"type":"create_annotation","annotation_id":"intro-box-01","start_seconds":1,"end_seconds":3,"x":0.2,"y":0.1,"width":0.3,"height":0.4,"label":"检查对比度"},
    {"type":"create_ai_request","annotation_id":"intro-box-01","instruction":"确认标题与背景的对比度"}
  ]
}
```

`operations` 非空，按顺序执行。`type` 是上述九个单项编辑工具去掉 `frameweave_` 的名称。`lesson`、`operation_id`、`dry_run`、`save`、`submit_for_review` 只能放在批次外层。任一步失败都不会留下半份修改。检查返回的 `before`、`after`、`changes` 和 `operations`，保存返回的 `plan_id` 和 `operation_id`。

### 2. 先看候选视频

在同一进程、同一课、尚未更改基线时，调用 `frameweave_start_preview_render`：

```json
{"lesson":1,"plan_id":"<预演返回的 plan_id>","start_seconds":0,"end_seconds":4,"include_annotations":true,"burn_subtitles":true}
```

用 `frameweave_get_render_task` 查询 `{"task_id":"<返回的 task.id>"}`。渲染会写任务记录和预览文件，但不采用或保存候选。省略 `plan_id` 时渲染当前会话，包含已暂存的修改。

### 3. 送审或直接提交，二选一

**送桌面审核**：调用 `frameweave_apply_edit_plan`，沿用默认预演模式：

```json
{"lesson":1,"plan_id":"<预演返回的 plan_id>","submit_for_review":true}
```

- `submitted=true`、`saved=false` 表示已交给审核队列。候选保存在 `video-studio/edit-plans/<课程>/<plan_id>.json`。送审时 MCP 会话、采用时桌面本课均不能有未保存的编辑，磁盘版本也必须匹配。
- 桌面打开“审核 MCP 计划”，比较差异、渲染候选、拒绝或采用为可撤销的草稿。**采用不等于正式提交**，仍需在桌面保存。已送审的候选须由桌面处理，不再由 MCP 直接提交。
- 用 `frameweave_list_edit_plans` 查询 `{"lesson":1}`。`plans` 按磁盘状态显示 `pending`、`rejected`、`stale` 或 `committed`。桌面显示 `draft` 时，其他进程仍可能看到 `pending`；正式保存操作回执后才会看到 `committed`。
- 返回的 `lesson` 仍描述本地会话。`disk_revision` 是正式文件的当前指纹；`session_stale=true` 表示它已不同于 `lesson.base_revision`。轮询不会覆盖本地暂存内容。

**已获准直接提交未送审的候选**：改用以下 `frameweave_apply_edit_plan` 参数：

```json
{"lesson":1,"plan_id":"<预演返回的 plan_id>","dry_run":false,"save":true}
```

批量调用必须且只能传 `operations` 或 `plan_id` 之一。传 `plan_id` 时不要再传 `operation_id`，也不要重新生成对象。若只想把候选放入当前会话，将上例的 `save` 改为 `false`。

### 另一条路径：单项暂存，再统一保存

以下是独立示例。调用 `frameweave_create_annotation`，省略开关即暂存：

```json
{"lesson":1,"operation_id":"stage-caption-01","start_seconds":1,"end_seconds":2,"x":0.1,"y":0.7,"width":0.8,"height":0.2,"label":"核对字幕位置"}
```

调用 `frameweave_get_change_summary`，参数 `{"lesson":1}`，检查 `changes`、`review_items`。确认本课所有暂存内容都可以写入后，再调用 `frameweave_save_timeline`，参数同样为 `{"lesson":1}`。不要用重放某一条操作代替保存整个会话。

## 重试、冲突与恢复

- `operation_id` 是本课逻辑操作的幂等键。需要重试时由客户端提供非空、最多 200 个 Unicode 码点的 ID，保持操作内容与顺序不变。已应用的 ID 不能改作另一组操作。操作回执随时间线正式保存，重启后仍可识别；未保存会话不具备这种持久性。
- `plan_id` 标识冻结候选，绑定课程、基线修订、会话内容、操作 ID、操作摘要和候选快照。MCP 进程最多缓存 32 个计划；重启或缓存淘汰后，普通候选要重新预演。审核文件独立保留，不是跨进程可直接提交的令牌。
- 编辑返回的 `replayed=true` 表示会话已有该操作，不重复创建对象；`saved=true` 才表示本次写入新版本。原候选仍在缓存且与暂存状态完全相同时，可以重试并显式保存；如果后来又暂存了别的编辑，重试旧操作不会一并提交它们。
- 先处理 `isError=true`。`code=invalid_arguments` 表示字段、类型、范围或开关组合错误；`code=revision_conflict` 带 `expected_revision` 和 `actual_revision`，表示基线冲突。其他错误查看 `error`，例如计划失效、会话已变更、所需素材不存在。
- 冲突时保留原始操作与差异，先核对磁盘版本。`frameweave_reload_timeline` 默认拒绝丢弃暂存内容；仅在明确放弃时传 `{"lesson":1,"discard_changes":true}`。在最新版本上重新检查、预演，不能强行覆盖。已提交的误改可在桌面“草稿与历史版本”中比较，恢复为草稿并另存为新版本。损坏或不兼容的正式文件保持只读。

## 渲染与数据边界

- 默认渲染全课；选段须满足 `0 ≤ start_seconds < end_seconds ≤ 本课时长`。任务冻结时间线，按源入点、图层顺序、位置和透明度合成画面。与桌面实时预览一样，支持多视频和独立音轨，音量按图层与片段相乘后混合。隐藏的层或片段不参与；无画面的区间为黑底，纯音频也可生成 MP4。默认不烧录字幕层、外挂字幕或审核标注。
- 建议省略 `output_path` 自动命名。自定义输出必须是工作区 `video-studio/previews/` 内尚不存在的 MP4，例如 `video-studio/previews/intro-check-01.mp4`。不接受路径穿越、越界链接或覆盖现有文件。
- `queued` / `running` 不是成功。查询至 `completed`、`failed` 或 `cancelled`；失败时看 `task.error`。取消可跨进程请求，须等待所有者确认。`video-studio/render-tasks/` 保留任务历史，重启可查，不表示断点续编。不要按旧记录中的 PID 手工终止进程。
- AI 请求是时间线内的本地历史记录，保存创建时的范围、矩形与指令。修改或清空标注指令不改写旧请求。服务本身不上传视频、不派发模型任务、不发布课程；连接的 MCP 客户端能读取工具返回的本地路径与字幕，请仅向可信客户端开放工作区。

后续可扩展自动遮挡与音画错位检查、可导出的审核包，以及经人工确认后对接交付流水线。这些不属于当前工具能力。
