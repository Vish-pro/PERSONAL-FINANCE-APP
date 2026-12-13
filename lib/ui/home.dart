import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/sync.dart';
import 'add_entry_sheet.dart';
import 'app_data.dart';
import 'card_page.dart';
import 'loans_page.dart';
import 'overview_page.dart';
import 'settings_page.dart';
import 'spending_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;
  bool _started = false;
  Timer? _timer;

  /// How often to pull from the sheet while the app is open.
  static const syncEvery = Duration(minutes: 5);

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(syncEvery, (_) {
      if (mounted) AppScope.of(context).sync.sync();
    });
  }

  static const _dest = <(IconData, IconData, String)>[
    (Icons.dashboard_outlined, Icons.dashboard, 'Overview'),
    (Icons.pie_chart_outline, Icons.pie_chart, 'Spending'),
    (Icons.credit_card_outlined, Icons.credit_card, 'Card'),
    (Icons.event_repeat_outlined, Icons.event_repeat, 'EMIs'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      final d = AppScope.of(context);
      // Pull the nightly update's rows as soon as the app opens.
      d.auth.restore().then((_) => d.sync.sync());
      _startTimer();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      AppScope.of(context).sync.sync();
      _startTimer();
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final pages = <Widget>[
      OverviewPage(onOpen: (i) => setState(() => _tab = i)),
      const SpendingPage(),
      const CardPage(),
      const LoansPage(),
    ];
    final body = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: RefreshIndicator(
          onRefresh: () => d.sync.sync(interactive: true),
          child: IndexedStack(index: _tab, children: pages),
        ),
      ),
    );

    final scaffold = Scaffold(
      appBar: AppBar(
        title: Text(_dest[_tab].$3),
        actions: [
          ListenableBuilder(
            listenable: d.sync,
            builder: (context, _) => _SyncButton(sync: d.sync, pending: d.pendingCount),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: wide
          ? Row(children: [
              NavigationRail(
                selectedIndex: _tab,
                labelType: NavigationRailLabelType.all,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [
                  for (final (o, s, l) in _dest)
                    NavigationRailDestination(icon: Icon(o), selectedIcon: Icon(s), label: Text(l)),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ])
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: [
                for (final (o, s, l) in _dest)
                  NavigationDestination(icon: Icon(o), selectedIcon: Icon(s), label: l),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showAddEntry(context),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
    );
    return scaffold;
  }
}

class _SyncButton extends StatelessWidget {
  const _SyncButton({required this.sync, required this.pending});
  final SyncService sync;
  final int pending;

  @override
  Widget build(BuildContext context) {
    if (sync.busy) {
      return const Padding(
        padding: EdgeInsets.all(14),
        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    final problem = sync.state == SyncState.error ||
        sync.state == SyncState.signedOut ||
        sync.state == SyncState.noSheet;
    return IconButton(
      tooltip: problem ? (sync.message ?? 'Sync problem') : 'Sync with sheet',
      onPressed: () async {
        await sync.sync(interactive: true);
        if (!context.mounted || sync.message == null) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(sync.message!)));
      },
      icon: Badge(
        isLabelVisible: pending > 0 || problem,
        label: problem ? const Text('!') : Text('$pending'),
        backgroundColor: problem ? Theme.of(context).colorScheme.error : null,
        child: const Icon(Icons.sync),
      ),
    );
  }
}
