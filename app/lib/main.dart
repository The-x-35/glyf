import 'dart:async';

import 'package:flutter/material.dart';

import 'core/auth.dart';
import 'core/billing.dart';
import 'core/bridge.dart';
import 'core/catalog.dart';
import 'core/funnel.dart';
import 'core/glyf_api.dart';
import 'core/telemetry.dart';
import 'core/theme.dart';
import 'core/upi_apps.dart';
import 'dictation/recording_sheet.dart';
import 'launch/launch_overlay.dart';
import 'onboarding/demo_chat.dart';
import 'evm/evm_signer.dart';
import 'evm/evm_wallet_screen.dart';
import 'evm/metamask_link.dart';
import 'near/hot_wallet.dart';
import 'evm/trade_screen.dart';
import 'wallet/buy_screen.dart';
import 'wallet/crypto_pay.dart';
import 'wallet/flash_solana.dart';
import 'wallet/pay_launch_screen.dart';
import 'wallet/pay_status_screen.dart';
import 'wallet/send_screen.dart';
import 'wallet/wallet_link.dart';
import 'wallet/wallet_screen.dart';
import 'wallet/wallet_flow.dart';
import 'onboarding/onboarding_flow.dart';
import 'onboarding/tour_scenarios.dart';
import 'profile/ai_provider_screen.dart';
import 'profile/connected_tools_screen.dart';
import 'profile/openrouter_connect.dart';
import 'profile/keyboard_screen.dart';
import 'profile/paywall_sheet.dart';
import 'shell/app_shell.dart';
import 'vault/vault_screen.dart';

void main() => runApp(const GlyfApp());

final navigatorKey = GlobalKey<NavigatorState>();

class GlyfApp extends StatefulWidget {
  const GlyfApp({super.key});

  @override
  State<GlyfApp> createState() => _GlyfAppState();
}

class _GlyfAppState extends State<GlyfApp> with WidgetsBindingObserver {
  // Default to the funnel; flip to home once saved state proves completion.
  bool _onboarded = false;
  /// What onboarding had saved when the last run was cut short: the step
  /// to reopen on and the persona picked.
  Map<String, dynamic> _resume = const {};
  /// Until the saved session has been read, nothing is shown.
  bool _ready = false;

