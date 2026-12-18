/// 传输队列视图：
/// 遵循《精致桌面 UI 与交互动效实战指南》「批量任务、下载、备份」构图与
/// 「发现失败任务 → 展开原因 → 重试 → 看到完成结果」代表流程：
/// - 顶部以等宽大字展示当前聚合总速度与并发调控；
/// - 失败行支持就地平滑展开脱敏错误详情、一键复制与立即重试；
/// - 已完成下载直接显示真实落盘路径，支持一键在资源管理器定位文件或复制路径给 AI。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/constants.dart';
import '../../core/state/app_state.dart';
import '../../core/state/download_manager.dart';
import '../../core/state/upload_manager.dart';
import '../theme/app_theme.dart';
import '../widgets/refined_widgets.dart';

class TransferQueueView extends StatefulWidget {
  final AppState appState;

  const TransferQueueView({super.key, required this.appState});

  @override
  State<TransferQueueView> createState() => _TransferQueueViewState();
}

class _TransferQueueViewState extends State<TransferQueueView> {
  int _tab = 0; // 0 = 下载, 1 = 上传
  final Set<String> _expandedErrors = {};

  Future<void> _revealInExplorer(String filePath) async {
    if (!Platform.isWindows) return;
    try {
      await Process.start('explorer.exe', ['/select,$filePath']);
    } catch (_) {
      _toast('无法打开资源管理器');
    }
  }

  void _copyText(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    _toast('已复制$label');
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
      );
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final dl = widget.appState.downloadManager;
    final ul = widget.appState.uploadManager;

