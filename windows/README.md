# 轻贴 Windows · 独立实现（预览版）

这是一个根据 [HyPaste](https://github.com/ShiweiCao/HyPaste) 的公开功能说明独立编写的 Windows 10/11 原型。原项目使用 Swift/AppKit、SwiftUI、NSPasteboard、macOS 快捷键和 SQLite；这些平台接口不能直接在 Windows 上运行。这个实现使用 C#/.NET 8 与 Windows Forms，不复制原项目的源代码、图片、图标或构建脚本。尽管原仓库尚未附公开许可证，Windows 实现不依赖复制原代码；与原有 macOS 版本保持独立，便于作者审查。

## 使用

1. 启动应用。初始状态为暂停，点击「开始记录」才会接收新的剪贴板更新。
2. 复制文字、链接、图片或文件引用。通过界面或托盘查找历史，Ctrl+Shift+V 可快速打开。
3. 选中一条后预览，双击或「复制选中」，再回到目标应用按 Ctrl+V。
4. 多选文字/链接可「合并复制」，或「加入队列」，Ctrl+Alt+V 依次将下一条复制到系统剪贴板，再由用户手动粘贴。
5. 收藏、备注、类型和来源筛选可组合使用。「隐藏」只是从默认列表隐藏，**不是密码保护**；可勾选显示隐藏项查看。
6. 关闭主窗口后保留托盘，托盘菜单可暂停或退出。

## 隐私和边界

- 不联网、不上传、不调用遥测、不抓取网页；不读取既有系统剪贴板历史，不扫描文件内容，不监听全键盘。
- 默认关闭记录和磁盘保存，不会自动启动。内存限制 150 条、36 MiB 内容；单张图片限制 1200 万像素及 12 MiB PNG。超限清理最老未收藏项（必要时也清理最老收藏项）。
- 支持默认排除常用密码管理器进程和自定义进程名；尊重已知 Windows 历史/上传禁止标志。应用来源和敏感标志只能尽力识别；有些密码管理器或浏览器不会正确标记敏感内容。复制密码、令牌等之前请暂停，不应把本工具当作密码保险库。
- 可明确选择用当前 Windows 账号 DPAPI 加密历史，写入 %LOCALAPPDATA%\HyPasteWindows\history.dpapi。其他 Windows 账号通常无法解密，但同账号进程可尝试解密；不保证抵御同账号恶意软件或磁盘取证。关闭保存可选择删除旧文件，在关闭时不会再保存；未选择删除的旧加密历史仍存在。
- 图片以 PNG 保存，文件只存路径；链接不请求网页标题。因安全起见不发送模拟按键、不自动向其他窗口粘贴。富文本/HTML、URL 元信息、跨设备同步、面板原位自动粘贴尚未实现。
- 首次验证建议用测试文字和非敏感图片/文件。程序没有代码签名；不要绕过 Windows 安全警告。

## 构建

使用微软官方 .NET 8 SDK（Windows），在本目录运行：

```powershell
dotnet build HyPaste.Windows.csproj -c Release
dotnet run --project Tests/HistoryTests.csproj -c Release
dotnet publish HyPaste.Windows.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true
```

运行发布目录内的 HyPaste.Windows.exe。ARM64 可在发布命令中选择 win-arm64 架构。

## 验证

- 跨平台纯历史逻辑测试共 13 项：去重、元数据、隐藏、搜索、来源、收藏、文件路径散列、图片/Unicode 序列化、容量限制、淘汰等。
- Windows 应用构建与 x64 发布可在 Linux 通过 EnableWindowsTargeting 测试编译。但这不等同于真机 WinForms、剪贴板或热键测试。
- Windows 自测：运行发布目录的 HyPaste.Windows.exe --self-test，检查进程退出码。该测试使用合成数据，不启动记录或读取系统剪贴板，检查 DPAPI 往返、隐私标志与排除规则。
- 上游合并前请在 Windows 10/11 手动验证：暂停/启动监听、文本与链接、截图与文件引用、多选和队列、快捷键冲突、排除应用、加密历史重启加载、清空、托盘退出。验证仅使用合成内容。

## Contribution notes

This is an independently authored Windows companion prototype, not a direct port of the upstream source. It intentionally leaves the existing macOS files and release workflow untouched. Windows runtime testing is a review gate. The upstream macOS project is unmodified. No user clipboard records, credentials, or business data are included.
