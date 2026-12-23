# 1元中转（Relay）正式发版手册

适用于 `1yuan` 分支，目标是 [下载站](https://dl.mxouai.com/zh/download) 和 [独立更新清单](https://dl.mxouai.com/dl/desktop-manifest.json)。先确认本次获准正式发布；仅同步、测试或编译时，不切换线上版本。

**分工：Mac 本机编译并直传，GitHub Actions 编译 Windows 和 Linux，分发服务器从 GitHub 直拉。** 后两端的二进制不经过 Mac。Mac 只接收构建记录、组件清单、大小和摘要，完成独立签名。所有客户端使用同一份源码和同一份七平台组件清单。

这不是 BaoCode 稳定版或 Relay GitHub 预发布。不要推 `v*`、`relay-v*` 标签来启动本流程，不改 GitHub Latest 或 BaoCode 清单。`relay-v*` 仅用于另行授权的预发布，保持 `latest=false`。

## 1. 确定发版类型，锁定版本

### 版本规则

- **同步上游正式版**：`X.Y.Z` 和构建号 `N` 都跟随对应的上游正式版。若合并时因保留本地改动留下了旧版本，合并后按上游正式版校正两处版本字段。
- **Relay 独立更新**：不引入新的上游版本。保持当前正式版的 `X.Y.Z`，把该版本已发布的最高构建号加 1。沿用该版本已核对的上游提交，保留上游双语日志，不重复添加 `#vX.Y.Z` 条目。独立更新说明按构建号另列，先提供预览，获确认后再更新官网。

客户端和分发工具按数字依次比较 `X`、`Y`、`Z`，前三项都相同时才比较 `N`。**目标完整版本必须严格高于当前线上签名版本**。例如（仅示意，不代表已发布）：

| 已安装版本 | 目标版本 | 结果 |
| --- | --- | --- |
| `2.0.15+48` | `2.0.15+49` | 独立更新，构建号增加，触发更新 |
| `2.0.15+49` | `2.0.16+49` | 同步上游，构建号相同，触发更新 |
| `2.0.15+50` | `2.0.16+49` | 同步上游，构建号降低，但版本号更高，仍触发更新 |
| `2.0.15+49` | `2.0.15+49` | 完整版本相同，不触发更新，常规发布流程拒绝激活 |

### 源码与版本核对

在仓库根目录操作。先检查当前分支、远程地址、未提交改动和暂存区。保留已有改动，不把其他工作夹带进合并；若改动重叠，先隔离工作树。

```bash
git status -sb
git remote -v
git fetch --no-tags upstream main
git fetch --no-tags origin main
git branch -vv
git log -1 --oneline upstream/main
git rev-list --left-right --count HEAD...origin/main
git show upstream/main:pubspec.yaml | grep '^version:'
```

- 来源为 `baocode-dev/baocode` 的 `upstream/main`。本地 `main` 跟踪上游，只做快进；若有独有提交，停下核对，不重置。本地 `1yuan` 保存定制，对应 `k23223/baocode` 的 `origin/main`。若后者有新提交，先核对并合入定制分支。
- 仅同步上游时执行以下合并步骤；独立更新跳过上游合并，直接核对定制分支和目标版本。在 `1yuan` 记录合并前 SHA 和上游 SHA，执行 `git merge --no-ff --no-commit -X ours upstream/main`。只在冲突片段保留本地，人工检查剩余冲突及自动合并结果。禁止 `git merge -s ours`、强推或移动已发布标签。
- 用 `git diff --cached --check`、`git diff --cached --stat` 检查后记录合并提交。确认两个父提交均已包含；复查 Relay 品牌、登录、更新域名和打包入口。普通推送 `1yuan:main` 是单独操作，不是启动构建的必要条件。

构建前按上述规则同步设置 `pubspec.yaml` 的 `version` 和 `lib/update/version.dart` 的 `appVersionString`。确认两者均已包含在本次构建的源码提交中，三端安装包、签名清单和下载目录都以该完整版本为准。

```bash
VERSION=$(awk '/^version:/ {print $2; exit}' pubspec.yaml)  # X.Y.Z+N
MARKETING=${VERSION%+*}
BUILD=${VERSION##*+}
SOURCE=$(git rev-parse HEAD)
grep -F "const appVersionString = '$VERSION';" lib/update/version.dart
curl -fsS https://dl.mxouai.com/dl/desktop-manifest.json | jq '{version,pubDate}'
```

核对上游正式 Release `vX.Y.Z`、两份发布说明及本地版本。上面的 `curl` 仅供查看，比较基准以验签后的清单为准。若上游分支已越过正式标签，记录实际合入的提交。缺正式版日志、版本不符合所选规则或目标完整版本不高于线上时，先停下确认，不绕过版本检查。

## 2. 准备 Mac 和分发服务器

- 为本次创建独立的本机工作区和服务器暂存目录。下文 `$WORK` 是本机绝对路径，`$STAGE` 是服务器绝对路径，`$HOST` 是已配置的 SSH 别名，`$DART_X64` 是与本机 Dart 同版本、已核验官方摘要的 Intel SDK 的 `bin/dart`。这些值不写进仓库。
- 服务器检查 `/root/releases/public` 的真实目标、旧清单签名和摘要、磁盘空间、当前网站根目录及下载路由。记录回退目标，给归档、解包、校验副本和旧版本留足空间。暂存目录不能位于公开网站内。
- 核对 Flutter、Dart、Xcode、Rosetta、Python 3、OpenSSL 3+ 和签名身份。Relay 更新私钥只保存在可信签名端，不上传服务器或 CI；临时交付密钥与更新密钥完全不同。

```bash
WORK=$(mktemp -d)
mkdir "$WORK/macremote" "$WORK/dist"
flutter --version
dart --version
security find-identity -v -p codesigning
flutter pub get
flutter test --no-pub test/update/relay_update_test.dart test/update/version_test.dart
```

另按本次合并内容跑相关测试，不默认跑全量测试。Mac 客户端可以和远程组件并行编译，但要等最终组件清单到齐才能封包。

```bash
RELAY_CLIENT=true flutter build macos --release --dart-define=RELAY_CLIENT=true
dart run tool/build_remote_server.dart --out "$WORK/macremote" --only darwin-arm64
dart run tool/build_remote_server.dart --out "$WORK/macremote" --only darwin-x64 \
  --macos-x64-dart "$DART_X64"
```

检查 `build/macos/Build/Products/Release/1元中转.app` 的主程序和 App.framework 都含 `arm64`、`x86_64`。将两个 `baocode-server-darwin-*` 分别 gzip 压缩（本次 Python `gzip.compress(raw, compresslevel=9, mtime=0)`）。记录每个组件的**原始 SHA-256、压缩字节数、压缩 SHA-256**。直接上传这两份 `.gz` 到服务器暂存区，之后不要重新压缩。

## 3. GitHub 只构建 Windows、Linux

使用源码提交自带的[构建和交付工作流](../.github/workflows/relay-build-only.yml)、[组件工作流](../.github/workflows/relay-build-remote.yml)和[交付工具](../tool/relay_ci.py)。**不再从历史 CI 分支复制工作流**。仅推送 `ci/relay-build-*` 专用分支会触发此流程。它不占用 GitHub Mac runner，不发布 Release，不修改下载站。确认当前 Flutter 版本与两份工作流一致，打包文件名与工具约定一致。先跑 `python3 -I -B test/tool/relay_ci_test.py`（完整测试需要 GnuPG，CI 在 Linux 也会运行）。

### 生成本次构建参数

使用服务器新建的非公开 `$STAGE`，将上一步上传的两个 `.gz` 放在 `$STAGE/macremote/`。确认本机与服务器压缩文件 SHA-256 一致，解压后的 SHA-256 与本机原始程序一致。服务器需要 Python 3、GnuPG 2 和 curl。以下命令在 Mac 仓库根目录运行，变量取第 1、2 节已核实的值；服务器暂存路径使用无空格、无特殊字符的绝对路径。

```bash
set -euo pipefail
CI_BRANCH="ci/relay-build-$MARKETING-$BUILD"
# 已存在则另选唯一后缀（例如 -r2），不要覆盖。远端查询失败也要停下。
existing=$(git ls-remote --heads origin "refs/heads/$CI_BRANCH")
test -z "$existing"
git worktree add -b "$CI_BRANCH" "$WORK/ci" "$SOURCE"
scp "$WORK/ci/tool/relay_ci.py" "$HOST:$STAGE/relay_ci.py"
ssh "$HOST" "cd '$STAGE' && umask 077 && set -C && python3 -I relay_ci.py prepare '$VERSION' macremote '$STAGE/gpg' > relay-build.json"
scp "$HOST:$STAGE/relay-build.json" "$WORK/ci/.github/relay-build.json"
(
  cd "$WORK/ci"
  jq -e --arg v "$VERSION" 'keys == ["fingerprint","native","public","version"] and .version == $v' .github/relay-build.json
  jq '{version,native,fingerprint}' .github/relay-build.json
  git add -- .github/relay-build.json
  git diff --cached --check
  git diff --cached --stat
)
```

`prepare` 在分发机新建专用密钥目录，生成两天有效的加密密钥，仅导出公钥。核对两项 Darwin 三元组（原始 SHA-256、压缩字节数、压缩 SHA-256）和公钥指纹，专用工作树只能多出 `.github/relay-build.json`。主分支不保存这份临时配置。**私钥、GitHub 令牌、短时链接永远不进入 Git**。检查后，经授权再提交和推送：

```bash
set -euo pipefail
git -C "$WORK/ci" commit -m "ci(relay): build $VERSION for distribution"
CI_SHA=$(git -C "$WORK/ci" rev-parse HEAD)
test "$(git -C "$WORK/ci" diff --name-only "$SOURCE" "$CI_SHA")" = .github/relay-build.json
git -C "$WORK/ci" push origin "HEAD:refs/heads/$CI_BRANCH"
```

记录本次 `CI_SHA` 和对应的 Actions `RUN_ID`。远程组件先在 Windows 构建 x64、ARM64，再在 Linux 构建 x64、ARM64、RISC-V 64；合入本机两个 Darwin 摘要，按[组件工具](../tool/build_remote_server.dart)的平台顺序生成统一版本。Windows 安装后检查主程序的完整构建号，Linux DEB 包版本用营销版本，四种架构均须安装、核对架构并启动。重编任一组件后，需要重新汇总并重打所有嵌入清单的客户端，禁止将 BaoCode 包改名充当 Relay。

## 4. 服务器直拉，Mac 只拿元数据

`collect` 只读取四个明确命名的 `relay-{windows,linux}-{x64,arm64}` 及 `remote`，产物为 `relay-bundle-<Run ID>`。`deliver` 独立申请 GitHub 短时链接，以服务器公钥加密，交给当前任务的 Check Run 通知。GitHub 令牌仅在 runner 上以只读权限使用，分发机通过公开 API 验证，不能把下载链接或令牌打印出来。

**接收时机**：看到 `deliver` 开始就执行以下命令。提前准备 `$RUN_ID`（核对仓库、分支和 `CI_SHA`），不要从编译开始就轮询。接收端每 10 秒检查一次，最多约 5 分钟，避免耗尽公开 API 配额。接收目录必须尚不存在；新的尝试使用新的 `OUT`。不要从归档解压目录启动脚本。

```bash
set -euo pipefail
OUT="$STAGE/received-1"
ssh "$HOST" "python3 -I '$STAGE/relay_ci.py' receive k23223/baocode '$RUN_ID' '$CI_SHA' '$CI_BRANCH' '$STAGE/relay-build.json' '$STAGE/gpg' '$OUT'"
```

- **只重发链接**：交付失败时在该 Run 选择 **Re-run failed jobs**；如果任务成功但链接已过期，只重跑 **Deliver encrypted download link to the distribution host**，在新尝试启动后重新接收。无需重编、重新汇总或推新提交。申请链接时遇到 404、408、429、部分 5xx 或连接错误会有限退避；401、403、410 等立即停止，检查权限、限额或过期情况。不要把匿名 API 限额当作 runner 的错误原因。
- **汇总失败**：可单独重跑汇总及其下游。若本 Run 已有同名包，按 ID 下载，比对全部文件名和内容；完全一致才复用，不覆盖。来源、摘要、文件或版本不符时停止调查。归档或交付密钥已过期时不要绕过检查，重新准备新构建分支。不要对历史 Run 套用新工作流。
- **成功标准**：`receive` 检查指定提交、分支、Run、最新交付尝试及四项安装启动，匹配唯一归档 ID、名称、大小和 SHA-256。下载至独立 `archive/`，校验后只在新建的 `github/` 解出预期的 13 个普通文件（4 个安装包、5 个非 Mac 组件、两个版本文件、组件清单和校验表）。核对包内 SHA-256、版本、七平台摘要及 URL 后才写 `jobs.json` 和 `receipt.json`。失败目录不得作为签发输入。
- **签发前仍须人工复核**：在服务器核对 PE、DEB 元数据、嵌入清单、七个组件实际架构和摘要。Mac 通过可信 SSH 仅取回版本、组件清单、验收记录、四个安装包的大小和摘要，独立核对 GitHub API 归档摘要。将 `VERSION` 和改名后的 `servers.json` 放入 `$WORK/macremote`。`--only` 不生成汇总版本文件，此时才能执行 `tool/test_remote_server_macos.sh "$WORK/macremote"`。

## 5. 本机封装 Mac 并上传

- 用 `ditto --arch arm64` 和 `ditto --arch x86_64` 分别从通用应用复制到独立空目录，保留 `1元中转.app` 名称。把最终 `VERSION`、`servers.json` 放进各自的 `Contents/Resources/remote/`。三端嵌入的文件必须一致。
- 参照 [Mac 打包工具](../tool/build_macos.dart) 从内到外重新签名：framework/dylib、浏览器宿主、Finder 扩展、主应用。扩展和主应用分别使用自己的 entitlements。`codesign --verify --deep --strict` 验证。没有 Developer ID 时明确说明临时签名、未公证的限制，不将更新清单签名当成 Apple 公证。
- 每个架构制作带 Applications 快捷方式的 DMG 和保留应用根目录的 ZIP。用 `hdiutil verify`、只读挂载和解压分别检查签名、`com.mxouai.relay`、版本、构建号、架构及组件清单。使用独立 `MXOUAI_DATA_DIR` 启动验证，Intel 经 Rosetta 测试不等于 Intel 实机验证。
- Mac 直传这四个附件到 `$STAGE/dist`，逐个比对两端 SHA-256。此时服务器应有以下 8 个附件，统一前缀 `MxouaiRelay-X.Y.Z-`：

| 平台 | 后缀（每项各两种架构） | 用途 |
|---|---|---|
| macOS | `macos-{arm64,x64}.dmg` | 手动安装 |
| macOS | `macos-{arm64,x64}.zip` | 自动更新、历史版本直链 |
| Windows | `windows-{arm64,x64}.exe` | 手动安装和自动更新 |
| Linux | `linux-{arm64,x64}.deb` | 手动安装和自动更新 |

## 6. 签发、更新网站、切换正式版

**签名前**确认全部构建和安装检查成功，服务器仍指向预期旧版本。先发布七个组件与 `servers.json` 到新的版本目录，从公网校验 8 个文件。保留旧组件，不覆盖旧路径。

**直拉模式的签名与普通模式不同。** [签名工具](../tool/relay_update.py) 的 `sign` 命令会读取本地全部 8 个文件，不能直接用于只有 Mac 文件的目录。此次在可信 Mac 按工具的 `describe`、`sign` 格式，结合本机实测值和经核验的服务器元数据签发：

- 对六个更新包分别签署 `baocode-update-v1\n<完整版本>\n<平台>\n<字节数>\n<SHA-256>\n`。更新 URL 为 `https://dl.mxouai.com/relay/X.Y.Z+N/<后缀>`，保留 `+`，不重定向。两个 DMG 摘要放进 `manual`。
- `pubDate` 取本次发布 UTC 时间。对 `mxouai-relay-v1\n` 加 `signed` 原始 UTF-8 字符串做独立 Ed25519 签名，生成 `desktop-manifest.json`。用客户端解析并验证六个平台：旧版发现新版、同版不下载。仅上传签名清单和校验表，绝不上传私钥。
- 服务器对实际 8 个文件调用 `verified` 和 `describe(..., signed=body)`，逐字段比较返回值，核对本地和服务器清单摘要、六个手动别名的 `SHA256SUMS-X.Y.Z-N.txt`。没有经过实际字节复核不得切换。

**官网**：备份当前中英文首页、下载页、签名说明、更新日志、`site.js` 和旧清单。更新版本、日期、签名限制、脚本缓存版本和校验表链接。同步上游时，日志按[正式版同步规则](auto-update.md#正式版同步)取本次固定上游 SHA 的中英文原文，日期取该正式 Release 的 `published_at`，不取本站部署日期。独立更新时，只在对应版本下补充已确认的 Relay 构建说明，不改上游原文和日期。保留品牌、历史锚点、导航和下载链接。

**切换**：持有 `/root/releases/.relay-update.lock`，重新核对旧指针、清单和网页摘要。上次在同一文件系统的隔离根目录复制旧清单、创建临时 `public` 指针，再调用 `relay_update.py activate` 生成已验签的候选目录。补齐 `MxouaiRelay-latest-mac-{arm64,x64}.zip` 两个兼容别名，核对别名集合和所有文件后移入正式版本目录。准备好网页和校验表，最后用同一文件系统上的软链替换原子切换 `public`。不要对正式根目录提前执行 `activate`，也不要运行旧 `sync-latest.py`。

## 7. 公网验收和回退

- 逐项核对 HTTPS 返回的实际内容和摘要。上次为 39 项：8 个 `latest` 别名、6 个 `/dl/` 手动入口、6 个签名更新地址、7 个远程组件及其清单、1 份更新清单、9 个网站文件和 1 份校验表。手动入口允许跳转到本站对应别名；更新地址禁止跳转。清单检查 `Cache-Control: no-store` 和客户端验签。
- 浏览中英文日志，逐条比对上游原文、日期和历史链接。记录版本、来源 SHA、构建 SHA、Run/Artifact ID、摘要、验证范围、旧指针和备份位置。检查更新提示不等于真实覆盖安装和重启验收。
- **旧版下载**：查旧签名清单的 `platforms`，不要使用指向新版的 `latest`。版本路由只接受 ZIP、EXE、DEB；版本化 DMG 返回 404 是现行路由行为。例：[2.0.14+47 Mac M1 / arm64 ZIP](https://dl.mxouai.com/relay/2.0.14+47/macos-arm64.zip)。
- **回退**：若切换失败，先检查当前指针和已落盘目录，避免重复激活。持锁核实上一个已签名目标和备份，恢复对应网页，原子切回旧 `public` 指针，再复验公网下载和清单。保留新旧版本包及组件，避免中断在途下载。已升级用户不会自动降级，需发布更高版本修复。

## 最近一次已验证发布：2026-12-22，2.0.15+49

- 源码 `1yuan@2be84837`，构建 `ci/relay-build-2.0.15-49@37b55ec0`。使用旧工作流：[原 Run](https://github.com/k23223/baocode/actions/runs/51077395315) 首次原生构建与检测成功，汇总上传成功，仅交付链接失败（curl 22，HTTP 状态未知）。后两次重跑的通配符混入旧汇总包，未覆盖首包。通过[单独交付](https://github.com/k23223/baocode/actions/runs/51085312057)重新申请链接。此记录不代表第 3、4 节新流程已经在线运行。
- 分发机直拉 Artifact `17556529188`，132669732 字节，SHA-256 `e7018adff21c60b715921ac29662106290b58cfd35ea7dbd672dfdc40cab9fbd`。组件 `2.0.15.49-799ccebeaf8d`，正式清单 SHA-256 `354971567a13dfdf03c84ca3ea0a99e2fdfacf3db40b92b4daafea04f7064727`。
- 四个 Mac 包本机上传；Windows/Linux 四端原生安装启动，Mac ARM 原生、Intel 经 Rosetta 启动。公网 39/39，客户端验签及升级判断 13/13，中英文独立说明已确认上线。未测真实覆盖升级和自动重启，平台签名限制同下。`.relay-2.0.15+48-r2-20c0b3c6` → `.relay-2.0.15+49`，新旧包各 8/8 验证通过。服务器 `stage-2.0.15-49.wWHlzONs` 保留 `release.md`、`backup/`，预告前的旧日志在 `notes/backup/`。

## 历史发布：2026-12-21，2.0.15+48（首次）

| 项目 | 记录 |
|---|---|
| 源码 | `665262d9` 合入 `upstream/main@661d8b3d` → `1yuan@8e38a592`；上游 `v2.0.15` 对应 `845971ee` |
| 构建 | Flutter 3.47.5；`ci/relay-build-2.0.15-48@1552135b`；[Actions 50830826850](https://github.com/k23223/baocode/actions/runs/50830826850) 10 项成功；未发布 GitHub Release |
| 服务器直拉 | Artifact `17452993548`，132161755 字节；SHA-256 `152c97a3614846af62dabed298fef0ed8cf24f2c1d6a6578ccdd24b764eccd04` |
| 组件 / 清单 | `2.0.15.48-ca3b8fe58851`；正式清单 SHA-256 `d774d58d5e1a2ad40c4eb656b689acfdb98a8e9b189d8b044f5039111a5dac3a` |
| 验收 | 28 项相关测试、13 项公网清单客户端检查、39 项 HTTPS 检查通过。Windows/Linux 四端原生安装启动；Mac ARM 原生、Intel 经 Rosetta 各启动 15 秒。未测 Intel 实机及完整跨版本覆盖升级。Mac 临时签名、未公证；Windows 无 Authenticode，DEB 无内嵌签名。 |
| 回退依据 | `.relay-approved-2.0.14+47` → `.relay-2.0.15+48`。服务器本次暂存目录 `stage-2.0.15.XH2EeLfO` 内保留 `backup/` 与 `release.md`；旧版 8 个附件已按原清单复核。 |
