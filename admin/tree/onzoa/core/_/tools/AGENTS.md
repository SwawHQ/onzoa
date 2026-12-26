# Built-in Tools

## Scope

本文件适用于 `admin/tree/onzoa/core/` 目录，Rule ID 前缀为 `CORE-TOOL`。

## Accepted

- **CORE-TOOL-001 — 内置工具按源码目录归属。** 内置工具的源码按职责归入 `admin/tree/onzoa/core/` 下各产品的 `_/`，示例工具留在 `_/tools/templates/`。Windows Bootstrap 构建的内置工具由各产品的 `_make/_/windows/contract.json` 显式声明 ToolId 和发布版本，Helloworld 使用模板内的 `windows/contract.json`，不得从源码目录名或 Resource 声明推断。开发阶段，仓库随附的 Host、Admin、Dev 和 Helloworld 的发布版本与 Core workspace 的包版本保持一致。
- **CORE-TOOL-002 — 源码目录不声明运行地址。** `admin/tree/onzoa/core/` 中 Rust package、模块、函数和资产目录只按代码职责组织，不得使用 `skill.toml`、旧 `skill.json`、旧 `swaw-harness.resource.json`、旧 `swaw-harness.facet.json` 或目录位置声明技能树地址；技能调用时，SkillPath 相对调用用户的 `<UserHome>/tree/<SkillTreeId>/` 寻址，目标节点的 `skill.toml` 按 [CORE-004](../AGENTS.md#accepted) 选择 ToolId。
- **CORE-TOOL-003 — Rust package 显式登记。** `admin/tree/onzoa/core/` 下具有 `Cargo.toml` 且参与 Core workspace 构建的 Rust package 必须在 `admin/tree/onzoa/core/_/Cargo.toml` 的 `workspace.members` 中逐项登记；内置工具身份不得由 Cargo workspace membership 推断。
- **CORE-TOOL-004 — Dev 的 Windows PowerShell 入口。** `dev/windows-powershell` 只运行当前用户技能树内按 v4 声明给该入口的 `.ps1`。Dev 从 Windows 系统目录定位 Windows PowerShell，以 `-File` 传入脚本，逐项传递动态参数并返回脚本退出码。禁止从工作目录或 `PATH` 搜索解释器。

## Open

无。
