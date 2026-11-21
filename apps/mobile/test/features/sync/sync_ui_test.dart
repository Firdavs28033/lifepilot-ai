import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:lifepilot/core/auth/session_store.dart';
import 'package:lifepilot/core/data/app_database.dart';
import 'package:lifepilot/core/data/workspace.dart';
import 'package:lifepilot/core/sync/sync_store.dart';
import 'package:lifepilot/features/account/application/account_controller.dart';
import 'package:lifepilot/features/sync/application/sync_controller.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_account.dart';
import '../../helpers/fake_sync_server.dart';
import '../../helpers/test_app.dart';

const _acct = 'accounts/lifepilot_acct_test';

void main() {
  late FakeSyncServer server;
  late FakeAccountApi api;
  late TestWorkspaceFiles files;

  setUp(() {
    server = FakeSyncServer();
    api = FakeAccountApi();
    files = TestWorkspaceFiles();
  });

  /// Signed-in account whose workspace is already open (session restore path).
  Future<AppDatabase> pumpSignedIn(
    WidgetTester tester, {
    Future<void> Function(AppDatabase db)? seed,
    Size size = const Size(400, 860),
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) async {
    final db = files.open(_acct);
    const session = StoredSession(
      refreshToken: 'lprt_x',
      identity: CachedIdentity(userId: 'user-1', email: testEmail, emailVerified: true),
    );
    await pumpLifeApp(
      tester,
      db: db,
      size: size,
      textScale: textScale,
      deviceLocale: locale,
      seed: (db) async {
        await SyncStore(db).bindOwner('user-1');
        await seed?.call(db);
      },
      prefs: {'workspace.account.user-1': _acct},
      workspaceFile: _acct,
      overrides: [
        accountApiProvider.overrideWithValue(api),
        sessionStoreProvider.overrideWithValue(InMemorySessionStore(session)),
        restoredSessionProvider.overrideWithValue(session),
        databaseOpenerProvider.overrideWithValue(files.open),
        syncApiProvider.overrideWithValue(FakeSyncApi(server)),
      ],
    );
    return db;
  }

  Future<void> openProfileSync(WidgetTester tester) async {
    await tapTab(tester, 'Profile');
    await tester.scrollUntilVisible(
      find.byKey(const Key('sync-status')),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('guest mode shows "Local only" and never syncs', (tester) async {
    final fake = FakeSyncApi(server);
    await pumpLifeApp(tester, overrides: [syncApiProvider.overrideWithValue(fake)]);
    await openProfileSync(tester);
    expect(find.text('Local only'), findsOneWidget);
    expect(fake.pushes + fake.pulls, 0);
  });

  testWidgets('signed in: syncs on restore and shows Synced only after reconciling', (
    tester,
  ) async {
    await pumpSignedIn(
      tester,
      seed: (db) => db
          .into(db.tasks)
          .insert(
            TasksCompanion.insert(
              id: 't-legacy',
              title: 'Created before sync',
              scheduledDate: '2026-11-21',
              startMinute: 600,
              priority: 'medium',
              category: 'work',
              status: 'open',
              createdAt: 1,
              updatedAt: 1,
            ),
          ),
    );
    await openProfileSync(tester);
    expect(find.text('Synced'), findsOneWidget);
    expect(find.textContaining('Last synced'), findsOneWidget);
    // The legacy row is not uploaded silently; the user is offered an explicit upload.
    expect(server.live('user-1'), isEmpty);
    await tester.scrollUntilVisible(
      find.byKey(const Key('sync-upload-device')),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.tap(find.byKey(const Key('sync-upload-device')));
    await tester.pumpAndSettle();
    expect(find.textContaining('stored on the LifePilot server'), findsOneWidget);
    await tester.tap(find.byKey(const Key('upload-confirm')));
    await tester.pumpAndSettle();
    expect(server.live('user-1').keys, ['task:t-legacy']);
  });

  testWidgets('offline: status says so and nothing is lost', (tester) async {
    server.offline = true;
    final db = await pumpSignedIn(tester);
    await openProfileSync(tester);
    expect(find.text('Offline'), findsWidgets);
    expect(find.textContaining('Your changes are kept'), findsOneWidget);
    expect(await tester.runAsync(() => db.select(db.syncOutbox).get()), isEmpty);
  });

  testWidgets('conflict: attention entry opens the resolution screen', (tester) async {
    final db = await pumpSignedIn(
      tester,
      seed: (db) async {
        await db
            .into(db.tasks)
            .insert(
              TasksCompanion.insert(
                id: 't1',
                title: 'Mine',
                scheduledDate: '2026-11-21',
                startMinute: 600,
                priority: 'medium',
                category: 'work',
                status: 'open',
                createdAt: 1,
                updatedAt: 1,
                serverVersion: const Value(1),
              ),
            );
        await db
            .into(db.syncOutbox)
            .insert(
              SyncOutboxCompanion.insert(
                operationId: 'op-1',
                entityType: 'task',
                entityId: 't1',
                opType: 'upsert',
                payload: const Value('{"title":"Mine"}'),
                baseVersion: 1,
                createdAt: 1,
                status: const Value('conflict'),
              ),
            );
        await db
            .into(db.syncConflicts)
            .insert(
              SyncConflictsCompanion.insert(
                operationId: 'op-1',
                entityType: 'task',
                entityId: 't1',
                kind: 'conflict',
                reason: 'version_mismatch',
                localPayload: const Value('{"title":"Mine"}'),
                serverPayload: const Value('{"title":"Theirs"}'),
                serverVersion: const Value(2),
                createdAt: 1,
              ),
            );
      },
    );
    await openProfileSync(tester);
    expect(find.text('Needs your attention'), findsWidgets);
    await tester.scrollUntilVisible(
      find.byKey(const Key('sync-attention')),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    await tester.tap(find.byKey(const Key('sync-attention')));
    await tester.pumpAndSettle();
    expect(find.text('Task · Mine'), findsOneWidget);
    expect(find.text('Other version: Theirs'), findsOneWidget);
    // Offline: this checks the local choice only (the round trip is covered by
    // sync_engine_test scenario B).
    server.offline = true;
    await tester.ensureVisible(find.byKey(const Key('keep-op-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('keep-op-1')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('All clear'), findsOneWidget);
    final op = await tester.runAsync(() => db.select(db.syncOutbox).getSingleOrNull());
    // Queued again with the server's version as base: an explicit overwrite.
    expect(op!.baseVersion, 2);
    expect(op.status, 'pending');
  });

  testWidgets('sync screens fit a small phone in Russian at 200% text', (tester) async {
    server.offline = true;
    await pumpSignedIn(
      tester,
      size: const Size(320, 640),
      textScale: 2,
      locale: const Locale('ru'),
    );
    await tapTab(tester, 'Профиль');
    await tester.scrollUntilVisible(
      find.byKey(const Key('sync-import-guest')),
      200,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('sync-import-guest')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
