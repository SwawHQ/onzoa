# Core 领域规则

## Scope

本文件适用于 `admin/tree/onzoa/core/` 目录，Rule ID 前缀为 `CORE`。

## Accepted

- **CORE-001 — 资源空间保存事实数据。** Resource 按事实来源、生命周期与写入权限分属资源空间；基础资源空间包括 `runtime`、`run`、`export` 与 `context`，领域或用户机制可通过技能建立派生资源空间。两类资源空间均采用目录树寻址；`<UserHome>/tree/` 技能树目录、其中的具名技能树和 `<OnzoaRoot>/admin/tool/` Tool Release 根不属于资源空间，也不得保存 Resource 事实数据。
- **CORE-002 — Resource 路径与 SkillPath 各自寻址。** 资源空间以其根下规范化的相对路径寻找 Resource，技能树以其根下规范化的 SkillPath 寻找技能节点；两者不要求相同或镜像。`admin/tree/core/` 是唯一默认 Core 技能树，其他 Onzoa 用户的实例位于 `<UserHome>/tree/core/`；不得另建 ResourceIdentity、ResourceRoute、Listing 或其他地址模型。
- **CORE-003 — 技能节点即调用地址。** 具名技能树中可调用节点也可包含子节点，技能树根不得包含 `skill.toml`。父子目录表达分类、SkillPath 包含关系和技能子树范围，不自动产生执行顺序、显式依赖或失败传播。禁止用通用 `execute/` 子目录、`Operation` 或 `Projection` 类型重复表达可执行性。调用方法由 Host 解释，技能树不得为其建立点号目录或 `.node-facet`。`/.help`、`/.var` 和 `/.sync/check` 可直接作用于技能树根。技能实现目录本身不得是符号链接或 reparse point。
- **CORE-004 — 技能声明有界授予执行权。** 只有调用用户 `<UserHome>/tree/<SkillTreeId>/` 中目标节点的 `skill.toml` 可以选择执行工具。`onzoa.skill/v4` 要求 `schema`、`tool`、`version`、`executable` 和 `arguments`，另可声明 `script`，拒绝其他字段。旧 `skill.json` 不受支持且不得共存。`executable` 使用 `/` 分段，直接指向同一 OnzoaRoot 的已安装 Tool Release 根内的非空普通文件，例如 `bin/cargo.exe`。禁止绝对路径、空段、`.`、`..`、反斜杠、Windows 设备名、短名别名和数据流。执行时逐段拒绝 reparse point，不读取所选工具的清单或计算摘要。Host 版本指针是启动边界的唯一例外，只能选择固定 ToolId `onzoa/core/host`、当前 PlatformTargetId、固定 executable 名称与精确版本，不能授予普通技能调用权。其他文件与可写 Resource 数据不得代替技能声明选择 executable；目录位于 `admin/` 下不构成调用授权。
- **CORE-006 — SkillPath 与实现目录解耦。** 各技能树中的技能声明是 SkillPath 与实现选择的事实来源；每个技能节点直接声明 ToolId 和版本选择，不继承祖先目录的 executable。`admin/tree/onzoa/core/` 中 Rust package、模块和函数的源码层级不得被 Core 协议要求镜像 SkillPath。可选的 `script` 必须是相对本节点 `_/` 的规范路径，以 `/` 分段，使用普通安全名称，不允许 `_make` 等下划线开头的路径段。执行前须逐段验证名称和类型，拒绝符号链接、reparse point 与非普通脚本文件。Host 依次传入固定 `arguments`、已声明的脚本绝对路径（如有）、调用方动态参数，解释器由所选工具提供。资源空间和 Resource 路径的显式传递约定仍留待首个真实样例确定。
- **CORE-010 — 技能树 Help 是有界的只读控制面。** `/.help` 只读取调用所选的技能树范围，跳过技能实现目录，不检查脚本是否已就位。禁止解析 Tool Release、启动工具、建立 Run 或返回 RunId。帮助文档只提供展示信息。
  - 默认深度为 1，调用方可选 1 至 64 层后代。按深度优先和规范 SkillPath 顺序显示完整路径，树根使用 `<SkillTreeId>`，节点使用 `<SkillTreeId>/<SkillPath>`。每个显示节点验证自身文件，仅在请求深度内验证并遍历子目录。
  - 单次最多显示 4096 个节点并检查 4096 个目录。检查预算包括技能树根、解析目标 SkillPath 经过的目录，以及为验证深度边界节点自身文件而识别的直接子目录。任一预算超限须在输出 Help stdout 前失败。
  - 语言仅接受 `en`、`zh`、`zh-CN`，默认 `en`。按所选语言分别尝试 `help.en.md`、`help.zh.md`、`help.zh-CN.md`，其中 `zh-CN` 先回退到 `help.zh.md`，各语言最终回退到默认英文 `help.md`。帮助文件必须是有界、无 BOM 的 UTF-8 普通非 reparse 文件，纯 ASCII 有效。首个非空行是摘要，禁止以保留的 `[run]` 开头。
  - 路径后存在摘要或有效 `skill.toml` 时，追加 1 至 16 个 ASCII 空格，使 `#` 前的字符数成为 16 的倍数。只对完整通过解析的 `skill.toml` 在 `#` 后加 `[run]`，之后显示语言摘要。无摘要且不可调用时只输出路径。
  - Help stdout 使用独立 UTF-8 文本帧。Windows 用户 CLI 向 Console 写 Unicode 并将裸 LF 规范化为 CRLF，向重定向句柄写原始 UTF-8 字节。遍历与文件验证见 [Help 读取](protocol/skill_tree/help.rs)，列表生成见 [Host Help 输出](../host/_/windows/invocation/help.rs)。
