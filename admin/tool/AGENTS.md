# Admin 工具发布规则

## Scope

本文件适用于 `admin/tool/` 目录，Rule ID 前缀为 `ADMIN-TOOL`。

## Accepted

- **ADMIN-TOOL-001 — 工具发布目录。** 按根规则中的 ToolId 结构直接定位平台版本目录。短名工具省略平台目录，安装和 `.sync/check` 仍须校验清单中的精确 ToolId 和 PlatformTargetId，不扫描其他位置或回退到标准目录。
- **ADMIN-TOOL-002 — 精确版本目录。** `<Version>/` 必须使用不含预发布或构建后缀的 `MAJOR.MINOR.PATCH` 语义化版本；每个已发布版本目录不可变。同一 ToolId、PlatformTargetId 与 Version 不得对应两套不同内容，任何内容变化都必须发布一个尚未使用的新版本。工具发布者独立选择 Version，上游版本可在 v4 清单的 `metadata` 中另行记录。
- **ADMIN-TOOL-003 — 工具发布只前进。** 工具在同一文件系统的受控暂存目录内生成完整文件树和清单，验证后将整个目录一次性原子发布。目标必须尚不存在，结束时清理本次暂存。已发布目录即使校验失败也不得覆盖、合并、原地修复或自动删除。
  - `inventory` 覆盖程序树全部普通文件，只排除根 `onzoa.tool.json`，拒绝 reparse point。
  - `onzoa.file-inventory/v1` 在 Windows 按反斜杠相对路径以 `OrdinalIgnoreCase` 排序并拒绝同名，摘要输入为无 BOM 的 UTF-8，首行为 schema。每个文件按 `path`、`kind`、`target`、`length`、`sha256` 顺序各写一行 `字段名=UTF-8字节数:值`，所有行均以 LF 结束。路径写入前转为 `/`，普通文件的 kind 为 `file`，target 为空，长度用十进制，摘要用小写十六进制。
  - `onzoa.tool/v4` 只接受 `schema`、`tool`、`version`、`platformTargetId`、`inventory` 和可选的 `metadata`。Host 仅允许根目录的 `onzoa-host.exe` 和清单。安装发布和显式完整巡检核对全部文件与 `inventory`。普通技能执行和 `.sync/check` 的检查范围见 [Core 规则](../tree/onzoa/core/_/AGENTS.md#accepted)。
- **ADMIN-TOOL-004 — 本地版本选择。** 技能声明的精确版本、`MAJOR.*` 或 `MAJOR.MINOR.*` 只在当前 OnzoaRoot、当前 PlatformTargetId 的已验证稳定版本中选择；精确版本直接定位目录，模糊版本忽略无关文件和目录并选择最高匹配版本，选中版本异常时不得回退，不联网下载、不选择预发布版本，也不允许对 major 0 使用模糊版本。Host 版本指针只允许精确版本，并固定选择 ToolId `onzoa/core/host` 与 executable `onzoa-host.exe`，不得复用技能声明的模糊选择能力。
- **ADMIN-TOOL-005 — Git 只跟踪规则。** 仓库只跟踪 `admin/tool/AGENTS.md`；该目录下实际 Tool Release、发布暂存和锁属于生成的 OnzoaRoot 运行资源，必须继续由 `.gitignore` 排除。

## Open

- **ADMIN-TOOL-006 — 版本保留。** 未再被任何 Onzoa 用户技能声明选择的历史版本如何枚举、保留和清理，留待出现真实磁盘回收需求后确定。

## Maintainer Notes

- Windows Bootstrap 初始安装本次构建的 Tool Release。后续可用 [Admin 本地导入技能](../tree/core/admin/tool/sync/help.zh-CN.md) 安装已制备的目录，Host 按技能声明选择已安装版本。
