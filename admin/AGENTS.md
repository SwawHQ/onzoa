# Admin 用户数据规则

## Scope

本文件适用于 `admin/` 目录，Rule ID 前缀为 `ADMIN-DATA`。

## Accepted

- **ADMIN-DATA-001 — 固定 Admin UserHome。** `admin/` 是 OnzoaRoot 中固定且保留的 Admin UserHome；在源码检出中，`admin/trees/onzoa/` 保存项目源码。Admin 用户的运行目录包含 `trees/` 技能树目录、`tools/` 共享工具库、`host/` Host 版本指针根，并在需要管理其他 Onzoa 用户时使用 `user.lock`。不得把该目录改作普通用户、整体替换或删除。
- **ADMIN-DATA-002 — Admin 独占管理状态写入。** 除 Windows Bootstrap 可以初始安装已验证的构建工具链及其工具载荷，并从已验证 Bootstrap Release 初始安装内置 Tool Release、Admin Host 版本指针与 `admin.exe` 外，只有 Admin Tool 可以安装工具、创建 Onzoa 用户或写入 `admin/` 的其他受管管理状态；Onzoa Host、其他工具的可执行文件与用户 CLI 不得直接写入这些实体。Host 为 Admin 用户调用建立 `admin/runs/<RunId>/` 是对该用户 `runs` 资源空间的运行事实写入，不授予其修改 `trees/`、`tools/`、`host/`、`user.lock` 或 Onzoa 用户生命周期的权限。
- **ADMIN-DATA-003 — 技能树、工具与 Host 指针分离。** `admin/trees/` 只容纳具名技能树，`admin/tools/` 保存不可变 Tool Release 及共享工具载荷，`admin/host/` 只保存 Admin 用户的 Host 版本指针及其写入锁；Onzoa Host 作为 `onzoa/core/host` Tool Release 存放在 `tools/`，不得复制到 `host/`。`admin/trees/core/` Core 技能树的技能声明通过 ToolId、Version 和 executable 选择技能调用的工具，不得保存或推断指向 `admin/` 其他内容的文件系统路径。
- **ADMIN-DATA-004 — 普通用户初始快照。** `admin/user/create` 把调用时完整且已验证的 `admin/trees/core/` 复制为普通用户独立的 `<UserHome>/trees/core/`，把 `admin/host/current.<PlatformTargetId>` 的精确版本复制为该用户自己的指针，并为其安装与当前 `admin.exe` 字节一致的用户 CLI；它不复制 `onzoa` 等其他技能树，共享 `admin/tools/`，不复制工具、不建立 Runtime Release 或基础资源空间，后续也不自动同步双方技能树。

## Open

- **ADMIN-DATA-005 — 其他技能树来源。** 普通用户除 Core 技能树外的其他具名技能树是从默认实例复制、由技能生成还是由用户直接建立，留待第一棵自定义技能树出现后确定；当前创建流程不得预建空模板目录。

## Maintainer Notes

- `admin/trees/core/` 已作为 Core 技能树实体存在；Windows Host 可以按技能声明执行已验证 Tool Release，并为前台单节点执行建立 `admin/runs/<RunId>/` 运行记录和节点工作目录，但资源空间参数、结构化日志、历史 Run 操作和技能组合仍未实现。
