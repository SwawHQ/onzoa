# Onzoa <img src="./onzoa.svg" alt="" width="23">
万千工具，因人而生。<br>
基于文件系统、人与 AI 都能用的工具集。

## 工具库

所有用户共享一个工具库。每个已安装的工具版本都有独立的发布目录。

`data/admin/tools/<Publisher>/<Group>/<Tool>/<PlatformTargetId>/<Version>/`

目前每个发布目录包含一个可执行文件和一份清单 `onzoa.tool.json`。Windows 构建流程会安装内置工具。安装自定义工具的功能仍在规划中。

Onzoa 要求工具能通过命令行无交互地运行。我们还计划约定一些环境变量和参数，方便指定日志的输出格式和保存位置。

## 用户主目录

在 Windows 上，从仓库根目录运行 [`build.cmd`](build.cmd)，完成构建并初始化 Admin 用户。然后创建一个名为 `user1` 的用户。

```powershell
data/admin.exe core/admin/user/create user1
```

创建后，会得到：

- `data/user1.exe` 专用命令入口
- `data/user1/` 用户主目录
- `data/user1/trees/core/` 从 Admin 用户复制的内置技能树。复制后，两棵树可以各自修改。

同一个 Windows 账户可以拥有多个 Onzoa 用户。目前 Onzoa 还没有按用户限制管理技能的调用权限。

## 技能树

给工具的一种用法取个名字，就有了一项技能。把技能按目录树组织起来，就得到了一棵技能树。

内置技能树 [`core`](data/admin/trees/core/) 中的两项技能就放在下面这些目录里。

```text
trees/
└── core/
    ├── admin/
    │   └── user/
    │       └── create/
    │           └── skill.toml
    └── helloworld/
        └── skill.toml
```

每项技能都用一份 `skill.toml` 声明要调用的工具及其固定参数。以 [`core/helloworld`](data/admin/trees/core/helloworld/skill.toml) 为例。

```toml
schema = "onzoa.skill/v2"
tool = "onzoa/templates/helloworld"
version = "1.*"
executable = "helloworld.exe"
arguments = []
```

## 执行一个技能

```powershell
# 浏览内置技能树
data/user1.exe core/.help 4 --language zh-CN

# 调用问候技能，输出 Hello, Onzoa!
data/user1.exe core/helloworld Onzoa
```

用 `/.help` 浏览技能树不会创建运行记录。执行技能时，命令行会将 `[RUN] <RunId>` 输出到标准错误。你可以在 `data/user1/runs/<RunId>/run.json` 中查看运行记录。

## 执行技能子树（规划中）

```powershell
# 普通执行，遵循声明的执行顺序
data/user1.exe office/invoice/.tree

# 父节点执行成功后，才执行其后代
data/user1.exe office/invoice/.tree.parent-success

# 忽略目录层级产生的执行顺序
data/user1.exe office/invoice/.tree.no-structure
```

## 在 Web UI 中调用（规划中）

我们计划用米勒列展示技能树。你可以逐列浏览，执行单项技能或整棵子树。

## 让解决问题的过程，物化为解决问题的能力

编程语言通常可分为解释型和编译型。

当下，AI/Agent 的工作模式：输入提示词 -> Agent 收集上下文、规划步骤、编程、调用工具 -> 完成任务

很多时候我们连提示词也未保存，任务要再次执行，Agent 会重复一遍：收集上下文、规划步骤、编程……很像“解释型语言”的工作模式。

这也没把 AI / Agent 当人看（浪费 Token）……

在任务成功后，可以很自然地把收集上下文的途径、规划的步骤、编写的程序，沉淀为工具或工作流，后续变为：

调用工具或工作流 -> 完成任务

或仍让 Agent 辅助：

输入提示词 -> 语义理解与搜寻 -> 调用工具或工作流 -> 完成任务

仅必要时，才让 Agent 做智能化介入。这相当于把提示词转化为可重复执行的工具或工作流，使得 Agent 的工作模式更像“编译型语言”。

既给 AI / Agent 多一种工作方式的选择，也让人类有更多可以直接使用的工具。

## 积累数字化经验（规划中）

每次运行都有自己的目录，例如 `data/user1/runs/<RunId>/`。我们希望在已有的参数、工具版本和执行结果之外，进一步保存提示词、模型对话等信息，方便追踪问题、重播和可视化审查，让人和 AI 都能从中积累经验。

## 循环

Onzoa 名字里的 **On**，取的是开机、通电意思，**zoa** 意为活物。

我们设想，一次任务结束，Onzoa 可以沉睡。下一次被人唤起，它带着此前积累的工具、技能和经验……“醒”过来，继续解决新的问题。

无须一直醒着，也可以不断成长。

The future is not agents that work. It’s digital beings that continue.

## 目前进展

Windows 版已支持创建用户、浏览内置技能树、调用单项技能和查看运行记录。

自定义技能树、工作流执行和 Web 界面仍在规划中。如何让人和 AI 从每次运行中提炼经验、持续改进技能，是我们想继续探索的方向。
