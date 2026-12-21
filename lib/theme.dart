import 'package:cupertino_ui/cupertino_ui.dart';

enum AppThemeMode {
  system,
  light,
  dark,
}

const _seedPrimaryColor = Color(0xFF4A9E96);

const darkThemeData = CupertinoThemeData(
  brightness: Brightness.dark,
  primaryColor: Color(0xFFA8D5D1),
  scaffoldBackgroundColor: CupertinoColors.black,
  barBackgroundColor: Color(0xCC1C1C1E),
);

const lightThemeData = CupertinoThemeData(
  brightness: Brightness.light,
  primaryColor: _seedPrimaryColor,
  scaffoldBackgroundColor: CupertinoColors.systemGroupedBackground,
  barBackgroundColor: Color(0xCCF9F9F9),
);

bool isDarkMode(BuildContext context) {
  return CupertinoTheme.brightnessOf(context) == Brightness.dark;
}
