# 查询和声明 Onzoa 变量

## 查看可用变量

在 OnzoaRoot 中运行以下命令。省略末尾的变量名可查看该作用域的全部变量。

```powershell
.\admin.exe .var
.\admin.exe .var ONZOA_USER_HOME
.\admin.exe .var ONZOA_CWD
.\admin.exe onzoa/.var ONZOA_TREE
.\admin.exe onzoa/core/host/_make/.var ONZOA_OUTPUT
```

查询会显示当前值、说明、定义来源和是否导出。带表达式的变量还会显示原始定义。
查询不会创建 Run，也不会启动工具。运行前的 `<RunId>` 是预览标记。没有指定技能树或节点时，还会看到 `<SkillTreeId>` 或 `<SkillPath>`。

[内置声明](var.toml) 随 Host 编译。修改用户或技能树中的声明后，下一次调用会重新读取。

## 调用目录和工具工作目录

假设从 `E:\packages` 启动用户 CLI，`ONZOA_CWD` 的值就是 `E:\packages`。切换目录后再次调用，同一个驻留 Host 也会收到新的路径。
在 `skill.toml` 的固定参数中可以写 `${ONZOA_CWD}`，PowerShell 脚本可用 `$env:ONZOA_CWD` 读取。

工具启动时的当前目录为 `ONZOA_WORK`，每次运行都有独立的节点工作目录。
CLI 原样转交动态参数。工具若约定相对输入路径以调用目录为准，可用 `Join-Path $env:ONZOA_CWD '.\mytool'` 解析，得到 `E:\packages\mytool`。

## 给一组技能设置默认值

假设用户在 `admin/tree/media/` 下维护一棵技能树。在 `admin/tree/media/var.toml` 写入以下内容。

```toml
schema = "onzoa.var/v1"

FORMAT = "png"
DESTINATION = "${ONZOA_OUTPUT}/preview.${FORMAT}"
```

简写只接受字符串，默认导出为同名环境变量。需要说明或关闭导出时，可以在同一文件中追加完整声明。
按 TOML 语法，所有简写都要放在第一个 `[变量名]` 之前，同名变量在同一文件中只能声明一次。

```toml
[REPORT_FILE]
value = "${ONZOA_OUTPUT}/report.txt"
description = "本次运行的报告路径"
export = false
```

在已有的 `admin/tree/media/convert/web/var.toml` 中可以重定义格式。

```toml
schema = "onzoa.var/v1"

FORMAT = "webp"
```

运行 `admin.exe media/convert/web/.var DESTINATION`，结果将以 `preview.webp` 结尾。其他分支仍使用 `png`。
Host 按 UserHome、技能树根、沿途节点的顺序合并声明。后定义的同名变量替换整项，合并后才解析引用。子节点用简写覆盖时，说明恢复为空，导出恢复为开启。
每条引用链最多包含 32 个变量，首尾都计入。多条分支按最长的一条计算。
希望各棵树共用的默认值可以写在 `admin/var.toml`。普通用户使用各自 UserHome 中的文件。

## 使用变量

在支持指定输出文件的工具对应的 `skill.toml` 中，可将固定参数设置为
`arguments = ["--output", "${DESTINATION}"]`。即使展开后的路径包含空格，它仍是一个参数。
写成 `$${DESTINATION}` 可传入字面量 `${DESTINATION}`。调用者追加的动态参数不会展开。

脚本可直接读取同名环境变量，例如 PowerShell 的 `$env:DESTINATION`。
Host 建立节点工作目录。工具按需创建 `ONZOA_OUTPUT` 和 `ONZOA_LOG` 所指目录。

自定义变量名使用大写 ASCII 字母、数字和下划线，不能以数字开头或使用保留前缀 `ONZOA_`。
变量默认导出到当前工具进程。设置 `export = false` 可让变量仅用于查询和占位替换。
不要在变量中存放秘密。查询可显示值，展开后的固定参数也会记入 `run.json`。
