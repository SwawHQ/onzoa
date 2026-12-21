# Built-in Tools

## Scope

本文件适用于 `admin/trees/onzoa/_/core/tools/` 目录，Rule ID 前缀为 `CORE-TOOL`。

## Accepted

- **CORE-TOOL-001 — 内置工具按源码目录归属。** 内置工具的源码按职责归入 `admin/trees/onzoa/_/core/tools/` 下的相应子目录。Windows Bootstrap 构建的内置工具由 `admin/trees/onzoa/bootstrap/windows/_/tools/contract.json` 显式声明 ToolId，不得从源码目录名或 Resource 声明推断。
- **CORE-TOOL-002 — 源码目录不声明运行地址。** `admin/trees/onzoa/_/core/tools/` 中 Rust package、模块、函数和资产目录只按代码职责组织，不得使用 `skill.toml`、旧 `skill.json`、旧 `swaw-harness.resource.json`、旧 `swaw-harness.facet.json` 或目录位置声明技能树地址；技能调用时，SkillPath 相对调用用户的 `<UserHome>/trees/<SkillTreeId>/` 寻址，目标节点的 `skill.toml` 按 [CORE-004](../AGENTS.md#accepted) 选择 ToolId。
- **CORE-TOOL-003 — Rust package 显式登记。** `admin/trees/onzoa/_/core/tools/` 下具有 `Cargo.toml` 且参与 Core workspace 构建的 Rust package 必须在 `admin/trees/onzoa/_/core/Cargo.toml` 的 `workspace.members` 中逐项登记；内置工具身份不得由 Cargo workspace membership 推断。
- **CORE-TOOL-004 — Dev 的 Windows PowerShell 入口。** `dev/windows-powershell` 只运行当前用户技能树内按 v3 声明给该入口的 `.ps1`。Dev 从 Windows 系统目录定位 Windows PowerShell，以 `-File` 传入脚本，逐项传递动态参数并返回脚本退出码。禁止从工作目录或 `PATH` 搜索解释器。

## Open

无。
