import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../l10n/strings.dart';
import '../../state/actions.dart';
import '../../state/providers.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';
import '../settings/language_screen.dart' show translationLanguages;
import '../settings/privacy_screen.dart' show promptText;

/// Telegram's AI writing styles ("tones"): the user's list, own styles to create/edit, and styles found by name.
class AiStylesScreen extends ConsumerWidget {
  const AiStylesScreen({super.key});

  Future<void> _create(BuildContext context, TelegramAccount account, {td.TextCompositionStyle? editing}) async {
    final s = context.s;
    final draft = await showDialog<(String, String)>(context: context, builder: (_) => _StyleDialog(initial: editing));
    if (draft == null || !context.mounted) return;
    final (title, prompt) = draft;
    final done = await guard(context, () async {
      if (editing == null) {
        await account.send<td.TextCompositionStyle>(td.CreateTextCompositionStyle(title: title, customEmojiId: 0, prompt: prompt, showCreator: true));
      } else {
        await account.send<td.Ok>(
          td.EditTextCompositionStyle(name: editing.name, title: title, customEmojiId: editing.customEmojiId, prompt: prompt, showCreator: true),
        );
      }
      return true;
    });
    if (done == true && context.mounted) showToast(context, s.t('done'));
  }

  Future<void> _findByName(BuildContext context, TelegramAccount account) async {
    final s = context.s;
    final name = await promptText(context, title: s.t('ai_style_find'), label: s.t('ai_style_name'));
    if (name == null || name.isEmpty || !context.mounted) return;
    final style = await guard(context, () => account.send<td.TextCompositionStyle>(td.SearchTextCompositionStyle(name: name)));
    if (style == null || !context.mounted) return;
    final add = await confirm(context, title: style.title, message: style.prompt.isEmpty ? null : style.prompt, confirmLabel: s.t('add'));
    if (add && context.mounted) await guard(context, () => account.send<td.Ok>(td.AddTextCompositionStyle(name: style.name)));
  }

