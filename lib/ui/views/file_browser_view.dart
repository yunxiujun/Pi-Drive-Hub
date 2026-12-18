/// 桌面文件浏览器视图：
/// - 顶栏：当前网盘名称与面包屑 + 内联搜索框 + 排序切换 + 新建文件夹/上传；
/// - 中区：对齐的高密度文件表（文件夹优先、名称/大小/修改时间、悬停柔和底色、多选）；
/// - 右侧：按需展开的文件详情检查器（宽窗内嵌，窄窗弹层），一键下载到默认目录或另存为；
/// - 底部：多选时浮起玻璃悬浮操作条（列表底部自动预留滚动空间防遮挡）。
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n/strings.dart';
import '../../core/models/cloud_file.dart';
import '../../core/providers/auth_error.dart';
import '../../core/providers/cloud_provider.dart';
import '../../core/state/app_state.dart';
import '../../providers/baidu_client/baidu_client_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/refined_widgets.dart';

enum _SortField { name, size, modified }

class FileBrowserView extends StatefulWidget {
  final AppState appState;
  final CloudProvider provider;
  final VoidCallback onOpenTransfers;

  const FileBrowserView({
    super.key,
    required this.appState,
    required this.provider,
    required this.onOpenTransfers,
  });

  @override
  State<FileBrowserView> createState() => _FileBrowserViewState();
}

class _FileBrowserViewState extends State<FileBrowserView> {
  String _currentPath = '/';
  List<CloudFile>? _files;
  String? _error;
  bool _loading = false;

  // 搜索
  bool _searchMode = false;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  List<CloudFile>? _searchResults;
  bool _searching = false;

  // 排序
  _SortField _sortField = _SortField.name;
  bool _sortAsc = true;

  // 选中与多选
  CloudFile? _focusedFile;
  final Set<String> _selectedPaths = {};
  bool get _hasMultiSelection => _selectedPaths.isNotEmpty;

