// Sign-in screen and title page against a fake server: what shows, what the keys do.
import 'dart:convert';
import 'dart:io';

import 'package:admit_one/api/api.dart';
import 'package:admit_one/app/app_scope.dart';
import 'package:admit_one/screens/sign_in_screen.dart';
import 'package:admit_one/screens/title_screen.dart';
import 'package:admit_one/theme/ember.dart';
import 'package:admit_one/widgets/ember_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

typedef Handler = Object? Function(http.Request r);

/// Replies with JSON; an int reply is an error status.
MockClient fake(Handler h, [List<String>? log]) => MockClient((r) async {
      log?.add('${r.method} ${r.url.path}');
      final body = h(r);
      if (body is int) return http.Response('', body);
      return http.Response(body == null ? '' : jsonEncode(body), body == null ? 204 : 200, headers: {'content-type': 'application/json; charset=utf-8'});
    });

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('admit-one-screens-'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<AppScope> show(WidgetTester tester, Widget screen, {JellyfinClient? client}) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scope = AppScope(store: SessionStore(directory: dir), deviceId: 'dev1', client: client, child: MaterialApp(theme: Ember.theme(), home: screen));
    await tester.pumpWidget(scope);
    await tester.pumpAndSettle();
    return scope;
  }

  group('sign-in', () {
    /// A Jellyfin server at http://pi:8096 only; every other address answers 404.
    Handler server({List<Object> users = const [], String password = 'pw'}) => (r) {
          if ('${r.url.scheme}://${r.url.host}:${r.url.port}' != 'http://pi:8096') return 404;
          return switch (r.url.path) {
            '/System/Info/Public' => {'ServerName': 'Den', 'Version': '10.10.0', 'Id': 'srv1'},
            '/Users/Public' => users,
            '/Users/AuthenticateByName' => (jsonDecode(r.body) as Map)['Pw'] == password ? {'AccessToken': 'tok', 'User': {'Id': 'u1', 'Name': 'Me'}} : 401,
            _ => 404,
          };
        };
    Future<List<ServerInfo>> none() async => const [];
    Future<List<ServerInfo>> den() async => const [ServerInfo(address: 'http://pi:8096', name: 'Den', id: 'srv1')];
    Future<void> settle(WidgetTester tester) async {
      // signing in writes files with real I/O: give it real time, then a frame, a few times
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }
    }

    testWidgets('first run: no address is built in; nothing found says so and asks for one', (tester) async {
      final log = <String>[];
      await show(tester, SignInScreen(httpClientFactory: () => fake(server(), log), discover: none));
      expect(find.text('Choose your Jellyfin server'), findsOneWidget);
      expect(find.text('No server found on this network. Type its address below.'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '');
      expect(find.text('Password'), findsNothing, reason: 'no user step until there is a server');
      expect(log, isEmpty, reason: 'nothing is contacted before the user chooses');
      await tester.tap(find.widgetWithText(EmberButton, 'Connect'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Type the address'), findsOneWidget);
    });

    testWidgets('a server found on the network is listed; picking it leads to sign-in', (tester) async {
      final scope = await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: den));
      expect(find.text('Den'), findsOneWidget);
      expect(find.text('http://pi:8096'), findsOneWidget);
      await tester.tap(find.text('Den'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to Den'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'User name'), 'Me');
      await tester.enterText(find.widgetWithText(TextField, 'Password'), 'pw');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle(tester);
      expect(scope.client.value?.userId, 'u1');
      expect(scope.client.value?.serverUrl, 'http://pi:8096');
      expect(scope.store.lastServer(), 'http://pi:8096');
      expect((await tester.runAsync(() => scope.store.load()))?.accessToken, 'tok');
    });

    testWidgets('a bare host name is enough: https is tried, then http on 8096', (tester) async {
      final log = <String>[];
      await show(tester, SignInScreen(httpClientFactory: () => fake(server(), log), discover: none));
      await tester.enterText(find.byType(TextField), 'pi');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Sign in to Den'), findsOneWidget);
      expect(find.text('http://pi:8096'), findsOneWidget, reason: 'the address that worked is shown');
      expect(log.take(2), ['GET /System/Info/Public', 'GET /System/Info/Public']);
    });

    testWidgets('an address with no server behind it is reported, and the server step stays', (tester) async {
      await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: none));
      await tester.enterText(find.byType(TextField), 'nothing.example');
      await tester.tap(find.widgetWithText(EmberButton, 'Connect'));
      await tester.pumpAndSettle();
      expect(find.text('No Jellyfin server answered at nothing.example.'), findsOneWidget);
      expect(find.text('Choose your Jellyfin server'), findsOneWidget);
    });

    testWidgets('the server used last time is tried at once', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      var scans = 0;
      await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: () async {
        scans++;
        return const [];
      }));
      expect(find.text('Sign in to Den'), findsOneWidget);
      expect(scans, 0, reason: 'no need to search when the known server answers');
    });

    testWidgets('last time\'s server gone: back to choosing, with its address filled in and no error', (tester) async {
      SessionStore(directory: dir).rememberServer('http://old:8096');
      await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: den));
      expect(find.text('Choose your Jellyfin server'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'http://old:8096');
      expect(find.textContaining('No Jellyfin server answered'), findsNothing);
      expect(find.text('Den'), findsOneWidget, reason: 'the network was searched instead');
    });

    testWidgets('plain http to an internet address is called out; the same on the home network is not', (tester) async {
      Object? anywhere(http.Request r) => switch (r.url.path) { '/System/Info/Public' => r.url.scheme == 'http' ? {'ServerName': 'Far', 'Id': 'x'} : 404, '/Users/Public' => const <Object>[], _ => 404 };
      await show(tester, SignInScreen(httpClientFactory: () => fake(anywhere), discover: none));
      await tester.enterText(find.byType(TextField), 'jf.example.org');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Sign in to Far'), findsOneWidget);
      expect(find.textContaining('This connection is not encrypted'), findsOneWidget);
      await tester.tap(find.widgetWithText(EmberButton, 'Change server'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '192.168.0.10');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Sign in to Far'), findsOneWidget);
      expect(find.textContaining('This connection is not encrypted'), findsNothing);
    });

    testWidgets('a wrong password says so and stays signed out', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      final scope = await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: none));
      await tester.enterText(find.widgetWithText(TextField, 'User name'), 'Me');
      await tester.enterText(find.widgetWithText(TextField, 'Password'), 'nope');
      await tester.tap(find.widgetWithText(EmberButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Wrong name or password.'), findsOneWidget);
      expect(scope.client.value, isNull);
    });

    testWidgets('no name: asks for one without calling the server', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      final log = <String>[];
      await show(tester, SignInScreen(httpClientFactory: () => fake(server(), log), discover: none));
      log.clear();
      await tester.tap(find.widgetWithText(EmberButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Choose or type a user name.'), findsOneWidget);
      expect(log, isEmpty);
    });

    testWidgets('listed users can be picked; one without a password signs in at once', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      final users = [{'Id': 'u1', 'Name': 'Me', 'HasPassword': true}, {'Id': 'u2', 'Name': 'Guest', 'HasPassword': false}];
      final scope = await show(tester, SignInScreen(httpClientFactory: () => fake(server(users: users, password: '')), discover: none));
      await tester.tap(find.text('Me'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'User name')).controller!.text, 'Me');
      expect(scope.client.value, isNull);
      await tester.tap(find.text('Guest'));
      await settle(tester);
      expect(scope.client.value, isNotNull);
    });

    /// The server above with Quick Connect switched on. [state] is what it answers when asked how
    /// the code stands: false waiting, true approved, or a status (404: the code has run out).
    Handler quick(Object Function() state) => (r) => switch (r.url.path) {
          '/QuickConnect/Enabled' => true,
          '/QuickConnect/Initiate' => {'Secret': 's3cret', 'Code': '482913', 'Authenticated': false},
          '/QuickConnect/Connect' => state() is int ? state() : {'Secret': 's3cret', 'Code': '482913', 'Authenticated': state()},
          '/Users/AuthenticateWithQuickConnect' => (jsonDecode(r.body) as Map)['Secret'] == 's3cret' ? {'AccessToken': 'qtok', 'User': {'Id': 'u1', 'Name': 'Me'}} : 401,
          _ => server()(r),
        };
    const poll = Duration(milliseconds: 100);

    testWidgets('Quick Connect is offered only when the server allows it', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: none));
      expect(find.text('Sign in'), findsOneWidget);
      expect(find.text('Use a code'), findsNothing);
    });

    testWidgets('Quick Connect: the code is shown, and approval on another device signs this one in', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      var approved = false;
      final log = <String>[];
      final scope = await show(tester, SignInScreen(httpClientFactory: () => fake(quick(() => approved), log), discover: none, quickConnectPoll: poll));
      await tester.tap(find.text('Use a code'));
      await tester.pump();
      await tester.pump();
      expect(find.text('482913'), findsOneWidget);
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Password'), findsNothing, reason: 'no password is typed on this device');
      await tester.pump(poll);
      await tester.pump(poll);
      expect(scope.client.value, isNull, reason: 'not approved yet');
      expect(log.where((c) => c == 'GET /QuickConnect/Connect').length, 2);
      approved = true;
      await tester.pump(poll);
      await settle(tester);
      expect(scope.client.value!.session!.accessToken, 'qtok');
      expect(scope.client.value!.userName, 'Me');
      expect((await tester.runAsync(() => scope.store.load()))!.accessToken, 'qtok', reason: 'kept for next time like any sign-in');
      await tester.pump(poll * 3);
      expect(log.where((c) => c == 'GET /QuickConnect/Connect').length, 3, reason: 'the asking stops once signed in');
    });

    testWidgets('Quick Connect: Cancel goes back to name and password and stops asking', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      final log = <String>[];
      final scope = await show(tester, SignInScreen(httpClientFactory: () => fake(quick(() => false), log), discover: none, quickConnectPoll: poll));
      await tester.tap(find.text('Use a code'));
      await tester.pump();
      await tester.pump();
      expect(find.text('482913'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter); // Cancel has the focus
      await tester.pumpAndSettle();
      expect(find.text('482913'), findsNothing);
      expect(find.widgetWithText(TextField, 'Password'), findsOneWidget);
      log.clear();
      await tester.pump(poll * 3);
      expect(log, isEmpty);
      expect(scope.client.value, isNull);
    });

    testWidgets('Quick Connect: a code that runs out says so and offers another', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      final scope = await show(tester, SignInScreen(httpClientFactory: () => fake(quick(() => 404)), discover: none, quickConnectPoll: poll));
      await tester.tap(find.text('Use a code'));
      await tester.pump();
      await tester.pump();
      await tester.pump(poll);
      await tester.pumpAndSettle();
      expect(find.text('That code ran out before it was approved. Try again for a new one.'), findsOneWidget);
      expect(find.text('482913'), findsNothing);
      expect(find.text('Use a code'), findsOneWidget);
      expect(scope.client.value, isNull);
    });

    testWidgets('Change server goes back to choosing and searches the network', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: den));
      await tester.tap(find.widgetWithText(EmberButton, 'Change server'));
      await tester.pumpAndSettle();
      expect(find.text('Choose your Jellyfin server'), findsOneWidget);
      expect(find.text('Den'), findsOneWidget);
      expect(find.text('Password'), findsNothing);
    });

    testWidgets('down arrow walks name, password, button', (tester) async {
      SessionStore(directory: dir).rememberServer('http://pi:8096');
      await show(tester, SignInScreen(httpClientFactory: () => fake(server()), discover: none));
      await tester.tap(find.widgetWithText(TextField, 'User name'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Password')).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(find.text('Sign in').last)).hasFocus, isTrue);
    });

    testWidgets('signing out keeps the server for next time', (tester) async {
      final store = SessionStore(directory: dir);
      await tester.runAsync(() async {
        await store.save(const Session(serverUrl: 'http://pi:8096', userId: 'u1', accessToken: 'tok'));
        await store.clear();
      });
      expect(await tester.runAsync(store.load), isNull);
      expect(store.lastServer(), 'http://pi:8096');
    });
  });

  group('title page', () {
    final log = <String>[];
    Map<String, dynamic> movie({int position = 0, bool played = false}) => {
          'Id': 'm1', 'Name': 'Alien', 'Type': 'Movie', 'ProductionYear': 1979, 'OfficialRating': 'R', 'RunTimeTicks': 70200000000, 'CommunityRating': 8.5,
          'Overview': 'In space no one can hear you scream.', 'Genres': ['Horror', 'Science Fiction'],
          'UserData': {'PlaybackPositionTicks': position, 'PlayedPercentage': position == 0 ? 0 : 50, 'Played': played},
          'MediaStreams': [{'Index': 0, 'Type': 'Video', 'Width': 3840}, {'Index': 1, 'Type': 'Audio', 'Channels': 6}],
          'MediaSources': [{'Id': 'src1'}],
        };

    JellyfinClient client(Handler h) {
      log.clear();
      return JellyfinClient(serverUrl: 'http://pi:8096', deviceId: 'dev1', accessToken: 'tok', userId: 'u1', httpClient: fake(h, log));
    }

    const stub = BaseItem(id: 'm1', name: 'Alien', type: 'Movie');
    // stands in for playItem: records what was asked for and opens a page, as the player would
    final played = <(String, bool, Duration)>[];
    Future<void> player(BuildContext context, BaseItem item, {bool fromStart = false}) {
      played.add((item.id, fromStart, item.userData?.position ?? Duration.zero));
      return Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('PLAYER'))));
    }

    final trailers = <BaseItem>[];
    Future<void> trailer(BuildContext context, BaseItem item) async => trailers.add(item);

    setUp(() {
      played.clear();
      trailers.clear();
    });

    testWidgets('film: details, badges, and Play starts from the beginning', (tester) async {
      final c = client((r) => switch (r.url.path) {
            '/Items/m1' => movie(),
            '/Items/m1/PlaybackInfo' => {'PlaySessionId': 'ps', 'MediaSources': [{'Id': 'src1'}]},
            '/Items/m1/Similar' => {'Items': [{'Id': 'm2', 'Name': 'Aliens', 'Type': 'Movie'}]},
            _ => [],
          });
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: c);
      expect(find.text('ALIEN'), findsOneWidget);
      expect(find.textContaining('1979'), findsOneWidget);
      expect(find.textContaining('1h 57m'), findsOneWidget);
      for (final b in ['R', '4K', '5.1']) {
        expect(find.text(b), findsOneWidget);
      }
      expect(find.text('Horror  ·  Science Fiction'), findsOneWidget);
      expect(find.text('More like this'), findsOneWidget);
      expect(find.text('Start over'), findsNothing);
      expect(find.text('Trailer'), findsNothing);
      // Play has focus from the start: Enter plays
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('PLAYER'), findsOneWidget);
      expect(played.single, ('m1', false, Duration.zero));
      expect(log.where((l) => l.startsWith('POST /Sessions')), isEmpty, reason: 'the player reports playback, not this page');
    });

    testWidgets('half-watched film: Resume from the saved point, Start over from zero, Trailer when there is one', (tester) async {
      final c = client((r) => switch (r.url.path) {
            '/Items/m1' => movie(position: 35100000000),
            '/Items/m1/LocalTrailers' => [{'Id': 't1', 'Name': 'Trailer', 'Type': 'Trailer'}],
            '/Items/m1/PlaybackInfo' || '/Items/t1/PlaybackInfo' => {'PlaySessionId': 'ps', 'MediaSources': [{'Id': 'src'}]},
            _ => [],
          });
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: c);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('58m left'), findsOneWidget);
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(played.last, ('m1', false, const Duration(minutes: 58, seconds: 30)));
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start over'));
      await tester.pumpAndSettle();
      expect(played.last.$2, isTrue);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trailer'));
      await tester.pumpAndSettle();
      expect(trailers.single.id, 'm1', reason: 'the trailer player is handed the film and chooses the source');
    });

    testWidgets('Trailer shows for an online trailer alone, and not when there is neither kind', (tester) async {
      var online = true;
      final c = client((r) => r.url.path == '/Items/m1' ? {...movie(), if (online) 'RemoteTrailers': [{'Url': 'https://www.youtube.com/watch?v=abc', 'Name': 'Official Trailer'}]} : []);
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: c);
      expect(find.text('Trailer'), findsOneWidget);
      await tester.tap(find.text('Trailer'));
      await tester.pumpAndSettle();
      expect(trailers.single.remoteTrailers.single.url, 'https://www.youtube.com/watch?v=abc');
      online = false;
      await tester.pumpWidget(const SizedBox());
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: c);
      expect(find.text('Trailer'), findsNothing);
    });

    testWidgets('watched and favourite buttons call the server and show the new state', (tester) async {
      var isPlayed = false;
      final c = client((r) {
        if (r.url.path == '/UserPlayedItems/m1') isPlayed = r.method == 'POST';
        return switch (r.url.path) { '/Items/m1' => movie(played: isPlayed), '/UserPlayedItems/m1' || '/UserFavoriteItems/m1' => {}, _ => [] };
      });
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: c);
      await tester.tap(find.bySemanticsLabel('Mark as watched'));
      await tester.pumpAndSettle();
      expect(log, contains('POST /UserPlayedItems/m1'));
      await tester.tap(find.bySemanticsLabel('Mark as not watched'));
      await tester.pumpAndSettle();
      expect(log, contains('DELETE /UserPlayedItems/m1'));
      await tester.tap(find.bySemanticsLabel('Add to favourites'));
      await tester.pumpAndSettle();
      expect(log, contains('POST /UserFavoriteItems/m1'));
    });

    testWidgets('show: Play starts the next episode; seasons switch; an episode plays on Enter', (tester) async {
      Map<String, dynamic> ep(String id, int s, int n, {int pos = 0}) => {'Id': id, 'Name': 'Episode $id', 'Type': 'Episode', 'SeriesName': 'Fall', 'SeasonId': 's$s', 'ParentIndexNumber': s, 'IndexNumber': n, 'RunTimeTicks': 27000000000, 'UserData': {'PlaybackPositionTicks': pos}};
      final c = client((r) => switch (r.url.path) {
            '/Items/sh' => {'Id': 'sh', 'Name': 'Fall', 'Type': 'Series', 'ProductionYear': 2024},
            '/Shows/sh/Seasons' => {'Items': [{'Id': 's1', 'Name': 'Season 1', 'Type': 'Season', 'IndexNumber': 1}, {'Id': 's2', 'Name': 'Season 2', 'Type': 'Season', 'IndexNumber': 2}]},
            '/Shows/NextUp' => {'Items': [ep('e22', 2, 2, pos: 6000000000)]},
            '/Shows/sh/Episodes' => {'Items': r.url.queryParameters['seasonId'] == 's1' ? [ep('e11', 1, 1)] : [ep('e21', 2, 1), ep('e22', 2, 2, pos: 6000000000)]},
            _ when r.url.path.endsWith('/PlaybackInfo') => {'PlaySessionId': 'ps', 'MediaSources': [{'Id': 'src'}]},
            _ => [],
          });
      await show(tester, TitleScreen(const BaseItem(id: 'sh', name: 'Fall', type: 'Series'), play: player, trailer: trailer), client: c);
      expect(find.text('Resume S02E02'), findsOneWidget);
      expect(find.textContaining('2 seasons'), findsOneWidget);
      expect(find.text('2.  Episode e22'), findsOneWidget, reason: 'opens on the season being watched');
      expect(find.text('UP NEXT'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(played.last, ('e22', false, const Duration(minutes: 10)));
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Season 1'));
      await tester.pumpAndSettle();
      expect(find.text('1.  Episode e11'), findsOneWidget);
      expect(find.text('2.  Episode e22'), findsNothing);
      await tester.tap(find.text('1.  Episode e11'));
      await tester.pumpAndSettle();
      expect(played.last.$1, 'e11');
    });

    testWidgets('Esc goes back; arrows move along the buttons', (tester) async {
      final c = client((r) => r.url.path == '/Items/m1' ? movie(position: 35100000000) : []);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(AppScope(
        store: SessionStore(directory: dir),
        deviceId: 'dev1',
        client: c,
        child: MaterialApp(theme: Ember.theme(), home: Builder(builder: (context) => Scaffold(body: TextButton(autofocus: true, onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TitleScreen(stub, play: player, trailer: trailer))), child: const Text('HOME'))))),
      ));
      await tester.tap(find.text('HOME'));
      await tester.pumpAndSettle();
      bool focused(String label) => Focus.of(tester.element(find.text(label))).hasFocus;
      expect(focused('Resume'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(focused('Start over'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(focused('Resume'), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('ALIEN'), findsNothing);
      expect(find.text('HOME'), findsOneWidget);
    });

    testWidgets('quality chip shows 4K HDR10 · HEVC with accent highlight, 1080p · H.264 unhighlighted, and omits when missing', (tester) async {
      final uhdMovie = {
        ...movie(),
        'MediaStreams': [
          {'Index': 0, 'Type': 'Video', 'Codec': 'hevc', 'Width': 3840, 'Height': 2160, 'VideoRange': 'HDR', 'VideoRangeType': 'HDR10'},
          {'Index': 1, 'Type': 'Audio', 'Channels': 6},
        ],
      };
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: client((r) => r.url.path == '/Items/m1' ? uhdMovie : []));
      expect(find.text('4K HDR10 · HEVC'), findsOneWidget);
      final uhdText = tester.widget<Text>(find.text('4K HDR10 · HEVC'));
      expect(uhdText.style?.color, Ember.accent);

      final hdMovie = {
        ...movie(),
        'MediaStreams': [
          {'Index': 0, 'Type': 'Video', 'Codec': 'h264', 'Width': 1920, 'Height': 1080, 'VideoRange': 'SDR'},
        ],
      };
      await tester.pumpWidget(const SizedBox());
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: client((r) => r.url.path == '/Items/m1' ? hdMovie : []));
      expect(find.text('1080p · H.264'), findsOneWidget);
      final hdText = tester.widget<Text>(find.text('1080p · H.264'));
      expect(hdText.style?.color, Ember.text);

      final noStreamsMovie = {...movie(), 'MediaStreams': <Object>[]};
      await tester.pumpWidget(const SizedBox());
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: client((r) => r.url.path == '/Items/m1' ? noStreamsMovie : []));
      expect(find.text('R'), findsOneWidget);
      expect(find.textContaining('4K'), findsNothing);
      expect(find.textContaining('1080p'), findsNothing);
      expect(find.text('SD'), findsNothing);
    });

    testWidgets('server down: says so and still shows what it was given', (tester) async {
      final c = client((_) => 500);
      await show(tester, TitleScreen(stub, play: player, trailer: trailer), client: c);
      expect(find.text('ALIEN'), findsOneWidget);
      expect(find.text("Couldn't load the details."), findsOneWidget);
    });
  });
}
