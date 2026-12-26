# Onzoa 仓库规则

## Scope

本文件适用于整个仓库，Rule ID 前缀为 `REPO`。

## 核心术语

- **OnzoaRoot**：Onzoa 实例的根目录；在源码检出中为仓库根，复制发布后为可独立运行的实例目录根，直接保存用户 CLI（`<OnzoaRoot>/<UserId>.exe`）、UserHome（`<OnzoaRoot>/<UserId>/`）及其发布运行资源。源码检出中，Onzoa 自身源码和 Stage-0 Bootstrap 随 Admin 用户的 `onzoa` 技能树维护。
- **data.repo**：源码仓库专用的 Bootstrap 数据目录，固定为 `<OnzoaRoot>/data.repo`。
- **Admin Tool**：名为 `onzoa-admin.exe`、负责用户创建、生命周期管理和本地工具安装的内置工具；Windows Bootstrap 从完整且已验证的 Bootstrap Release 初始安装该 executable 的 Tool Release，不再调用旧 `seed` 操作。当前支持 `admin/user/create` 和 `admin/tool/sync`，尚未实现 Onzoa 用户授权；包括普通用户在内的任何当前本机会话调用方只要其技能树选择该工具，均不会被工具特殊拒绝。
- **Onzoa 用户（User）**：由 Admin Tool 创建和管理的 Onzoa 内部逻辑运行身份；它不是 Windows/Linux 用户账户或操作系统安全主体，同一操作系统用户可以拥有多个 Onzoa 用户。固定 Admin 用户是管理根，其他 Onzoa 用户均由 Admin Tool 创建；当前 Onzoa 用户之间没有访问权限隔离。
- **UserId**：Admin Tool 为一个普通用户验证的文件系统名称，最多 16 个字符；同时用作 `<OnzoaRoot>/<UserId>.exe` 的文件名和 `<OnzoaRoot>/<UserId>/` UserHome 的目录名。`admin` 固定属于 Admin 用户，不得作为普通 UserId。
- **UserHome**：与一个 Onzoa 用户唯一绑定的目录根，固定为 `<OnzoaRoot>/<UserId>/`。普通用户的初始 UserHome 由 Admin Tool 建立，包含 `user.json`、创建时复制的 `tree/core/` Core 技能树快照和 `host/` Host 版本指针根；基础资源空间仍按需建立。
- **用户记录（User Record）**：普通用户 UserHome 根下固定名为 `user.json` 的严格版本化 JSON 文件；当前 schema 为 `onzoa.user/v1`，绑定规范 UserId、用户 CLI 长度与 SHA-256，并以 `creating` 或 `active` 表示创建生命周期。未知 schema、未知字段、身份不匹配或非 `active` 状态不得作为已创建用户启动 Host。固定 Admin 用户由 Bootstrap 初始化，不使用该记录。
- **用户 CLI**：Bootstrap Release 中通用文件名为 `user.exe`、安装后位于 `<OnzoaRoot>/<UserId>.exe` 的小型 console executable；它从自身文件名确定 UserId，读取该用户的 Host 版本指针，冷启动 Admin 用户共享的 Host Tool Release，并以本机命名管道转发一次批处理技能调用。它不解析技能树或工具清单；除固定身份 `onzoa/core/host` 外不得选择或启动其他工具。对已建立 Run 的调用，它把 Host 的独立 RunId 响应帧显示为标准错误上的 `[RUN] <RunId>`，不把该行混入工具标准输出。Windows Bootstrap 把它初始安装为 `<OnzoaRoot>/admin.exe`，Admin Tool 在创建普通用户时以相同字节安装对应 `<UserId>.exe`。
- **Onzoa Host**：名为 `onzoa-host.exe`、ToolId 固定为 `onzoa/core/host` 的共享工具。每个 Host 进程只服务一个 Onzoa 用户，负责解析技能调用、读取帮助和监督工具执行。启动条件和批处理协议见 [Host 规则](admin/tree/onzoa/core/host/_/AGENTS.md)。
- **Host 版本指针**：位于 `<UserHome>/host/current.<PlatformTargetId>` 的普通 UTF-8 文本文件，只保存一个无预发布或构建后缀的精确 `MAJOR.MINOR.PATCH` 版本号并以换行结尾；它只选择同一 OnzoaRoot 中固定 ToolId `onzoa/core/host`、固定 PlatformTargetId 与固定 executable 名称的已验证 Tool Release，不保存路径、不解析技能树、不允许模糊版本。原子替换该文件只影响后续冷启动，已经运行的 Host 进程继续使用启动时的版本。
- **批处理技能调用**：用户 CLI 向对应 Host 一次性提交一个技能调用目标、动态参数与本次 CLI 启动时的工作目录。Host 通过内置变量 `ONZOA_CWD` 提供该目录，工具进程的当前目录仍为节点工作目录 `ONZOA_WORK`。
- **Admin 用户（Admin User）**：OnzoaRoot 中固定且最先存在的管理用户；其 UserId 固定为 `admin`，UserHome 固定为 `<OnzoaRoot>/admin/`，源码检出另在 `tree/onzoa/` 保存项目源码。Admin 用户的运行目录包含 `tree/` 技能树目录、`tool/` 共享工具库、`host/` Host 版本指针根，并在管理其他 Onzoa 用户时使用 `user.lock`。Admin UserHome 持续存在，不得整体替换或删除。
- **Bootstrap**：无需已编译 Onzoa 即可运行，自动准备宿主平台声明的便携构建环境，并在无需用户预装、配置或交互干预的情况下编译出 Onzoa 核心的启动构建流程。
- **PlatformTargetId**：Bootstrap 平台目标的文件系统安全标识；当前 Windows Bootstrap 使用 Rust 平台目标三元组 `x86_64-pc-windows-msvc` 作为 PlatformTargetId。
- **Bootstrap Release**：Bootstrap 一次构建产生的配套 executable 发布单元；Windows 仓库内发布根为 `<OnzoaRoot>/data.repo/windows.release`，每个 `<ReleaseId>/` 不可变目录同时包含 Onzoa Host、纳入该次启动构建的各内置工具的可执行文件、用户 CLI 与 `manifest.json`，由一个发布指针选择当前版本。当前启动构建包含 Admin、Dev 与用于贯通验收的 Helloworld 工具；Helloworld 不构成未来生产启动集合必须永久携带的协议要求。
- **Runtime Release**：旧 seed 流程曾安装在 `<UserHome>/runtime/<ReleaseId>/` 的完整 executable 集合；改由 Core 技能树选择独立 Tool Release 后，当前 Admin 用户初始化与普通用户创建均不建立 Runtime Release。未来领域若出现独立运行发布需求，必须以新的具体实体和需求重新定义，不得恢复旧 seed 作为默认用户布局。
- **技能树目录（Skill Trees Directory）**：一个 Onzoa 用户中固定在 `<UserHome>/tree/`、容纳多棵具名技能树的目录；Admin 用户的技能树目录固定为 `admin/tree/`。技能树目录本身不是一棵技能树，不保存 Tool Release 或 Resource 的事实数据，也不属于资源空间。
- **SkillTreeId**：技能树目录下一个技能树的目录名；必须是规范小写 ASCII 文件系统安全名称。`core` 固定保留给 Core 技能树，其他 SkillTreeId 留给用户或领域技能树。
- **技能树（Skill Tree）**：固定在 `<UserHome>/tree/<SkillTreeId>/`、使用真实文件系统目录树保存技能声明、帮助和可选实现的可查看、可修改实例。技能树目录父子关系首先表达分类、SkillPath 包含和技能子树选择范围，本身不自动构成执行顺序或显式依赖。仓库提供 `core` 和 `onzoa` 两棵技能树，用户可以按同一协议建立自己的技能树。
- **Core 技能树**：SkillTreeId 为 `core` 的内置技能树。仓库的唯一默认实例是 Admin 用户的 `admin/tree/core/`，普通用户持有独立的 `<UserHome>/tree/core/` 快照。
- **技能树根（Skill Tree Root）**：单棵技能树所在的 `<UserHome>/tree/<SkillTreeId>/` 目录。SkillPath 相对该目录寻址。
- **技能实现目录**：技能树根或节点下名为 `_` 的可选普通目录，可存放源码、脚本、打包逻辑及配套文件。其内容不形成技能节点，不参与 SkillPath 寻址或 `/.help` 遍历。
- **技能（Skill）**：工具的一种具名用法，由可调用节点的 `skill.toml` 声明。
- **SkillPath**：一个技能节点目录相对所属技能树根的规范化文件系统路径；每个路径段使用规范小写 ASCII 文件系统安全名称，以下划线开头的名称仅允许协议约定的 `_make`。SkillPath 独立于 ToolId、工具的源码目录与资源空间中的 Resource 路径。
- **技能节点（Skill Node）**：技能树根下可由 SkillPath 寻址的真实目录。目录包含规范 `skill.toml` 时对应可调用节点，其余目录作为分类节点。
- **工具制备技能（`_make`）**：由技能作者用 `_make/skill.toml` 声明的标准技能节点，按需获取、编译、组装或打包工具，验证后发布到工具库，已有符合要求的 Tool Release 时复用。开发树的 `core/user/_make` 仅生成供 Bootstrap 发布的用户 CLI 候选文件。用户显式调用时以 `node` 方法执行作者代码，浏览帮助或解析其他节点不触发制备。
- **技能子树（Skill Subtree）**：技能树中一个节点及其全部后代节点形成的选择范围。
- **技能执行范围**：本次技能执行所选的一个技能节点或技能子树。当前支持单节点执行，子树执行设计见 [Core 待定规则](admin/tree/onzoa/core/_/AGENTS.md#open)。
- **工作流（Workflow）**：使用者对明确声明父子执行顺序或节点显式依赖的技能子树的称呼。
- **技能执行依赖**：计划用于技能子树执行的前置关系，包括可由执行模式调整的结构顺序和各模式都必须遵守的显式依赖。
- **技能调用目标（Skill invocation target）**：用户 CLI 提交给 Host 的规范相对路径，形式为 `<SkillTreeId>/<SkillPath>`、`<SkillTreeId>/<SkillPath>/<显式 InvocationMethod 选择器>`，以及技能树根的 `<SkillTreeId>/.help`、`<SkillTreeId>/.var`、`<SkillTreeId>/.sync/check` 和用户级 `.var`、`.sync/check`。Host 按 SkillTreeId 选择调用用户自己的技能树。省略选择器时使用隐式 `node` 方法执行目标技能节点。首个以点号开头的路径段及其后所有段共同组成显式选择器，不属于 SkillPath，也不对应技能树中的真实目录。单独的 `.sync <本地目录>` 是 `core/admin/tool/sync <本地目录>` 的简写，使用调用用户的 Core 技能声明，按普通 `node` 方法建立 Run。
- **调用方法（Invocation Method）**：Host 为技能调用目标解释的控制面方法。当前执行由隐式 `node` 提供，技能树速览由显式 `/.help` 提供，变量查询由显式 `.var` 提供，已安装工具的只读检查由显式 `.sync/check` 提供。
- **变量（Variable）**：Host 为当前用户、技能树或技能节点解析的具名字符串。内置定义来自编译时嵌入的 [var.toml](admin/tree/onzoa/core/_/protocol/var.toml)。用户可在 UserHome、技能树根及节点的可选 `var.toml` 声明自定义变量。变量可用同名 `${NAME}` 占位符引用，并按声明传入工具进程环境。
- **技能声明（Skill declaration）**：技能节点中规范名为 `skill.toml`、由人类维护的版本化 TOML 文件，按 `onzoa.skill/v4` 声明工具、版本、相对 Tool Release 根的 `executable` 路径与固定参数，可选声明本节点技能实现目录中的脚本。
- **技能帮助文档（Skill help document）**：技能树根或技能节点目录中可选的人类维护 Markdown 文件，为 `/.help` 提供展示信息。
- **工具（Tool）**：以 ToolId 标识、按平台和精确版本发布的程序。Admin、Dev 等内置工具提供技能实现。Onzoa Host 是内部工具，用户 CLI 只能通过 Host 版本指针选择它。
- **工具库（Tool Library）**：位于 `<OnzoaRoot>/admin/tool/` 的共享目录，保存所有用户可选择的已安装 Tool Release。
- **ToolId**：工具声明和清单使用同一身份。标准形式为 `<Publisher>/<Group>/<Tool>`，例如 `onzoa/core/admin`。对路径长度敏感的工具可用短形式 `_/<Name>`，例如 `_/msvc_x64`。短名在工具库内独占，名称须能区分需要共存的平台。两种形式均使用规范小写文件系统名称，`_` 仅作为短形式的固定首段。
- **Tool Release**：标准工具安装在 `<OnzoaRoot>/admin/tool/<Publisher>/<Group>/<Tool>/<PlatformTargetId>/<Version>/`，短名工具安装在 `<OnzoaRoot>/admin/tool/_/<Name>/<Version>/`。两种目录都原位保存程序文件及唯一的 `onzoa.tool.json`，按 `onzoa.tool/v4` 声明 ToolId、平台、精确版本和文件树摘要，可附带工具自有的 `metadata`。`Version` 是不含预发布或构建后缀的 `MAJOR.MINOR.PATCH` 语义化版本。Host 使用固定标准 ToolId `onzoa/core/host`。Windows Bootstrap 负责从完整且已验证的 Bootstrap Release 初始安装本次构建的 Tool Release；开发树的 `core/host/_make`、`core/admin/_make` 和 `core/dev/_make` 可从各自已验证的候选文件发布对应 Tool Release，不切换任何指针。运行时安装由 Admin Tool 拥有。
- **Resource**：在一个资源空间内通过目录树寻址找到、由技能读取或写入的对象。
- **资源空间**：一个 Onzoa 用户中具有独立文件系统根、事实来源、生命周期与写入权限边界的一组 Resource；不得简称为含义过宽的 `Space`。资源空间保存被工具读取或写入的数据，不保存 executable 绑定；技能树目录、技能树与 Tool Release 根均不属于资源空间。
- **基础资源空间**：Core 协议保留规范名称 `runtime` 的运行（发布）、`run` 的运行记录和节点工作目录、`export` 和 `context` 工具专用上下文记录空间；对应根分别为 `<UserHome>/runtime/`、`<UserHome>/run/`、`<UserHome>/export/` 和 `<UserHome>/context/`，需要时才建立。结构化日志预计归入对应 Run，但其通道和落盘协议尚未定义；`tree` 不是基础资源空间。
- **RunId**：Host 为一次顶层技能执行生成的规范小写 32 位十六进制 UUIDv7 文本，在所属 UserHome 的 `run` 资源空间内唯一。
- **技能运行（Run）**：一次顶层技能执行的运行记录和工作目录集合，固定在 `<UserHome>/run/<RunId>/`。
- **节点工作目录（Node Working Directory）**：Run 根下的 `<SkillTreeId>/<SkillPath>/` 目录，作为对应工具进程的当前工作目录。
- **派生资源空间**：由领域或用户机制通过某技能建立的资源空间；它具有自己的文件系统根，并使用与基础资源空间相同的目录树寻址模型。
- **目录树寻址**：每个资源空间以其文件系统目录树作为 Resource 地址域，每棵技能树以自己的文件系统目录树作为 SkillPath 地址域；两者分别使用各自根下规范化的相对路径，不要求镜像，也不另建逻辑 Route 或其他地址模型。技能如何接收资源空间及 Resource 路径留待首次调用协议实现确定。
- **ReleaseId**：发布根下 `<ReleaseId>/` 不可变发布目录的名称，由发布目标与目录内全部发布物内容的哈希确定；发布目标与全部内容均相同时复用同一目录。
- **发布指针（Release Pointer）**：产品发布根下名为 `current.<PlatformTargetId>` 的普通文本文件；它是指向 `<ReleaseId>/` 的逻辑文件指针，以原子替换完成当前版本切换。

## Accepted

- **REPO-001 — 规则必须关联具体实体。** 规则必须直接说明约束哪个实体，以及该实体必须或不得做什么；存在对应代码、目录、产物或已定义术语时必须明确引用，不得用未定义缩写、抽象名词或内部黑话替代具体对象。例如，不得只把发布指针定义为“可原子替换的选择记录”，必须明确它是产品发布根下的 `current.<PlatformTargetId>` 普通文本文件，指向 `<ReleaseId>/` 并通过原子替换切换当前版本。确需引入新的高频概念时，必须先按 `REPO-007` 定义再使用。
- **REPO-002 — 小核心与领域自治。** 核心只保留跨领域稳定且必要的最小机制与薄协议；领域代码、规则、文档及其他资源由各自目录自治，领域间通过显式边界协作，不得把领域逻辑集中到核心或总调度器。新增或扩展领域不得修改核心协议，除非出现新的、稳定的跨领域共同约束。
- **REPO-003 — 规则就近归属。** 全仓规则写入根 `AGENTS.md`，领域规则写入最近领域目录的 `AGENTS.md`；修改路径时从根向下依次读取并叠加，不得在多个文件重复维护同一规则。
- **REPO-004 — 代码就近归属。** 代码应归入最近的稳定领域目录；允许父领域承载多个相关工具，但必须保持领域边界，不得长期堆积在总入口或总 dispatcher。
- **REPO-005 — OnzoaRoot 运行资源可独立复制运行。** OnzoaRoot 直接包含用户 CLI 与各 UserHome，普通 Core 技能运行不得依赖构建数据 `data.repo` 或开发用的 `admin/tree/onzoa/`。发布脚本技能时须保留所需的技能实现目录及解释器依赖。Bootstrap 构建、缓存、暂存与日志按宿主平台分域保存在 `data.repo`。Windows 便携构建工具链作为 Tool Release 安装到 `admin/tool/`。复制运行资源时须包含所选 Tool Release 的完整目录，普通运行包无需附带构建工具链。OnzoaRoot 可使用面向最终发布的同目录暂存，完成或失败后立即清理。工具原子发布只作用于 Admin UserHome 的具体 Tool Release 目录，Host 版本切换只原子替换目标用户的版本指针。Admin UserHome 必须持续存在。
- **REPO-006 — Onzoa 用户由 Admin 工具创建。** 目标中只有 Admin Tool 可以实现普通用户创建与生命周期写入；当前技能调用目标 `core/admin/user/create <UserId>` 不区分调用方 Onzoa 用户，授权另由 Issue #55 处理。创建必须在 `admin/user.lock` 协调下，先完整暂存并验证 `<OnzoaRoot>/<UserId>/`，再提交 `<OnzoaRoot>/<UserId>.exe`，最后以原子文件替换把用户记录从 `creating` 切换为 `active`；中断状态可恢复但不得被 Host 视作已创建用户。用户 CLI 与 Onzoa Host 均不得自行实现该生命周期。
- **REPO-007 — 核心术语统一。** 本文件的“核心术语”是全仓 `AGENTS.md` 的统一用语源；新增或改变核心高频术语必须先更新该段落，下级 `AGENTS.md` 不得自行创造同义词或改变既有含义。Onzoa 协议约定的目录、资源空间、声明文件和调用方法原则上以单数命名，用户自定义名称和第三方工具内部布局不受此限。
- **REPO-008 — 不可变发布只前进。** Bootstrap Release 与 Runtime Release 使用 ReleaseId 内容身份发布；包括 Host 在内的 Tool Release 使用 ToolId、PlatformTargetId 与精确语义化版本定位。短名工具的同一名称和版本不得跨平台复用。所有发布物必须先在暂存区完整生成并验证，再原子发布到尚不存在的不可变目标，不得覆盖或合并写入已发布目标。技能声明只允许选择已经验证的 Tool Release；Host 版本指针只允许选择已经验证的 `onzoa/core/host` Tool Release。本规则不规定用户如何批量修改或切换 `<UserHome>/tree/core/` Core 技能树实例。
- **REPO-010 — 普通用户初始发布边界。** `admin/user/create` 为普通用户安装与 Admin 用户 CLI 相同字节的 `<OnzoaRoot>/<UserId>.exe`，复制当时的 `admin/tree/core/` 为独立 `<UserHome>/tree/core/` 快照，并复制 Admin 用户的精确 Host 版本号为该用户自己的版本指针；它不复制共享 Tool Release、不建立 Runtime Release 或基础资源空间。重复创建只验证完整 `active` 实例并成功返回，不同步后来变化的 Admin 技能树或用户 CLI。
- **REPO-012 — OnzoaRoot 结构化文档格式按维护者划分。** OnzoaRoot 运行实例中由 Onzoa 使用者直接维护的结构化声明使用 TOML，当前具体实体为 `skill.toml` 和 `var.toml`；未来权限或检查配置只有在定义为使用者维护声明时才沿用 TOML。由程序生成或持有的事实记录与发布清单继续使用 JSON，当前具体实体包括 `user.json`、`run.json`、`onzoa.tool.json`、Bootstrap Release 的 `manifest.json` 与工具运行状态 JSON；不得为了统一扩展名而把程序事实改作使用者配置。源码内部的 Bootstrap 构建 Contract 由对应平台领域决定格式，Markdown 等非结构化文档也不属于本规则。
- **REPO-015 — PowerShell 源文件统一编码。** 仓库纳入 Git 的 `.ps1`、`.psm1` 与 `.psd1` PowerShell 源文件必须使用带 BOM 的 UTF-8，确保 Windows PowerShell 5.1 与现代 `pwsh` 对非 ASCII 源码作相同解码；`.editorconfig` 必须声明该编码，验证流程必须在语法解析前拒绝缺少 UTF-8 BOM 的受管文件。本规则只约束 PowerShell 源文件编码，不改变 console、pipe 或重定向输出协议。

## Open

- **REPO-011 — Onzoa 用户授权。** 当前 Onzoa 用户只是同一操作系统登录会话内的逻辑运行身份，Host 与 Admin Tool 不按调用方限制 SkillPath、ToolId 或管理操作；不得把 UserId、UserHome 路径、技能树目录位置或 `user.json` 生命周期当作授权凭据。未来面向本机多用户、局域网或公网适配器的身份认证、命名权限动作、默认拒绝策略与 Admin 受管授权记录由 Issue #55 单独定义和实现。

## Maintainer Notes

- 已停用 `REPO-009`，仓库构建数据与运行资源的边界已合并到 `REPO-005`。
- 已停用 `REPO-013`，单节点 Run 由 [CORE-HOST-007](admin/tree/onzoa/core/host/_/AGENTS.md#accepted) 约束。
- 已停用 `REPO-014`，技能树 Help 由 [CORE-010](admin/tree/onzoa/core/_/AGENTS.md#accepted) 约束。

- 待办：验证并实现 `onzoa` 脱离 `swaw-kit` 父目录和源码树后仍可独立构建、测试、打包与发布；完成前不得将其表述为当前能力。
- `admin.exe core/.help [depth] [--language en|zh|zh-CN]` 已形成不建立 Run 的技能树速览，`admin.exe core/admin/user/create alice` 与随后 `alice.exe core/helloworld [recipient]` 已形成普通用户创建及单节点 Run 调用闭环；这些只证明帮助读取、UserHome、用户 CLI、Host 版本指针、Core 技能树快照、单节点运行记录和工作目录可被建立、恢复与执行。工具自身 `--help`、结构化日志、重播、资源空间 Resource 验证、Onzoa 用户授权、远程工具安装、技能组合及用户删除、升级仍未实现，不得由这些样例外推为完整系统。
- 迁移时可参考旧仓库 `swaw-kit` 的 `_lib/proj/`，构建与运行不使用该目录。

## Agent 工作约束

1. 修改仓库必须读取从仓库根到目标路径沿途的全部 `AGENTS.md`；近目录规则只可补充或收紧上层规则。
2. 必须区分已确认事实、目标状态和推断，不得把尚未完成的迁移写成当前能力。
3. 遵循 KISS、YAGNI、AHA > DRY、Single Source of Truth、Core vs Context 和 Locality of Behavior；适度重复优于错误抽象。
4. 单文件或工具超过 400 行应考虑拆分，超过 500 行必须拆分。
5. `README.md` 由人类维护，Agent 不主动修改。
6. 根与 `admin/tree/onzoa/core/_/AGENTS.md` 当前不设 `Accepted`、`Open` 数量上限；新建或重构其他领域 `AGENTS.md` 时使用 `Scope`、`Accepted`、`Open`，仅在存在相应内容时增加 `Maintainer Notes`，且 `Accepted` 最多 5 条、`Open` 最多 3 条，若仍不足以说明，应先按重要性取舍并检查代码组织或架构边界。
