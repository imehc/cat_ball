import 'package:flutter/material.dart';

final darkThemeData = ThemeData.dark();

final lightThemeData = ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFFA8D5D1),
  ),
);

bool isDarkMode(BuildContext context) {
  final currentBrightness = Theme.of(context).brightness;
  return currentBrightness == Brightness.dark;
}
