import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction, showCupertinoDialog;
import 'package:flutter/material.dart';

import '../core/glyf_api.dart';
import '../core/plans.dart';
import '../core/telemetry.dart';
import '../core/theme.dart';
import 'openrouter_connect.dart';
import 'paywall_sheet.dart';

/// Profile › AI provider: Glyf's own AI, or the person's OpenRouter account
/// (connected with OpenRouter's sign-in or a pasted key). Your own AI is
/// Max's (Arpit, 19 Dec 2026): below Max the option shows locked with
/// Upgrade to Max, and nothing sends the key (the keyboards and the server
/// check the server's plan too).
class AiProviderScreen extends StatefulWidget {
  const AiProviderScreen({super.key, this.store, this.planLoader, this.openPaywall});

  /// For tests; the platform's secure store and bridge folder otherwise.
  final ByokStore? store;

  /// The plan the server enforces (GET /meter); for tests.
  final Future<String> Function()? planLoader;

  /// The paywall, opened on Max; for tests.
  final Future<bool> Function(BuildContext context)? openPaywall;

  static Future<String> serverPlan() async => (await GlyfApi.meterStatus())?.plan ?? GlyfApi.plan;

  /// The models Glyf's server asks (server/src/env.ts chains), with the job
  /// each one does first.
  static const models = [
    ('Gemini 3.1 Flash-Lite', 'Rewrites'),
    ('Gemini 3.5 Flash-Lite', 'Answers'),
    ('Gemini 3.1 Flash-Lite', 'Builder'),
  ];

  /// The model a person's own direct key is answered by (server
  /// lib/byok.ts DIRECT_PROVIDERS); OpenRouter keys run the list above.
  static String? ownModel(String provider) => switch (provider) {
        'openai' => 'GPT-4.1 nano',
        'anthropic' => 'Claude Haiku 5.5',
        'gemini' => 'Gemini 3.1 Flash-Lite',
        _ => null,
      };

  @override
  State<AiProviderScreen> createState() => _AiProviderScreenState();
}

class _AiProviderScreenState extends State<AiProviderScreen> {
  late final ByokStore _store = widget.store ?? ByokStore();
  String? _key;

  /// The one model a direct key is answered by, or null (Glyf's AI, or
  /// OpenRouter running Glyf's list).
  String? get _ownModel {
    final k = _key;
    return k == null ? null : AiProviderScreen.ownModel(aiKeyProvider(k) ?? '');
  }

  /// Whose key is connected ("OpenAI", "Anthropic", …), or null.
  String? get _providerName {
    final k = _key;
    final p = k == null ? null : aiKeyProvider(k);
    return p == null ? null : aiProviderName(p);
  }
  bool _loaded = false;
  String _plan = 'free';

  bool get _max => Plans.allows(_plan, 'byok');

  @override
  void initState() {
    super.initState();
    OpenRouterConnect.changed.addListener(_load);
    OpenRouterConnect.error.addListener(_rebuild);
    OpenRouterConnect.busy.addListener(_rebuild);
    _load();
  }

  @override
  void dispose() {
    OpenRouterConnect.changed.removeListener(_load);
    OpenRouterConnect.error.removeListener(_rebuild);
    OpenRouterConnect.busy.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final key = await _store.load();
    final plan = await (widget.planLoader ?? AiProviderScreen.serverPlan)().catchError((Object _) => 'free');
    if (!mounted) return;
    setState(() {
      _key = key;
      _plan = plan;
      _loaded = true;
    });
  }

  Future<void> _upgrade() async {
    Telemetry.log('byok_locked_upgrade');
    final open = widget.openPaywall ?? (ctx) => showPaywall(ctx, reason: 'byok', plan: 'max');
    await open(context);
    await _load();
  }

  Future<void> _connect() async {
    Telemetry.log('byok_connect', {'via': 'oauth'});
    await OpenRouterConnect.start();
  }

