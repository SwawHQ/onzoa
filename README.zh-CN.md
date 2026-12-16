# <img src="./onzoa.svg" alt="" width="28"> Onzoa
万千工具，因人而生。<br>
基于文件系统、人与 AI 都能用的工具集。

## 工具库

工具编写或下载后，放置到：

`data/admin/modules/<Publisher>/<Group>/<Module>/<PlatformTargetId>/<Version>/`

按 Onzoa 的规范，会要求工具能以 CLI 无交互方式调用，能处理一些指定的环境变量或参数，例如指定日志的输出格式和保存位置。

## 用户空间

新建用户（示例 user1）：

```powershell
data/admin.exe core/admin/user/create user1
```

创建后，会得到：

- `data/user1.exe` 专用命令入口
- `data/user1/` 专用数据空间
- `data/user1/map/core/` 从管理员那里复制的内置技能图（复制后即与管理员的技能图解耦）

## 技能图

给工具的一种用法取个名字，就有了一项技能。把技能按目录树组织起来，就得到了一张技能图。

内置技能图 [`core`](data/admin/map/core/) 中的两项技能就放在下面这些目录里。

```text
map/
└── core/
    ├── admin/
    │   └── user/
    │       └── create/
    │           └── skill.toml
    └── helloworld/
        └── skill.toml
```

每项技能都用一份 `skill.toml` 声明要调用的工具及其固定参数。以 [`core/helloworld`](data/admin/map/core/helloworld/skill.toml) 为例。

```toml
schema = "swaw.harness.skill/v2"
module = "swaw/templates/helloworld"
version = "1.*"
executable = "helloworld.exe"
arguments = []
```

## 执行一个技能

```powershell
# 浏览内置技能图
data/user1.exe core/.help 4 --language zh-CN

# 调用问候技能，输出 Hello, Onzoa!
data/user1.exe core/helloworld Onzoa
```

## 执行一个技能图（规划中）

```powershell
# 普通执行，遵循声明的执行顺序
data/user1.exe office/invoice/.tree

# 父节点执行成功后，才执行其后代
data/user1.exe office/invoice/.tree.parent-success

# 忽略目录层级产生的执行顺序
data/user1.exe office/invoice/.tree.no-structure
```

## 在 Web UI 中调用（规划中）

Onzoa 能基于技能图目录树，自动渲染米勒列风格 Web UI，供可视化探索/执行技能与技能图。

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

每次执行，会生成专属日志数据：`data/user1/runs/<RunId>/`。启动参数、提示词、包版本、LLM 对话、执行结果等将完整保存，可用于问题追踪、重播、可视化审查，并积累为 AI Agent 或人类的数字化经验。

## 循环

Onzoa 名字里的 **On**，取的是开机、通电意思，**zoa** 意为活物。

我们设想，一次任务结束，Onzoa 可以沉睡。下一次被人唤起，它带着此前积累的工具、技能和经验……“醒”过来，继续解决新的问题。

无须一直醒着，也可以不断成长。

The future is not agents that work. It’s digital beings that continue.

## 目前进展

Windows 版已支持创建用户、浏览内置技能图、调用单项技能和查看运行记录。

自定义技能图、工作流执行和 Web 界面仍在规划中。如何让人和 AI 从每次运行中提炼经验、持续改进技能，是我们想继续探索的方向。
