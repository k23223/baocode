# AGENT

- Reply to the user using their current natural language
- 同步远程更新时，先 fetch 并确认来源分支，再将远程新功能合入当前本地分支。保留双方所有不冲突的改动；同一片段冲突时以合并前的本地分支为准。不要用 `git merge -s ours` 丢弃远程改动，也不要用强制推送代替合并。
- 每次完成代码修改后都要编译当前平台的 Relay 客户端供测试。涉及桌面功能或界面的修改须在同一次变更中覆盖 macOS、Windows、Linux：优先修改三端共享实现，有平台差异时同步修改对应原生实现。三端原生构建分别在对应系统或 CI 验证，交付时说明哪些已编译、哪些尚未验证；本地测试构建不自动发布。
- After changing code, run only the tests related to the change. The full test suite is slow and bogs down the machine, so don't run it casually.
- Relay desktop prereleases are published only by pushing a `relay-v<marketing-version>` tag matching `pubspec.yaml` (for example, `relay-v2.0.13`; use a new `-rc.N` suffix for another candidate of the same version rather than moving a pushed tag). `.github/workflows/relay-release.yml` builds and launches macOS, Windows, and Linux installers on native runners, then publishes them as a GitHub prerelease with `latest=false`; never use this tag workflow for the BaoCode stable release or repoint its update manifest.