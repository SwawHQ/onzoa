# Admin 工具发布规则

## Scope

本文件适用于 `admin/tools/` 目录，Rule ID 前缀为 `ADMIN-TOOL`。

## Accepted

- **ADMIN-TOOL-001 — 工具发布目录。** 一个工具版本的目标发布根固定为 `admin/tools/<Publisher>/<Group>/<Tool>/<PlatformTargetId>/<Version>/`；`Publisher/Group/Tool` 三个规范小写文件系统名称共同组成 ToolId，例如 `onzoa/core/admin`。`_` 是工具载荷池保留名，不得用作 Publisher。ToolId 不得从源码仓库地址、Resource 路径、executable 文件名或目录分片推断。
- **ADMIN-TOOL-002 — 精确版本目录。** `<Version>/` 必须使用不含预发布或构建后缀的 `MAJOR.MINOR.PATCH` 语义化版本；每个已发布版本目录不可变。同一 ToolId、PlatformTargetId 与 Version 不得对应两套不同内容，任何内容变化都必须发布一个尚未使用的新版本。工具发布者独立选择 Version，上游版本可在 v2 清单的 `metadata` 中另行记录。
- **ADMIN-TOOL-003 — 工具发布只前进。** 逻辑版本目录在 `admin/tools/.publish-<process-unique>.tmp/` 暂存。v2 先在 `admin/tools/_/.payload.lock` 协调下按完整 payloadId 复用或原子发布载荷，再验证逻辑清单并原子提交版本目录。两者均须先完整验证，目标必须尚不存在，结束时清理本次暂存。已发布目录即使校验失败也不得覆盖、合并、原地修复或自动删除。
  - `onzoa.tool-payload/v1` 的 `inventory` 覆盖除根清单外的全部普通文件，拒绝 reparse point。payloadId 取 `onzoa.tool-payload/v1`、`platformTargetId=<平台>`、`inventory.sha256=<摘要>` 三行以 LF 连接的无 BOM UTF-8 文本的 SHA-256，无末尾换行。locator 从 7 位开始，碰撞时逐位扩展到 12 位，耗尽时报错。`hint` 只用于排障。
  - `onzoa.file-inventory/v1` 在 Windows 按反斜杠相对路径以 `OrdinalIgnoreCase` 排序并拒绝同名，摘要输入为无 BOM 的 UTF-8，首行为 schema。每个文件按 `path`、`kind`、`target`、`length`、`sha256` 顺序各写一行 `字段名=UTF-8字节数:值`，所有行均以 LF 结束。路径写入前转为 `/`，普通文件的 kind 为 `file`，target 为空，长度用十进制，摘要用小写十六进制。
  - `onzoa.tool/v2` 的 `payload` 必须绑定 locator 与完整 payloadId，并匹配物理清单的平台和内容身份。`executables` 的每个相对路径必须列入本版本 `criticalFiles`，使用 `/` 分段，不得越界。发布和巡检验证全树，选择入口时逐级拒绝 reparse point 并核对目标文件长度和 SHA-256。
- **ADMIN-TOOL-004 — 本地版本选择。** 技能声明的精确版本、`MAJOR.*` 或 `MAJOR.MINOR.*` 只在当前 OnzoaRoot、当前 PlatformTargetId 的已验证稳定版本中选择；模糊版本选择最高匹配版本，不联网下载、不选择预发布版本，也不允许对 major 0 使用模糊版本。Host 版本指针只允许精确版本，并固定选择 ToolId `onzoa/core/host` 与 executable `onzoa-host.exe`，不得复用技能声明的模糊选择能力。
- **ADMIN-TOOL-005 — Git 只跟踪规则。** 仓库只跟踪 `admin/tools/AGENTS.md`；该目录下实际 Tool Release、工具载荷、发布暂存和锁属于生成的 OnzoaRoot 运行资源，必须继续由 `.gitignore` 排除。

## Open

- **ADMIN-TOOL-006 — 版本保留。** 未再被任何 Onzoa 用户技能声明选择的历史版本及无引用的工具载荷如何枚举、保留和清理，留待出现真实磁盘回收需求后确定。

## Maintainer Notes

- Windows Bootstrap 已实现本次构建 Tool Release（包括 `onzoa/core/host`）的物化与清单验证，Host 已能按技能声明选择并执行已安装版本；Admin 的运行时工具安装技能仍未实现。