  // 防止旧目录请求覆写新目录
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant FileBrowserView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.provider.id != widget.provider.id) {
      _currentPath = '/';
      _files = null;
      _error = null;
      _searchMode = false;
      _searchResults = null;
      _searchCtrl.clear();
      _focusedFile = null;
      _selectedPaths.clear();
      _load();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await widget.provider.list(_currentPath);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _files = files;
        _loading = false;
        // 保持聚焦项仍有效
        if (_focusedFile != null) {
          _focusedFile = files
              .where((f) => f.path == _focusedFile!.path)
              .firstOrNull;
        }
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      final classified = classifyAuthError(e);
      setState(() {
        _loading = false;
        _error = classified.userMessage;
      });
    }
  }

  Future<void> _doSearch() async {
    final kw = _searchCtrl.text.trim();
    if (kw.isEmpty) {
      setState(() {
        _searchMode = false;
        _searchResults = null;
      });
      return;
    }
    setState(() {
      _searchMode = true;
      _searching = true;
      _searchResults = null;
      _selectedPaths.clear();
      _focusedFile = null;
    });
    try {
      final results = await widget.provider.search(kw);
      if (!mounted) return;
      setState(() {
        _searchResults = results;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _searching = false);
      _toast('${AppStrings.searchFailed}${sanitizeErrorText(e)}');
    }
  }

  void _clearSearch() {
    setState(() {
      _searchMode = false;
      _searchResults = null;
      _searchCtrl.clear();
    });
  }

  List<CloudFile> get _visibleFiles {
    final raw =
        _searchMode ? (_searchResults ?? const <CloudFile>[]) : (_files ?? const <CloudFile>[]);
    final list = List<CloudFile>.from(raw);
    list.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      int cmp;
      switch (_sortField) {
        case _SortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case _SortField.size:
          cmp = (a.size ?? 0).compareTo(b.size ?? 0);
        case _SortField.modified:
          final ta = a.serverModified ?? a.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
          final tb = b.serverModified ?? b.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
          cmp = ta.compareTo(tb);
      }
      return _sortAsc ? cmp : -cmp;
    });
    return list;
  }

  void _goTo(String path) {
    if (_searchMode) _clearSearch();
    setState(() {
      _currentPath = path;
      _files = null;
      _focusedFile = null;
      _selectedPaths.clear();
    });
    _load();
  }

  void _goUp() {
    if (_searchMode) {
      _clearSearch();
      return;
    }
    if (_currentPath == '/' || _currentPath.isEmpty) return;
    final segs = _currentPath.split('/').where((s) => s.isNotEmpty).toList();
    if (segs.length <= 1) {
      _goTo('/');
    } else {
      _goTo('/${segs.sublist(0, segs.length - 1).join('/')}');
    }
  }

  void _toggleSort(_SortField field) {
    setState(() {
      if (_sortField == field) {
        _sortAsc = !_sortAsc;
      } else {
        _sortField = field;
        _sortAsc = field == _SortField.name;
      }
    });
  }

  void _toggleCheck(CloudFile file) {
    setState(() {
      if (_selectedPaths.contains(file.path)) {
        _selectedPaths.remove(file.path);
      } else {
        _selectedPaths.add(file.path);
      }
    });
  }

  void _selectAll() {
    final files = _visibleFiles;
    setState(() {
      if (_selectedPaths.length == files.length && files.isNotEmpty) {
        _selectedPaths.clear();
      } else {
        _selectedPaths
          ..clear()
          ..addAll(files.map((e) => e.path));
      }
    });
  }

  // ==================== 文件业务操作 ====================

  Future<void> _downloadToDefault(CloudFile file) async {
    if (file.isDir) return;
    var dir = widget.appState.defaultDownloadDir;
    if (dir.isEmpty) {
      final picked = await FilePicker.platform.getDirectoryPath();
      if (picked == null) return;
      dir = picked;
      await widget.appState.setDefaultDownloadDir(picked);
    }
    widget.appState.downloadManager.add(
      widget.provider,
      file.path,
      dir,
      file.name,
    );
    _toastWithTransferAction('已加入下载队列：${file.name}');
  }

  Future<void> _downloadSaveAs(CloudFile file) async {
    if (file.isDir) return;
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir == null) return;
    widget.appState.downloadManager.add(
      widget.provider,
      file.path,
      dir,
      file.name,
    );
    _toastWithTransferAction('已加入下载队列：${file.name}');
  }

  Future<void> _batchDownload({bool chooseDir = false}) async {
    String? dir;
    if (chooseDir || widget.appState.defaultDownloadDir.isEmpty) {
      dir = await FilePicker.platform.getDirectoryPath();
      if (dir == null) return;
    } else {
      dir = widget.appState.defaultDownloadDir;
    }

    var count = 0;
    for (final f in _visibleFiles) {
      if (_selectedPaths.contains(f.path) && !f.isDir) {
        widget.appState.downloadManager.add(widget.provider, f.path, dir, f.name);
        count++;
      }
    }
    if (count == 0) {
      _toast('所选项目均为文件夹，请选择具体文件进行下载');
      return;
    }
    setState(() => _selectedPaths.clear());
    _toastWithTransferAction('已加入下载队列 $count 个文件');
  }

  Future<void> _upload() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (result == null || result.files.isEmpty) return;
    var count = 0;
    for (final f in result.files) {
      final path = f.path;
      if (path == null) continue;
      widget.appState.uploadManager.add(widget.provider, path, _currentPath);
      count++;
    }
    if (count > 0) {
      _toastWithTransferAction('已加入上传队列 $count 个文件');
    }
  }

  Future<void> _newFolder() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.newFolder),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          decoration: const InputDecoration(hintText: '输入新文件夹名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(AppStrings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(AppStrings.create),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    try {
      await widget.provider.createFolder(_currentPath, name);
      _toast('已创建文件夹「$name」');
      await _load();
    } catch (e) {
      _toast('${AppStrings.createFailed}${sanitizeErrorText(e)}');
    }
  }

  Future<void> _rename(CloudFile file) async {
    final ctrl = TextEditingController(text: file.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(file.isDir ? AppStrings.renameFolder : AppStrings.renameFile),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(AppStrings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(AppStrings.confirm),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (newName == null || newName.isEmpty || newName == file.name) return;
    try {
      await widget.provider.rename(file.path, newName);
      _toast('已重命名为「$newName」');
      await _load();
    } catch (e) {
      _toast('${AppStrings.renameFailed}${sanitizeErrorText(e)}');
    }
  }

  Future<void> _deleteSingle(CloudFile file) async {
    final p = AppPalette.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.deleteTitle),
        content: Text(AppStrings.deleteContent(file.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppStrings.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(AppStrings.delete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.provider.delete(file.path);
      if (_focusedFile?.path == file.path) _focusedFile = null;
      _selectedPaths.remove(file.path);
      _toast('已删除「${file.name}」');
      await _load();
    } catch (e) {
      _toast('${AppStrings.deleteFailed}${sanitizeErrorText(e)}');
    }
  }

  Future<void> _batchDelete() async {
    if (_selectedPaths.isEmpty) return;
    final p = AppPalette.of(context);
    final count = _selectedPaths.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.batchDeleteTitle),
        content: Text(AppStrings.batchDeleteContent(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppStrings.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(AppStrings.delete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final paths = _selectedPaths.toList();
      if (widget.provider is BaiduClientProvider) {
        await (widget.provider as BaiduClientProvider).deleteBatch(paths);
      } else {
        for (final path in paths) {
          await widget.provider.delete(path);
        }
      }
      setState(() {
        _selectedPaths.clear();
        _focusedFile = null;
      });
      _toast(AppStrings.deletedCount(paths.length));
      await _load();
    } catch (e) {
      _toast('${AppStrings.batchDeleteFailed}${sanitizeErrorText(e)}');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
      );
  }

  void _toastWithTransferAction(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 3),
          action: SnackBarAction(
            label: '查看队列',
            onPressed: widget.onOpenTransfers,
          ),
        ),
      );
  }

  // ==================== 界面构建 ====================

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final reduced = widget.appState.reduceMotion;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          _searchFocus.requestFocus();
        },
        const SingleActivator(LogicalKeyboardKey.f5): _load,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): _load,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_selectedPaths.isNotEmpty) {
            setState(() => _selectedPaths.clear());
          } else if (_searchMode) {
            _clearSearch();
          } else if (_focusedFile != null) {
            setState(() => _focusedFile = null);
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showInlineInspector =
                constraints.maxWidth >= 820 && _focusedFile != null;
            final showDateColumn = constraints.maxWidth >= 640;

            return Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeader(p, constraints.maxWidth),
                      _buildBreadcrumbRow(p),
                      Divider(height: 1, color: p.edge),
                      _buildTableHeader(p, showDateColumn),
                      Divider(height: 1, color: p.edge.withValues(alpha: 0.7)),
                      Expanded(
                        child: Stack(
                          children: [
                            _buildContent(p, showDateColumn),
                            // 多选玻璃悬浮操作条（仅在有多选时挂载 BackdropFilter，零空闲 GPU 开销）
                            if (_hasMultiSelection)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 16,
                                child: Center(
                                  child: _buildSelectionFloatBar(p),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // 右侧按需详情检查器（平滑展开，不抢主区空间）
                AnimatedSize(
                  duration: AppMotion.duration(
                    context,
                    AppMotion.panel,
                    appReduceMotion: reduced,
                  ),
                  curve: AppMotion.easeOut,
                  alignment: Alignment.centerLeft,
                  child: showInlineInspector
                      ? Container(
                          width: 288,
                          decoration: BoxDecoration(
                            color: p.surfaceSubtle,
                            border: Border(left: BorderSide(color: p.edge)),
                          ),
                          child: _buildInspector(_focusedFile!, p),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(AppPalette p, double width) {
    final compact = width < 680;
    final files = _visibleFiles;
    final folderTitle = _searchMode
        ? '搜索结果'
        : (_currentPath == '/'
            ? widget.provider.displayName
            : _currentPath.split('/').where((s) => s.isNotEmpty).last);

    return Container(
      color: p.surface,
      padding: const EdgeInsets.fromLTRB(22, 16, 20, 12),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_currentPath != '/' || _searchMode) ...[
                PressScaleButton(
                  tooltip: _searchMode ? '退出搜索' : '返回上级',
                  padding: const EdgeInsets.all(7),
                  reduceMotion: widget.appState.reduceMotion,
                  onTap: _goUp,
                  child: Icon(Icons.arrow_back_rounded, size: 18, color: p.ink),
                ),
                const SizedBox(width: 6),
              ],
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    folderTitle,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _loading || _searching
                        ? '正在加载…'
                        : '${files.length} 个项目${_searchMode ? ' · 关键词 “${_searchCtrl.text.trim()}”' : ''}',
                    style: TextStyle(
                      fontSize: 12,
                      color: p.muted,
                      fontFeatures: AppFonts.tabular,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: compact ? 180 : 230,
                child: TextField(
                  controller: _searchCtrl,
                  focusNode: _searchFocus,
                  onSubmitted: (_) => _doSearch(),
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    hintText: '搜索文件名 (Ctrl+F)',
                    prefixIcon:
                        Icon(Icons.search_rounded, size: 17, color: p.muted),
                    suffixIcon: _searchCtrl.text.isNotEmpty || _searchMode
                        ? IconButton(
                            tooltip: '清空搜索',
                            icon: Icon(Icons.close_rounded,
                                size: 15, color: p.muted),
                            onPressed: _clearSearch,
                          )
                        : null,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PressScaleButton(
                tooltip: '刷新目录 (F5)',
                padding: const EdgeInsets.all(8),
                borderSide: BorderSide(color: p.edge),
                backgroundColor: p.surface,
                reduceMotion: widget.appState.reduceMotion,
                onTap: _load,
                child: Icon(Icons.refresh_rounded, size: 18, color: p.ink),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _newFolder,
                icon: const Icon(Icons.create_new_folder_outlined, size: 17),
                label: Text(compact ? '新建' : '新建文件夹'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _upload,
                icon: const Icon(Icons.upload_file_rounded, size: 17),
                label: const Text('上传'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBreadcrumbRow(AppPalette p) {
    final segs = _currentPath.split('/').where((s) => s.isNotEmpty).toList();
    return Container(
      color: p.surface,
      padding: const EdgeInsets.fromLTRB(22, 0, 20, 10),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _crumbChip(
                    AppStrings.allFiles,
                    active: !_searchMode && segs.isEmpty,
                    p: p,
                    onTap: () => _goTo('/'),
                  ),
                  for (var i = 0; i < segs.length; i++) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Icon(Icons.chevron_right_rounded,
                          size: 16, color: p.muted),
                    ),
                    _crumbChip(
                      segs[i],
                      active: !_searchMode && i == segs.length - 1,
                      p: p,
                      onTap: () =>
                          _goTo('/${segs.sublist(0, i + 1).join('/')}'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_focusedFile != null)
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _focusedFile!.path));
                _toast('已复制网盘路径：${_focusedFile!.path}');
              },
              icon: const Icon(Icons.link_rounded, size: 15),
              label: const Text('复制路径', style: TextStyle(fontSize: 12.5)),
            ),
        ],
      ),
    );
  }

  Widget _crumbChip(
    String label, {
    required bool active,
    required AppPalette p,
    required VoidCallback onTap,
  }) {
    return PressScaleButton(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      borderRadius: 6,
      reduceMotion: widget.appState.reduceMotion,
      onTap: onTap,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          color: active ? p.ink : p.muted,
        ),
      ),
    );
  }

  Widget _buildTableHeader(AppPalette p, bool showDate) {
    final files = _visibleFiles;
    final allChecked = files.isNotEmpty && _selectedPaths.length == files.length;

    return Container(
      height: 36,
      color: p.surfaceSubtle,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Checkbox(
              value: allChecked,
              tristate: _selectedPaths.isNotEmpty && !allChecked,
              onChanged: files.isEmpty ? null : (_) => _selectAll(),
              visualDensity: VisualDensity.compact,
            ),
          ),
          Expanded(
            flex: 5,
            child: _sortButton('名称', _SortField.name, p, Alignment.centerLeft),
          ),
          SizedBox(
            width: 108,
            child: _sortButton('大小', _SortField.size, p, Alignment.centerRight),
          ),
          if (showDate)
            SizedBox(
              width: 146,
              child: _sortButton(
                '修改时间',
                _SortField.modified,
                p,
                Alignment.centerRight,
              ),
            ),
          const SizedBox(width: 92),
        ],
      ),
    );
  }

  Widget _sortButton(
    String label,
    _SortField field,
    AppPalette p,
    Alignment align,
  ) {
    final active = _sortField == field;
    return Align(
      alignment: align,
      child: InkWell(
        onTap: () => _toggleSort(field),
        borderRadius: BorderRadius.circular(5),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? p.ink : p.muted,
                ),
              ),
              if (active) ...[
                const SizedBox(width: 3),
                Icon(
                  _sortAsc
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  size: 13,
                  color: p.accent,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContent(AppPalette p, bool showDate) {
    if (_searchMode) {
      if (_searching) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
      }
      final results = _searchResults;
      if (results == null || results.isEmpty) {
        return EmptyStateView(
          icon: Icons.search_off_rounded,
          title: AppStrings.searchNoResult,
          description: '没有找到包含「${_searchCtrl.text.trim()}」的文件或文件夹。',
          actions: [
            OutlinedButton(
              onPressed: _clearSearch,
              child: const Text('返回当前目录'),
            ),
          ],
        );
      }
      return _buildListView(results, p, showDate);
    }

    if (_error != null) {
      return ErrorRetryView(
        title: '无法加载目录内容',
        detail: _error!,
        onRetry: _load,
      );
    }
    if (_files == null && _loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    final files = _visibleFiles;
    if (files.isEmpty) {
      return EmptyStateView(
        icon: Icons.folder_open_rounded,
        title: AppStrings.dirEmpty,
        description: '可以直接上传本机文件到此目录，或新建子文件夹整理资料。',
        actions: [
          FilledButton.icon(
            onPressed: _upload,
            icon: const Icon(Icons.upload_file_rounded, size: 17),
            label: const Text('上传文件'),
          ),
          OutlinedButton.icon(
            onPressed: _newFolder,
            icon: const Icon(Icons.create_new_folder_outlined, size: 17),
            label: const Text('新建文件夹'),
          ),
        ],
      );
    }
    return _buildListView(files, p, showDate);
  }

  Widget _buildListView(
    List<CloudFile> files,
    AppPalette p,
    bool showDate,
  ) {
    // 底部为悬浮操作栏预留滚动空间，确保最后一行永远可见可点
    final bottomPad = _hasMultiSelection ? 84.0 : 20.0;
    return Container(
      color: p.surface,
      child: ListView.separated(
        padding: EdgeInsets.only(bottom: bottomPad),
        itemCount: files.length,
        separatorBuilder: (_, __) =>
            Divider(height: 1, indent: 52, color: p.edge.withValues(alpha: 0.45)),
        itemBuilder: (context, index) {
          final file = files[index];
          final checked = _selectedPaths.contains(file.path);
          final focused = _focusedFile?.path == file.path;
          return _FileRow(
            file: file,
            checked: checked,
            focused: focused,
            showDate: showDate,
            showFullPathHint: _searchMode,
            reduceMotion: widget.appState.reduceMotion,
            onToggleCheck: () => _toggleCheck(file),
            onTap: () {
              if (_hasMultiSelection) {
                _toggleCheck(file);
              } else {
                setState(() => _focusedFile = file);
              }
            },
            onDoubleTap: () {
              if (file.isDir) {
                _goTo(file.path);
              } else {
                _downloadToDefault(file);
              }
            },
            onDownload: file.isDir ? null : () => _downloadToDefault(file),
            onSaveAs: file.isDir ? null : () => _downloadSaveAs(file),
            onRename: () => _rename(file),
            onDelete: () => _deleteSingle(file),
          );
        },
      ),
    );
  }

  Widget _buildSelectionFloatBar(AppPalette p) {
    final count = _selectedPaths.length;
    return GlassFloatBar(
      reduceMotion: widget.appState.reduceMotion,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '已选 $count 项',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: p.ink,
              fontFeatures: AppFonts.tabular,
            ),
          ),
          const SizedBox(width: 12),
          Container(width: 1, height: 18, color: p.edge),
          const SizedBox(width: 10),
          FilledButton.icon(
            onPressed: () => _batchDownload(chooseDir: false),
            icon: const Icon(Icons.download_rounded, size: 17),
            label: const Text('下载到默认目录'),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: () => _batchDownload(chooseDir: true),
            child: const Text('另存为…'),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _batchDelete,
            style: TextButton.styleFrom(foregroundColor: p.danger),
            icon: const Icon(Icons.delete_outline_rounded, size: 17),
            label: const Text('删除'),
          ),
          const SizedBox(width: 4),
          IconButton(
            tooltip: '取消选择 (Esc)',
            icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
            onPressed: () => setState(() => _selectedPaths.clear()),
          ),
        ],
      ),
    );
  }

  Widget _buildInspector(CloudFile file, AppPalette p) {
    final modified = file.serverModified ?? file.modified;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
          child: Row(
            children: [
              Text(
                '项目详情',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.muted,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: '关闭详情',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 18, color: p.muted),
                onPressed: () => setState(() => _focusedFile = null),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: p.edge),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(child: FileTypeIcon(file: file, size: 42)),
                const SizedBox(height: 14),
                SelectableText(
                  file.name,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                _metaRow('类型', file.isDir ? '文件夹' : '文件', p),
                if (!file.isDir)
                  _metaRow('大小', file.sizeText.isEmpty ? '未知' : file.sizeText, p),
                if (modified != null)
                  _metaRow('修改时间', _formatDateTime(modified), p),
                _metaRow('网盘路径', file.path, p, mono: true),
                const SizedBox(height: 18),
                if (file.isDir)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _goTo(file.path),
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: const Text('打开文件夹'),
                    ),
                  )
                else ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _downloadToDefault(file),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: const Text('下载到默认目录'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _downloadSaveAs(file),
                      icon: const Icon(Icons.drive_file_move_outlined, size: 17),
                      label: const Text('选择目录下载…'),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _rename(file),
                        child: const Text('重命名'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.danger,
                          side: BorderSide(color: p.danger.withValues(alpha: 0.4)),
                        ),
                        onPressed: () => _deleteSingle(file),
                        child: const Text('删除'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _metaRow(String label, String value, AppPalette p, {bool mono = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11.5, color: p.muted)),
          const SizedBox(height: 2),
          SelectableText(
            value,
            style: TextStyle(
              fontFamily: mono ? AppFonts.monoFamily : AppFonts.uiFamily,
              fontFamilyFallback:
                  mono ? AppFonts.monoFallback : AppFonts.uiFallback,
              fontSize: mono ? 12 : 13,
              color: p.ink,
              fontFeatures: AppFonts.tabular,
            ),
          ),
        ],
      ),
    );
  }

  static String _formatDateTime(DateTime dt) {
    final l = dt.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }
}

