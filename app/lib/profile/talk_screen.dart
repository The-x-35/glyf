import 'package:flutter/material.dart';

import '../core/glyf_api.dart';
import '../core/plans.dart';
import '../core/telemetry.dart';
import '../core/theme.dart';
import 'ai_provider_screen.dart';
import 'paywall_sheet.dart';

/// Profile › Talk to us: Max's direct line to the team (Arpit, 19 Dec 2026:
/// "special complaint box in app where they can complaint directly to us").
/// A message goes to POST /feedback, kept with the account and marked
/// priority; below Max the screen is locked with Upgrade to Max (the server
/// answers 402 there anyway).
class TalkScreen extends StatefulWidget {
  const TalkScreen({super.key, this.planLoader, this.send, this.openPaywall});

  /// The plan the server enforces; for tests.
  final Future<String> Function()? planLoader;

  /// Sends the message; for tests. GlyfApi.talkToUs otherwise.
  final Future<void> Function(String text)? send;

  /// The paywall, opened on Max; for tests.
  final Future<bool> Function(BuildContext context)? openPaywall;

  @override
  State<TalkScreen> createState() => _TalkScreenState();
}

class _TalkScreenState extends State<TalkScreen> {
  final _field = TextEditingController();
  String? _plan;
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _field.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final plan = await (widget.planLoader ?? AiProviderScreen.serverPlan)().catchError((Object _) => 'free');
    if (mounted) setState(() => _plan = plan);
  }

  Future<void> _upgrade() async {
    Telemetry.log('talk_locked_upgrade');
    final open = widget.openPaywall ?? (ctx) => showPaywall(ctx, reason: 'talk', plan: 'max');
    await open(context);
    await _load();
  }

  Future<void> _send() async {
    final text = _field.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await (widget.send ?? GlyfApi.talkToUs)(text);
      Telemetry.log('talk_to_us_sent', {'chars': text.length});
      if (!mounted) return;
      _field.clear();
      setState(() {
        _busy = false;
        _sent = true;
      });
    } on GlyfApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = "Couldn't reach Glyf. Try again";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return Scaffold(
      backgroundColor: Glass.bg,
      appBar: AppBar(
        backgroundColor: Glass.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text('Talk to us', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ),
      body: plan == null
          ? const SizedBox.shrink()
          : Plans.allows(plan, 'talkToUs')
              ? (_sent ? _sentView() : _compose())
              : _locked(),
    );
  }

  Widget _compose() => ListView(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
        children: [
          GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Semantics(
              identifier: 'talk:field',
              child: TextField(
                key: const Key('talk:field'),
                controller: _field,
                minLines: 6,
                maxLines: 12,
                maxLength: 4000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'What’s on your mind?',
                  border: InputBorder.none,
                  counterText: '',
                ),
                style: const TextStyle(color: Glass.ink, fontSize: 15, height: 1.35),
              ),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
              child: Text(_error!, style: const TextStyle(fontSize: 13, color: Glass.danger)),
            ),
          const SizedBox(height: 16),
          Semantics(
            identifier: 'talk:send',
            button: true,
            child: _busy
                ? const SizedBox(
                    height: 52,
                    child: Center(
                        child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.4, color: Glass.ink))))
                : PillButton(label: 'Send', onPressed: _field.text.trim().isEmpty ? null : _send),
          ),
        ],
      );

  /// Sent, in place: no toast (house rule), and another message is a tap away.
  Widget _sentView() => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.check_circle, color: Glass.accent, size: 44),
          const SizedBox(height: 10),
          const Text('Sent', style: TextStyle(color: Glass.ink, fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 14),
          Semantics(
            identifier: 'talk:another',
            button: true,
            child: TextButton(
              onPressed: () => setState(() => _sent = false),
              child: const Text('New message',
                  style: TextStyle(color: Glass.ink, fontSize: 14.5, fontWeight: FontWeight.w700)),
            ),
          ),
        ]),
      );

  Widget _locked() => ListView(
        padding: const EdgeInsets.fromLTRB(20, 30, 20, 40),
        children: [
          const Center(child: Icon(Icons.lock_outline, color: Glass.inkSoft, size: 40)),
          const SizedBox(height: 12),
          const Center(child: MaxChip()),
          const SizedBox(height: 22),
          Semantics(
            identifier: 'talk:upgrade',
            button: true,
            child: PillButton(label: 'Upgrade to Max', onPressed: _upgrade),
          ),
        ],
      );
}