    return ListenableBuilder(
      listenable: Listenable.merge([dl, ul, widget.appState]),
      builder: (context, _) {
        final vip = widget.appState.account?.vipType ?? 0;
        final maxAllowed =
            (vip >= 2) ? kSvipMaxConcurrent : kNormalMaxConcurrent;
        final totalSpeed = _tab == 0 ? dl.totalSpeedBps : ul.totalSpeedBps;
        final speedParts = _splitSpeed(totalSpeed);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 顶部总览区：大号等宽实时速率 + 分段切换 + 并发调节
            Container(
              color: p.surface,
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _tab == 0 ? '下载队列' : '上传队列',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: p.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                speedParts.$1,
                                style: TextStyle(
                                  fontSize: 34,
                                  height: 1.05,
                                  fontWeight: FontWeight.w700,
                                  color: totalSpeed > 0 ? p.accent : p.ink,
                                  fontFeatures: AppFonts.tabular,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                speedParts.$2,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: p.muted,
                                ),
                              ),
                              const SizedBox(width: 18),
                              Text(
                                _tab == 0
                                    ? '进行中 ${dl.activeCount} · 排队 ${dl.queuedCount} · 总计 ${dl.tasks.length}'
                                    : '进行中 ${ul.activeCount} · 总计 ${ul.tasks.length}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: p.muted,
                                  fontFeatures: AppFonts.tabular,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const Spacer(),
                      // 下载 / 上传分段切换器
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: p.surfaceSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.edge),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _tabSegment(
                              '下载 (${dl.tasks.length})',
                              selected: _tab == 0,
                              p: p,
                              onTap: () => setState(() => _tab = 0),
                            ),
                            _tabSegment(
                              '上传 (${ul.tasks.length})',
                              selected: _tab == 1,
                              p: p,
                              onTap: () => setState(() => _tab = 1),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_tab == 0)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '并发下载数',
                              style: TextStyle(fontSize: 13, color: p.sub),
                            ),
                            const SizedBox(width: 8),
                            _stepper(
                              value: dl.maxConcurrent,
                              min: 1,
                              max: maxAllowed,
                              p: p,
                              onChanged: dl.setMaxConcurrent,
                            ),
                            const SizedBox(width: 8),
                            StatusPill(
                              label: vip >= 2 ? 'SVIP 最高 $maxAllowed 路' : '普通账号限 1 路',
                              foreground: vip >= 2 ? p.warn : p.muted,
                              background: vip >= 2 ? p.warnBg : p.surfaceSubtle,
                            ),
                          ],
                        ),
                      if (widget.appState.defaultDownloadDir.isNotEmpty)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.folder_outlined,
                                size: 15, color: p.muted),
                            const SizedBox(width: 5),
                            Text(
                              '默认目录：${widget.appState.defaultDownloadDir}',
                              style: TextStyle(fontSize: 12.5, color: p.muted),
                            ),
                          ],
                        ),
                      TextButton.icon(
                        onPressed: _tab == 0 ? dl.clearFinished : ul.clearFinished,
                        icon: const Icon(Icons.cleaning_services_outlined, size: 15),
                        label: const Text('清除已结束任务'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.edge),
            Expanded(
              child: _tab == 0
                  ? _buildDownloadList(dl, p)
                  : _buildUploadList(ul, p),
            ),
          ],
        );
      },
    );
  }

  Widget _tabSegment(
    String label, {
    required bool selected,
    required AppPalette p,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            AppMotion.tabSwitch,
            appReduceMotion: widget.appState.reduceMotion,
          ),
          curve: AppMotion.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? p.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: p.shadowNear,
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? p.ink : p.muted,
              fontFeatures: AppFonts.tabular,
            ),
          ),
        ),
      ),
    );
  }

  Widget _stepper({
    required int value,
    required int min,
    required int max,
    required AppPalette p,
    required ValueChanged<int> onChanged,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: p.surfaceSubtle,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.edge),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.remove_rounded, size: 16),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          SizedBox(
            width: 24,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: p.ink,
                fontFeatures: AppFonts.tabular,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add_rounded, size: 16),
            onPressed: value < max ? () => onChanged(value + 1) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildDownloadList(DownloadManager dl, AppPalette p) {
    final sorted = dl.sortedTasks;
    if (sorted.isEmpty) {
      return const EmptyStateView(
        icon: Icons.download_done_rounded,
        title: '暂无下载任务',
        description: '在文件浏览页双击或勾选文件即可加入下载队列；AI 通过 MCP 发起的下载也会实时显示在这里。',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: sorted.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final task = sorted[i];
        final expanded = _expandedErrors.contains(task.id);
        return _DownloadTaskTile(
          task: task,
          errorExpanded: expanded,
          reduceMotion: widget.appState.reduceMotion,
          onToggleError: () => setState(() {
            if (expanded) {
              _expandedErrors.remove(task.id);
            } else {
              _expandedErrors.add(task.id);
            }
          }),
          onPauseResume: () {
            if (task.status == DownloadStatus.paused) {
              dl.resume(task.id);
            } else {
              dl.pause(task.id);
            }
          },
          onRetry: () => dl.retry(task.id),
          onRemove: () => dl.remove(task.id),
          onReveal: task.completedLocalPath != null
              ? () => _revealInExplorer(task.completedLocalPath!)
              : null,
          onCopyPath: task.completedLocalPath != null
              ? () => _copyText(task.completedLocalPath!, '本地文件路径')
              : null,
          onCopyError: task.error != null
              ? () => _copyText(task.error!, '错误信息')
              : null,
        );
      },
    );
  }

  Widget _buildUploadList(UploadManager ul, AppPalette p) {
    final sorted = ul.sortedTasks;
    if (sorted.isEmpty) {
      return const EmptyStateView(
        icon: Icons.cloud_upload_outlined,
        title: '暂无上传任务',
        description: '在文件浏览页点击「上传」，或通过 MCP 工具上传本机文件。',
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: sorted.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final task = sorted[i];
        final expanded = _expandedErrors.contains(task.id);
        return _UploadTaskTile(
          task: task,
          errorExpanded: expanded,
          reduceMotion: widget.appState.reduceMotion,
          onToggleError: () => setState(() {
            if (expanded) {
              _expandedErrors.remove(task.id);
            } else {
              _expandedErrors.add(task.id);
            }
          }),
          onPauseResume: () {
            if (task.status == UploadStatus.paused) {
              ul.resume(task.id);
            } else {
              ul.pause(task.id);
            }
          },
          onRetry: () => ul.retry(task.id),
          onRemove: () => ul.remove(task.id),
          onCopyError: task.error != null
              ? () => _copyText(task.error!, '错误信息')
              : null,
        );
      },
    );
  }

  static (String, String) _splitSpeed(double bps) {
    if (bps <= 0) return ('0.0', 'MB/s');
    if (bps < 1024) return (bps.toStringAsFixed(0), 'B/s');
    if (bps < 1024 * 1024) return ((bps / 1024).toStringAsFixed(1), 'KB/s');
    return ((bps / 1024 / 1024).toStringAsFixed(2), 'MB/s');
  }
}

