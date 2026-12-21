# Core Templates

## Scope

本目录拥有标准 Rust 工具模板的开发阶段结构与可独立执行边界。Rule ID 前缀为 `CORE-TEMPLATE`。

## Accepted

- **CORE-TEMPLATE-001 — 标准工具边界。** 标准 Rust 工具把领域行为放在 library API，并只用薄 executable 处理进程输入输出；工具必须可由 workspace 独立编译、测试和运行。

## Open

无。
