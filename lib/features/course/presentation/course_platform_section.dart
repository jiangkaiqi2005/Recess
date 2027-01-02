import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/features/course/application/course_edit_session.dart';
import 'package:recess/features/course/presentation/course_platform_display.dart';

/// 「课程平台」区块：列表 + 添加/编辑/删除。改动随页面「保存」一起持久化。
class CoursePlatformSection extends ConsumerWidget {
  final CourseEditTarget target;
  const CoursePlatformSection({super.key, required this.target});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colorScheme = theme.colorScheme;
    final surfaceSubtle = AppColors.surfaceSubtle(theme.brightness);
    final (courseName, platforms) = ref.watch(
      courseEditSessionProvider(target).select((async) {
        final s = async.valueOrNull;
        return (
          s?.draft.name.trim() ?? '',
          s?.platforms ?? const <CoursePlatform>[],
        );
      }),
    );
    final session = ref.read(courseEditSessionProvider(target).notifier);

    Future<void> edit(int? index) async {
      final result = await showDialog<CoursePlatform>(
        context: context,
        builder: (_) => _CoursePlatformDialog(
          initial: index == null ? null : platforms[index],
        ),
      );
      if (result == null) return;
      if (index == null) {
        session.addPlatform(result);
      } else {
        session.replacePlatformAt(index, result);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '课程平台',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              ),
              onPressed: () => edit(null),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('添加平台'),
            ),
          ],
        ),
        Text(
          courseName.isEmpty
              ? '本学期所有同名课程共享这些平台'
              : '本学期所有名为“$courseName”的课程共享这些平台',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        if (platforms.isNotEmpty) const SizedBox(height: 8),
        for (var i = 0; i < platforms.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: surfaceSubtle,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
                side: BorderSide(
                  color: colorScheme.outlineVariant.withAlpha(
                    isDark ? 140 : 165,
                  ),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                dense: true,
                contentPadding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
                leading: Icon(
                  coursePlatformIcon(platforms[i].purpose),
                  size: 19,
                ),
                title: Text(
                  coursePlatformTitle(platforms[i]),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: platforms[i].url == null
                    ? null
                    : Text(
                        platformUrlLabel(platforms[i].url!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline, size: 19),
                  tooltip: '删除平台',
                  onPressed: () => session.removePlatformAt(i),
                ),
                onTap: () => edit(i),
              ),
            ),
          ),
      ],
    );
  }
}

/// 新增与修改课程平台共用的弹窗：用途、平台名（必填）、链接（可选）。
class _CoursePlatformDialog extends StatefulWidget {
  final CoursePlatform? initial;
  const _CoursePlatformDialog({this.initial});

  @override
  State<_CoursePlatformDialog> createState() => _CoursePlatformDialogState();
}

class _CoursePlatformDialogState extends State<_CoursePlatformDialog> {
  late CoursePlatformPurpose _purpose =
      widget.initial?.purpose ?? CoursePlatformPurpose.onlineCourse;
  late final _nameCtrl = TextEditingController(text: widget.initial?.name);
  late final _urlCtrl = TextEditingController(
    text: widget.initial?.url == null
        ? null
        : platformUrlLabel(widget.initial!.url!),
  );
  String? _nameError;
  String? _urlError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = '请填写平台名');
      return;
    }
    final url = normalizePlatformUrl(_urlCtrl.text);
    if (url.isNotEmpty && !isAllowedPlatformUrl(url)) {
      setState(() => _urlError = '需为 http(s):// 开头的完整地址或邮箱');
      return;
    }
    Navigator.of(context).pop(CoursePlatform(
      purpose: _purpose,
      name: name,
      url: url.isEmpty ? null : url,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? '添加平台' : '编辑平台'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<CoursePlatformPurpose>(
              initialValue: _purpose,
              decoration: const InputDecoration(labelText: '用途'),
              items: [
                for (final purpose in CoursePlatformPurpose.values)
                  DropdownMenuItem(
                    value: purpose,
                    child: Row(
                      children: [
                        Icon(coursePlatformIcon(purpose), size: 20),
                        const SizedBox(width: 10),
                        Text(purpose.label),
                      ],
                    ),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _purpose = v);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(
                labelText: '平台名',
                hintText: '如：学习通',
                errorText: _nameError,
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              decoration: InputDecoration(
                labelText: '链接或邮箱（可选）',
                hintText: 'https:// 或 name@example.com',
                errorText: _urlError,
                errorMaxLines: 2,
              ),
              keyboardType: TextInputType.url,
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('确定'),
        ),
      ],
    );
  }
}
