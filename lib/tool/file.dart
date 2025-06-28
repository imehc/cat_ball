import 'package:file_picker/file_picker.dart';

Future<String?> saveAs({
  String? fileName,
}) async {
  try {
    return await FilePicker.platform.saveFile(
      dialogTitle: 'Save as...',
      fileName: fileName ?? 'untitled',
    );
  } catch (e) {
    // print('Error saving file: $e');
    return null;
  }
}
