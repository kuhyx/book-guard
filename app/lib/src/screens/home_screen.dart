import 'dart:async';

import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/home_start.dart';
import 'package:book_guard_app/src/local_session.dart';
import 'package:book_guard_app/src/page_reader.dart';
import 'package:book_guard_app/src/phone_grade.dart';
import 'package:book_guard_app/src/refused_photos.dart';
import 'package:book_guard_app/src/screens/book_tab.dart';
import 'package:book_guard_app/src/screens/diagnostics_button.dart';
import 'package:book_guard_app/src/screens/home_nav_bar.dart';
import 'package:book_guard_app/src/screens/late_cue.dart';
import 'package:book_guard_app/src/screens/library_tab.dart';
import 'package:book_guard_app/src/screens/phone_view.dart';
import 'package:book_guard_app/src/screens/read_tab.dart';
import 'package:book_guard_app/src/screens/status_tab.dart';
import 'package:book_guard_app/src/summary_store.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';

/// Four icon tabs over one live snapshot: status, read, book, library.
///
/// While on screen the snapshot is refetched every [refreshEvery], and always
/// after an action, because the PC changes it on its own (a photo read, a
/// summary graded).
/// Each refresh first sends whatever the outbox holds; with the PC out of
/// reach the last snapshot stays, overlaid with the photos taken since.
class HomeScreen extends StatefulWidget {
  /// Creates the screen.
  const new({
    required this.api,
    required this.desktop,
    super.key,
    this.settingsPage,
    this.refreshEvery = const Duration(seconds: 10),
    this.reader,
    this.lostPhoto,
    this.photoSource = pickPhoto,
    this.backupCue,
    this.start,
  });

  /// The tab to open on and what to draw there first; null opens an empty
  /// Status tab.
  final HomeStart? start;

  /// In the bar while the phone keeps no backup.
  final Widget? backupCue;

  /// Where session photos come from.
  final PhotoSource photoSource;

  /// The photo Android kept when it killed the app mid-camera, or null.
  final LostPhoto? lostPhoto;

  /// On-device page reading; null on the desktop.
  final PageReader? reader;

  /// The PC, through the share.
  final GuardApi api;

  /// Whether this is the desktop build (file picker instead of camera).
  final bool desktop;

  /// Builds the connection settings page; null on the desktop.
  final Widget Function()? settingsPage;

