import 'package:share_plus/share_plus.dart';

Future shareFiles(List<String> paths) async {
  return Share.shareXFiles(
    paths.map((e) => XFile(e)).toList(),
    text: "cat ball",
  );
}