- **CORE-011 — 变量声明和解析。** [内置变量](protocol/var.toml) 由编译时嵌入的 `onzoa.var/v1` 声明。自定义变量按 UserHome、技能树根、沿途各级节点依次读取同名普通文件 `var.toml`，近层同名整项覆盖，合并后解析引用。名称由大写 ASCII 字母、数字和下划线组成且不以数字开头，`ONZOA_` 前缀保留。每项可用顶层字符串简写 `NAME = "值"`，或在 `[NAME]` 表中指定字符串 `value`、可选说明 `description` 和可选布尔值 `export`。两种写法均默认导出。关闭导出只限制该变量名的环境注入，不影响查询及其他变量或参数对它的引用。引用只从合并后的变量求值，单条引用链最多包含 32 个变量（含首尾），未知引用和循环引用报错。变量值和技能声明的固定参数支持 `${NAME}`，`$$` 后跟左花括号可转义占位符。动态参数、脚本路径和工具选择字段不展开。导出的值在本次工具进程中生效，不写入 Host 全局环境。
- **CORE-012 — 变量查询。** `.var [NAME]`、`<SkillTreeId>/.var [NAME]`、`<SkillTreeId>/<SkillPath>/.var [NAME]` 只读查询当前作用域的变量及其来源，不枚举系统环境、不要求节点可执行、不选择工具、不创建 Run。尚未确定的运行位置使用占位值预览。变量声明和展开后的参数可见，不应保存凭据。参见[变量使用示例](protocol/var.zh-CN.md)。
- **CORE-013 — 本地工具检查。** `.sync/check` 检查调用用户的全部具名技能树，`<SkillTreeId>/.sync/check` 检查整棵树，`<SkillTreeId>/<SkillPath>/.sync/check` 检查指定节点及其全部后代。只接受路径内的选择器，不接受附加参数。
  - 按树名和节点名称排序，深度优先检查每份 `skill.toml`，单次最多检查 4096 个目录，树根以下最多 64 层。跳过 `_/` 的遍历，仅核对已声明脚本的路径。按单节点运行的规则定位版本及入口，另检查目录和入口拼写、`onzoa.tool.json` 格式、ToolId、平台及精确版本，不计算程序文件摘要、不展开变量、不启动工具、不建立 Run、不下载或修改工具。
  - 每项报告技能路径与解析结果，声明或工具选择失败时继续检查其他技能。全部通过时退出码为 0，存在失败、目标不存在或遍历失败时退出码为 1。空范围显示零项。

## Open

- **CORE-005 — 远端资源挂载。** 远端 Resource 通过显式 mount 进入派生资源空间后，应与本地 Resource 一样使用资源空间目录树寻址，不另建远端专用地址模型；技能如何接收和操作远端 Resource，以及 mount 的物化、同步、离线、身份和凭据边界，仍需由首个真实远端实现确定。
- **CORE-007 — 技能执行范围与子树模式。** 当前执行范围是目标 SkillPath 的单个节点。计划中的子树方法 `/.tree`、`/.tree.parent-success` 和 `/.tree.no-structure` 分别选择普通、强父子顺序和无父子顺序模式。默认的普通模式只采用明确声明的父子顺序，未声明区域中的父节点失败不得阻断没有依赖它的子节点。强父子顺序模式要求所选范围内的可调用父节点成功后其后代才可运行。无父子顺序模式忽略所选范围的结构顺序。分类节点只参与范围和层级组织，所有模式都必须保留显式依赖。目录相邻或同属某祖先不足以形成显式依赖，影响正确性的前置条件必须显式声明。分类与编排共用同一技能树、SkillPath 和 Tool Release 选择机制，工作流不另设目录根、节点类型或发布格式。Issue #59 及首个真实分类批量执行与编排样例将确定声明文件和 schema。
- **CORE-008 — 技能子树执行计划。** 目标中的 Host 必须在子树执行启动任何 Tool Release 前固定参与节点，合并执行模式产生的结构顺序与节点声明的显式依赖，拒绝缺失引用、自我依赖和循环关系，再按有界并发调度。一个节点失败只阻断依赖图中受影响的后续节点，最终汇总各节点的成功、失败、阻断与跳过状态。显式依赖可要求前置节点在本次运行中成功，并可进一步绑定特定产物。未来拓扑渲染器必须复用同一执行计划，`/.plan` 预留给计划预检。同一次子树执行共享一个 RunId，并在其 Run 根中展开全部节点目录。相对依赖、运行产物身份、状态检查、跨树引用和技能子树发布仍未实现。

## Maintainer Notes

- 已停用 `CORE-009`，单节点 Run 的工作目录与记录由 [CORE-HOST-007](../host/_/AGENTS.md#accepted) 统一约束。

- 待办：迁移旧实现时 hard cut `Collection Facet`、`Operation`/`Projection` kind、`ResourceListing` 投影及逻辑 Route 模型，统一改为“资源空间目录树寻址 + SkillPath 调用”；完成前不得声称旧实现已符合本规则。
