import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// 导入、恢复共用的文件选择器。未提供内容表示取消，也能直接传入非法字节。
class MemoryFilePicker extends FilePicker {
  MemoryFilePicker({this.name = 'courses'});

  final String name;
  String extension = 'json';
  Uint8List? bytes;

  set content(String? value) => bytes = value == null ? null : utf8.encode(value);

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final data = bytes;
    if (data == null) return null;
    return FilePickerResult([
      PlatformFile(name: '$name.$extension', size: data.length, bytes: data),
    ]);
  }
}
