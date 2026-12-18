/// 兼容保留的旧路由文件：转发至全新的桌面主工作台 [WorkspaceShell]。
library;

import 'package:flutter/material.dart';

import '../core/state/app_state.dart';
import 'workspace_shell.dart';

class FileBrowserPage extends StatelessWidget {
  final AppState appState;

  const FileBrowserPage({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    return WorkspaceShell(appState: appState);
  }
}
