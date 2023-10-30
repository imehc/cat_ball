generate-file:
	# 生成对应代码 --delete-conflicting-outputs 可选，会在生成代码冲突的时候，删除原来的代码，重新生成
	flutter pub run build_runner clean && flutter pub run build_runner build --delete-conflicting-outputs
generate-file-watch:
	# 监听文件的修改自动生成代码
	flutter pub run build_runner watch --delete-conflicting-outputs