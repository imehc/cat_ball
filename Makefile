generate-g-dart:
	# 生成对应代码
	flutter pub run build_runner clean && flutter pub run build_runner build --delete-conflicting-outputs