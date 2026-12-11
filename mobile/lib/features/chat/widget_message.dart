import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tdlib_ex/td_api.dart' as td;
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/tdlib/td_client.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import '../webapp/web_app_screen.dart' show hasWebView, miniAppThemeJson, themeParametersOf;
import 'link_router.dart';

// Limits from Telegram's widget profile 1 (core.telegram.org/bots/widgets).
const _minHeight = 50.0;
const _maxHeight = 600.0;
const _maxRequestBytes = 64;
const _maxCopyLength = 256;
const _backgroundRequestGap = Duration(seconds: 5);
const _tapWindow = Duration(seconds: 1);

/// No network, no external resources: the page sees only its own inline HTML, CSS, scripts and data: images.
const _csp = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:; "
    "connect-src 'none'; media-src 'none'; frame-src 'none'; form-action 'none'; base-uri 'none'";

/// A bot's HTML widget in a message bubble (messageWidget), run in a locked-down web view.
///
/// Official apps run widgets in a QuickJS sandbox; here a web view with a strict CSP, blocked navigation and
/// no network stands in for it, and `window.TelegramWidget` is provided over a JavaScript channel.
class BotWidgetView extends ConsumerStatefulWidget {
  const BotWidgetView({super.key, required this.message, required this.widget, required this.maxWidth});

  final td.Message message;
  final td.MessageWidget widget;
  final double maxWidth;

  @override
  ConsumerState<BotWidgetView> createState() => _BotWidgetViewState();
}

class _BotWidgetViewState extends ConsumerState<BotWidgetView> {
  late final TelegramAccount _account = ref.read(accountProvider);
  WebViewController? _controller;
  late double _height = widget.widget.height > 0 ? widget.widget.height.toDouble().clamp(_minHeight, _maxHeight) : 120;
  bool _requestRunning = false;
  DateTime _lastBackgroundRequest = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastTap = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _publicPoll;

  td.Message get _message => widget.message;
  td.MessageWidget get _content => widget.widget;

  @override
  void initState() {
    super.initState();
    if (hasWebView) _controller = _createController();
  }

  @override
  void didUpdateWidget(BotWidgetView old) {
    super.didUpdateWidget(old);
    // The bot edits chat data with editMessageWidgetData; TDLib delivers it as a new message content.
    if (old.widget.chatData != _content.chatData) _set('chatData', _content.chatData, 'chatDataChanged');
    if (old.widget.publicData != _content.publicData) _set('publicData', _content.publicData, 'publicDataChanged');
  }

  @override
  void dispose() {
    _publicPoll?.cancel();
    super.dispose();
  }

