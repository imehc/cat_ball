build-runner:
	# 生成对应代码 --delete-conflicting-outputs 可选，会在生成代码冲突的时候，删除原来的代码，重新生成
	dart run build_runner clean && dart run build_runner build --delete-conflicting-outputs
build-runner-watch:
	# 监听文件的修改自动生成代码
	dart run build_runner watch --delete-conflicting-outputs
gen-l10n:
	# 生成多语言文件,在 lib/l10n 可以看到生成的文件
	flutter gen-l10n
gen-launcher-icons-init:
	# 生成图标配置文件
	flutter pub run flutter_launcher_icons:generate
gen-launcher-icons:
	# 替换全平台应用图标（含夜间/着色/Android 自适应单色图标）
	dart run flutter_launcher_icons
gen-native-spalsh:
	# 生成浅色与夜间原生启动页
	dart run flutter_native_splash:create
gen-brand-assets:
	# 重新渲染 Gomao（戈矛）图标与启动页母图并同步全平台原生资源
	swift scripts/generate_brand_assets.swift && dart run flutter_launcher_icons && dart run flutter_native_splash:create

gen-android-signing-mac:
	# mac生成应用签名
	keytool -genkey -v -keystore ~/catBall-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias catBall
gen-android-signing-win:
	# windows生成应用签名
	keytool -genkey -v -keystore %userprofile%\catBall-keystore.jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias catBall

build-apk:
  # 安卓打包 安卓应用签名 https://developer.android.google.cn/studio/publish/app-signing?hl=zh-cn#sign-apk
	# flutter build apk --target-platform android-arm64
	flutter build apk --release
build-dmg:
	# 打包dmg 需要安装create-dmg
	cd ./packages && chmod +x generate_mac_dmg &&  ./generate_mac_dmg

gen-assets:
	# 生成图片路径
	# install https://pub.dev/packages/spider#installation
	@if ! [ -x "$$(command -v spider)" ]; then \
		dart pub global activate spider; \
	fi && \
	spider build --watch

# 升级版本参考https://pub.dev/packages/pub_version_plus

skills-install:
	# 根据 skills-lock.json 拉取/还原项目级 skills 文档
	./scripts/skills.sh install

skills-update:
	# 更新项目级 skills 文档并刷新 skills-lock.json
	./scripts/skills.sh update

skills-list:
	# 查看当前项目已安装的 skills
	./scripts/skills.sh list

