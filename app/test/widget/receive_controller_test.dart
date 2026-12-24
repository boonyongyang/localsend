import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localsend_app/model/persistence/color_mode.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/model/state/settings_state.dart';
import 'package:localsend_app/pages/receive_page.dart';
import 'package:localsend_app/provider/network/server/controller/receive_controller.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/network/server/server_utils.dart';
import 'package:localsend_app/provider/persistence_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/widget/watcher/shortcut_watcher.dart';
import 'package:localsend_isolates/isolate.dart';
import 'package:localsend_isolates/rust/api/model.dart' show FileDto, ProtocolType;
import 'package:localsend_isolates/rust/api/server.dart' show RegisterDtoV2;
import 'package:mockito/mockito.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

import '../mocks.mocks.dart';

class _Settings extends Fake implements SettingsState {
  @override
  ColorMode get colorMode => ColorMode.system;

  @override
  String get destination => '/downloads';

  @override
  bool get saveToGallery => false;

  @override
  bool get quickSave => false;

  @override
  bool get quickSaveFromFavorites => false;
}

class _TestSettingsService extends SettingsService {
  _TestSettingsService(super.persistence);

  @override
  SettingsState init() => _Settings();
}

/// Runs the real [ReceiveController] and records which sessions get answered.
class _TestServer extends ServerService {
  final accepted = <String?>[];
  final declined = <String?>[];

  late final controller = ReceiveController(
    ServerUtils(
      refFunc: () => ref,
      getState: () => state!,
      getStateOrNull: () => state,
      setState: (builder) => state = builder(state),
    ),
  );

  @override
  ServerState? init() => const ServerState(alias: 'Receiver', port: 53317, https: true, session: null, web: null);

  @override
  Future<void> acceptFileRequest(Map<String, String> fileNameMap) async => accepted.add(state?.session?.sessionId);

  @override
  void declineFileRequest() => declined.add(state?.session?.sessionId);

  /// The next request is pending, but its page is not open yet.
  void replaceSession(String sessionId) {
    state = state!.copyWith(session: state!.session!.copyWith(sessionId: sessionId));
  }
}

final _textRequest = HttpServerPrepareUploadEvent(
  sessionId: 'text-session',
  ip: '192.168.1.2',
  senderFingerprint: 'sender',
  info: const RegisterDtoV2(alias: 'Sender', version: '2.1', fingerprint: 'sender', port: 53317, protocol: ProtocolType.https, download: false),
  files: {'text': FileDto(id: 'text', fileName: 'text.txt', size: BigInt.from(5), fileType: 'text/plain', preview: 'Hello')},
);

void main() {
  late _TestServer server;

  Future<void> receiveText(WidgetTester tester) async {
    // Used as the cache directory
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );

    final persistence = MockPersistenceService();
    when(persistence.getFavorites()).thenReturn([]);
    when(persistence.getReceiveHistory()).thenReturn([]);
    when(persistence.isSaveToHistory()).thenReturn(false);
    server = _TestServer();
    await tester.pumpWidget(
      RefenaScope(
        overrides: [
          persistenceProvider.overrideWithValue(persistence),
          settingsProvider.overrideWithNotifier((_) => _TestSettingsService(persistence)),
          serverProvider.overrideWithNotifier((_) => server),
        ],
        child: ShortcutWatcher(
          child: MaterialApp(
            navigatorKey: Routerino.navigatorKey,
            home: const SizedBox(),
          ),
        ),
      ),
    );
    tester.element(find.byType(MaterialApp)).ref.read(serverProvider);
    await tester.runAsync(() => server.controller.onPrepareUpload(_textRequest));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
  }

  Future<void> pressEscape(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(ReceivePage), findsNothing);
  }

  testWidgets('leaving a received text with Esc accepts it', (tester) async {
    await receiveText(tester);

    await pressEscape(tester);
    expect(server.accepted, ['text-session']);
    expect(server.declined, isEmpty);
  });

  testWidgets('leaving an old text does not answer the next request', (tester) async {
    await receiveText(tester);
    server.replaceSession('next-session');

    await pressEscape(tester);
    expect(server.accepted, isEmpty);
    expect(server.declined, isEmpty);
  });
}
