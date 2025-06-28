import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

final darkThemeData = ThemeData.dark().copyWith(
  appBarTheme: const AppBarTheme(
    systemOverlayStyle: SystemUiOverlayStyle.light,
    backgroundColor: Colors.transparent,
    elevation: 0,
  ),
  scaffoldBackgroundColor: Colors.black,
);

final lightThemeData = ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFFA8D5D1),
  ),
  appBarTheme: const AppBarTheme(
    systemOverlayStyle: SystemUiOverlayStyle.dark,
    backgroundColor: Colors.transparent,
    elevation: 0,
  ),
  scaffoldBackgroundColor: Colors.white,
);

bool isDarkMode(BuildContext context) {
  final currentBrightness = Theme.of(context).brightness;
  return currentBrightness == Brightness.dark;
}
