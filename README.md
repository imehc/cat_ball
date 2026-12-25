# Gomao（戈矛）

基于 Flutter 的跨平台 AI 客户端（macOS / Windows / Linux / iOS / Android）。

## 目录结构

```text
.
├── .github/workflows/           # CI、依赖自动更新与多平台 Release 流水线
├── android/                     # Android 原生工程
├── ios/                         # iOS 原生工程
├── macos/                       # macOS 原生工程
├── windows/                     # Windows 原生工程
├── linux/                       # Linux 原生工程
├── assets/                      # 图标、启动页与品牌资源
├── scripts/                     # 品牌资源生成与 Skills 同步脚本
├── lib/
│   ├── main.dart                # 应用入口
│   ├── app/                     # 根组件、路由（go_router）与主题令牌
│   │   └── theme/               # 断点、色板令牌与 Cupertino 主题
│   ├── core/                    # 底层基础设施
│   │   ├── database/            # Drift SQLite 表定义、DAO 与 FTS5 索引
│   │   ├── logging/             # 脱敏日志工具
│   │   ├── network/             # Dio 工厂、SSE/NDJSON 解析与统一异常
│   │   ├── storage/             # 附件存储、安全密钥库、偏好设置与书签
│   │   └── utils/               # 平台适配、SemVer 与文本工具
│   ├── protocols/               # 多协议大模型适配层
│   │   ├── adapters/            # OpenAI Chat/Responses、Anthropic、Gemini、Ollama
│   │   ├── parsers/             # <think> 思维链流式解析器
│   │   └── presets/             # 服务商与模型预设
│   ├── features/                # 业务模块（按领域分包）
│   │   ├── chat/                # 对话控制器、分支树、工作区与主界面
│   │   │   ├── application/     # 流式推理调度、会话状态与语音/导出服务
│   │   │   ├── domain/          # 消息块、分支树、会话参数与工作区模型
│   │   │   └── presentation/    # composer / markdown / messages / preview / sidebar
│   │   ├── providers/           # 服务商与模型管理
│   │   ├── assistants/          # 助手预设管理
│   │   ├── attachments/         # 文件/图片/PDF 处理与预览组件
│   │   ├── tools/               # MCP 客户端、Skills 注册表与内置文件工具
│   │   ├── settings/            # 通用设置、缓存清理、备份与 WebDAV 同步
│   │   └── update/              # GitHub Releases 检查、校验与安装引导
│   ├── shared/                  # 跨模块通用组件（AppShell、顶栏、弹窗、Diff）
│   ├── l10n/                    # 多语言 ARB 与生成代码（zh / en）
│   └── resources/               # 静态资源索引
└── test/                        # 单元测试与 Widget 测试（与 lib/ 结构镜像）
```

## 开发环境

- Flutter `3.50+`（CI 使用 `3.50.3`）
- Dart `3.11+`
- Linux 构建需安装系统依赖：
  ```bash
  sudo apt-get install -y clang cmake ninja-build pkg-config \
    libgtk-3-dev libx11-dev libxi-dev liblzma-dev libsecret-1-dev \
    libjsoncpp-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
  ```

## 快速开始

```bash
git clone https://github.com/imehc/gomao.git
cd gomao

flutter pub get
flutter gen-l10n
flutter run -d macos
```

### 常用命令

```bash
# 代码生成（修改 Drift / Riverpod / Freezed 后执行）
make build-runner

# 格式、静态分析与测试（与 CI 门禁一致）
dart format --output=none --set-exit-if-changed lib/ test/
flutter analyze --fatal-infos --fatal-warnings
flutter test
```

## 发布与签名

推送 `v*` 标签自动触发 `.github/workflows/release.yml` 构建全平台产物并发布至 GitHub Releases：

```bash
git tag v2.0.0
git push origin v2.0.0
```

### Android 签名配置

- 本地打包：在 `android/key.properties` 填写 `storePassword`、`keyPassword`、`keyAlias`、`storeFile`（已忽略提交；未配置时自动回退 debug 签名）。
- GitHub Actions：在仓库 Secrets 配置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。

## 许可证

MIT License
