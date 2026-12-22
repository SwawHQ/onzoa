# Onzoa 开发技能树

## Scope

`admin/trees/onzoa/` 的 `core/_/` 保存 Rust workspace 和协议，`core/<产品>/_/` 保存各自源码，`core/<产品>/_make/` 提供独立制备入口，`bootstrap/` 按宿主平台提供自举技能，`toolchain/` 提供可独立调用的工具链技能。修改 `core/` 下的文件时同时读取 [Core 规则](core/_/AGENTS.md) 和 [内置工具规则](core/_/tools/AGENTS.md)。以下规则约束 Bootstrap，Rule ID 前缀为 `BOOTSTRAP`。

## Accepted

- **BOOTSTRAP-001 — Bootstrap 按宿主平台归属。** 平台实现位于 `admin/trees/onzoa/bootstrap/<platform>/_/`，目录名表达宿主平台而非脚本解释器；当前只建立 `windows`，未来按真实实现增加 `linux`、`macos`，不得预建空 `posix` 或抽象共享层。
- **BOOTSTRAP-002 — 便携构建环境一键编译。** Bootstrap 必须自动获取并设置宿主平台声明的便携构建环境，无需用户预装、配置或交互干预，即可一键编译出启动集合中的工具可执行文件与用户 CLI；Windows 在编译前将 Rust、MSVC 独立安装为 v2 Tool Release，两者不属于 Bootstrap Release。当前 Windows 启动集合包含 Admin、Dev、Helloworld、Host 和用户 CLI，不预建独立管理 CLI 或 GUI 产品。
- **BOOTSTRAP-003 — 配套 executable 统一发布。** Bootstrap 必须把同次构建的启动集合 executable 完整验证后，作为一个 Bootstrap Release 原子发布到 data.repo 的宿主平台发布根；Windows 使用 `data.repo/windows.release/<ReleaseId>/`，再原子更新唯一的 `current.<PlatformTargetId>` 发布指针，不得分别发布或选择这些 executable。
- **BOOTSTRAP-004 — Bootstrap 初始安装内置工具。** 一个完整 Bootstrap Release 验证并选中后，Bootstrap 必须把其中每个工具的可执行文件，包括固定身份 `onzoa/core/host` 的 Onzoa Host，连同 `onzoa.tool.json` 原子安装为 `<OnzoaRoot>/admin/tools/<Publisher>/<Group>/<Tool>/<PlatformTargetId>/<Version>/` 不可变 Tool Release；不得调用 Admin Tool 的旧 `seed` 操作，也不得为 Admin 用户建立 Runtime Release。该路径是源码构建与初始安装边界，运行时的工具安装由 Admin Tool 负责，当前尚未实现。
- **BOOTSTRAP-005 — Windows 双入口共用脚本。** 首次构建由根 `build.cmd` 直接调用 [main.ps1](bootstrap/windows/_/main.ps1)，不依赖已安装的 Onzoa。已有 Host 和 Dev 时，`admin.exe onzoa/bootstrap/windows` 通过 [技能声明](bootstrap/windows/skill.toml) 运行同一脚本。两种入口均从脚本位置定位 OnzoaRoot。

## Open

无。
