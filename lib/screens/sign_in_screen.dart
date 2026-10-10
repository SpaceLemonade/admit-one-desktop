import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../app/disk_cache.dart';
import '../api/api.dart';
import '../app/app_scope.dart';
import '../theme/ember.dart';
import '../widgets/ember_button.dart';

/// Sign in to a Jellyfin server, in two steps on one screen.
///
/// First the server: the one used last time is tried straight away; otherwise servers found on the
/// local network are listed to pick from, and an address can always be typed (a bare name or IP
/// is enough). Then the user: pick one (when the server lists them) or type a name, type the
/// password, Enter. On success the client goes to [AppScope.signedIn] and the app shell swaps to
/// Home, so this screen does no navigation. Tab and the up/down arrows move between fields.
///
/// When the server allows Quick Connect there is a second way in: this screen shows a six-digit
/// code, a device that is already signed in approves it, and no password is typed here.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, this.httpClientFactory, this.discover = discoverServers, this.quickConnectPoll = const Duration(seconds: 2)});

  /// For tests: supplies the HTTP client for each request.
  final http.Client Function()? httpClientFactory;

  /// Finds servers on the local network; replaceable in tests.
  final Future<List<ServerInfo>> Function() discover;

  /// How often the server is asked whether the Quick Connect code has been approved.
  final Duration quickConnectPoll;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _address = TextEditingController();
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _addressFocus = FocusNode(), _nameFocus = FocusNode(), _passwordFocus = FocusNode();

  ServerInfo? _server; // set once an address has answered as a Jellyfin server
  List<ServerInfo> _found = const [];
  bool _scanning = false;
  bool _scanned = false;
  List<PublicUser> _users = const [];
  bool _busy = false; // connecting to a server, or signing in
  String? _error;
  bool _started = false;
  int _attempt = 0;

  bool _quickEnabled = false; // the server offers Quick Connect
  QuickConnect? _quick; // a code is on show, waiting to be approved
  JellyfinClient? _quickClient;
  Timer? _quickTimer;
  int _quickMisses = 0;
  final _quickFocus = FocusNode(), _cancelFocus = FocusNode();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final last = AppScope.of(context).store.lastServer();
    if (last != null) {
      _address.text = last;
      _connect(last, quiet: true); // falls back to the server list if it no longer answers
    } else {
      _scan();
    }
  }

  @override
  void dispose() {
    _attempt++;
    _quickTimer?.cancel();
    _quickClient?.close();
    for (final c in [_address, _name, _password]) {
      c.dispose();
    }
    for (final f in [_addressFocus, _nameFocus, _passwordFocus, _quickFocus, _cancelFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  // -----------------------------------------------------------------------------------------------
  // step 1: the server

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    List<ServerInfo> found;
    try {
      found = await widget.discover();
    } on Object {
      found = const [];
    }
    if (!mounted) return;
    setState(() {
      _found = found;
      _scanning = false;
      _scanned = true;
    });
  }

  /// Tries [typed] as a server address. [quiet] is the automatic try of last time's server: when
  /// it fails the screen just shows the server step, with no error about an address nobody typed.
  Future<void> _connect(String typed, {bool quiet = false}) async {
    if (typed.trim().isEmpty) {
      setState(() => _error = 'Type the address of your Jellyfin server, for example 192.168.0.10');
      return _addressFocus.requestFocus();
    }
    final mine = ++_attempt;
    setState(() {
      _busy = true;
      _error = null;
    });
    final server = await findServer(typed, httpClientFactory: widget.httpClientFactory);
    var users = const <PublicUser>[];
    var quick = false;
    if (server != null) {
      final c = _client(server.address);
      try {
        final asked = (c.publicUsers(), c.quickConnectEnabled());
        try {
          users = await asked.$1;
        } on Object {
          // a server that hides its users: the name is typed instead
        }
        try {
          quick = await asked.$2;
        } on Object {
          // an older server, or one that will not say: no Quick Connect offered
        }
      } finally {
        c.close();
      }
    }
    if (!mounted || mine != _attempt) return;
    setState(() {
      _busy = false;
      _server = server;
      _users = users;
      _quickEnabled = quick;
      if (server != null) {
        _address.text = server.address;
      } else if (!quiet) {
        _error = "No Jellyfin server answered at ${typed.trim()}.";
      }
    });
    if (server != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && users.isEmpty) _nameFocus.requestFocus();
      });
    } else {
      if (!_scanned) _scan();
      _addressFocus.requestFocus();
    }
  }

  void _changeServer() {
    _attempt++;
    _endQuick();
    setState(() {
      _server = null;
      _users = const [];
      _quickEnabled = false;
      _error = null;
      _busy = false;
      _password.clear();
    });
    _scan();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _addressFocus.requestFocus();
    });
  }

  // -----------------------------------------------------------------------------------------------
  // step 2: the user

  JellyfinClient _client(String address) => JellyfinClient(serverUrl: address, deviceId: AppScope.of(context).deviceId, httpClient: widget.httpClientFactory?.call(), timeout: const Duration(seconds: 10));

  void _pickUser(PublicUser u) {
    setState(() {
      _name.text = u.name;
      _error = null;
    });
    if (u.hasPassword) {
      _passwordFocus.requestFocus();
    } else {
      _signIn();
    }
  }

  Future<void> _signIn() async {
    final server = _server;
    if (_busy || server == null) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Choose or type a user name.');
      return _nameFocus.requestFocus();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final scope = AppScope.of(context);
    final c = _client(server.address);
    try {
      await c.authenticateByName(name, _password.text);
      await scope.signedIn(c); // the shell replaces this screen
    } on Object catch (e) {
      c.close();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (e) {
          JellyfinException(isUnauthorized: true) => 'Wrong name or password.',
          JellyfinException(statusCode: 0) || TimeoutException() => "Can't reach the server at ${server.address}.",
          JellyfinException(:final statusCode) => 'The server refused the sign-in (error $statusCode).',
          _ => "Couldn't sign in: $e",
        };
      });
      _password.selection = TextSelection(baseOffset: 0, extentOffset: _password.text.length);
      _passwordFocus.requestFocus();
    }
  }

  // -----------------------------------------------------------------------------------------------
  // the other way in: Quick Connect

  void _endQuick() {
    _quickTimer?.cancel();
    _quickTimer = null;
    _quickClient?.close();
    _quickClient = null;
    _quick = null;
    _quickMisses = 0;
  }

  /// Asks the server for a code and shows it; then keeps asking whether it has been approved.
  Future<void> _startQuick() async {
    final server = _server;
    if (_busy || server == null || _quick != null) return;
    final mine = ++_attempt;
    setState(() {
      _busy = true;
      _error = null;
    });
    final c = _client(server.address);
    try {
      final q = await c.quickConnectInitiate();
      if (!mounted || mine != _attempt) return c.close();
      setState(() {
        _busy = false;
        _quick = q;
        _quickClient = c;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _cancelFocus.requestFocus();
      });
      _quickTimer = Timer(widget.quickConnectPoll, () => _pollQuick(mine));
    } on Object catch (e) {
      c.close();
      if (!mounted || mine != _attempt) return;
      setState(() {
        _busy = false;
        _error = switch (e) {
          JellyfinException(statusCode: 0) || TimeoutException() => "Can't reach the server at ${server.address}.",
          JellyfinException(isUnauthorized: true) => 'Quick Connect is switched off on this server.',
          _ => "Quick Connect didn't start. Sign in with your name and password instead.",
        };
      });
    }
  }

  Future<void> _pollQuick(int mine) async {
    final q = _quick, c = _quickClient;
    if (!mounted || mine != _attempt || q == null || c == null) return;
    final scope = AppScope.of(context);
    try {
      final now = await c.quickConnectState(q.secret);
      if (!mounted || mine != _attempt) return;
      _quickMisses = 0;
      if (now.authenticated) {
        await c.authenticateWithQuickConnect(q.secret);
        if (!mounted || mine != _attempt) return;
        _quickTimer = null;
        _quickClient = null; // it is the app's client from here on
        await scope.signedIn(c); // the shell replaces this screen
        return;
      }
    } on Object catch (e) {
      if (!mounted || mine != _attempt) return;
      // A hiccup on the network is ridden out; the code running out, or the server going for good, ends it.
      final gone = e is JellyfinException && e.statusCode != 0;
      if (gone || ++_quickMisses >= 5) {
        setState(() {
          _endQuick();
          _error = gone ? 'That code ran out before it was approved. Try again for a new one.' : "Can't reach the server at ${_server?.address}.";
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _quickFocus.requestFocus();
        });
        return;
      }
    }
    _quickTimer = Timer(widget.quickConnectPoll, () => _pollQuick(mine));
  }

  void _cancelQuick() {
    _attempt++;
    setState(() {
      _endQuick();
      _error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _quickFocus.requestFocus();
    });
  }

  Widget _quickPanel(QuickConnect q, TextTheme t) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'On a device that is already signed in, approve this code:',
        textAlign: TextAlign.center,
        style: t.bodyLarge!.copyWith(color: Ember.white),
      ),
      const SizedBox(height: 16),
      Semantics(
        label: 'Code ${q.code.split('').join(' ')}',
        child: ExcludeSemantics(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              color: Ember.groundDeep.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Ember.line),
            ),
            child: Text(
              q.code,
              textAlign: TextAlign.center,
              style: t.displayLarge!.copyWith(color: Ember.accent, fontSize: 68, letterSpacing: 12, height: 1.1),
            ),
          ),
        ),
      ),
      const SizedBox(height: 16),
      Text(
        'In Admit One: the user menu, then "Sign in another device".\nIn Jellyfin: Settings, then Quick Connect.',
        textAlign: TextAlign.center,
        style: t.bodyMedium!.copyWith(color: Ember.textMuted),
      ),
      const SizedBox(height: 18),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2.2, color: Ember.textMuted)),
          const SizedBox(width: 12),
          Text(
            'Waiting for approval',
            style: t.bodyMedium!.copyWith(color: Ember.textMuted, fontWeight: FontWeight.w700),
          ),
        ],
      ),
      const SizedBox(height: 18),
      Center(
        child: EmberButton(label: 'Cancel', icon: Icons.close_rounded, focusNode: _cancelFocus, onPressed: _cancelQuick),
      ),
      const SizedBox(height: 24),
    ],
  );

  // -----------------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final server = _server;
    final errorLine = SizedBox(
      height: 54,
      child: Center(
        child: _error == null
            ? null
            : Text(
                _error!,
                textAlign: TextAlign.center,
                style: t.bodyMedium!.copyWith(color: Ember.accent, fontWeight: FontWeight.w700),
              ),
      ),
    );
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(center: Alignment(0, -0.5), radius: 1.2, colors: [Ember.raised, Ember.ground, Ember.groundDeep], stops: [0, 0.55, 1]),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'ADMIT ONE',
                      textAlign: TextAlign.center,
                      style: t.displayLarge!.copyWith(color: Ember.accent, fontSize: 76, letterSpacing: 3),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      server == null ? 'Choose your Jellyfin server' : 'Sign in to ${server.name}',
                      textAlign: TextAlign.center,
                      style: t.bodyLarge!.copyWith(color: Ember.textMuted),
                    ),
                    const SizedBox(height: 28),
                    if (server == null) ...[
                      for (final (i, s) in _found.indexed)
                        FocusTraversalOrder(
                          order: NumericFocusOrder(1 + i / 1000),
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _ServerTile(server: s, onPressed: _busy ? null : () => _connect(s.address)),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 14),
                        child: Text(
                          _scanning ? 'Looking for servers on your network…' : (_found.isEmpty ? (_scanned ? 'No server found on this network. Type its address below.' : '') : 'Or type an address:'),
                          textAlign: TextAlign.center,
                          style: t.bodyMedium!.copyWith(color: Ember.textMuted),
                        ),
                      ),
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(2),
                        child: _field(_address, _addressFocus, 'Server address', icon: Icons.dns_outlined, autofocus: true, onSubmitted: _connect),
                      ),
                      const SizedBox(height: 18),
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(3),
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            EmberButton(label: _busy ? 'Connecting' : 'Connect', icon: Icons.arrow_forward_rounded, primary: true, busy: _busy, onPressed: () => _connect(_address.text)),
                            EmberButton(label: 'Look again', icon: Icons.refresh_rounded, onPressed: _scanning ? null : _scan),
                          ],
                        ),
                      ),
                      errorLine,
                    ] else ...[
                      if (isUnprotectedRemote(server.address))
                        Container(
                          margin: const EdgeInsets.only(bottom: 20),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Ember.groundDeep.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Ember.accent),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.lock_open_rounded, size: 22, color: Ember.accent),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text('This connection is not encrypted. Your password and everything you watch would cross the internet in plain view. If your server has an https:// address, use that instead.', style: t.bodyMedium!.copyWith(color: Ember.white)),
                              ),
                            ],
                          ),
                        ),
                      if (_quick != null)
                        FocusTraversalOrder(order: const NumericFocusOrder(1), child: _quickPanel(_quick!, t))
                      else ...[
                        if (_users.isNotEmpty) ...[
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(1),
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 14,
                              runSpacing: 14,
                              children: [for (final u in _users) _UserTile(user: u, selected: u.name == _name.text.trim(), imageUrl: _avatar(u), onPressed: _busy ? null : () => _pickUser(u))],
                            ),
                          ),
                          const SizedBox(height: 24),
                        ],
                        FocusTraversalOrder(
                          order: const NumericFocusOrder(2),
                          child: _field(_name, _nameFocus, 'User name', icon: Icons.person_outline, autofocus: true, next: _passwordFocus, onChanged: (_) => setState(() {})),
                        ),
                        const SizedBox(height: 12),
                        FocusTraversalOrder(
                          order: const NumericFocusOrder(3),
                          child: _field(_password, _passwordFocus, 'Password', icon: Icons.lock_outline, obscure: true, onSubmitted: (_) => _signIn()),
                        ),
                        const SizedBox(height: 18),
                        FocusTraversalOrder(
                          order: const NumericFocusOrder(4),
                          child: Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              EmberButton(label: _busy ? 'Signing in' : 'Sign in', icon: Icons.login, primary: true, busy: _busy, onPressed: _signIn),
                              if (_quickEnabled) EmberButton(label: 'Use a code', icon: Icons.pin_outlined, tooltip: 'Quick Connect: sign in by approving a code on another device', focusNode: _quickFocus, onPressed: _busy ? null : _startQuick),
                            ],
                          ),
                        ),
                        errorLine,
                      ],
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(5),
                        child: Column(
                          children: [
                            Text(
                              server.address,
                              textAlign: TextAlign.center,
                              style: t.bodyMedium!.copyWith(color: Ember.textMuted),
                            ),
                            const SizedBox(height: 10),
                            EmberButton(label: 'Change server', icon: Icons.dns_outlined, onPressed: _busy ? null : _changeServer),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _avatar(PublicUser u) => u.primaryImageTag == null ? null : '${_server!.address}/Users/${u.id}/Images/Primary?tag=${u.primaryImageTag}&maxWidth=160';

  Widget _field(TextEditingController controller, FocusNode focus, String label, {required IconData icon, bool obscure = false, bool autofocus = false, FocusNode? next, ValueChanged<String>? onChanged, ValueChanged<String>? onSubmitted}) {
    OutlineInputBorder border(Color c, double w) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: c, width: w),
    );
    // up/down leave the field (a single-line field has nowhere else for them to go)
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.arrowDown): () => focus.nextFocus(), const SingleActivator(LogicalKeyboardKey.arrowUp): () => focus.previousFocus()},
      child: TextField(
        controller: controller,
        focusNode: focus,
        obscureText: obscure,
        autofocus: autofocus,
        enabled: !_busy,
        autocorrect: false,
        enableSuggestions: false,
        cursorColor: Ember.accent,
        style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Ember.white, fontSize: 16),
        textInputAction: next == null ? TextInputAction.done : TextInputAction.next,
        onChanged: onChanged,
        onSubmitted: onSubmitted ?? (_) => next?.requestFocus(),
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon, size: 22),
          prefixIconColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.focused) ? Ember.white : Ember.textMuted),
          labelStyle: const TextStyle(color: Ember.textMuted),
          floatingLabelStyle: const TextStyle(color: Ember.white),
          filled: true,
          fillColor: Ember.groundDeep.withValues(alpha: 0.6),
          enabledBorder: border(Ember.line, 1),
          disabledBorder: border(Ember.line, 1),
          focusedBorder: border(Ember.white, 2),
        ),
      ),
    );
  }
}

