# 猫球 (Cat Ball)

一个基于 Flutter 的聊天应用，支持与 ChatGPT 进行对话。

## 功能特性

- 💬 与 ChatGPT 进行实时对话
- 🎤 语音输入支持
- 🌙 深色/浅色主题切换
- 📱 多平台支持 (iOS, Android, Web, Desktop)
- 📝 聊天记录管理
- 🔄 消息编辑功能
- 📤 聊天记录导出 (Markdown, 图片)
- 🌍 多语言支持 (中文, 英文)

## 消息编辑功能

### 如何编辑消息

1. **长按编辑**: 长按任何你发送的消息气泡，即可进入编辑模式
2. **点击编辑按钮**: 点击消息下方的编辑图标进入编辑模式
3. **编辑内容**: 在输入框中修改消息内容
4. **保存更改**: 点击保存按钮或按回车键保存修改
5. **取消编辑**: 点击取消按钮退出编辑模式

### 编辑功能特点

- ✅ 只支持编辑用户发送的消息
- ✅ 编辑后消息时间戳会自动更新
- ✅ 支持取消编辑操作
- ✅ 编辑时输入框会显示当前消息内容
- ✅ 支持删除消息功能

## 开发环境

- Flutter 3.0+
- Dart 3.0+
- Android Studio / VS Code

## 安装和运行

1. 克隆项目
```bash
git clone <repository-url>
cd cat_ball
```

2. 安装依赖
```bash
flutter pub get
```

3. 创建指定平台支持
```bash
flutter create --platforms [平台] .
```

4. 运行应用
```bash
flutter run
```

## 配置

### 应用配置

在首次使用前，需要在设置中配置：

1. **API Key**: 输入你的 OpenAI API Key
2. **服务地址**: 可选，配置反向代理地址

### Android 应用签名配置

如果要发布 Android 应用到 Google Play Store，需要配置应用签名：

#### 1. 生成签名证书

**macOS/Linux:**
```bash
keytool -genkey -v -keystore ~/catBall-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias catBall
```

**Windows:**
```bash
keytool -genkey -v -keystore D:\project\flutter\chatgpt\catBall-keystore.jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias catBall
```

#### 2. 创建 key.properties 文件

在 `android/` 目录下创建 `key.properties` 文件：

```properties
storePassword=your_store_password
keyPassword=your_key_password
keyAlias=catBall
storeFile=/path/to/your/catBall-keystore.jks
```

**示例配置：**
```properties
storePassword=catball
keyPassword=catball
keyAlias=catBall
storeFile=/Users/username/catBall-keystore.jks
```

#### 3. 更新 build.gradle.kts

在 `android/app/build.gradle.kts` 中添加签名配置：

```kotlin
android {
    // ... 其他配置 ...
    
    signingConfigs {
        create("release") {
            keyAlias = "catBall"
            keyPassword = "your_key_password"
            storeFile = file("/path/to/your/catBall-keystore.jks")
            storePassword = "your_store_password"
        }
    }
    
    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}
```

#### 4. 构建发布版本

```bash
flutter build apk --release
```

## 许可证

MIT License
