# Windows Bootstrap Toolchain

## Scope

`admin/tree/onzoa/toolchain/windows/` 拥有 Windows 构建工具链的身份、载荷、安装、校验与受信执行入口；具体 Rust 与 MSVC 组装由各自子目录拥有。Rule ID 前缀为 `WIN-TOOLCHAIN`。

## Accepted

- **WIN-TOOLCHAIN-001 — 外部下载必须校验。** `admin/tree/onzoa/bootstrap/windows/_/contract.json` 直接声明的下载必须校验其中记录的长度与 SHA-256；Microsoft 清单引用的子载荷必须受清单声明的大小约束，并以清单记录的 SHA-256 校验内容。
- **WIN-TOOLCHAIN-002 — 已安装工具链分层校验。** `contract.json` 的两个 `releaseVersion` 分别选择 `onzoa/toolchain/rust` 与 `onzoa/toolchain/msvc`，Windows SDK 随 MSVC 发布。Bootstrap 独立组装和验证两套 v3 Tool Release，使用各自 `metadata.definitionId` 核对配方，普通复用检查声明的可执行入口路径和文件类型，发布、复用已有槽位建立新版本及显式巡检核对完整文件树。旧 `data.repo/windows.tool` 不参与选择、安装或自动清理。
- **WIN-TOOLCHAIN-003 — 工具链数据不得成为脚本来源。** 工具链技能与 Stage-0 只从 `onzoa` 树内的技能实现目录加载脚本；`admin/tool/_/` 内的工具载荷及 `data.repo` 下的 `windows.stage`、`windows.cache`、`windows.build`、`windows.locks` 与 `windows.logs` 只保存下载物、已安装工具和构建数据，Bootstrap 不得从这些目录加载脚本或执行 `setup_x64.bat`。
- **WIN-TOOLCHAIN-004 — Microsoft 许可非交互接受。** Windows Bootstrap 的 `contract.json` 必须固定 Microsoft Build Tools 许可地址与 `by-bootstrap-invocation` 接受方式；首次获取该工具链载荷前必须输出许可地址，调用 Bootstrap 或选择安装 MSVC 的技能即表示接受，不得弹出交互确认，MSI 必须显式禁止自动重启。
- **WIN-TOOLCHAIN-005 — 工具链技能。** `rust/_make` 与 `msvc/_make` 各自只制备或复用指定组件，`verify` 只读校验对应组件的完整文件树。`_make` 准备两套组件，`run` 只使用已安装的完整工具链，在节点工作目录执行指定工具并保留退出码。

## Open

无。
