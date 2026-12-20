# Windows Bootstrap Toolchain

## Scope

本目录拥有 Windows Stage-0 构建工具链的身份、载荷、安装、校验与受信执行入口；具体 Rust 与 MSVC 组装由各自子目录拥有。Rule ID 前缀为 `WIN-TOOLCHAIN`。

## Accepted

- **WIN-TOOLCHAIN-001 — 外部下载必须校验。** `admin/author/onzoa/bootstrap/windows/contract.json` 直接声明的下载必须校验其中记录的长度与 SHA-256；Microsoft 清单引用的子载荷必须受清单声明的大小约束，并以清单记录的 SHA-256 校验内容。
- **WIN-TOOLCHAIN-002 — 已安装工具链分层校验。** `<OnzoaRoot>/data.repo/windows.tool/<toolchain-locator>/toolchain.json` 必须保存完整 64 字符 ToolchainId、Rust 与 MSVC 安装的完整文件树摘要和关键文件记录；`<toolchain-locator>` 默认使用 ToolchainId 前 7 个十六进制字符，发生完整身份碰撞时逐字符增长且不得超过 12 个字符。普通复用校验关键文件，完整文件树扫描只由显式维护或测试入口触发。
- **WIN-TOOLCHAIN-003 — 工具链数据不得成为脚本来源。** `toolchain-setup.ps1` 与 `toolchain.ps1` 只能从源码目录 `admin/author/onzoa/bootstrap/windows` 加载脚本；`<OnzoaRoot>/data.repo/windows.tool`、`windows.stage`、`windows.cache`、`windows.build`、`windows.locks` 与 `windows.logs` 只保存下载物、已安装工具和构建数据，不得保存供用户或 Bootstrap 加载执行的脚本。
- **WIN-TOOLCHAIN-004 — Microsoft 许可非交互接受。** Windows Bootstrap 的 `contract.json` 必须固定 Microsoft Build Tools 许可地址与 `by-bootstrap-invocation` 接受方式；首次获取该工具链载荷前必须输出许可地址，调用 Bootstrap 即表示接受，不得弹出交互确认，MSI 必须显式禁止自动重启。

## Open

无。
