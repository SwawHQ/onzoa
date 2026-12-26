Import tools from a local directory.

Run `admin.exe .sync .\packages` or `admin.exe core/admin/tool/sync E:\packages`.
Relative paths start in the directory where you launched the CLI.
Use a trusted local folder outside the library. The source must not contain the library.
Discovery stops at each `onzoa.tool.json`. The inventory verifies file integrity. Check the publisher separately.
Onzoa checks all releases before publishing each one atomically to the shared library.
Matching releases are reused. A conflicting or damaged version fails without replacement.
Installation runs no package code and leaves skills and Host pointers unchanged.
Skills using version wildcards may select a newer release on their next run.

Use `onzoa.tool/v4` for the package manifest. In `skill.toml`, set the path relative to the release directory, for example `executable = "bin/demo.exe"`.
Run `admin.exe core/.sync/check` to check the manifests and paths used by Core skills. Ordinary calls use the path directly without reading the selected tool's manifest.