/// A server found on the network: name and address; white when focused.
class _ServerTile extends StatefulWidget {
  const _ServerTile({required this.server, required this.onPressed});

  final ServerInfo server;
  final VoidCallback? onPressed;

  @override
  State<_ServerTile> createState() => _ServerTileState();
}

class _ServerTileState extends State<_ServerTile> {
  bool _focused = false, _hovered = false;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final strong = _focused ? Ember.groundDeep : Ember.white;
    return Semantics(
      button: true,
      label: 'Server ${widget.server.name}, ${widget.server.address}',
      child: FocusableActionDetector(
        enabled: widget.onPressed != null,
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed?.call())},
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        child: GestureDetector(
          onTap: widget.onPressed,
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: _focused ? Ember.white : (_hovered ? Ember.raised : Ember.groundDeep.withValues(alpha: 0.6)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _focused ? Ember.white : Ember.line),
            ),
            child: Row(
              children: [
                Icon(Icons.dns_rounded, size: 24, color: _focused ? Ember.groundDeep : Ember.accent),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.server.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.titleLarge!.copyWith(fontSize: 18, color: strong),
                      ),
                      Text(
                        widget.server.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodyMedium!.copyWith(color: _focused ? Ember.groundDeep.withValues(alpha: 0.72) : Ember.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 24, color: strong),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A user on the sign-in screen: avatar (or initial) and name; white ring when focused.
class _UserTile extends StatefulWidget {
  const _UserTile({required this.user, required this.selected, required this.onPressed, this.imageUrl});

  final PublicUser user;
  final bool selected;
  final String? imageUrl;
  final VoidCallback? onPressed;

  @override
  State<_UserTile> createState() => _UserTileState();
}

class _UserTileState extends State<_UserTile> {
  bool _focused = false, _hovered = false;

  @override
  Widget build(BuildContext context) {
    final lit = _focused || _hovered;
    final name = widget.user.name;
    final initial = Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: Theme.of(context).textTheme.displayMedium!.copyWith(color: widget.selected ? Ember.groundDeep : Ember.white));
    return FocusableActionDetector(
      enabled: widget.onPressed != null,
      mouseCursor: SystemMouseCursors.click,
      shortcuts: const {SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(), SingleActivator(LogicalKeyboardKey.space): ActivateIntent()},
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed?.call())},
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedScale(
          scale: _focused ? 1.06 : 1,
          duration: const Duration(milliseconds: 120),
          child: SizedBox(
            width: 104,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 80,
                  height: 80,
                  clipBehavior: Clip.antiAlias,
                  foregroundDecoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: lit ? Ember.white : (widget.selected ? Ember.accent : Colors.transparent), width: 3),
                  ),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: widget.selected ? Ember.accent : Ember.raised),
                  alignment: Alignment.center,
                  child: widget.imageUrl == null ? initial : Image(image: cachedImage(widget.imageUrl!), width: 80, height: 80, fit: BoxFit.cover, errorBuilder: (_, _, _) => initial),
                ),
                const SizedBox(height: 8),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: lit || widget.selected ? Ember.white : Ember.textMuted, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
