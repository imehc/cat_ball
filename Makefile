build-runner:
	# 生成对应代码 --delete-conflicting-outputs 可选，会在生成代码冲突的时候，删除原来的代码，重新生成
	flutter pub run build_runner clean && flutter pub run build_runner build --delete-conflicting-outputs
build-runner-watch:
	# 监听文件的修改自动生成代码
	flutter pub run build_runner watch --delete-conflicting-outputs
gen-l10n:
	# 生成多语言文件,在 .dart_tool/flutter_gen/gen_l10n 可以看到生成的文件
	flutter gen-l10n
gen-launcher-icons-init:
	# 生成图标配置文件
	flutter pub run flutter_launcher_icons:generate
gen-launcher-icons:
	# 替换图标
	flutter pub run flutter_launcher_icons
gen-native-spalsh:
	# 生成启动页
	dart run flutter_native_splash:create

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

version-major:
	# https://pub.dev/packages/pub_version_plus#usage
	flutter pub run pub_version_plus:main major
version-minor:
	flutter pub run pub_version_plus:main minor
version-patch:
	flutter pub run pub_version_plus:main patch
version-build:
	flutter pub run pub_version_plus:main build
