从本地目录导入工具。

在命令行运行 `admin.exe .sync .\packages` 或 `admin.exe core/admin/tool/sync E:\packages`。
相对路径以启动 CLI 时的目录为准。请指定可信的本地目录，清单摘要只能验证内容一致性。
可以指定单个工具或包含多个工具的目录。来源与工具库不得相互包含。每个分支找到 `onzoa.tool.json` 后停止向下搜索。
全部工具通过校验后，逐个原子发布到共享工具库。相同版本内容一致时复用，冲突或损坏时报错并保留原目录。
导入过程不运行包内代码，不修改技能声明或 Host 版本指针。使用模糊版本的技能可能在下次调用时选中新版。

工具清单采用 `onzoa.tool/v4`。在 `skill.toml` 中直接填写相对版本目录的入口，例如 `executable = "bin/demo.exe"`。
导入后可用 `admin.exe core/.sync/check` 检查 Core 技能引用的清单和入口。普通调用直接按路径运行，不读取所选工具的清单。
