import 'import_diagnostic.dart';

/// 课程平台的用途。[key] 是持久化与备份 JSON 中使用的稳定键，不随文案变化。
enum CoursePlatformPurpose {
  onlineCourse('online_course', '网课'),
  lab('lab', '实验'),
  homework('homework', '作业'),
  group('group', '课程群'),
  other('other', '其他');

  final String key;
  final String label;

  const CoursePlatformPurpose(this.key, this.label);

  /// 按持久化键解析；未知键返回 null，由调用方决定跳过或回退。
  static CoursePlatformPurpose? fromKey(String? key) {
    for (final purpose in values) {
      if (purpose.key == key) return purpose;
    }
    return null;
  }
}

/// 课程平台：同一学期内某门课（按课程名）使用的一个外部平台，
/// 例如“网课：学习通”。归属规则见 docs/adr/0001。
class CoursePlatform {
  final CoursePlatformPurpose purpose;
  final String name; // 非空
  final String? url;

  const CoursePlatform({required this.purpose, required this.name, this.url})
    : assert(name != '', 'name must not be empty');

  /// 备份与 JSON 导入共用的条目格式。
  Map<String, dynamic> toJson() => {
    'purpose': purpose.key,
    'name': name,
    'url': url,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CoursePlatform &&
          purpose == other.purpose &&
          name == other.name &&
          url == other.url;

  @override
  int get hashCode => Object.hash(purpose, name, url);
}

/// 同一学期内按课程名分组的课程平台：课程名 → 该课的平台（组内有序）。
typedef CoursePlatformGroups = Map<String, List<CoursePlatform>>;

final _emailPattern = RegExp(r'^[^@\s/:?#]+@[^@\s/:?#]+\.[^@\s/:?#]+$');

/// 课程平台链接仅允许 http/https 与 mailto，防止导入文件携带任意协议的 URI
///（如 intent://、content://）被外部打开。
bool isAllowedPlatformUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  if (uri.scheme == 'mailto') return _emailPattern.hasMatch(uri.path);
  return (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

/// 规范化用户填写或导入的链接：裸邮箱地址补成 `mailto:`，其余只去首尾空白。
String normalizePlatformUrl(String input) {
  final trimmed = input.trim();
  return _emailPattern.hasMatch(trimmed) ? 'mailto:$trimmed' : trimmed;
}

/// 链接的展示文本：mailto 链接只显示邮箱地址，其余原样返回。
String platformUrlLabel(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && uri.scheme == 'mailto' ? uri.path : url;
}

/// 是否为邮箱链接（mailto）。
bool isMailtoPlatformUrl(String url) =>
    Uri.tryParse(url)?.scheme == 'mailto';

/// 解析 JSON 中的 `platforms` 字段：`{"<课程名>": [{"purpose", "name", "url"}]}`。
///
/// 备份恢复与 JSON 课表导入共用。用途键未知、平台名为空或条目不是对象时跳过
/// 该条（整条未导入，记 [ImportDiagnosticKind.skipped]）；裸邮箱补成 mailto，
/// 链接协议非 http/https/mailto 时保留条目但忽略链接，同样记入 [diagnostics]
///（[ImportDiagnosticKind.partial]）；字段整体不是对象时视为没有平台。
CoursePlatformGroups parseCoursePlatformGroups(
  Object? raw, {
  List<ImportDiagnostic>? diagnostics,
}) {
  final CoursePlatformGroups result = {};
  if (raw is! Map) return result;
  for (final entry in raw.entries) {
    final courseName = entry.key.toString().trim();
    final items = entry.value;
    if (courseName.isEmpty || items is! List) {
      _recordSkipped(
        diagnostics,
        courseName.isEmpty ? '课程平台' : '课程平台「$courseName」',
        '分组格式非法',
      );
      continue;
    }
    for (var i = 0; i < items.length; i++) {
      final parsed = _parsePlatformItem(
        items[i],
        record: '课程平台「$courseName」第${i + 1}条',
        diagnostics: diagnostics,
      );
      if (parsed != null) {
        result.putIfAbsent(courseName, () => []).add(parsed);
      }
    }
  }
  return result;
}

void _recordSkipped(
  List<ImportDiagnostic>? diagnostics,
  String record,
  String reason,
) {
  diagnostics?.add(ImportDiagnostic(
    kind: ImportDiagnosticKind.skipped,
    record: record,
    reason: reason,
  ));
}

CoursePlatform? _parsePlatformItem(
  Object? item, {
  required String record,
  List<ImportDiagnostic>? diagnostics,
}) {
  if (item is! Map) {
    _recordSkipped(diagnostics, record, '非对象');
    return null;
  }
  final purpose = CoursePlatformPurpose.fromKey(item['purpose']?.toString());
  final name = item['name']?.toString().trim() ?? '';
  if (purpose == null || name.isEmpty) {
    _recordSkipped(diagnostics, record, '用途或平台名非法');
    return null;
  }
  final normalized = normalizePlatformUrl(item['url']?.toString() ?? '');
  String? url = normalized.isEmpty ? null : normalized;
  if (url != null && !isAllowedPlatformUrl(url)) {
    url = null;
    diagnostics?.add(ImportDiagnostic(
      kind: ImportDiagnosticKind.partial,
      record: record,
      reason: '链接协议不允许，已忽略',
    ));
  }
  return CoursePlatform(purpose: purpose, name: name, url: url);
}
