# Admin 技能树目录规则

## Scope

本文件适用于 `admin/trees/` 目录，Rule ID 前缀为 `ADMIN-TREES`。

## Accepted

- **ADMIN-TREES-001 — 技能树目录只容纳具名技能树。** `admin/trees/` 是 Admin 用户的技能树目录而不是一棵技能树；其每个直接子目录以 SkillTreeId 命名并形成一棵独立技能树，不得把技能节点或技能声明直接放在本根目录。
- **ADMIN-TREES-002 — Core 身份保留。** 当前 Core 协议只解释 SkillTreeId 为 `core` 的技能树。Admin 用户使用 `admin/trees/core/`，普通用户使用各自的 `<UserHome>/trees/core/` 快照。`core` 不得用于用户或领域自定义技能树。
- **ADMIN-TREES-003 — 自定义树不自动继承 Core 语义。** 新的 SkillTreeId 必须使用规范小写 ASCII 文件系统安全名称；自定义技能树的允许文件、验证器、解释器和与 Core 技能树的关系必须由首个真实实例确定，目录存在本身不授予 executable 调用能力。

## Open

- **ADMIN-TREES-004 — 自定义技能树生命周期。** 自定义技能树由用户直接建立、由 Tool Release 安装还是由 Admin 管理，以及不同技能树之间如何引用，留待第一棵真实自定义技能树确定；当前不创建示例或占位目录。
