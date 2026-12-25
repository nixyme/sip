# 细品 iPhone

本目录提供 iPhone 客户端和 Mac 菜单栏工具。手机端要求 iOS 17 或更新版本，Mac 端要求 macOS 14 或更新版本。桌面端沿用 Sip 0.5.4 的本地数据结构。

## 在两台设备间同步

1. 在 Mac 上打开 Sip 和「细品同步」应用。点菜单栏的循环箭头，选一个 iCloud Drive 中的私人文件夹。工具会生成 `SipMobile.json`，运行期间每五分钟检查一次变化。也可以点「立即更新」。
2. 在 iPhone 的「细品 → 设置」选择同一个文件夹。首次授权后，回到前台时自动读取，前台运行每两分钟检查一次。下拉订阅或播客列表也能手动刷新。
3. 要使用桌面模型，请在 Mac 的「细品同步」里开启「AI 伴读与翻译」并保持两个 Mac 应用运行。手机的提问和回复会短暂存放在该文件夹的 `SipMobile-AI` 子目录。请使用自己控制的私人文件夹，避免其他人提交模型请求。

也可以将 `SipMobile.json` 放进 iPhone「文件 → 我的 iPhone → 细品」用于单次导入。此方式需要手动替换文件，AI 伴读需要共用文件夹。

## 功能范围

- Mac 只读访问 Sip 的 `sip-rss.db` 和 `media-core/subcast.db`，同步订阅、分组、文章、节目、HTTPS 音频、桌面划线、字号、行高、主题、明暗模式、播放速度和双语偏好。同步文件包含阅读内容及来源链接。模型密钥及桌面授权凭据仅在 Mac 使用。
- 文章优先使用桌面缓存，乔木来源可在线获取正文、改写和译文。缺少中文译文时可以请求桌面翻译。双语模式按设置顺序依次展示两份文本。长按选择文字后点「保存划线」。
- 播客支持后台播放、进度续听、倍速、快进和回退。优先读取桌面字幕，缺少时尝试节目提供的时间轴或乔木时间轴。点字幕跳转，点右侧笔形按钮保存。iOS 18 起可用系统翻译补充中文字幕，取决于语言支持和系统语言包。
- 手机划线和收听进度保存在本机。文件同步方向为 Mac 到 iPhone。AI 请求使用本机 Sip MCP 的 `sip_ask_content` 和 `sip_translate`。更换文件夹后需重新开启伴读。

## 构建

在仓库根目录运行以下命令。需要 Xcode 和 XcodeGen。

```sh
xcodegen generate --spec "mobile/project.yml"
open "mobile/SipMobile.xcodeproj"
```

选择 `SipSync` 构建 Mac 工具。选择 `SipPhone` 在 iPhone 模拟器运行，真机安装前在 Signing & Capabilities 中选择自己的开发团队。若标识冲突，请修改 Bundle Identifier。

Mac 工具支持命令行导出与一次性处理请求。参数为已有的私人文件夹路径。

```sh
"/Applications/SipSync.app/Contents/MacOS/SipSync" --export "/path/to/folder"
"/Applications/SipSync.app/Contents/MacOS/SipSync" --serve-once "/path/to/folder"
```

沿用上游 AGPL-3.0-only 许可。图标来自原仓库的 `assets/app-icon.png`。
