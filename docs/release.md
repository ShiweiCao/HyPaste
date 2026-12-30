# 构建与发布轻贴

## 首次发布前

发布版面向 Apple Silicon 和 macOS 14 及以上版本。它内置 Sparkle，通过 GitHub 最新正式 Release 的 [appcast.xml](https://github.com/ShiweiCao/HyPaste/releases/latest/download/appcast.xml) 检查更新。向公众分发时，清单和安装包必须可公开下载。第一次正式发布前没有在线更新源。

1. 发布者在自己的 Mac 上**加密备份** `~/Library/Application Support/HyPaste/Release/` 整个目录。它包含证书、私钥及密码，仅限当前用户读取。不要把这些文件添加到仓库、日志、聊天或发布包中。丢失原件会影响后续签名和升级。
2. 在源码根目录运行 `bash Scripts/release.sh` 做本地验证。当前公钥和证书指纹已固定在 `Scripts/release-public.conf`。不要重新生成。仅在全新发行渠道首次初始化、尚无密钥和公开配置时使用 `Scripts/setup-release.sh`。
3. 仓库就绪后，用有管理权限的账号登录 [GitHub CLI](https://cli.github.com/)，核对目标仓库为 `ShiweiCao/HyPaste`。运行 `bash Scripts/configure-github-secrets.sh`，将密钥写入该仓库的 Actions Secrets。脚本通过标准输入传值，检测到同名密钥会停止。若首次上传中断，核对并清理本次未完成的配置后再重试。
4. 限制仓库写入和工作流修改权限，保护默认分支。只有可信代码才能接触发布密钥。将工作流放入默认分支后，在 **Actions → Build HyPaste → Run workflow** 选择默认分支并启动。其他分支会跳过。提交代码和创建标签都不会触发构建。

工作流使用三个秘密值。 `HYPASTE_P12_BASE64` 是发布证书及私钥的 P12 文件编码，`HYPASTE_P12_PASSWORD` 是 P12 密码，`HYPASTE_SPARKLE_KEY` 是用于签署 ZIP 和更新清单的独立 Ed25519 私钥。临时钥匙串只用于签名。缺少密钥或与固定公钥不匹配时，构建会失败。

## 发布新版本

先更新 `Info.plist` 中的 `CFBundleShortVersionString` 和 `CFBundleVersion`。Sparkle 根据递增的构建号判断新旧。保持应用标识、发布证书和更新公钥不变。

用本版内容替换仓库根目录的 [CHANGELOG.md](../CHANGELOG.md)。首行写 `# 轻贴 x.y.z`，版本号与 `CFBundleShortVersionString` 一致。每条独占一行，格式为 `- **标题**　说明`，标题后使用全角空格。应用内的「更新日志」、Sparkle 更新提示和 GitHub Release 共用这份文案。只保留当前版本的说明，旧版记录留在对应的 GitHub Release。

| 模式 | 结果 |
| --- | --- |
| 仅下载（默认） | 在运行页面下载 ZIP，构建产物保留 14 天，不创建版本标签。 |
| 创建草稿 | 在 Releases 中检查两个文件，补充更新说明，确认版本仍比最新正式版高后发布并设为 Latest。 |
| 正式发布 | 测试通过后，以所选提交创建版本标签，发布 ZIP 和签名清单。 |

工作流遇到重复标签、已有草稿或构建号未递增时会停止发布。已有草稿直接从 Releases 发布。每个版本都应保留原始 ZIP 和 `appcast.xml`，不要修改、重命名或重新压缩，避免破坏签名和下载地址。仅下载和未发布的草稿都不会触发用户更新。

## 本机验证

`bash Scripts/release.sh` 在临时目录中编译，下载并校验固定版本的 [Sparkle](https://sparkle-project.org/)，在签名后打包，解压并检查嵌套签名、运行回归测试、生成并验证签名清单。两个产物位于 `.build/release-assets/`。脚本不会替换正在使用的轻贴，也不会发布。

发布版使用固定自签名证书，未经 Apple 公证。macOS 可能拦截首次启动。建议安装在「应用程序」目录。用户从本机编译版或旧临时签名版切换到发布版时，可能需要重新授权一次。以后同一发布身份通常可沿用授权，由系统最终决定。自编译版沿用各自的签名，继续通过 `Scripts/build.sh` 手动更新。