  Future<void> _paste() async {
    final field = TextEditingController();
    String? error;
    final saved = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(20, 10, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(
              child: Container(
                width: 36, height: 5,
                decoration: BoxDecoration(color: const Color(0x26000000), borderRadius: BorderRadius.circular(3)),
              ),
            ),
            const SizedBox(height: 16),
            const Text('Your API key', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: Glass.ink)),
            const SizedBox(height: 14),
            Semantics(
              identifier: 'ai-provider:key-field',
              child: TextField(
                key: const Key('ai-provider:key-field'),
                controller: field,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                obscureText: true,
                decoration: InputDecoration(
                  hintText: 'OpenRouter, OpenAI, Anthropic or Gemini key',
                  errorText: error,
                  filled: true,
                  fillColor: const Color(0xFFF2F2F7),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: Semantics(
                identifier: 'ai-provider:save',
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Glass.ink, minimumSize: const Size(96, 44)),
                  onPressed: () {
                    final v = field.text.trim();
                    if (aiKeyProvider(v) == null) {
                      setSheet(() => error = 'That isn’t an OpenRouter, OpenAI, Anthropic or Gemini key');
                      return;
                    }
                    Navigator.pop(ctx, v);
                  },
                  child: const Text('Save', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
    // The sheet's route lets go of the field a beat after popping.
    Future<void>.delayed(const Duration(seconds: 1), field.dispose);
    if (saved == null) return;
    if (await _store.save(saved)) {
      OpenRouterConnect.error.value = null;
      Telemetry.log('byok_connect', {'via': 'paste'});
    }
    await _load();
  }

  Future<void> _disconnect() async {
    final sure = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('Disconnect ${_providerName ?? 'your key'}?'),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _store.clear();
    Telemetry.log('byok_disconnect');
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_loaded && !_max) return _locked();
    final own = _key != null;
    final busy = OpenRouterConnect.busy.value;
    final error = OpenRouterConnect.error.value;
    return Scaffold(
      backgroundColor: Glass.bg,
      appBar: AppBar(
        backgroundColor: Glass.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('AI provider', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ),
      body: !_loaded
          ? const SizedBox.shrink()
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 0, 4, 16),
                  child: Text('Who runs the AI in your keyboard.',
                      style: TextStyle(fontSize: 14, color: Glass.inkSoft)),
                ),
                _option(
                  id: 'ai-provider:glyf',
                  title: 'Glyf AI',
                  selected: !own,
                  onTap: own ? _disconnect : null,
                ),
                const SizedBox(height: 10),
                _option(
                  id: 'ai-provider:openrouter',
                  title: own ? 'Your ${_providerName ?? 'AI'} account' : 'Your own AI key',
                  detail: own ? maskOpenRouterKey(_key!) : null,
                  selected: own,
                  onTap: own || busy ? null : _connect,
                ),
                const SizedBox(height: 16),
                if (busy)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4)),
                    ),
                  )
                else if (!own) ...[
                  Semantics(
                    identifier: 'ai-provider:connect',
                    button: true,
                    child: PillButton(label: 'Connect with OpenRouter', onPressed: _connect),
                  ),
                  const SizedBox(height: 10),
                  Semantics(
                    identifier: 'ai-provider:paste',
                    button: true,
                    child: PillButton(label: 'Paste a key', primary: false, onPressed: _paste),
                  ),
                ] else
                  Center(
                    child: Semantics(
                      identifier: 'ai-provider:disconnect',
                      button: true,
                      child: TextButton(
                        onPressed: _disconnect,
                        child: const Text('Disconnect',
                            style: TextStyle(color: Glass.danger, fontSize: 14.5, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
                if (error != null && !busy)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                    child: Text(error, style: const TextStyle(fontSize: 13, color: Glass.danger)),
                  ),
                const SizedBox(height: 26),
                const Padding(
                  padding: EdgeInsets.only(left: 4, bottom: 10),
                  child: Text('Models',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Glass.inkSoft)),
                ),
                GlassCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    if (_ownModel != null)
                      _valueRow(_ownModel!, 'Everything')
                    else
                      for (final (name, job) in AiProviderScreen.models) _valueRow(name, job),
                    _valueRow('Billed to', own ? 'Your ${_providerName ?? 'AI'} account' : 'Glyf', last: true),
                  ]),
                ),
              ],
            ),
    );
  }

  /// Below Max: Glyf AI, and your own AI locked with Upgrade to Max. A key
  /// kept from before stays disconnectable; nothing sends it.
  Widget _locked() {
    return Scaffold(
      backgroundColor: Glass.bg,
      appBar: AppBar(
        backgroundColor: Glass.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('AI provider', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
        children: [
          _option(id: 'ai-provider:glyf', title: 'Glyf AI', selected: true),
          const SizedBox(height: 10),
          _option(
            id: 'ai-provider:openrouter',
            title: 'Your own AI key',
            selected: false,
            locked: true,
            onTap: _upgrade,
          ),
          const SizedBox(height: 16),
          Semantics(
            identifier: 'ai-provider:upgrade',
            button: true,
            child: PillButton(label: 'Upgrade to Max', onPressed: _upgrade),
          ),
          if (_key != null)
            Center(
              child: Semantics(
                identifier: 'ai-provider:disconnect',
                button: true,
                child: TextButton(
                  onPressed: _disconnect,
                  child: const Text('Disconnect',
                      style: TextStyle(color: Glass.danger, fontSize: 14.5, fontWeight: FontWeight.w600)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _option({required String id, required String title, String? detail, required bool selected,
      bool locked = false, VoidCallback? onTap}) {
    return Semantics(
      identifier: id,
      button: onTap != null,
      selected: selected,
      child: GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        borderColor: selected ? Glass.ink : null,
        onTap: onTap,
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: Glass.ink, fontSize: 15, fontWeight: FontWeight.w700)),
              if (detail != null) ...[
                const SizedBox(height: 2),
                Text(detail, style: const TextStyle(color: Glass.inkSoft, fontSize: 13)),
              ],
            ]),
          ),
          if (locked) ...[
            const MaxChip(),
            const SizedBox(width: 8),
            const Icon(Icons.lock_outline, color: Glass.inkSoft, size: 20),
          ] else
            Icon(selected ? Icons.check_circle : Icons.circle_outlined,
                color: selected ? Glass.ink : const Color(0xFFC7CAD1), size: 22),
        ]),
      ),
    );
  }

  Widget _valueRow(String name, String value, {bool last = false}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: last ? null : const Border(bottom: BorderSide(color: Glass.hairline)),
        ),
        child: Row(children: [
          Expanded(
            child: Text(name, style: const TextStyle(color: Glass.ink, fontSize: 14.5, fontWeight: FontWeight.w600)),
          ),
          Text(value, style: const TextStyle(color: Glass.inkSoft, fontSize: 13.5)),
        ]),
      );
}