class _FileRow extends StatefulWidget {
  final CloudFile file;
  final bool checked;
  final bool focused;
  final bool showDate;
  final bool showFullPathHint;
  final bool reduceMotion;
  final VoidCallback onToggleCheck;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final VoidCallback? onDownload;
  final VoidCallback? onSaveAs;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  const _FileRow({
    required this.file,
    required this.checked,
    required this.focused,
    required this.showDate,
    required this.showFullPathHint,
    required this.reduceMotion,
    required this.onToggleCheck,
    required this.onTap,
    required this.onDoubleTap,
    required this.onDownload,
    required this.onSaveAs,
    required this.onRename,
    required this.onDelete,
  });

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hovered = false;
  DateTime? _lastTapAt;

  void _handleTap() {
    final now = DateTime.now();
    final isDouble = _lastTapAt != null &&
        now.difference(_lastTapAt!) < const Duration(milliseconds: 350);
    if (isDouble) {
      _lastTapAt = null;
      widget.onDoubleTap();
      return;
    }
    _lastTapAt = now;
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final modified = widget.file.serverModified ?? widget.file.modified;
    final bg = (widget.checked || widget.focused)
        ? p.pale
        : (_hovered ? p.sidebarHover.withValues(alpha: 0.55) : Colors.transparent);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleTap,
        child: AnimatedContainer(
          duration: AppMotion.duration(
            context,
            AppMotion.hover,
            appReduceMotion: widget.reduceMotion,
          ),
          height: widget.showFullPathHint ? 52 : 44,
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Checkbox(
                  value: widget.checked,
                  onChanged: (_) => widget.onToggleCheck(),
                  visualDensity: VisualDensity.compact,
                ),
              ),
              FileTypeIcon(file: widget.file, size: 20),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: widget.focused
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: p.ink,
                      ),
                    ),
                    if (widget.showFullPathHint)
                      Text(
                        widget.file.path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: p.muted),
                      ),
                  ],
                ),
              ),
              SizedBox(
                width: 108,
                child: Text(
                  widget.file.isDir ? '—' : widget.file.sizeText,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: p.muted,
                    fontFeatures: AppFonts.tabular,
                  ),
                ),
              ),
              if (widget.showDate)
                SizedBox(
                  width: 146,
                  child: Text(
                    modified == null
                        ? '—'
                        : _FileBrowserViewState._formatDateTime(modified),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: p.muted,
                      fontFeatures: AppFonts.tabular,
                    ),
                  ),
                ),
              SizedBox(
                width: 92,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (!widget.file.isDir && (_hovered || widget.focused))
                      IconButton(
                        tooltip: '下载到默认目录',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 34,
                          height: 34,
                        ),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: EdgeInsets.zero,
                        ),
                        icon: Icon(Icons.download_rounded,
                            size: 18, color: p.accent),
                        onPressed: widget.onDownload,
                      ),
                    PopupMenuButton<String>(
                      tooltip: AppStrings.more,
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(34, 34),
                        fixedSize: const Size(34, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                      ),
                      iconSize: 18,
                      icon: Icon(Icons.more_horiz_rounded,
                          size: 18, color: p.muted),
                      onSelected: (v) {
                        switch (v) {
                          case 'download':
                            widget.onDownload?.call();
                          case 'save_as':
                            widget.onSaveAs?.call();
                          case 'rename':
                            widget.onRename();
                          case 'delete':
                            widget.onDelete();
                        }
                      },
                      itemBuilder: (_) => [
                        if (!widget.file.isDir) ...[
                          const PopupMenuItem(
                            value: 'download',
                            child: Text('下载到默认目录'),
                          ),
                          const PopupMenuItem(
                            value: 'save_as',
                            child: Text('下载到其他目录…'),
                          ),
                        ],
                        PopupMenuItem(
                          value: 'rename',
                          child: Text(AppStrings.rename),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(AppStrings.delete),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
