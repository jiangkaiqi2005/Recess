import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/core/widgets/fluid_bottom_sheet.dart';
import 'package:recess/data/repositories/backup_repository.dart';
import 'package:recess/features/notification/application/notification_service.dart';
import 'package:recess/features/notification/application/reminder_settings_provider.dart';
import 'package:recess/features/update/application/app_update_controller.dart';
import 'package:recess/features/update/presentation/update_dialog.dart';
import '../application/course_palette_provider.dart';
import '../application/current_time_line_provider.dart';
import '../application/haptics_settings_provider.dart';
import '../application/theme_mode_provider.dart';
import 'section_time_editor.dart';
import '../application/backup_service.dart';

/// 项目 GitHub 仓库地址（支持我们）。
const String _githubUrl = 'https://github.com/jiangkaiqi2005/recess';

/// 设置页：主题切换、节次时间自定义、导入/导出、学期管理入口。
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  /// 异步读取 App 版本号（如 "1.1.0 (13)"）。
  static final Future<String> _versionFuture = PackageInfo.fromPlatform().then(
    (p) => 'v${p.version} (${p.buildNumber})',
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    final paletteStyle = ref.watch(coursePaletteStyleProvider);
    final hapticsEnabled = ref.watch(hapticsEnabledProvider);
    final timeLineSettings = ref.watch(currentTimeLineSettingsProvider);
    final reminder = ref.watch(reminderSettingsProvider);
    final appUpdate = ref.watch(appUpdateControllerProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
      ),
      body: ListView(
        children: [
          // ── 外观与交互 ──
          const _SectionHeader('外观与交互'),
          _AppearanceCard(
            mode: mode,
            onChanged: (next) {
              AppHaptics.tick();
              ref.read(themeModeProvider.notifier).setThemeMode(next);
            },
          ),
          _CoursePaletteCard(
            style: paletteStyle,
            onChanged: (next) {
              AppHaptics.tick();
              ref.read(coursePaletteStyleProvider.notifier).setStyle(next);
            },
          ),
          SwitchListTile(
            key: const Key('settings-haptics-switch'),
            secondary: const Icon(Icons.vibration_outlined),
            title: const Text('触感反馈'),
            subtitle: const Text('翻周、点按与菜单扫选时提供细腻线性马达震动'),
            value: hapticsEnabled,
            onChanged: (enabled) async {
              await ref
                  .read(hapticsEnabledProvider.notifier)
                  .setEnabled(enabled);
              if (enabled) AppHaptics.press();
            },
          ),
          SwitchListTile(
            key: const Key('settings-week-current-time-line-switch'),
            secondary: const Icon(Icons.view_week_outlined),
            title: const Text('课表页当前时刻线'),
            subtitle: const Text('在整周课表当前周今天位置显示当前时刻细线'),
            value: timeLineSettings.showInWeekView,
            onChanged: (enabled) async {
              AppHaptics.press();
              await ref
                  .read(currentTimeLineSettingsProvider.notifier)
                  .setShowInWeekView(enabled);
            },
          ),
          SwitchListTile(
            key: const Key('settings-day-current-time-line-switch'),
            secondary: const Icon(Icons.today_outlined),
            title: const Text('今日页当前时刻线'),
            subtitle: const Text('在单日视图今天位置显示当前时刻细线与时刻标签'),
            value: timeLineSettings.showInDayView,
            onChanged: (enabled) async {
              AppHaptics.press();
              await ref
                  .read(currentTimeLineSettingsProvider.notifier)
                  .setShowInDayView(enabled);
            },
          ),
          const Divider(height: 1),

          // ── 学期 ──
          const _SectionHeader('学期'),
          _setting(
            Icons.calendar_month_outlined, '学期管理',
            '创建、切换、编辑学期',
            () => context.push('/semester'),
          ),
          const Divider(height: 1),

          // ── 节次时间 ──
          const _SectionHeader('节次时间'),
          _setting(
            Icons.schedule_outlined, '自定义节次时间',
            '调整第一节时间，后续节次同步顺延',
            () => _showSectionTimeEditor(context),
          ),
          const Divider(height: 1),

          // ── 提醒 ──
          const _SectionHeader('提醒'),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_active_outlined),
            title: const Text('课前提醒'),
            subtitle: const Text('在每节课开始前几分钟提醒你'),
            value: reminder.enabled,
            onChanged: (enabled) async {
              if (enabled) {
                final granted =
                    await ref.read(notificationServiceProvider).requestPermission();
                if (!context.mounted) return;
                if (!granted) {
                  AppHaptics.error();
                  showMessage(context, '需要通知权限才能开启课前提醒，请在系统设置中授权');
                  return;
                }
              }
              AppHaptics.press();
              await ref.read(reminderSettingsProvider.notifier).setEnabled(enabled);
            },
          ),
          if (reminder.enabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Text('提前', style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SegmentedButton<int>(
                      segments: [
                        for (final m in reminderLeadOptions)
                          ButtonSegment(value: m, label: Text('$m 分钟')),
                      ],
                      selected: {reminder.leadMinutes},
                      showSelectedIcon: false,
                      onSelectionChanged: (s) {
                        AppHaptics.tick();
                        ref
                            .read(reminderSettingsProvider.notifier)
                            .setLeadMinutes(s.first);
                      },
                    ),
                  ),
                ],
              ),
            ),
          const Divider(height: 1),

          // ── 数据 ──
          const _SectionHeader('数据'),
          _setting(
            Icons.menu_book_outlined, '课程抓取使用说明',
            '查看从登录教务系统到导入课程的完整步骤',
            () => context.push('/import/guide'),
          ),
          _setting(
            Icons.school_outlined, '从教务系统导入',
            '登录学校教务系统，一键抓取课表',
            () => context.push('/import/webview'),
          ),
          _setting(
            Icons.file_download_outlined, '导入课程',
            '从 .ics / .json 文件批量导入',
            () => context.push('/import'),
          ),
          _setting(
            Icons.file_upload_outlined, '导出备份',
            '把全部学期和课程导出并分享保存',
            () => _exportData(context, ref),
          ),
          _setting(
            Icons.settings_backup_restore, '从备份恢复',
            '用导出的 JSON 文件替换当前全部数据',
            () => _restoreData(context, ref),
          ),
          const Divider(height: 1),

          // ── 应用更新 ──
          const _SectionHeader('应用更新'),
          ListTile(
            leading: const Icon(Icons.system_update_alt_rounded),
            title: const Text('检查更新'),
            subtitle: Text(_updateSubtitle(appUpdate)),
            trailing:
                appUpdate.isBusy
                    ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                    : const Icon(Icons.chevron_right),
            onTap:
                appUpdate.isBusy
                    ? null
                    : () {
                        AppHaptics.press();
                        _checkForUpdates(context, ref, appUpdate);
                      },
          ),
          const Divider(height: 1),

          // ── 关于 ──
          const _SectionHeader('关于'),
          _setting(
            Icons.code, 'GitHub 仓库',
            '欢迎 Star 与反馈 Issue，支持项目持续开发',
            () => _openGithub(context),
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('版本'),
            subtitle: FutureBuilder<String>(
              future: _versionFuture,
              builder: (context, snap) => Text(snap.data ?? '…'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _setting(IconData icon, String title, String subtitle, VoidCallback onTap) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () {
        AppHaptics.press();
        onTap();
      },
    );
  }

  String _updateSubtitle(AppUpdateState state) {
    switch (state.status) {
      case AppUpdateStatus.idle:
        return '每天自动检查 GitHub 正式版本，也可手动检查';
      case AppUpdateStatus.checking:
        return '正在检查新版本…';
      case AppUpdateStatus.updateAvailable:
        return '可更新到 ${state.release?.tagName ?? '新版本'}';
      case AppUpdateStatus.upToDate:
        return '已是最新版本${state.installedVersion == null ? '' : ' · v${state.installedVersion}'}';
      case AppUpdateStatus.downloading:
        return '正在下载 ${(state.progress * 100).round()}%';
      case AppUpdateStatus.installing:
        return '安装包已下载，请在系统页面确认安装';
      case AppUpdateStatus.failed:
        return state.message ?? '更新失败，点按重试';
    }
  }

  Future<void> _checkForUpdates(
    BuildContext context,
    WidgetRef ref,
    AppUpdateState currentState,
  ) async {
    if (currentState.release != null &&
        (currentState.status == AppUpdateStatus.updateAvailable ||
            currentState.status == AppUpdateStatus.failed)) {
      await showAppUpdateDialog(context, currentState.release!);
      return;
    }

    final release =
        await ref.read(appUpdateControllerProvider.notifier).checkForUpdate();
    if (!context.mounted) return;
    if (release != null) {
      await showAppUpdateDialog(context, release);
      return;
    }

    final result = ref.read(appUpdateControllerProvider);
    showMessage(context, result.message ?? '未发现可用更新');
  }

  /// 打开 GitHub 仓库页面（外部浏览器）。
  Future<void> _openGithub(BuildContext context) async {
    final uri = Uri.parse(_githubUrl);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else if (context.mounted) {
        showMessage(context, '无法打开浏览器，请手动访问：$_githubUrl');
      }
    } catch (e) {
      if (context.mounted) showMessage(context, '打开失败：$e');
    }
  }

  void _showSectionTimeEditor(BuildContext context) {
    showFluidModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const SectionTimeEditor(),
    );
  }

  Future<void> _exportData(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(backupServiceProvider).exportToJson();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('导出失败：$e')));
    }
  }

  /// 选择备份文件 → 确认覆盖 → 全量恢复。
  Future<void> _restoreData(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (result == null || result.files.isEmpty) return;
    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null) {
      messenger.showSnackBar(const SnackBar(content: Text('无法读取所选文件')));
      return;
    }

    if (!context.mounted) return;
    // 解析校验：先确认这是合法备份，再询问是否覆盖（避免覆盖后才发现文件无效）。
    final BackupFile backup;
    final int previewSemesters;
    try {
      backup = BackupFile.parseBytes(bytes);
      previewSemesters = backup.semesters.length;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('备份文件无效：$e')));
      return;
    }

    final confirm = await confirmAction(
      context,
      title: '恢复备份？',
      message: '将用备份中的 $previewSemesters 个学期替换当前全部学期和课程，'
          '此操作不可撤销。确定继续吗？',
      confirmLabel: '恢复',
      filled: true,
    );
    if (!confirm || !context.mounted) return;

    try {
      final result2 = await ref.read(backupServiceProvider).restore(backup);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '已恢复 ${result2.semesterCount} 个学期、${result2.courseCount} 门课程',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('恢复失败：$e')));
    }
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;
  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 主题模式使用直接可见的分段按钮，避免把最常用的外观选项藏进下拉菜单。
