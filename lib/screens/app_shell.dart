import 'package:flutter/material.dart';
import 'chat_screen.dart';
import 'code_screen.dart';
import 'models_screen.dart';
import 'providers_screen.dart';
import 'settings_screen.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;
  final _pages = const [ChatScreen(), CodeScreen(), ModelsScreen(), ProvidersScreen(), SettingsScreen()];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: _index == 0 ? null : AppBar(toolbarHeight: 46),
        drawer: Builder(builder: (context) => NavigationDrawer(
          selectedIndex: _index,
          onDestinationSelected: (value) {
            Navigator.pop(context);
            setState(() => _index = value);
          },
          children: const [
            Padding(
              padding: EdgeInsets.fromLTRB(24, 18, 16, 12),
              child: Text('TroLAí', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            NavigationDrawerDestination(icon: Icon(Icons.chat_bubble_outline_rounded, size: 20), label: Text('Chat')),
            NavigationDrawerDestination(icon: Icon(Icons.terminal_rounded, size: 20), label: Text('Code')),
            NavigationDrawerDestination(icon: Icon(Icons.hub_outlined, size: 20), label: Text('Models')),
            NavigationDrawerDestination(icon: Icon(Icons.key_outlined, size: 20), label: Text('Providers')),
            NavigationDrawerDestination(icon: Icon(Icons.tune_rounded, size: 20), label: Text('Settings')),
          ],
        )),
        body: SafeArea(child: IndexedStack(index: _index, children: _pages)),
      );
}
