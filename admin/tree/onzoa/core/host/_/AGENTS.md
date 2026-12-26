# Host

## Scope

本文件适用于 `admin/tree/onzoa/core/host/_/`，Rule ID 前缀为 `CORE-HOST`。

Host 只组合技能调用解析、帮助与变量查询、本地工具检查、Run 建立、进程监督和响应转发。独立 Tool Release 拥有各自的领域行为。

## Accepted

- **CORE-HOST-002 — 当前 Windows 实现只支持批处理调用。** Host 仅接受同一 Windows 登录会话的本机命名管道调用，一次连接只承载一次命令，工具 stdin 固定关闭。工具 stdout、UTF-8 文本 stdout、工具 stderr、退出码和已建立 Run 的 RunId 元数据使用独立响应帧。用户 CLI 和 Host 使用 `ONZO` 标识的 v4 消息帧。请求在 UserHome 与参数计数之间携带本次调用的工作目录绝对路径。Host 按请求解析该路径，不更改进程当前目录。命名管道与 Host 互斥体使用 v7，避免连接到只支持旧技能声明的驻留 Host。
- **CORE-HOST-003 — 调用只来自受信技能声明。** 调用方的工作目录不参与技能和工具选择。Host 通过 `admin/tree/onzoa/core/_/protocol` 分离 SkillTreeId、可选 SkillPath 和 InvocationMethod，`node` 必须在验证非空 SkillPath、目标 `skill.toml`、声明的脚本（如有）和所选 Tool Release 内的入口路径后才建立 Run 与进程。`/.help` 遵循 [CORE-010](../../_/AGENTS.md#accepted)。变量查询遵循 [CORE-012](../../_/AGENTS.md#accepted)。本地工具检查遵循 [CORE-013](../../_/AGENTS.md#accepted)。未知点号选择器必须拒绝，`/.tree`、`/.tree.parent-success`、`/.tree.no-structure` 与 `/.plan` 须明确报告尚未实现，禁止把它们作为真实 SkillPath 处理。
- **CORE-HOST-004 — 工具进程树受 Host 监督。** Windows Host 必须在恢复工具主线程前把进程加入启用 `KILL_ON_JOB_CLOSE` 的独立 Job Object；调用方断开或 Host 退出时不得遗留该调用的工具进程树。
- **CORE-HOST-006 — 普通用户启动受生命周期约束。** 固定 Admin 用户不使用 `user.json`；其他 UserId 的 Host 冷启动前必须读取该 UserHome 根下的严格 `onzoa.user/v1` 记录，并验证 `<OnzoaRoot>/<UserId>.exe` 是名称规范、非 reparse 且长度和 SHA-256 与记录一致，只有身份匹配且生命周期为 `active` 时才可建立命名管道。该检查只确认创建已提交，不构成 SkillPath、工具或管理操作授权。
- **CORE-HOST-007 — Host 拥有单节点 Run 生命周期。** 通过 `CORE-HOST-003` 验证后，Host 生成新的 RunId，按需创建 `run/`，排他建立 Run 根，并在工具启动前建立节点工作目录、写入 `onzoa.run/v3` 的 `run.json`。初始记录为 `running`，固化 RunId、开始时间、技能调用目标、`node` 方法、解析后的 ToolId、精确版本、PlatformTargetId、相对 Tool Release 根的 `toolRelease.executable` 路径、实际文件长度，以及按 Windows UTF-16 code unit 无损编码的实际工具参数（包括已展开的固定参数和可选脚本路径）。记录建立后须先通过独立响应帧返回同一个 RunId，随后以节点工作目录启动工具。工具退出后以同目录暂存文件原子替换完整记录，写入 `completed` 和退出码，监督失败则写入 `failed` 和错误。工具 stdout 与 stderr 保持各自的通道，结构化日志协议留待定义。实现见 [Run 记录](run.rs)。

## Open

- **CORE-HOST-005 — 后台任务与历史运行操作。** 当前只为前台单节点执行保存 `run.json` 和节点工作目录。后台任务查询、跨 Host 重连、历史 Run 选择、重播、重试和保留清理尚未实现，首次真实长任务或历史运行操作出现前不得扩展当前单次连接协议。重播和重试须创建新 RunId 并另行引用来源 Run。

## Maintainer Notes

- 已停用 `CORE-HOST-001`，Host 的职责见本文件 Scope，进程与用户的关系见[根目录核心术语](../../../../../../AGENTS.md#核心术语)。