  WebViewController _createController() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..addJavaScriptChannel('UzaroWidgetBridge', onMessageReceived: (m) => unawaited(_onBridge(m.message)))
      // The page never navigates: links go through TelegramWidget.openLink and the user's confirmation.
      ..setNavigationDelegate(NavigationDelegate(onNavigationRequest: (r) => r.url.startsWith(_baseUrl) ? NavigationDecision.navigate : NavigationDecision.prevent));
    return controller;
  }

  // A distinct origin per message keeps localStorage per message, as the widget profile requires.
  String get _baseUrl => 'https://m${_message.chatId.abs()}-${_message.id}.widget.invalid/';

  String _document(BuildContext context) {
    final theme = themeParametersOf(context);
    final colors = miniAppThemeJson(theme);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final cssVars = [
      for (final e in colors.entries) '--tg-theme-${e.key.replaceAll('_', '-')}:${e.value}!important;',
      '--tg-color-scheme:${dark ? 'dark' : 'light'}!important;',
    ].join();
    final init = jsonEncode({
      'colorScheme': dark ? 'dark' : 'light',
      'themeParams': colors,
      'isForward': _message.forwardInfo != null,
      'chatType': _message.forwardInfo != null ? null : _chatType(),
      'viewer': _content.canSendQueries ? _viewer() : null,
      'publicData': _content.publicData.isEmpty ? null : _content.publicData,
      'chatData': _message.forwardInfo != null || _content.chatData.isEmpty ? null : _content.chatData,
    });
    return '<!doctype html><html><head><meta charset="utf-8">'
        '<meta http-equiv="Content-Security-Policy" content="$_csp">'
        '<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">'
        '<style>:root{$cssVars color-scheme:${dark ? 'dark' : 'light'}}html,body{margin:0;padding:0;overflow:hidden;background:transparent}</style>'
        '<script>var __uzaroInit=$init;$_shim</script></head><body>${_content.html}</body></html>';
  }

  String? _chatType() => switch (_account.chats[_message.chatId]?.type) {
        td.ChatTypePrivate() || td.ChatTypeSecret() => 'private',
        td.ChatTypeBasicGroup() => 'group',
        td.ChatTypeSupergroup(:final isChannel) => isChannel ? 'channel' : 'supergroup',
        _ => null,
      };

  Map<String, Object?> _viewer() {
    final me = _account.users[_account.myId];
    return {
      'id': _account.myId,
      if (me != null && me.firstName.isNotEmpty) 'first_name': me.firstName,
      if (me != null && me.lastName.isNotEmpty) 'last_name': me.lastName,
      'username': ?me?.usernames?.activeUsernames.firstOrNull,
      if (me != null && me.isPremium) 'is_premium': true,
    };
  }

  Future<void> _onBridge(String raw) async {
    final Map<String, dynamic> call;
    try {
      call = jsonDecode(raw) as Map<String, dynamic>;
    } on FormatException {
      return;
    }
    final args = (call['args'] as List?) ?? const [];
    final id = call['id'] as int?;
    switch (call['method']) {
      case 'tap':
        _lastTap = DateTime.now();
      case 'size':
        final h = (args.firstOrNull as num?)?.toDouble();
        if (h != null && _content.height == 0 && mounted) setState(() => _height = h.clamp(_minHeight, _maxHeight));
      case 'request':
        if (id != null) await _request(id, args.firstOrNull);
      case 'copyText':
        final text = '${args.firstOrNull ?? ''}';
        if (_tapped() && text.isNotEmpty && text.length <= _maxCopyLength) {
          await Clipboard.setData(ClipboardData(text: text));
          if (mounted) showToast(context, context.t('copied'));
        }
      case 'openLink':
        final url = Uri.tryParse('${args.firstOrNull ?? ''}');
        // https only, and Telegram links must use openTelegramLink.
        if (url == null || url.scheme != 'https' || url.toString().length > 256 || _isTelegramHost(url.host) || !mounted) return;
        await openLink(context, url.toString());
      case 'openTelegramLink':
        final url = Uri.tryParse('${args.firstOrNull ?? ''}');
        if (url == null || url.scheme != 'https' || url.host != 't.me' || !mounted) return;
        await openLink(context, url.toString());
      case 'watch':
        _watchPublicData(args.firstOrNull == true);
      case 'haptic':
        unawaited(HapticFeedback.selectionClick());
    }
  }

  bool _tapped() => DateTime.now().difference(_lastTap) < _tapWindow;

  static bool _isTelegramHost(String host) => const {'t.me', 'telegram.me', 'telegram.dog'}.contains(host.toLowerCase());

  Future<void> _request(int id, Object? data) async {
    if (data is! String || data.isEmpty || utf8.encode(data).length > _maxRequestBytes) return _reply(id, false, 'BAD_REQUEST');
    if (_requestRunning) return _reply(id, false, 'BUSY');
    final background = !_tapped();
    if (background) {
      // Without a tap a widget may ask only in the private chat with the bot, at most every 5 seconds.
      final privateChat = _account.chats[_message.chatId]?.type is td.ChatTypePrivate;
      if (!_content.canSendBackgroundQueries || !privateChat) return _reply(id, false, 'NOT_ALLOWED');
      if (DateTime.now().difference(_lastBackgroundRequest) < _backgroundRequestGap) return _reply(id, false, 'RATE_LIMITED');
      _lastBackgroundRequest = DateTime.now();
    } else if (!_content.canSendQueries) {
      return _reply(id, false, 'NOT_ALLOWED');
    }
    _requestRunning = true;
    try {
      final answer = await _account.send<td.WidgetQueryAnswer>(td.GetWidgetQueryAnswer(
        chatId: _message.chatId,
        messageId: _message.id,
        queryType: const td.WidgetQueryTypeData(withWallet: false),
        data: base64Encode(utf8.encode(data)),
      ));
      await _reply(id, true, answer.data.isEmpty ? null : answer.data);
    } on TdException catch (error) {
      await _reply(id, false, error.code == 502 ? 'TIMEOUT' : (error.code == 429 ? 'RATE_LIMITED' : 'FAILED'));
    } finally {
      _requestRunning = false;
    }
  }

  Future<void> _reply(int id, bool ok, Object? value) async {
    await _controller?.runJavaScript('__uzaro.resolve($id,$ok,${jsonEncode(value)})').catchError((Object _) {});
  }

  void _set(String field, String value, String event) {
    unawaited(_controller?.runJavaScript("__uzaro.set('$field',${jsonEncode(value.isEmpty ? null : value)},'$event')").catchError((Object _) {}));
  }

  void _watchPublicData(bool on) {
    _publicPoll?.cancel();
    _publicPoll = null;
    if (on) unawaited(_pollPublicData());
  }

  Future<void> _pollPublicData() async {
    try {
      final data = await _account.send<td.WidgetPublicData>(td.GetWidgetPublicData(chatId: _message.chatId, messageId: _message.id));
      if (!mounted) return;
      _set('publicData', data.data, 'publicDataChanged');
      _publicPoll = Timer(Duration(seconds: data.pollPeriod.clamp(5, 3600)), () => unawaited(_pollPublicData()));
    } on TdException catch (error) {
      debugPrint('widget public data: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final width = _content.width > 0 ? _content.width.toDouble().clamp(200.0, widget.maxWidth) : widget.maxWidth;
    if (controller == null) {
      return SizedBox(
        width: width,
        child: ListTile(leading: const Icon(Icons.widgets_outlined), title: Text(context.t('widget_unsupported'))),
      );
    }
    return _Loaded(
      controller: controller,
      document: _document(context),
      baseUrl: _baseUrl,
      child: SizedBox(width: width, height: _height, child: WebViewWidget(controller: controller)),
    );
  }
}

/// Loads the widget page once, after the first frame (theme colors come from the build context).
class _Loaded extends StatefulWidget {
  const _Loaded({required this.controller, required this.document, required this.baseUrl, required this.child});

  final WebViewController controller;
  final String document;
  final String baseUrl;
  final Widget child;

  @override
  State<_Loaded> createState() => _LoadedState();
}

class _LoadedState extends State<_Loaded> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.loadHtmlString(widget.document, baseUrl: widget.baseUrl));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// `window.TelegramWidget` (profile 1) over the UzaroWidgetBridge channel.
const _shim = r'''
(function(){
var I=__uzaroInit,pending={},seq=0,handlers={};
function post(m,a,id){UzaroWidgetBridge.postMessage(JSON.stringify({method:m,args:a||[],id:id}));}
function fire(t){(handlers[t]||[]).slice().forEach(function(f){try{f.call(W);}catch(e){}});}
['pointerdown','click'].forEach(function(t){document.addEventListener(t,function(){post('tap');},true);});
var W={profile:1,isProfileAtLeast:function(n){return n<=1;},colorScheme:I.colorScheme,themeParams:Object.freeze(I.themeParams),
isActive:true,isPreview:false,isForward:I.isForward,chatType:I.chatType,viewer:I.viewer,publicData:I.publicData,chatData:I.chatData,
wallet:null,contentSafeAreaInset:Object.freeze({top:0,bottom:0,left:0,right:0}),
HapticFeedback:{impactOccurred:function(){post('haptic');},notificationOccurred:function(){post('haptic');},selectionChanged:function(){post('haptic');}},
request:function(data){if(typeof data!=='string'||!data.length||new TextEncoder().encode(data).length>64)throw new TypeError('data must be a 1-64 byte string');
var id=++seq;return new Promise(function(res,rej){pending[id]={res:function(r){res({result:r});},rej:function(c){var e=new Error(c);e.name='WidgetRequestError';e.code=c;rej(e);}};post('request',[data],id);});},
copyText:function(t){post('copyText',[String(t)]);},openLink:function(u){post('openLink',[String(u)]);},openTelegramLink:function(u){post('openTelegramLink',[String(u)]);},
watchPublicData:function(){post('watch',[true]);},unwatchPublicData:function(){post('watch',[false]);},
setResizeAnchor:function(e){if(e!=='top'&&e!=='bottom')throw new TypeError('edge');},ready:function(){},
onEvent:function(t,f){var h=handlers[t]=handlers[t]||[];if(typeof f==='function'&&h.length<16)h.push(f);},
offEvent:function(t,f){var h=handlers[t];if(h){var i=h.indexOf(f);if(i>=0)h.splice(i,1);}}};
W.theme=W.colorScheme;W.onTheme=function(f){W.onEvent('themeChanged',f);};
window.TelegramWidget=W;
window.__uzaro={resolve:function(id,ok,v){var p=pending[id];if(!p)return;delete pending[id];ok?p.res(v):p.rej(v);},set:function(k,v,ev){W[k]=v;fire(ev);}};
window.alert=function(){};window.confirm=function(){return false;};window.prompt=function(){return null;};
window.open=function(u){W.openLink(u);return null;};
new ResizeObserver(function(){post('size',[document.documentElement.scrollHeight]);}).observe(document.documentElement);
})();
''';