  Future<void> _example(BuildContext context, TelegramAccount account, td.TextCompositionStyle style) async {
    final example = await guard(
      context,
      () => account.send<td.TextCompositionStyleExample>(td.GetTextCompositionStyleExample(name: style.name, exampleNumber: 0)),
    );
    if (example == null || !context.mounted) return;
    final s = context.s;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(style.title),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(s.t('ai_style_before'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5)),
            SelectableText(example.sourceText.text),
            const SizedBox(height: 12),
            Text(s.t('ai_style_after'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5)),
            SelectableText(example.resultText.text),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(s.t('ok')))],
      ),
    );
  }

  Future<void> _onMenu(BuildContext context, TelegramAccount account, td.TextCompositionStyle style, String action) async {
    final s = context.s;
    switch (action) {
      case 'edit':
        await _create(context, account, editing: style);
      case 'remove':
        await guard(context, () => account.send<td.Ok>(td.RemoveTextCompositionStyle(name: style.name)));
      case 'delete':
        if (await confirm(context, title: s.t('delete'), message: style.title, destructive: true) && context.mounted) {
          await guard(context, () => account.send<td.Ok>(td.DeleteTextCompositionStyle(name: style.name)));
        }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider);
    final s = context.s;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.t('ai_styles')),
        actions: [IconButton(icon: const Icon(Icons.search_rounded), tooltip: s.t('ai_style_find'), onPressed: () => _findByName(context, account))],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, account),
        icon: const Icon(Icons.add_rounded),
        label: Text(s.t('ai_style_create')),
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: account.compositionStylesRevision,
        builder: (context, _, _) => ListView(
          padding: const EdgeInsets.only(bottom: 88),
          children: [
            for (final style in account.compositionStyles)
              ListTile(
                leading: const Icon(Icons.auto_awesome_rounded),
                title: Text(style.title),
                subtitle: style.isCustom && style.prompt.isNotEmpty
                    ? Text(style.prompt, maxLines: 2, overflow: TextOverflow.ellipsis)
                    : (style.installCount > 0 ? Text(s.count('ai_style_users', style.installCount)) : null),
                onTap: () => _example(context, account, style),
                trailing: style.isCustom
                    ? PopupMenuButton<String>(
                        onSelected: (action) => _onMenu(context, account, style, action),
                        itemBuilder: (context) => [
                          if (style.isCreator) PopupMenuItem(value: 'edit', child: Text(s.t('edit'))),
                          PopupMenuItem(value: 'remove', child: Text(s.t('ai_style_remove'))),
                          if (style.isCreator) PopupMenuItem(value: 'delete', child: Text(s.t('delete'))),
                        ],
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}

class _StyleDialog extends StatefulWidget {
  const _StyleDialog({this.initial});

  final td.TextCompositionStyle? initial;

  @override
  State<_StyleDialog> createState() => _StyleDialogState();
}

class _StyleDialogState extends State<_StyleDialog> {
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _prompt = TextEditingController(text: widget.initial?.prompt);

  @override
  void dispose() {
    _title.dispose();
    _prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return AlertDialog(
      title: Text(s.t(widget.initial == null ? 'ai_style_create' : 'edit')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: _title, autofocus: true, maxLength: 32, decoration: InputDecoration(labelText: s.t('ai_style_title'))),
        TextField(
          controller: _prompt,
          minLines: 3,
          maxLines: 6,
          maxLength: 1024,
          decoration: InputDecoration(labelText: s.t('ai_style_prompt'), hintText: s.t('ai_style_prompt_hint')),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.t('cancel'))),
        FilledButton(
          onPressed: () {
            final title = _title.text.trim();
            final prompt = _prompt.text.trim();
            if (title.isEmpty || prompt.isEmpty) return;
            Navigator.pop(context, (title, prompt));
          },
          child: Text(s.t('save')),
        ),
      ],
    );
  }
}

/// Telegram's live translation: AI settings applied to every message the user sends in one chat.
/// Returns after the user saves or turns them off; TDLib reports the change with updateChatTextCompositionParameters.
Future<void> editChatAiDefaults(BuildContext context, TelegramAccount account, int chatId) async {
  final current = account.chats[chatId]?.textCompositionParameters;
  final result = await showDialog<(td.TextCompositionParameters?,)>(
    context: context,
    builder: (_) => _ChatAiDialog(initial: current, styles: account.compositionStyles),
  );
  if (result == null || !context.mounted) return;
  await guard(context, () => account.setChatComposition(chatId, result.$1));
}

class _ChatAiDialog extends StatefulWidget {
  const _ChatAiDialog({required this.initial, required this.styles});

  final td.TextCompositionParameters? initial;
  final List<td.TextCompositionStyle> styles;

  @override
  State<_ChatAiDialog> createState() => _ChatAiDialogState();
}

class _ChatAiDialogState extends State<_ChatAiDialog> {
  late String _language = widget.initial?.translateToLanguageCode ?? '';
  late String _style = widget.initial?.styleName ?? '';
  late bool _fix = widget.initial?.fixText ?? false;
  late bool _emoji = widget.initial?.addEmojis ?? false;

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final styles = {for (final style in widget.styles) style.name: style.title};
    // A style removed from the user's list can still be the chat default; keep it selectable.
    if (_style.isNotEmpty) styles.putIfAbsent(_style, () => _style);
    final languages = {...translationLanguages};
    if (_language.isNotEmpty) languages.putIfAbsent(_language, () => _language);
    return AlertDialog(
      title: Text(s.t('ai_chat_defaults')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.t('ai_chat_defaults_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _language,
            decoration: InputDecoration(labelText: s.t('ai_translate_language')),
            items: [
              DropdownMenuItem(value: '', child: Text(s.t('none'))),
              for (final e in languages.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _language = v ?? ''),
          ),
          DropdownButtonFormField<String>(
            initialValue: _style,
            decoration: InputDecoration(labelText: s.t('ai_style')),
            items: [
              DropdownMenuItem(value: '', child: Text(s.t('none'))),
              for (final e in styles.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _style = v ?? ''),
          ),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(s.t('ai_fix')), value: _fix, onChanged: (v) => setState(() => _fix = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(s.t('ai_add_emoji')), value: _emoji, onChanged: (v) => setState(() => _emoji = v)),
        ]),
      ),
      actions: [
        if (compositionActive(widget.initial)) TextButton(onPressed: () => Navigator.pop(context, (null,)), child: Text(s.t('off'))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.t('cancel'))),
        FilledButton(
          onPressed: () {
            final p = td.TextCompositionParameters(translateToLanguageCode: _language, styleName: _style, addEmojis: _emoji, fixText: _fix);
            Navigator.pop(context, (compositionActive(p) ? p : null,));
          },
          child: Text(s.t('save')),
        ),
      ],
    );
  }
}
