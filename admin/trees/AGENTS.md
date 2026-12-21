# Admin 技能树目录规则

## Scope

本文件适用于 `admin/trees/` 目录，Rule ID 前缀为 `ADMIN-TREES`。

## Accepted

- **ADMIN-TREES-001 — 技能树目录只容纳具名技能树。** `admin/trees/` 是 Admin 用户的技能树目录而不是一棵技能树；其每个直接子目录以 SkillTreeId 命名并形成一棵独立技能树，不得把技能节点或技能声明直接放在本根目录。
- **ADMIN-TREES-002 — Core 身份保留。** Admin 用户使用 `admin/trees/core/`，普通用户使用各自的 `<UserHome>/trees/core/` 快照。`core` 不得用于用户或领域自定义技能树。
- **ADMIN-TREES-003 — 具名技能树使用同一协议。** `admin/trees/onzoa/` 承载 Onzoa 源码与自举技能。各树按 [Core 协议](onzoa/_/core/AGENTS.md#accepted) 选择工具。建议在技能实现目录维护源码与脚本，将需分发和共用的二进制程序发布到 `admin/tools/`。

## Open

- **ADMIN-TREES-004 — 自定义技能树生命周期。** 用户可直接建立具名技能树。自动安装、更新和跨树引用待定。
