# Gomao（戈矛）

一个现代、克制的跨平台多协议 AI 客户端，基于 Flutter 构建，原生适配 **macOS / Windows / Linux** 桌面端与 **iOS / Android** 移动端，并随系统与设置自动切换中英文应用名（**戈矛 / Gomao**）。

## 核心特性

### 多协议与推理体验
- **五大原生协议适配器**：支持 **OpenAI Chat 兼容**（DeepSeek / Kimi / Qwen / OpenRouter / 硅基流动 / One-API 等）、**OpenAI Responses**、**Anthropic (Claude)**、**Google Gemini** 与本地 **Ollama**，支持一键测试连通与自动拉取模型列表；
- **丝滑流式输出与思考链路**：60fps 逐字渐显流式渲染、实时 `tok/s` 速率与 Token 用量统计、可折叠思考过程卡片（支持 `reasoning_content` / `<think>` / Claude Extended Thinking / Gemini Thoughts）及 `默认 / 轻度 / 均衡 / 深度` 思考强度控制；
- **无损分支树与队列控制**：支持编辑历史消息创建新分支、重新生成与换模型重试（`< 1 / 2 >` 自由切换）、中途停止后**原地续写**、生成中排队发送与一键插队（`Cmd/Ctrl + Shift + Enter`）；
- **自动上下文压缩**：上下文接近窗口上限时自动压缩早期轮次为紧凑摘要，也支持在「上下文与用量」面板手动触发。

### Agent 工具、工作区与 Diff 预览
- **本地工作区与文件工具（桌面端）**：支持工作区关联单个或多个本地目录，内置目录浏览、全文搜索、文件读写与 Git 分支感知，支持 `@` 上下文文件检索与 `/` 技能快速调用；
- **Patience + Myers 精确 Diff 与一键回退**：AI 修改文件时提供行级与词元级内联高亮 Diff 预览（以及 Markdown ` ```diff ` 代码块渲染），支持权限审批与一键回退/重新应用；
- **MCP 与 Skills 生态**：支持 Streamable HTTP 与桌面端本地 Stdio MCP 服务自动发现与调用，支持 `SKILL.md` 本地技能管理与在线搜索一键安装 `skills.sh` 社区技能；
- **多步工具防重与熔断**：内置只读工具规范化去重缓存、多步周期环路检测与强制总结兜底，避免重复空转。

### 富媒体与实时产物预览（Canvas / Artifacts）
- **右侧可折叠分栏预览工作台（桌面端）与全屏预览（移动端）**：
  - **HTML / CSS / JS 动画与交互页**：macOS / iOS / Android 内嵌原生 WebView 沙盒实时渲染，Windows / Linux 支持一键在系统浏览器中打开；
  - **Mermaid 流程图 / 时序图 / 架构图 / 甘特图**：自动跟随浅/深色主题渲染；
  - **SVG 矢量图形**：全平台离线原生矢量渲染与缩放；
  - 对话流内默认以紧凑卡片折叠呈现，支持点击展开右侧分栏（200ms 平滑滑入/收起 + 拖拽调宽）、预览/代码（多语言语法高亮）切换、重播刷新与导出保存；
- **完整 Markdown、LaTeX 与图片灯箱**：支持 4 种 LaTeX 公式语法（`$`、`$$`、`\(...\)`、`\[...\]`）、表格、语法高亮代码块、网络图片与 Base64 内联图，点击即可进入全屏毛玻璃缩放灯箱。

### 多模态、存储与跨端更新
- **多模态输入**：支持图片、PDF、Markdown 及常见代码文档附件（桌面端支持拖拽与 `Cmd/Ctrl + V` 粘贴剪贴板图片，移动端支持相册/拍照/文件），内置语音录制转写；
- **本地优先存储与备份**：Drift SQLite + FTS5 全文检索、API Key 系统安全密钥库存储，支持 JSON 本地备份恢复、WebDAV 同步与会话导出为 Markdown；
- **GitHub Releases 自动更新**：桌面端与 Android 支持启动静默检查、SHA-256 完整性校验与一键下载安装。

---

## 桌面端快捷键

| 快捷键 | 功能 |
|---|---|
| `Cmd / Ctrl + N` | 新建对话 |
| `Cmd / Ctrl + B` | 折叠 / 展开左侧侧边栏 |
| `Cmd / Ctrl + K` | 聚焦会话搜索框 |
| `Cmd / Ctrl + ,` | 打开设置 |
| `Cmd / Ctrl + V` | 粘贴剪贴板图片或文本 |
| `Cmd / Ctrl + Shift + Enter` | 生成中立即插队发送 |
| `Esc` | 关闭弹层 / 取消编辑 |

---

## 开发环境

- **Flutter**: `3.50+`（CI 使用 `3.50.3`）
- **Dart**: `3.11+`
- **桌面原生构建依赖**：
  - macOS：Xcode + CocoaPods
  - Windows：Visual Studio（Desktop development with C++）
  - Linux：`clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev libjsoncpp-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev`

---

## 快速开始

```bash
# 1. 克隆仓库
git clone https://github.com/imehc/cat_ball.git
cd cat_ball

# 2. 安装依赖与生成多语言代码
flutter pub get
flutter gen-l10n

# 3. （修改 Drift / Riverpod / Freezed 定义后）生成代码
make build-runner

# 4. 运行应用（macOS / Windows / Linux / iOS / Android）
flutter run -d macos
```

### 常用校验命令

```bash
dart format --output=none --set-exit-if-changed lib/ test/
flutter analyze --fatal-infos --fatal-warnings
flutter test
```

---

## 发布与更新配置（GitHub Releases）

项目内置了 `.github/workflows/release.yml` 自动发布流水线，推送 `v*` 标签即可自动构建 **Android APK、macOS DMG、Windows Setup EXE + ZIP、Linux tar.gz** 并生成 `checksums.txt`（SHA-256）发布至 GitHub Releases：

```bash
git tag v2.0.1
git push origin v2.0.1
```

### Android 正式签名配置（保障覆盖升级不冲突）

`android/app/build.gradle.kts` 已支持自动读取 `android/key.properties`（未配置时本地自动回退 debug 签名）。

1. **生成发布证书**（可直接使用 `make gen-android-signing-mac` 或 `make gen-android-signing-win`）：
   ```bash
   keytool -genkey -v -keystore ~/gomao-upload-keystore.jks \
     -keyalg RSA -keysize 2048 -validity 10000 -alias gomao
   ```
2. **本地打包**：创建 `android/key.properties`（已加入 `.gitignore`，不会误提交）：
   ```properties
   storePassword=your_store_password
   keyPassword=your_key_password
   keyAlias=gomao
   storeFile=/absolute/path/to/gomao-upload-keystore.jks
   ```
3. **GitHub Actions 自动签名**：在仓库 **Settings → Secrets and variables → Actions** 中配置以下 4 个 Secrets：
   - `ANDROID_KEYSTORE_BASE64`：`base64 -i ~/gomao-upload-keystore.jks | pbcopy`
   - `ANDROID_KEYSTORE_PASSWORD`
   - `ANDROID_KEY_ALIAS`
   - `ANDROID_KEY_PASSWORD`

---

## 许可证

MIT License
