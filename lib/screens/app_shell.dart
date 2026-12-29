import 'package:flutter/material.dart';

import '../core/glass.dart';
import 'chat_screen.dart';
import 'code_screen.dart';
import 'connections_screen.dart';
import 'models_screen.dart';
import 'nexus_screen.dart';
import 'providers_screen.dart';
import 'settings_screen.dart';
import 'vault_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  final _pages = const [ChatScreen(), CodeScreen(), NexusScreen(), VaultScreen(), ConnectionsScreen(), ModelsScreen(), ProvidersScreen(), SettingsScreen()];

  final _stackKey = GlobalKey();

  static const _items = [
    (Icons.chat_bubble_outline_rounded, 'Chat'),
    (Icons.terminal_rounded, 'Code'),
    (Icons.shield_outlined, 'Nexus'),
    (Icons.menu_book_outlined, 'Vault'),
    (Icons.cable_outlined, 'Connections'),
    (Icons.hub_outlined, 'Models'),
    (Icons.key_outlined, 'Providers'),
    (Icons.tune_rounded, 'Settings'),
  ];

  Widget _menu(BuildContext context, {required bool wide}) => ListView(
        padding: const EdgeInsets.all(10),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 12, 10, 12),
            child: Text('TroLAí', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          for (final (i, item) in _items.indexed)
            SpringTap(child: ListTile(
              dense: true,
              leading: Icon(item.$1, size: 18),
              title: Text(item.$2),
              selected: i == _index,
              selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: .18),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              onTap: () {
                if (!wide) Navigator.pop(context);
                setState(() => _index = i);
              },
            )),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 800;
    // The stack keeps page state; only the newly shown page slides in.
    final pages = TweenAnimationBuilder<double>(
      key: ValueKey(_index),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 14 * (1 - t)), child: child),
      ),
      child: IndexedStack(key: _stackKey, index: _index, children: _pages),
    );
    return Scaffold(
      appBar: wide || _index == 0 ? null : AppBar(toolbarHeight: 46),
      drawer: wide ? null : Drawer(width: 240, backgroundColor: Colors.transparent, child: SafeArea(child: Builder(builder: (context) => Glass(child: _menu(context, wide: false))))),
      body: Wallpaper(child: SafeArea(
        child: Row(children: [
          if (wide) Padding(padding: const EdgeInsets.all(8), child: SizedBox(width: 216, child: Glass(child: _menu(context, wide: true)))),
          Expanded(key: const ValueKey('pages'), child: pages),
        ]),
      )),
    );
  }
}
