build-runner:
	# 生成对应代码 --delete-conflicting-outputs 可选，会在生成代码冲突的时候，删除原来的代码，重新生成
	flutter pub run build_runner clean && flutter pub run build_runner build --delete-conflicting-outputs
build-runner-watch:
	# 监听文件的修改自动生成代码
	flutter pub run build_runner watch --delete-conflicting-outputs
build-dmg:
	# 打包dmg 需要安装create-dmg
	cd ./packages && chmod +x generate_mac_dmg &&  ./generate_mac_dmg
gen-l10n:
	# 生成多语言文件,在 .dart_tool/flutter_gen/gen_l10n 可以看到生成的文件
	flutter gen-l10n