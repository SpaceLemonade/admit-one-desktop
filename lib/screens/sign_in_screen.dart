import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../api/api.dart';
import '../app/app_scope.dart';
import '../theme/ember.dart';
import '../widgets/ember_button.dart';

/// Sign in to the Jellyfin server. Pick a user (when the server lists them) or type a name, type
/// the password, Enter. On success it hands the client to [AppScope.signedIn]; the app shell then
/// swaps to Home, so this screen does no navigation. Tab and the up/down arrows move between
/// fields, left/right between users.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, this.defaultServer = 'http://192.0.2.10:8096', this.httpClientFactory});

  final String defaultServer;

  /// For tests: supplies the HTTP client each Jellyfin client uses.
  final http.Client Function()? httpClientFactory;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  late final _server = TextEditingController(text: widget.defaultServer);
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _serverFocus = FocusNode(), _nameFocus = FocusNode(), _passwordFocus = FocusNode();

  List<PublicUser> _users = const [];
  String? _serverName;
  bool _serverReachable = true;
  bool _busy = false;
  String? _error;
  Timer? _debounce;
  int _lookup = 0;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _lookUpServer();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_server, _name, _password]) {
      c.dispose();
    }
    for (final f in [_serverFocus, _nameFocus, _passwordFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  String get _serverUrl {
    final t = _server.text.trim();
    return t.isEmpty || t.contains('://') ? t : 'http://$t';
  }

  JellyfinClient _client() => JellyfinClient(serverUrl: _serverUrl, deviceId: AppScope.of(context).deviceId, httpClient: widget.httpClientFactory?.call(), timeout: const Duration(seconds: 10));

  void _serverEdited(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _lookUpServer);
  }

  /// Asks the server for its name and the users it shows; fills the user row.
  Future<void> _lookUpServer() async {
    final mine = ++_lookup;
    if (_serverUrl.isEmpty) return;
    final c = _client();
    String? name;
    var users = const <PublicUser>[];
    var reachable = true;
    try {
      name = (await c.publicSystemInfo())['ServerName'] as String?;
      users = await c.publicUsers();
    } on Object {
      reachable = name != null; // the name arrived but the user list did not: still a server
    } finally {
      c.close();
    }
    if (!mounted || mine != _lookup) return;
    setState(() {
      _serverName = name;
      _users = users;
      _serverReachable = reachable;
    });
    // start in the name field unless the user has already moved somewhere
    if (reachable && !_nameFocus.hasFocus && !_passwordFocus.hasFocus && !_serverFocus.hasFocus && _name.text.isEmpty) _nameFocus.requestFocus();
  }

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
    if (_busy) return;
    final name = _name.text.trim();
    if (_serverUrl.isEmpty) return setState(() => _error = 'Enter the server address.');
    if (name.isEmpty) {
      setState(() => _error = 'Choose or type a user name.');
      return _nameFocus.requestFocus();
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final scope = AppScope.of(context);
    final c = _client();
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
          JellyfinException(statusCode: 0) || TimeoutException() => "Can't reach the server at $_serverUrl.",
          JellyfinException(:final statusCode) => 'The server refused the sign-in (error $statusCode).',
          _ => "Couldn't sign in: $e",
        };
      });
      _password.selection = TextSelection(baseOffset: 0, extentOffset: _password.text.length);
      _passwordFocus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(gradient: RadialGradient(center: Alignment(0, -0.5), radius: 1.2, colors: [Ember.raised, Ember.ground, Ember.groundDeep], stops: [0, 0.55, 1])),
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
                    Text('BLOCKBUSTER', textAlign: TextAlign.center, style: t.displayLarge!.copyWith(color: Ember.accent, fontSize: 76, letterSpacing: 3)),
                    const SizedBox(height: 6),
                    Text(_serverReachable ? (_serverName == null ? 'Sign in' : 'Sign in to $_serverName') : 'No Jellyfin server found at this address', textAlign: TextAlign.center, style: t.bodyLarge!.copyWith(color: _serverReachable ? Ember.textMuted : Ember.accent)),
                    const SizedBox(height: 28),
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
                    FocusTraversalOrder(order: const NumericFocusOrder(2), child: _field(_name, _nameFocus, 'User name', icon: Icons.person_outline, next: _passwordFocus, onChanged: (_) => setState(() {}))),
                    const SizedBox(height: 12),
                    FocusTraversalOrder(order: const NumericFocusOrder(3), child: _field(_password, _passwordFocus, 'Password', icon: Icons.lock_outline, obscure: true, previous: _nameFocus, onSubmitted: (_) => _signIn())),
                    const SizedBox(height: 18),
                    FocusTraversalOrder(order: const NumericFocusOrder(4), child: Center(child: EmberButton(label: _busy ? 'Signing in' : 'Sign in', icon: Icons.login, primary: true, busy: _busy, onPressed: _signIn))),
                    SizedBox(
                      height: 54,
                      child: Center(child: _error == null ? null : Text(_error!, textAlign: TextAlign.center, style: t.bodyMedium!.copyWith(color: Ember.accent, fontWeight: FontWeight.w700))),
                    ),
                    FocusTraversalOrder(order: const NumericFocusOrder(5), child: _field(_server, _serverFocus, 'Server address', icon: Icons.dns_outlined, dense: true, previous: _passwordFocus, onChanged: _serverEdited, onSubmitted: (_) => _lookUpServer())),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _avatar(PublicUser u) => u.primaryImageTag == null ? null : '$_serverUrl/Users/${u.id}/Images/Primary?tag=${u.primaryImageTag}&maxWidth=160';

  Widget _field(TextEditingController controller, FocusNode focus, String label, {required IconData icon, bool obscure = false, bool dense = false, FocusNode? next, FocusNode? previous, ValueChanged<String>? onChanged, ValueChanged<String>? onSubmitted}) {
    OutlineInputBorder border(Color c, double w) => OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c, width: w));
    // up/down leave the field (a single-line field has nowhere else for them to go)
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => focus.nextFocus(),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => focus.previousFocus(),
      },
      child: TextField(
        controller: controller,
        focusNode: focus,
        obscureText: obscure,
        autofocus: focus == _nameFocus,
        enabled: !_busy,
        autocorrect: false,
        enableSuggestions: false,
        cursorColor: Ember.accent,
        style: Theme.of(context).textTheme.bodyLarge!.copyWith(color: Ember.white, fontSize: dense ? 14 : 16),
        textInputAction: next == null ? TextInputAction.done : TextInputAction.next,
        onChanged: onChanged,
        onSubmitted: onSubmitted ?? (_) => next?.requestFocus(),
        decoration: InputDecoration(
          labelText: label,
          isDense: dense,
          prefixIcon: Icon(icon, size: dense ? 18 : 22),
          prefixIconColor: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.focused) ? Ember.white : Ember.textMuted),
          labelStyle: const TextStyle(color: Ember.textMuted),
          floatingLabelStyle: const TextStyle(color: Ember.white),
          filled: true,
          fillColor: Ember.groundDeep.withValues(alpha: dense ? 0.35 : 0.6),
          enabledBorder: border(Ember.line, 1),
          disabledBorder: border(Ember.line, 1),
          focusedBorder: border(Ember.white, 2),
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
                  foregroundDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: lit ? Ember.white : (widget.selected ? Ember.accent : Colors.transparent), width: 3)),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: widget.selected ? Ember.accent : Ember.raised),
                  alignment: Alignment.center,
                  child: widget.imageUrl == null ? initial : Image.network(widget.imageUrl!, width: 80, height: 80, fit: BoxFit.cover, errorBuilder: (_, _, _) => initial),
                ),
                const SizedBox(height: 8),
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium!.copyWith(color: lit || widget.selected ? Ember.white : Ember.textMuted, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
