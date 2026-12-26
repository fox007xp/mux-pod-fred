// ignore_for_file: use_build_context_synchronously

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n_ext.dart';
import '../../providers/download_provider.dart';
import '../../providers/file_browser_provider.dart';
import '../../providers/file_transfer_provider.dart';
import '../../providers/markdown_preview_provider.dart';
import '../../services/sftp/file_entry.dart';
import '../../theme/design_colors.dart';
import 'file_browser_app_bar.dart';
import 'file_browser_body.dart';
import 'file_browser_dialogs.dart';
import 'file_browser_download_flow.dart';
import 'file_browser_upload_flow.dart';
import 'markdown_preview_screen.dart';
import 'text_preview/text_preview_screen.dart';
import 'widgets/file_action_menu.dart';
import 'widgets/path_bar.dart';

/// SFTP 文件浏览器画面
///
/// 与 tmux pane 一一对应，使用 pane 的 CWD 作为初始目录。
class FileBrowserScreen extends ConsumerStatefulWidget {
  final String connectionId;
  final String? paneId;

  const FileBrowserScreen({super.key, required this.connectionId, this.paneId});

  @override
  ConsumerState<FileBrowserScreen> createState() => _FileBrowserScreenState();
}

class _FileBrowserScreenState extends ConsumerState<FileBrowserScreen> {
  /// 持有下载流程阶段驱动监听器（T10/T11）的协作对象。
  ///
  /// `startDownloads` 会 await 到队列完成，用 await 的方式
  /// 打不开「传输中」的进度面板。改为监听阶段迁移来
  /// 驱动 awaitingOverwrite → 覆盖确认流程 / downloading → 进度面板。
  late final FileBrowserDownloadFlow _downloadFlow;

  /// 是否处于多选模式（长按进入，取消/切换目录时结束）。
  bool _selectMode = false;

