# Windows Host Bootstrap Adapter

## Scope

本文件适用于 `admin/trees/onzoa/core/host/_make/_/windows/`，Rule ID 前缀为 `WIN-HOST`。

## Accepted

- **WIN-HOST-001 — 只适配 Windows 产品构建。** 本目录只拥有 `admin/trees/onzoa/core/host/_/` 的 Windows Bootstrap 构建 Contract 与 Candidate 生成；通用 Tool Release 初始安装和 Admin Host 版本指针初始化归 `admin/trees/onzoa/bootstrap/windows/_/` 根编排，Host 运行行为归 `admin/trees/onzoa/core/host/_/`。
- **WIN-HOST-002 — Host 工具身份固定。** `contract.json` 必须精确声明 ToolId `onzoa/core/host`、`MAJOR.MINOR.PATCH` 版本与 `onzoa-host.exe`，PlatformTargetId 取自平台 Contract；不得声明 Host 专用 ReleaseId 或另一套发布目录。
- **WIN-HOST-003 — Candidate 只运输 executable。** Host Candidate 只包含 `onzoa-host.exe`，与同次启动构建的其他 executable 一起进入 Bootstrap Release；`onzoa.tool.json` 由共用的 Tool Release 发布过程生成。

## Open

- **WIN-HOST-004 — 活跃 Host 升级。** 当前只定义首次初始化及后续冷启动选择；运行中 Host 的排空、重启、回退和旧版本清理留待真实升级流程实现。
