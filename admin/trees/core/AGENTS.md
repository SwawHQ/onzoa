# Admin Core 技能树规则

## Scope

本文件适用于 `admin/trees/core/` 目录，Rule ID 前缀为 `ADMIN-CORE-TREE`。

## Accepted

- **ADMIN-CORE-TREE-001 — Admin 当前 Core 技能树。** `admin/trees/core/` 是仓库的唯一默认实例，不另建源码模板。树根和每个可见节点都须提供英文 `help.md` 与简体中文 `help.zh-CN.md` 摘要。两种语言同时提供是内置实例的维护要求。
- **ADMIN-CORE-TREE-002 — 编写技能节点。** 节点目录、技能声明和帮助文件遵循 [Core 的技能树规则](../../author/onzoa/core/AGENTS.md#accepted)。禁止在此实例加入真实点号目录、`swaw-harness.resource.json`、`swaw-harness.executable.json` 或另一套逻辑地址声明。声明示例见 [Helloworld](helloworld/skill.toml)，其字段和版本选择由 [Core 协议解析器](../../author/onzoa/core/protocol/skill_tree/document.rs) 验证。
- **ADMIN-CORE-TREE-004 — 模糊版本显式选择。** `MAJOR.*` 选择本机已验证的最高同 major 稳定版本，`MAJOR.MINOR.*` 选择最高同 major/minor 稳定版本；Core 技能树相同但本机已安装版本不同，解析结果可以不同。要求完全复现的技能声明必须写精确版本。
- **ADMIN-CORE-TREE-005 — 实例修改不承诺整棵树原子性。** Admin 可以修改自己持有的 Core 技能树；本协议不规定多份 `skill.toml` 的整体原子切换、A/B 布局、并发编辑或自动回退。单个技能节点的新调用可在其 `skill.toml` 被原子替换后选择新版本，已经运行的进程继续使用原版本。

## Open

- **ADMIN-CORE-TREE-006 — 创建用户节点与授权。** 普通用户取得的 Core 技能树快照包含 `admin/user/create`，现有调用仍遵循根规则 `REPO-011`。未来限制此操作的调用方由 Issue #55 定义。
- **ADMIN-CORE-TREE-007 — 编排声明随协议落地。** 当前实例没有子树执行策略或依赖声明。按 [Core 的子树执行设计](../../author/onzoa/core/AGENTS.md#open)，在首个真实样例确定这些机制前，不为其增加空目录或占位文件。

## Maintainer Notes

- 已停用 `ADMIN-CORE-TREE-003`，技能声明字段由 [CORE-004](../../author/onzoa/core/AGENTS.md#accepted) 统一约束。

- 维护内置 Core 技能树时，使用 `core/.help [depth] [--language en|zh|zh-CN]` 检查路径和帮助摘要。新节点须在其能力实现并通过验证后才加入此实例。
