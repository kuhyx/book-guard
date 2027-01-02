/// The browser version: the real screens over a [SitePc].
library;

import 'dart:async';

import 'package:book_guard_app/site/idb_open.dart';
import 'package:book_guard_app/site/sample_page.dart';
import 'package:book_guard_app/site/site_bar.dart';
import 'package:book_guard_app/site/site_pc.dart';
import 'package:book_guard_app/src/app.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/screens/home_screen.dart';
import 'package:book_guard_app/src/screens/read_support.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

/// The root widget of the public build.
class SiteRoot extends StatefulWidget {
  /// Creates it; [openStore] is replaced in tests.
  const new({super.key, this.openStore = openSiteStore});

  /// Opens the browser's database.
  final Future<LocalStore> Function() openStore;

  @override
  State<SiteRoot> createState() => _SiteRootState();
}

class _SiteRootState extends State<SiteRoot> {
  SitePc? _pc;
  GuardApi? _api;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final store = await widget.openStore();
    final pc = SitePc(store);
    if (!mounted) return;
    setState(() {
      _pc = pc;
      _api = GuardApi(
        pc,
        store: store,
        host: 'browser',
        pollEvery: const Duration(milliseconds: 100),
        timeout: const Duration(seconds: 3),
      );
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    builder: ClearFocus.builder,
    title: 'Book Guard',
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    scrollBehavior: appScrollBehavior,
    home: Builder(builder: _home),
  );

  Widget _home(BuildContext context) {
    final pc = _pc;
    final api = _api;
    if (pc == null || api == null) {
      return const Scaffold(body: Center(child: AppProgress()));
    }
    final phone =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return AppPanel(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            SiteBar(pc: pc, onReplaced: () => setState(() => _generation++)),
            Expanded(
              child: HomeScreen(
                key: ValueKey(_generation),
                api: api,
                desktop: !phone,
                refreshEvery: const Duration(seconds: 3),
                photoSource: ({required camera}) =>
                    _photo(context, camera: camera),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<XFile?> _photo(BuildContext context, {required bool camera}) async {
    final own = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Icon(
          Icons.photo_camera_outlined,
          semanticLabel: 'A photo of the page',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.draw_outlined),
              title: const Text('Sample'),
              onTap: () => Navigator.of(context).pop(false),
            ),
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('Own'),
              onTap: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      ),
    );
    if (own == null) return null;
    return await (own ? pickPhoto(camera: camera) : samplePage(DateTime.now()));
  }
}