  /// How often to refetch `state.json`.
  final Duration refreshEvery;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with WidgetsBindingObserver, RestorationMixin {
  GuardState? _state;
  Object? _error;
  Timer? _timer;
  List<JournalEntry> _journal = const [];
  List<Capture> _captures = const [];
  Set<String> _grading = const {};
  int _waiting = 0;

  /// Off screen the PC is asked nothing, unless a write still waits: a
  /// request each [HomeScreen.refreshEvery] kept the phone's radio on
  /// (18 of the app's 47 mAh in 4 h, 2026-12-29).
  bool _hidden = false;

  /// Android keeps it while it closes the app in the background; any other
  /// start opens on the tab of [HomeScreen.start].
  late final _tab = RestorableEnum<HomeTab>(
    widget.start?.tab ?? HomeTab.status,
    values: HomeTab.values,
  );

  @override
  String get restorationId => 'home';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_tab, 'tab');
    unawaited(widget.api.keepTab(_tab.value));
  }

  void _openTab(HomeTab tab) {
    setState(() => _tab.value = tab);
    unawaited(widget.api.keepTab(tab));
  }

  @override
  void initState() {
    super.initState();
    _state = widget.start?.state;
    if (widget.start?.phone case final phone?) _apply(phone);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
    _timer = Timer.periodic(widget.refreshEvery, (_) {
      if (!_hidden || _waiting > 0) unawaited(refresh());
    });
  }

  /// Leaving the app mid-photo is how a photo got lost once: the log says
  /// when it happened.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final wasHidden = _hidden;
    if (state == AppLifecycleState.paused) {
      _hidden = true;
      unawaited(_left(state.name));
    } else if (state == AppLifecycleState.resumed) {
      _hidden = false;
      unawaited(widget.api.errors.event('app', state.name));
      if (wasHidden) unawaited(refresh());
    }
  }

  /// Logs the leaving and sends it with whatever else waits, while the radio
  /// is still on from the last look.
  Future<void> _left(String event) async {
    await widget.api.errors.event('app', event);
    if (mounted) await refresh();
  }

  /// Shows the last snapshot at once, then asks the PC.
  Future<void> _start() async {
    try {
      await widget.api.recoverCamera(widget.lostPhoto);
    } on Exception catch (error) {
      await widget.api.errors.log('camera', '$error');
    }
    final cached = await widget.api.cachedState();
    final journal = await widget.api.journal.load();
    if (mounted && _state == null) {
      setState(() {
        _state = cached;
        _journal = journal;
      });
    }
    await refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _tab.dispose();
    super.dispose();
  }

  /// Draws the [PhoneView] before any network call.
  Future<void> _showLocal(GuardState? state) async {
    final view = await phoneView(widget.api, state);
    if (mounted) setState(() => _apply(view));
  }

  void _apply(PhoneView view) {
    _journal = view.journal;
    _captures = view.captures;
    _grading = view.grading;
  }

  /// Sends what waits, refetches, picks up late answers; never throws.
  Future<void> refresh() async {
    final api = widget.api;
    await _showLocal(_state);
    Object? error;
    GuardState? state;
    var answers = <LateAnswer>[];
    final waiting = await api.flush();
    unawaited(resumePhoneAsks(api));
    try {
      state = await api.fetchState();
      await api.resendRefused(state);
      answers = await api.collectAnswers();
    } on Exception catch (e) {
      error = e;
      state = _state ?? await api.cachedState();
    }
    for (final s in state?.sessions ?? const <SessionInfo>[]) {
      await api.settleGrading(s);
    }
    final view = await phoneView(api, state);
    if (!mounted) return;
    setState(() {
      _state = state;
      _error = error;
      _apply(view);
      _waiting = waiting;
    });
    if (answers.isEmpty) return;
    // One cue: a second snackbar would hide the first.
    showLateAnswers(context, answers);
  }

  void _openSettings() {
    final page = widget.settingsPage;
    if (page == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page()));
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final local = localView(state, _journal);
    final tabs = [
      StatusTab(
        state: state,
        error: _error,
        api: widget.api,
        waiting: _waiting,
        grading: _grading,
      ),
      ReadTab(
        api: widget.api,
        state: state,
        desktop: widget.desktop,
        onChanged: refresh,
        photoSource: widget.photoSource,
        reader: widget.reader,
        local: local,
        journal: _journal,
        captures: _captures,
        grading: _grading,
      ),
      BookTab(
        api: widget.api,
        state: state,
        onChanged: refresh,
        desktop: widget.desktop,
      ),
      LibraryTab(api: widget.api, state: state),
    ];
    return Scaffold(
      appBar: AppBar(
        // The desktop build has no settings page, where the phone shows the
        // credit, so its bar carries it instead.
        leading: widget.settingsPage == null
            ? const Center(
                child: KuhyCredit(size: 32, below: true, alignStart: true),
              )
            : null,
        actions: [
          ?widget.backupCue,
          DiagnosticsButton(
            waiting: _waiting,
            onPressed: () => copyDiagnostics(context, widget.api),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, semanticLabel: 'refresh'),
            onPressed: refresh,
          ),
          if (widget.settingsPage != null)
            IconButton(
              tooltip: 'Connection',
              icon: const Icon(Icons.settings, semanticLabel: 'connection'),
              onPressed: _openSettings,
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            // One readable column on a wide desktop, full width on a phone.
            constraints: const BoxConstraints(maxWidth: 640),
            child: tabs[_tab.value.index],
          ),
        ),
      ),
      bottomNavigationBar: HomeNavBar(
        selected: _tab.value.index,
        onSelected: (i) => _openTab(HomeTab.values[i]),
        readStep: readStepFor(local, state, _grading),
      ),
    );
  }
}
