import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../application/app_update_controller.dart';
import '../domain/app_release.dart';

Future<void> showAppUpdateDialog(
  BuildContext context,
  AppRelease release,
) async {
  await showDialog<void>(
    context: context,
    builder: (_) => _AppUpdateDialog(fallbackRelease: release),
  );
}

class _AppUpdateDialog extends ConsumerWidget {
  final AppRelease fallbackRelease;

  const _AppUpdateDialog({required this.fallbackRelease});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(appUpdateControllerProvider);
    final notifier = ref.read(appUpdateControllerProvider.notifier);
    final activeRelease = state.release ?? fallbackRelease;
    final isDownloading = state.status == AppUpdateStatus.downloading;
    final isInstalling = state.status == AppUpdateStatus.installing;
    final isBusy = isDownloading || isInstalling;
    final failed = state.status == AppUpdateStatus.failed;

    return PopScope(
      canPop: !isBusy,
      child: AlertDialog(
        icon: const Icon(Icons.system_update_alt_rounded),
        title: Text('发现新版本 ${activeRelease.tagName}'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (state.installedVersion != null)
                  Text(
                    '当前版本 v${state.installedVersion}  ·  '
                    '${_formatBytes(activeRelease.apkSize)}',
                    style: theme.textTheme.bodySmall,
                  ),
                if (activeRelease.notes.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('更新内容', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  SelectableText(activeRelease.notes),
                ],
                const SizedBox(height: 16),
                if (isDownloading) ...[
                  LinearProgressIndicator(value: state.progress),
                  const SizedBox(height: 8),
                ],
                if (state.message != null)
                  Text(
                    state.message!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: failed ? theme.colorScheme.error : null,
                    ),
                  ),
                if (!isBusy) ...[
                  const SizedBox(height: 10),
                  Text(
                    '下载完成后会打开 Android 系统安装页；首次使用可能需要允许“安装未知来源应用”。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (isDownloading)
            TextButton(
              onPressed: notifier.cancelDownload,
              child: const Text('取消下载'),
            )
          else
            TextButton(
              onPressed: isInstalling ? null : () => Navigator.of(context).pop(),
              child: const Text('稍后'),
            ),
          if (!isBusy)
            TextButton(
              onPressed:
                  () => launchUrl(
                    activeRelease.pageUrl,
                    mode: LaunchMode.externalApplication,
                  ),
              child: const Text('发布页面'),
            ),
          FilledButton.icon(
            onPressed: isBusy ? null : notifier.downloadAndInstall,
            icon:
                isDownloading
                    ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                    : const Icon(Icons.download_rounded),
            label: Text(
              _primaryActionLabel(
                state,
                hasDownloadedApk: notifier.hasDownloadedApk,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _primaryActionLabel(
  AppUpdateState state, {
  required bool hasDownloadedApk,
}) {
  if (state.status == AppUpdateStatus.downloading) {
    return '${(state.progress * 100).round()}%';
  }
  if (state.status == AppUpdateStatus.installing) return '正在打开安装页';
  if (hasDownloadedApk) return '重试安装';
  if (state.status == AppUpdateStatus.failed) return '重新下载';
  return '下载并安装';
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '大小未知';
  final megabytes = bytes / (1024 * 1024);
  return '${megabytes.toStringAsFixed(megabytes >= 10 ? 1 : 2)} MB';
}
