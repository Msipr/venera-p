import 'package:flutter/material.dart';
import 'storage/storage_overview_page.dart';

/// Entry page for Venera-P Storage Manager.
///
/// Directs to the Telegram-style Level 1 Storage Overview page.
class StorageManagerPage extends StatelessWidget {
  const StorageManagerPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const StorageOverviewPage();
  }
}