class _DownloadTaskTile extends StatelessWidget {
  final DownloadTask task;
  final bool errorExpanded;
  final bool reduceMotion;
  final VoidCallback onToggleError;
  final VoidCallback onPauseResume;
  final VoidCallback onRetry;
  final VoidCallback onRemove;
  final VoidCallback? onReveal;
  final VoidCallback? onCopyPath;
  final VoidCallback? onCopyError;

  const _DownloadTaskTile({
    required this.task,
    required this.errorExpanded,
    required this.reduceMotion,
    required this.onToggleError,
    required this.onPauseResume,
    required this.onRetry,
    required this.onRemove,
    this.onReveal,
    this.onCopyPath,
    this.onCopyError,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final isDone = task.status == DownloadStatus.done;
    final isFailed = task.status == DownloadStatus.failed;
    final isCanceled = task.status == DownloadStatus.canceled;
    final isPaused = task.status == DownloadStatus.paused;
    final isActive = task.status == DownloadStatus.downloading;

    final Color badgeFg = isDone
        ? p.success
        : (isFailed
            ? p.danger
            : (isPaused ? p.warn : (isCanceled ? p.muted : p.accent)));
    final Color badgeBg = isDone
        ? p.successBg
        : (isFailed
            ? p.dangerBg
            : (isPaused ? p.warnBg : (isCanceled ? p.surfaceSubtle : p.pale)));

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusPill(
                label: _statusLabel(task.status),
                foreground: badgeFg,
                background: badgeBg,
                showDot: isActive,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  task.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
              if (isActive) ...[
                const SizedBox(width: 12),
                Text(
                  task.speedText,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.accent,
                    fontFeatures: AppFonts.tabular,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${(task.progress * 100).toStringAsFixed(0)}%',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: p.muted,
                    fontFeatures: AppFonts.tabular,
                  ),
                ),
              ],
              const SizedBox(width: 8),
              if (isActive || isPaused || task.status == DownloadStatus.queued)
                IconButton(
                  tooltip: isPaused ? '继续下载' : '暂停',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    size: 19,
                  ),
                  onPressed: onPauseResume,
                ),
              if (isFailed || isCanceled)
                FilledButton.tonalIcon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('重试'),
                ),
              if (isDone && onCopyPath != null)
                TextButton.icon(
                  onPressed: onCopyPath,
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('复制路径'),
                ),
              if (isDone && onReveal != null)
                TextButton.icon(
                  onPressed: onReveal,
                  icon: const Icon(Icons.folder_open_rounded, size: 15),
                  label: const Text('定位文件'),
                ),
              IconButton(
                tooltip: '移除记录',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 17, color: p.muted),
                onPressed: onRemove,
              ),
            ],
          ),
          if (isActive || isPaused) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: task.total == null ? null : task.progress,
                minHeight: 5,
                backgroundColor: p.edge.withValues(alpha: 0.7),
                color: isPaused ? p.warn : p.accent,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  isDone && task.completedLocalPath != null
                      ? '${task.statusText} · ${task.completedLocalPath}'
                      : '${task.statusText} · ${task.remotePath}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isFailed ? p.danger : p.muted,
                    fontFeatures: AppFonts.tabular,
                  ),
                ),
              ),
              if (isFailed && task.error != null)
                TextButton(
                  onPressed: onToggleError,
                  child: Text(
                    errorExpanded ? '收起原因' : '查看原因',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
            ],
          ),
          // 失败任务就地展开详情（指南第 12 节代表流程）
          AnimatedSize(
            duration: AppMotion.duration(
              context,
              AppMotion.panel,
              appReduceMotion: reduceMotion,
            ),
            curve: AppMotion.easeOut,
            alignment: Alignment.topCenter,
            child: (isFailed && errorExpanded && task.error != null)
                ? Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: p.dangerBg,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SelectableText(
                            '[${task.errorCategory ?? 'error'}] ${task.error!}',
                            style: TextStyle(
                              fontFamily: AppFonts.monoFamily,
                              fontFamilyFallback: AppFonts.monoFallback,
                              fontSize: 12,
                              color: p.ink,
                              height: 1.5,
                            ),
                          ),
                        ),
                        if (onCopyError != null)
                          IconButton(
                            tooltip: '复制错误信息',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.copy_rounded,
                                size: 15, color: p.danger),
                            onPressed: onCopyError,
                          ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  static String _statusLabel(DownloadStatus s) {
    switch (s) {
      case DownloadStatus.queued:
        return '排队中';
      case DownloadStatus.downloading:
        return '下载中';
      case DownloadStatus.paused:
        return '已暂停';
      case DownloadStatus.done:
        return '已完成';
      case DownloadStatus.failed:
        return '失败';
      case DownloadStatus.canceled:
        return '已取消';
    }
  }
}

