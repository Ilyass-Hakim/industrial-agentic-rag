import 'package:flutter/material.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../services/app_settings.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'account_page.dart';
import 'bluetooth_page.dart';
import 'chat_page.dart';
import 'history_page.dart';
import 'home_page.dart';
import 'map_page.dart';
import 'nfc_page.dart';
import 'settings_page.dart';

/// The signed-in app: a black sidebar and four sections that keep their state
/// (home, SafeDoc, MaintiDoc, account). The sidebar stays open on large
/// screens and slides in on phones.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  static const wideLayout = 900.0;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _content = GlobalKey();
  int _index = 0;

  late final List<Widget> _pages = [
    HomePage(onOpen: (assistant) => _select(1 + assistant.index)),
    const ChatPage(assistant: Assistant.safedoc, embedded: true),
    const ChatPage(assistant: Assistant.maintidoc, embedded: true),
    const AccountPage(),
  ];

  void _select(int index) {
    _scaffold.currentState?.closeDrawer();
    setState(() => _index = index);
  }

  void _open(Widget page) {
    _scaffold.currentState?.closeDrawer();
    openPage<void>(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final wide = MediaQuery.sizeOf(context).width >= HomeShell.wideLayout;
    final sidebar = _Sidebar(selected: _index, onSelect: _select, onOpen: _open);
    final content = ReadableWidth(
      key: _content,
      child: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < _pages.length; i++) TickerMode(enabled: i == _index, child: _pages[i]),
        ],
      ),
    );

    if (wide) {
      return Scaffold(
        key: _scaffold,
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 248, child: sidebar),
            Container(width: 1, color: c.sidebarLine),
            Expanded(child: content),
          ],
        ),
      );
    }

    return Scaffold(
      key: _scaffold,
      drawer: Drawer(
        backgroundColor: AppPalette.sidebar,
        width: 288,
        shape: const RoundedRectangleBorder(),
        child: sidebar,
      ),
      appBar: AppBar(
        backgroundColor: AppPalette.sidebar,
        foregroundColor: AppPalette.onSidebar,
        leading: IconButton(
          tooltip: 'Menu',
          icon: const Icon(Icons.menu_rounded),
          onPressed: () => _scaffold.currentState?.openDrawer(),
        ),
        titleSpacing: 4,
        title: Row(
          children: [
            const BrandMark(size: 28),
            const SizedBox(width: 10),
            Text('SmartPlant', style: condensed(22, weight: FontWeight.w800, color: AppPalette.onSidebar)),
          ],
        ),
        actions: const [ThemeToggleButton(color: AppPalette.onSidebar), SizedBox(width: 6)],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(6),
          child: HazardStripe(height: 6),
        ),
      ),
      body: content,
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.selected, required this.onSelect, required this.onOpen});

  final int selected;
  final ValueChanged<int> onSelect;
  final ValueChanged<Widget> onOpen;

  static final _sections = [
    (Icons.home_outlined, Icons.home_rounded, 'Accueil'),
    for (final assistant in Assistant.values) (assistant.icon, assistant.selectedIcon, assistant.title),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Compte'),
  ];

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppPalette.sidebar,
      child: SafeArea(
        right: false,
        child: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 20, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        children: [
                          const BrandMark(),
                          const SizedBox(width: 10),
                          Text(
                            'SmartPlant',
                            style: condensed(25, weight: FontWeight.w800, color: AppPalette.onSidebar),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),
                    for (var i = 0; i < _sections.length; i++)
                      _SidebarItem(
                        icon: selected == i ? _sections[i].$2 : _sections[i].$1,
                        label: _sections[i].$3,
                        selected: selected == i,
                        onTap: () => onSelect(i),
                      ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                      child: ColoredBox(color: Color(0xFF333333), child: SizedBox(height: 1)),
                    ),
                    _SidebarItem(icon: Icons.map_outlined, label: 'Carte', onTap: () => onOpen(const MapPage())),
                    _SidebarItem(
                      icon: Icons.bluetooth,
                      label: 'Bluetooth',
                      onTap: () => onOpen(const BluetoothPage()),
                    ),
                    _SidebarItem(icon: Icons.nfc_rounded, label: 'NFC', onTap: () => onOpen(const NfcPage())),
                    _SidebarItem(
                      icon: Icons.history_rounded,
                      label: 'Historique',
                      onTap: () => onOpen(const HistoryPage()),
                    ),
                    _SidebarItem(
                      icon: Icons.tune_rounded,
                      label: 'Paramètres',
                      onTap: () => onOpen(const SettingsPage()),
                    ),
                    const Spacer(),
                    const SizedBox(height: 20),
                    const _ThemeSwitch(),
                    const SizedBox(height: 10),
                    _UserCard(onTap: () => onSelect(3)),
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

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final foreground = selected ? AppPalette.onYellow : AppPalette.onSidebarMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? AppPalette.yellow : Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  Icon(icon, size: 21, color: foreground),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: condensed(18, weight: selected ? FontWeight.w700 : FontWeight.w600, color: foreground),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Light, dark or system theme, in the colors of the sidebar.
class _ThemeSwitch extends StatelessWidget {
  const _ThemeSwitch();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appSettings,
      builder: (context, _) => Container(
        decoration: BoxDecoration(border: Border.all(color: const Color(0xFF333333))),
        child: Row(
          children: [
            for (final (mode, icon, label) in themeChoices)
              Expanded(
                child: Tooltip(
                  message: 'Thème ${label.toLowerCase()}',
                  child: Semantics(
                    selected: appSettings.themeMode == mode,
                    button: true,
                    child: Material(
                      color: appSettings.themeMode == mode ? AppPalette.yellow : Colors.transparent,
                      child: InkWell(
                        onTap: () => appSettings.setThemeMode(mode),
                        child: SizedBox(
                          height: 38,
                          child: Icon(
                            icon,
                            size: 19,
                            color: appSettings.themeMode == mode ? AppPalette.onYellow : AppPalette.onSidebarMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The signed-in visitor, at the bottom of the sidebar. Opens the account.
class _UserCard extends StatelessWidget {
  const _UserCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: authService,
      builder: (context, _) {
        final user = authService.currentUser;
        if (user == null) return const SizedBox.shrink();
        return Material(
          color: Colors.transparent,
          shape: const RoundedRectangleBorder(side: BorderSide(color: Color(0xFF333333))),
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  UserAvatar(user, size: 34),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppPalette.onSidebar),
                        ),
                        Text(
                          user.email,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: Color(0xFF999999)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