  /// The launch animation plays over the app until it has handed off.
  bool _launching = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GlyfBridge.onDeepLink(_handleLink);
    Auth.dropped.addListener(_signInAgain);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Auth.dropped.removeListener(_signInAgain);
    super.dispose();
  }

  /// The server turned the session away and Auth dropped it: back to
  /// sign-in, the way signing out goes, so nothing reads signed in.
  void _signInAgain() {
    if (mounted && _onboarded && !Auth.signedIn) setState(() => _onboarded = false);
  }

  Future<void> _load() async {
    final state = await GlyfBridge.onboardingState();
    // Back from Settings in the middle of setup (iOS ends the app when Full
    // Access is allowed): they're returning, so no launch film.
    if (OnboardingFlow.backFromSettings(state) && mounted) setState(() => _launching = false);
    // Nobody uses Glyf signed out: without a session, onboarding runs again.
    final signedIn = await Auth.restore();
    if (!mounted) return;
    setState(() {
      _onboarded = state['done'] == true && signedIn;
      // A run that was cut short (iOS ends the app when Full Access is
      // granted) picks up at the step it was on.
      _resume = _onboarded ? const {} : state;
      _ready = true;
    });
    // The server's plan, signed for this phone, reaches the keyboard.
    unawaited(GlyfApi.meterStatus());
    if (signedIn) {
      Auth.syncProfile();
      Auth.syncPrefs();
      Billing.sync();
      CryptoPay.resume();
    }
    Billing.listen();
    WalletFlow.load();
    WalletFlow.loadEnabled();
    // The connected MetaMask's address reaches the keyboard (and an older
    // build's own-wallet address leaves it).
    EvmSigner.load();
    // Awaited: the tour-hint cleanup below writes the same file, and two
    // writes at once lose one.
    await GlyfApi.loadPrivateAI();
    // Custom glyf names live in shared settings — warm the sync cache.
    final settings = await GlyfBridge.sharedSettings();
    Catalog.rememberCustomTitles(
        settings['customTitles'] as Map<String, dynamic>?);
    Telemetry.log('app_open');
    Funnel.report();
    // A tour that ended with the app killed never cleared its hint.
    GlyfBridge.updateSharedSettings((s) {
      s.remove('tourHint');
      s.remove('tourHintAt');
      s.remove('tourStep');
      return s;
    })
        // Then which UPI apps are on the phone, for the keyboard's Pay panel
        // (after: two writes of the file at once lose one).
        .then((_) => UpiApps.refresh());
    // The keyboard may have parked an intent before we ever launched
    // (Spike A fallback path) — pick it up.
    _checkPendingDictation();
    // A glyf:// link that started the app arrived before anything here was
    // listening; the platform kept it for us.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final link = await GlyfBridge.lastDeepLink();
      if (link != null && mounted) _handleLink(link);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Back from HOT Wallet (it doesn't open Glyf again): ask its relay now.
      HotRelay.wake();
      Funnel.report();
      _checkPendingDictation();
      // A UPI app installed or removed while Glyf was away.
      UpiApps.refresh();
      if (_onboarded) {
        unawaited(GlyfApi.meterStatus());
        Billing.sync();
        CryptoPay.resume();
      }
    }
  }

  Future<void> _handleLink(String link) async {
    final uri = Uri.tryParse(link);
    if (uri == null) return;
    if (uri.host == 'intent') {
      final id = uri.queryParameters['id'];
      if (id != null) _openDictation(id);
    }
    // MetaMask answering a request Glyf opened it on (lib/evm/metamask_link.dart):
    // the screen that's waiting takes it from there.
    if (MetaMaskLink.handle(uri)) return;
    // Phantom answering a step of a Flash order on Solana
    // (lib/wallet/flash_solana.dart): the trade that's waiting takes it.
    if (PhantomRequests.handle(uri)) return;
    if (uri.host == 'openrouter') {
      // tryglyf.com/openrouter-callback handing back OpenRouter's code
      // (Profile › AI provider): the screen shows it being swapped for a key.
      _push('ai-provider', (_) => const AiProviderScreen(), replace: false);
      OpenRouterConnect.handleCallback(uri);
      return;
    }
    if (uri.host == 'phantom') {
      // Phantom's answer to Connect or to a payment: finished on its own
      // screen, which sends the signed payment on.
      _push('phantom', (_) => PayStatusScreen(reply: uri), link: link);
      return;
    }
    if (uri.host == 'open' && uri.queryParameters['path']?.startsWith('trade') == true) {
      // The keyboard read a trade and quoted it: the person's own wallet signs it.
      final q = Uri.parse(uri.queryParameters['path']!).queryParameters;
      _push('trade', (_) => TradeScreen(query: q), link: link);
      return;
    }
    if (uri.host == 'open' && uri.queryParameters['path'] == 'evm-wallet') {
      _push('evm-wallet', (_) => const EvmWalletScreen(), replace: false);
      return;
    }
    if (isPayLink(uri)) {
      // The keyboard's pay strip took the amount already: this is the flash
      // on the way into Phantom. Inside the tour it stays practice.
      final path = Uri.parse(uri.queryParameters['path']!);
      final q = path.queryParameters;
      final practice = DemoChat.onPracticePay;
      if (practice != null) {
        practice(q['to'], q['amount'] ?? q['usd']);
        return;
      }
      // With the wallet off, a pay link does nothing (2026-10-14).
      await WalletFlow.loadEnabled();
      if (!WalletFlow.enabled.value) return;
      _push('pay', (_) => PayLaunchScreen(query: q), link: link);
      return;
    }
    if (uri.host == 'open' && uri.queryParameters['path']?.startsWith('wallet') == true) {
      // The keyboard saw an address and an amount; the wallet takes it from
      // here, because signing belongs in Phantom, opened by the app.
      final path = Uri.parse(uri.queryParameters['path']!);
      final to = path.queryParameters['to'];
      await WalletFlow.loadEnabled();
      switch (walletLinkTarget(enabled: WalletFlow.enabled.value, to: to)) {
        case WalletLinkTarget.turnOn:
          // Buy or Sell with the wallet off: Profile › Wallet, whose switch
          // turns it on (Arpit, 15 Dec: "open ... on the wallet side").
          _push('wallet', (_) => const WalletScreen(), replace: false);
          return;
        case WalletLinkTarget.wallet:
          // The strip's Pay tool, with nobody to pay yet: the wallet itself.
          _push('wallet', (_) => const WalletScreen(), replace: false);
          return;
        case WalletLinkTarget.send:
          break;
      }
      if (to == null) return;
      // Inside the tour, Semi's payment is practised, never sent.
      final practice = DemoChat.onPracticePay;
      if (practice != null) {
        practice(to, path.queryParameters['amount']);
        return;
      }
      _push(
          'send',
          (_) => SendScreen(
                to: to,
                amount: path.queryParameters['amount'],
                token: path.queryParameters['token'],
              ),
          link: link);
      return;
    }
    if (uri.host == 'open' && uri.queryParameters['path']?.startsWith('buy') == true) {
      // A contract address or a ticker the keyboard saw: buy it here.
      final path = Uri.parse(uri.queryParameters['path']!);
      _push('buy', (_) => BuyScreen(query: path.queryParameters['mint'] ?? path.queryParameters['symbol']),
          link: link);
      return;
    }
    if (uri.host == 'open') {
      // The keyboard's "Open in Glyf app" footers and its Connect button
      // name the screen they came from; each lands on its counterpart here.
      switch (uri.queryParameters['path'] ?? '') {
        case 'build': // "Build your own" from the keyboard's My glyfs list.
          AppShell.requestedTab.value = 1;
          return;
        case 'keys':
          AppShell.requestedTab.value = 0;
          return;
        case 'vault':
          _push('vault', (_) => const VaultScreen(), replace: false);
          return;
        case 'connectors':
        case 'connected':
          _push('connected', (_) => const ConnectedToolsScreen(), replace: false);
          return;
        case 'settings':
          _push('settings', (_) => const KeyboardScreen(), replace: false);
          return;
      }
    }
    if (isPaywallLink(uri)) {
      // glyf://open?path=paywall: a locked tool in the keyboard, or a 402
      // plan_required from the server (2026-12-13: everything but typing,
      // the Calculator and the Vault is Plus or Max). One sheet however
      // often it's sent.
      final context = navigatorKey.currentState?.overlay?.context;
      if (context != null) showPaywallOnce(context, reason: 'keyboard');
      return;
    }
    if (uri.host == 'demo') {
      // glyf://demo?chat=investor opens that chat of the tour.
      final chat = uri.queryParameters['chat'];
      _openDemo(at: chat == null ? 0 : tourScenarios.indexWhere((s) => s.id == chat));
      return;
    }
    if (uri.host == 'connected') {
      // OAuth consent round-trip landed (§6.11).
      final ok = uri.queryParameters['ok'] == 'true';
      Telemetry.log('connector_connected', {
        'provider': uri.queryParameters['provider'] ?? '?',
        'ok': ok,
      });
      final messenger = navigatorKey.currentContext == null
          ? null
          : ScaffoldMessenger.maybeOf(navigatorKey.currentContext!);
      messenger?.showSnackBar(SnackBar(
          content: Text(ok
              ? 'Google connected'
              : 'Google connection didn’t finish')));
    }
  }

  /// Opens a deep link's screen. Every link used to push one more, so taps
  /// from the keyboard stacked copies: the same screen already on top stays
  /// (same link, or [replace] off) or is swapped for the new link's.
  void _push(String name, WidgetBuilder builder,
      {String? link, bool replace = true, bool fullscreenDialog = false}) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    Route<dynamic>? top;
    // Pops nothing: the first route asked is the top one.
    nav.popUntil((r) {
      top = r;
      return true;
    });
    final route = MaterialPageRoute<void>(
      builder: builder,
      fullscreenDialog: fullscreenDialog,
      settings: RouteSettings(name: name, arguments: link),
    );
    if (top?.settings.name != name) {
      nav.push(route);
    } else if (replace && top?.settings.arguments != link) {
      nav.pushReplacement(route);
    }
  }

  /// glyf://demo — replay the guided tour any time, from Settings or a link.
  void _openDemo({int at = 0}) => _push(
      'demo', (c) => DemoChat(startAt: at < 0 ? 0 : at, onDone: () => Navigator.of(c).pop()),
      replace: false, fullscreenDialog: true);

  Future<void> _checkPendingDictation() async {
    final id = await GlyfBridge.dictationPendingIntent();
    if (id != null) _openDictation(id);
  }

  bool _sheetOpen = false;

  Future<void> _openDictation(String intentId) async {
    final nav = navigatorKey.currentState;
    if (nav == null || _sheetOpen) return;
    _sheetOpen = true;
    try {
      await RecordingSheet.open(nav, intentId);
    } finally {
      _sheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Glyf',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: Glass.theme(),
      builder: (context, child) => Stack(children: [
        if (child != null) Positioned.fill(child: child),
        if (_launching)
          Positioned.fill(
            child: LaunchOverlay(
              ready: _ready,
              handToOrb: !_onboarded,
              onDone: () => setState(() => _launching = false),
            ),
          ),
      ]),
      home: !_ready
          ? const Scaffold(backgroundColor: Glass.bg)
          : _onboarded
              ? AppShell(onRerunOnboarding: () => setState(() => _onboarded = false))
              : OnboardingFlow(resume: _resume, onDone: () => setState(() => _onboarded = true)),
    );
  }
}