class _AppearanceCard extends StatelessWidget {
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onChanged;

  const _AppearanceCard({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveBrightness = theme.brightness;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    effectiveBrightness == Brightness.dark
                        ? Icons.dark_mode_rounded
                        : Icons.light_mode_rounded,
                    size: 20,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('显示模式', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        mode == ThemeMode.system
                            ? '当前跟随系统使用${effectiveBrightness == Brightness.dark ? '深色' : '浅色'}模式'
                            : mode == ThemeMode.dark
                            ? '降低夜间使用时的屏幕眩光'
                            : '明亮清晰，适合日间查看课表',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto_outlined, size: 18),
                    label: Text('系统'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined, size: 18),
                    label: Text('浅色'),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined, size: 18),
                    label: Text('深色'),
                  ),
                ],
                selected: {mode},
                showSelectedIcon: false,
                onSelectionChanged: (selection) => onChanged(selection.first),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 课程配色选择：经典原色或蓝染和色，下方仅展示八色实色预览。
class _CoursePaletteCard extends StatelessWidget {
  final CoursePaletteStyle style;
  final ValueChanged<CoursePaletteStyle> onChanged;

  const _CoursePaletteCard({required this.style, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final swatches = AppConstants.courseSwatchPalette(style);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.palette_outlined,
                    size: 20,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('课程配色', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        style == CoursePaletteStyle.nippon
                            ? '蓝染和色 · 传统染织低饱和色，白字更清晰'
                            : '经典原色 · 保留当前默认配色',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<CoursePaletteStyle>(
                segments: const [
                  ButtonSegment(
                    value: CoursePaletteStyle.classic,
                    label: Text('经典原色'),
                  ),
                  ButtonSegment(
                    value: CoursePaletteStyle.nippon,
                    label: Text('蓝染和色'),
                  ),
                ],
                selected: {style},
                showSelectedIcon: false,
                onSelectionChanged: (selection) => onChanged(selection.first),
              ),
            ),
            const SizedBox(height: 12),
            ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.backgroundDark
                      : AppColors.backgroundLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < swatches.length; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 26),
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Color(AppConstants.courseDisplayColor(
                              swatches[i],
                              dark: isDark,
                              style: style,
                            )),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'Aa',
                              maxLines: 1,
                              softWrap: false,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