class _UploadTaskTile extends StatelessWidget {
  final UploadTask task;
  final bool errorExpanded;
  final bool reduceMotion;
  final VoidCallback onToggleError;
  final VoidCallback onPauseResume;
  final VoidCallback onRetry;
  final VoidCallback onRemove;
  final VoidCallback? onCopyError;

  const _UploadTaskTile({
    required this.task,
    required this.errorExpanded,
    required this.reduceMotion,
    required this.onToggleError,
    required this.onPauseResume,
    required this.onRetry,
    required this.onRemove,
    this.onCopyError,
  });

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final isDone = task.status == UploadStatus.done;
    final isFailed = task.status == UploadStatus.failed;
    final isCanceled = task.status == UploadStatus.canceled;
    final isPaused = task.status == UploadStatus.paused;
    final isActive = task.status == UploadStatus.uploading;

    final Color badgeFg = isDone
        ? p.success
        : (isFailed
            ? p.danger
            : (isPaused ? p.warn : (isCanceled ? p.muted : p.accent)));
    final Color badgeBg = isDone
        ? p.successBg
        : (isFailed
            ? p.dangerBg
            : (isPaused ? p.warnBg : (isCanceled ? p.surfaceSubtle : p.pale)));

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusPill(
                label: _statusLabel(task.status),
                foreground: badgeFg,
                background: badgeBg,
                showDot: isActive,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  task.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
              ),
              if (isActive) ...[
                const SizedBox(width: 12),
                Text(
                  task.speedText,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: p.accent,
                    fontFeatures: AppFonts.tabular,
                  ),
                ),
              ],
              const SizedBox(width: 8),
              if (isActive || isPaused || task.status == UploadStatus.queued)
                IconButton(
                  tooltip: isPaused ? '继续上传' : '暂停',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    size: 19,
                  ),
                  onPressed: onPauseResume,
                ),
              if (isFailed || isCanceled)
                FilledButton.tonalIcon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('重试'),
                ),
              IconButton(
                tooltip: '移除记录',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 17, color: p.muted),
                onPressed: onRemove,
              ),
            ],
          ),
          if (isActive || isPaused) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: task.total == null ? null : task.progress,
                minHeight: 5,
                backgroundColor: p.edge.withValues(alpha: 0.7),
                color: isPaused ? p.warn : p.accent,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${task.statusText} · 目标 ${task.remotePath}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isFailed ? p.danger : p.muted,
                    fontFeatures: AppFonts.tabular,
                  ),
                ),
              ),
              if (isFailed && task.error != null)
                TextButton(
                  onPressed: onToggleError,
                  child: Text(
                    errorExpanded ? '收起原因' : '查看原因',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
            ],
          ),
          AnimatedSize(
            duration: AppMotion.duration(
              context,
              AppMotion.panel,
              appReduceMotion: reduceMotion,
            ),
            curve: AppMotion.easeOut,
            alignment: Alignment.topCenter,
            child: (isFailed && errorExpanded && task.error != null)
                ? Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: p.dangerBg,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SelectableText(
                            '[${task.errorCategory ?? 'error'}] ${task.error!}',
                            style: TextStyle(
                              fontFamily: AppFonts.monoFamily,
                              fontFamilyFallback: AppFonts.monoFallback,
                              fontSize: 12,
                              color: p.ink,
                              height: 1.5,
                            ),
                          ),
                        ),
                        if (onCopyError != null)
                          IconButton(
                            tooltip: '复制错误信息',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(Icons.copy_rounded,
                                size: 15, color: p.danger),
                            onPressed: onCopyError,
                          ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  static String _statusLabel(UploadStatus s) {
    switch (s) {
      case UploadStatus.queued:
        return '排队中';
      case UploadStatus.uploading:
        return '上传中';
      case UploadStatus.paused:
        return '已暂停';
      case UploadStatus.done:
        return '已上传';
      case UploadStatus.failed:
        return '失败';
      case UploadStatus.canceled:
        return '已取消';
    }
  }
}
