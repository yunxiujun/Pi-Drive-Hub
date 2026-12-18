/// 兼容保留的旧路由文件：独立弹窗模式展示 [TransferQueueView]。
library;

import 'package:flutter/material.dart';

import '../core/state/app_state.dart';
import 'views/transfer_queue_view.dart';

class DownloadPage extends StatelessWidget {
  final AppState appState;

  const DownloadPage({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('传输队列')),
      body: TransferQueueView(appState: appState),
    );
  }
}