  /// 已选中的条目（screen 本地 Set，`FileEntry` 的 ==/hashCode 基于 fullPath，
  /// 因此切换选中按 fullPath 一致来判断，Pattern Map Concern 11）。
  final Set<FileEntry> _selectedEntries = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(fileBrowserProvider.notifier).initialize(widget.paneId);
    });
    _downloadFlow = FileBrowserDownloadFlow()
      ..attach(ref, onPhaseChanged: _onDownloadPhaseChanged);
  }

  @override
  void dispose() {
    _downloadFlow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(fileBrowserProvider);
    final transferState = ref.watch(fileTransferProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () => ref.read(fileBrowserProvider.notifier).refresh(),
        color: DesignColors.primary,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            FileBrowserAppBar(
              state: state,
              isDark: isDark,
              colorScheme: colorScheme,
              selectMode: _selectMode,
              selectedCount: _selectedEntries.length,
              onUpload: () =>
                  runFileBrowserUpload(context, ref, state.currentPath),
              onBatchDownload: _handleBatchDownload,
              onSelectAll: _handleSelectAll,
              allSelected: _isAllSelected(state.displayEntries),
              onExitSelection: _exitSelectionMode,
            ),
            SliverToBoxAdapter(
              child: PathBar(
                currentPath: state.currentPath,
                onPathSelected: (path) {
                  _exitSelectionMode(); // 切换目录即取消选择
                  ref
                      .read(fileBrowserProvider.notifier)
                      .navigateToDirectory(path);
                },
              ),
            ),
            if (transferState.phase == FileTransferPhase.uploading)
              const SliverToBoxAdapter(child: FileBrowserUploadPanel()),
            FileBrowserBody(
              state: state,
              isDark: isDark,
              selectMode: _selectMode,
              selectedEntries: _selectedEntries,
              onRetry: () => ref.read(fileBrowserProvider.notifier).refresh(),
              onNavigateUp: () {
                _exitSelectionMode(); // 切换目录即取消选择
                ref.read(fileBrowserProvider.notifier).navigateUp();
              },
              onEntryTap: _onEntryTap,
              onEntryLongPress: _onEntryLongPress,
              onEntryMenu: _onEntryMenu,
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => showCreateDirectoryDialog(context, ref),
        child: const Icon(Icons.create_new_folder),
      ),
    );
  }

  /// 从协作对象接收下载阶段迁移，把 State 的 context 传给
  /// 覆盖确认和进度面板显示（flow 本身不持有 context）。
  void _onDownloadPhaseChanged(DownloadPhase phase) {
    if (!mounted) return;
    switch (phase) {
      case DownloadPhase.awaitingOverwrite:
        // 只有批量流程会走到这里（单文件由 OS Save-As 侧确认覆盖，无需处理）。
        _downloadFlow.handleAwaitingOverwrite(context);
      case DownloadPhase.downloading:
      case DownloadPhase.exporting:
        // 传输中（批量）／等待 Save-As（单文件）期间显示进度面板。
        _downloadFlow.showProgressSheet(context);
      default:
        break;
    }
  }

  /// 行点击（统一处理多选模式与普通模式的分支）。
  void _onEntryTap(FileEntry entry) {
    if (_selectMode) {
      _handleSelectionTap(entry);
    } else {
      _handleEntryTap(context, entry);
    }
  }

  /// 行长按（检查是否可选 + 进入选择模式 / 原有菜单）。
  void _onEntryLongPress(FileEntry entry) {
    if (_selectMode && !_canSelect(entry)) return;
    _handleLongPress(context, entry);
  }

  /// 行右侧菜单按钮。
  void _onEntryMenu(FileEntry entry) {
    _showActionMenu(context, entry);
  }

  void _handleEntryTap(BuildContext context, FileEntry entry) {
    if (entry.isDirectory) {
      ref
          .read(fileBrowserProvider.notifier)
          .navigateToDirectory(entry.fullPath);
    } else if (FileActionMenu.isMarkdown(entry)) {
      // 点击 .md/.markdown = 跳转到预览（共识#2/#3）。
      // 跳转前做尺寸检查，不调用 load（H-3）。
      _openMarkdownPreview(context, entry);
    } else if (FileActionMenu.isTextFile(entry)) {
      // 文本文件（R45）点击 = 进入文本预览（与 .md 系同一条路径）。
      _openTextPreview(context, entry);
    } else {
      _showActionMenu(context, entry);
    }
  }

  /// 跳转前尺寸检查（共识#1）。Markdown 预览（[maxPreviewBytes]，
  /// 20MB）与文本预览（[maxTextPreviewBytes]，2MB）共用，上限由
  /// [maxBytes] 传入。超限时只显示警告 SnackBar 并返回 true
  /// （不 build 预览画面，因此也不会开始 load，H-3）。
  bool _showTooLargeWarningIfNeeded(
    BuildContext context,
    FileEntry entry, {
    required int maxBytes,
  }) {
    final size = entry.size;
    if (size == null || size <= maxBytes) return false;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${context.l10n.mdFileTooLargeTitle}: '
          '${context.l10n.mdFileTooLargeMessage(_toMbCeil(size))}',
        ),
        backgroundColor: DesignColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
    return true;
  }

  /// 跳转到 .md / .markdown 预览画面（点击与菜单 open 共用）。
  ///
  /// 跳转前检查是否超过 [maxPreviewBytes]（20MB），超限则不跳转
  /// （共识#1、[_showTooLargeWarningIfNeeded]）。
  void _openMarkdownPreview(BuildContext context, FileEntry entry) {
    if (_showTooLargeWarningIfNeeded(
      context,
      entry,
      maxBytes: maxPreviewBytes,
    )) {
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MarkdownPreviewScreen(
          connectionId: widget.connectionId,
          entry: entry,
        ),
      ),
    );
  }

  /// 进入文本文件（R45）的文本预览画面（点击、菜单 open 共用）。
  /// 跳转前的大小检查做法与 Markdown 预览相同，但上限是文本预览自己的
  /// [maxTextPreviewBytes]（2MB，正文一次排版，上限比 Markdown 的 20MB 小），
  /// 超限不跳转。
  void _openTextPreview(BuildContext context, FileEntry entry) {
    if (_showTooLargeWarningIfNeeded(
      context,
      entry,
      maxBytes: maxTextPreviewBytes,
    )) {
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TextPreviewScreen(connectionId: widget.connectionId, entry: entry),
      ),
    );
  }

  /// 把字节数向上取整为实际大小的 MB（用于 mdFileTooLargeMessage 的 size）。
  static int _toMbCeil(int bytes) => (bytes / (1024 * 1024)).ceil();

  /// 长按（T15）: 若是可选（可下载）的文件则进入多选模式并
  /// 选中该文件。目录与符号链接仍走原有的操作菜单
  /// （目录的 rename/delete 只有长按菜单这一个入口，故保留）。
  void _handleLongPress(BuildContext context, FileEntry entry) {
    if (!_canSelect(entry)) {
      _showActionMenu(context, entry);
      return;
    }
    setState(() {
      _selectMode = true;
      _selectedEntries.add(entry);
    });
  }

  /// 选择模式下的点击: 文件 → 切换选中 / 目录 → 跳转（解除选择）。
  /// 符号链接既不选中也不做单项操作。
  void _handleSelectionTap(FileEntry entry) {
    if (_canSelect(entry)) {
      setState(() {
        if (!_selectedEntries.remove(entry)) _selectedEntries.add(entry);
      });
      return;
    }
    if (!entry.isDirectory) return;
    _exitSelectionMode();
    ref.read(fileBrowserProvider.notifier).navigateToDirectory(entry.fullPath);
  }

  /// 结束选择模式并清空选择（取消按钮、切换目录时调用）。
  void _exitSelectionMode() {
    if (!_selectMode && _selectedEntries.isEmpty) return;
    setState(() {
      _selectMode = false;
      _selectedEntries.clear();
    });
  }

  /// 是否可多选（可下载）: 仅文件，排除符号链接
  /// （与 FileActionMenu 显示 download 的条件一致）。
  bool _canSelect(FileEntry entry) => !entry.isDirectory && !entry.isSymlink;

  /// [entries] 中的可选文件是否已全部选中（用于全选按钮在“全选 / 取消全选”之间
  /// 切换显示）。没有可选文件时为 false。
  bool _isAllSelected(List<FileEntry> entries) {
    final selectable = entries.where(_canSelect);
    return selectable.isNotEmpty && selectable.every(_selectedEntries.contains);
  }

  /// 全选（R44）：选中当前目录下全部可选文件。
  /// 已全部选中时改为清空选中（仍留在多选模式）。没有可选文件时不做任何事。
  void _handleSelectAll() {
    final entries = ref.read(fileBrowserProvider).displayEntries;
    final selectable = entries.where(_canSelect).toList();
    if (selectable.isEmpty) return;
    setState(() {
      if (_isAllSelected(entries)) {
        _selectedEntries.clear();
      } else {
        _selectedEntries.addAll(selectable);
      }
    });
  }

  /// 批量下载（T15）: 选中列表选一次保存目标 → 逐个传输。
  /// awaitingOverwrite → 覆盖确认 / downloading → 进度面板
  /// 由 [_downloadFlow] 的阶段监听器负责。
  Future<void> _handleBatchDownload() async {
    final entries = _selectedEntries.toList();
    if (entries.isEmpty) return;
    await _downloadFlow.startBatch(entries, context);
  }

  Future<void> _showActionMenu(BuildContext context, FileEntry entry) async {
    final action = await FileActionMenu.show(context, entry);
    if (action == null || !mounted) return;

    switch (action) {
      case FileAction.open:
        // 共识#2: 目录仍按原样跳转，.md/.markdown 走 Markdown
        // 预览跳转，文本文件（R45）走文本预览跳转
        // （与点击等价），不在范围内的文件不做任何处理（去掉原先错误的
        // navigateToDirectory 调用。菜单侧已隐藏 open，
        // 正常不会走到这里，属于防御性分支）。
        if (entry.isDirectory) {
          ref
              .read(fileBrowserProvider.notifier)
              .navigateToDirectory(entry.fullPath);
        } else if (FileActionMenu.isMarkdown(entry)) {
          _openMarkdownPreview(context, entry);
        } else if (FileActionMenu.isTextFile(entry)) {
          _openTextPreview(context, entry);
        }
      case FileAction.rename:
        await showRenameDialog(context, ref, entry);
      case FileAction.delete:
        await showDeleteConfirmDialog(context, ref, entry);
      case FileAction.download:
        // 单文件下载: Tmp 下载 → exporting（OS Save-As）→ completed/cancelled。
        await _downloadFlow.startSingle(entry);
    }
  }
}
