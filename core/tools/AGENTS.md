# Built-in Tools

## Scope

本文件适用于 `core/tools/` 目录，Rule ID 前缀为 `CORE-TOOL`。

## Accepted

- **CORE-TOOL-001 — 内置工具按源码目录归属。** `core/tools/<ToolName>/` 是内置工具的源码目录；内置工具身份由该目录归属确定，不依赖目录名前缀或 Resource 声明。
- **CORE-TOOL-002 — 源码目录不声明运行地址。** `core/tools/` 中 Rust package、模块、函数和资产目录只按作者代码职责组织，不得使用 `skill.toml`、旧 `skill.json`、旧 `swaw-harness.resource.json`、旧 `swaw-harness.facet.json` 或目录位置声明技能树地址；SkillPath 与 ToolId 选择只由 `data/admin/trees/core/` Core 技能树声明。
- **CORE-TOOL-003 — Rust package 显式登记。** `core/tools/` 下具有 `Cargo.toml` 且参与 Core workspace 构建的 Rust package 必须在 `core/Cargo.toml` 的 `workspace.members` 中逐项登记；内置工具身份不得由 Cargo workspace membership 推断。

## Open

无。
