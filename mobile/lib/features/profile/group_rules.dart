import 'package:flutter/material.dart';
import 'package:tdlib_ex/td_api.dart' as td;

import '../../core/tdlib/td_client.dart';
import '../../l10n/strings.dart';
import '../../state/actions.dart';
import '../../state/telegram.dart';
import '../../widgets/common.dart';

/// Group rules live at the end of the group description, so every Telegram app shows them:
///
///     <description>
///
///     📋 Rules
///     1. Be kind to everyone
///     2. No ads
///
/// A word joiner after the header asks newcomers to accept the rules before joining (UZARO only).
const _header = '📋';
const _askMarker = '⁠';
const maxGroupRules = 10;
// Telegram's limit for supergroup descriptions.
const maxDescriptionLength = 255;

@immutable
class GroupRules {
  const GroupRules({required this.intro, required this.rules, required this.askToAccept});

  /// The description above the rules block.
  final String intro;
  final List<String> rules;
  final bool askToAccept;

  bool get isEmpty => rules.isEmpty;
}

GroupRules parseGroupRules(String description) {
  final lines = description.split('\n');
  final start = lines.lastIndexWhere((line) => line.trimLeft().startsWith(_header));
  if (start < 0) return GroupRules(intro: description.trim(), rules: const [], askToAccept: false);
  final rules = <String>[];
  for (final line in lines.skip(start + 1)) {
    final match = RegExp(r'^\s*\d+[.)]\s*(.+)$').firstMatch(line);
    if (match == null) break;
    rules.add(match.group(1)!.trim());
  }
  if (rules.isEmpty) return GroupRules(intro: description.trim(), rules: const [], askToAccept: false);
  return GroupRules(
    intro: lines.take(start).join('\n').trim(),
    rules: List.unmodifiable(rules),
    askToAccept: lines[start].trimRight().endsWith(_askMarker),
  );
}

String composeGroupDescription(GroupRules rules, String title) {
  final kept = rules.rules.map((r) => r.replaceAll('\n', ' ').trim()).where((r) => r.isNotEmpty).toList();
  if (kept.isEmpty) return rules.intro.trim();
  final block = [
    '$_header $title${rules.askToAccept ? _askMarker : ''}',
    for (final (i, rule) in kept.indexed) '${i + 1}. $rule',
  ].join('\n');
  return rules.intro.trim().isEmpty ? block : '${rules.intro.trim()}\n\n$block';
}

/// Rules of a supergroup, or null when it has none or they cannot be read.
Future<GroupRules?> loadGroupRules(TelegramAccount account, td.Chat chat) async {
  final group = account.supergroupOf(chat);
  if (group == null || group.isChannel) return null;
  try {
    final rules = parseGroupRules((await account.supergroupInfo(group.id)).description);
    return rules.isEmpty ? null : rules;
  } on TdException {
    return null;
  }
}

/// Telegram-style sheet: the rules with "Accept and Join". True when accepted.
Future<bool> confirmGroupRules(BuildContext context, String chatTitle, GroupRules rules) async {
  final s = context.s;
  final accepted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const _RulesBadge(),
          const SizedBox(height: 12),
          Text(s.t('group_rules'), style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(s.t('group_rules_ask_hint', {'title': chatTitle}), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
          const SizedBox(height: 16),
          for (final (i, rule) in rules.rules.indexed) _RuleRow(index: i, text: rule),
          const SizedBox(height: 12),
          Text(s.t('group_rules_accept_note'), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(s.t('group_rules_accept_join'))),
          ),
        ]),
      ),
    ),
  );
  return accepted ?? false;
}

class _RulesBadge extends StatelessWidget {
  const _RulesBadge();

  @override
  Widget build(BuildContext context) => Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(color: Colors.orange, borderRadius: BorderRadius.circular(18)),
        child: const Icon(Icons.rule_rounded, color: Colors.white, size: 36),
      );
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.index, required this.text});

  final int index;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 11, backgroundColor: Colors.orange, child: Text('${index + 1}', style: const TextStyle(color: Colors.white, fontSize: 12))),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
        ]),
      );
}

/// Admins write up to [maxGroupRules] rules and choose whether newcomers must accept them.
class GroupRulesScreen extends StatefulWidget {
  const GroupRulesScreen({super.key, required this.account, required this.chat, required this.description});

  final TelegramAccount account;
  final td.Chat chat;
  final String description;

  @override
  State<GroupRulesScreen> createState() => _GroupRulesScreenState();
}

class _GroupRulesScreenState extends State<GroupRulesScreen> {
  late final GroupRules _initial = parseGroupRules(widget.description);
  late final List<TextEditingController> _rules = [for (final r in _initial.rules) TextEditingController(text: r)];
  late bool _ask = _initial.askToAccept;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (_rules.isEmpty) _rules.add(TextEditingController());
  }

  @override
  void dispose() {
    for (final c in _rules) {
      c.dispose();
    }
    super.dispose();
  }

  String _compose() => composeGroupDescription(
        GroupRules(intro: _initial.intro, rules: [for (final c in _rules) c.text], askToAccept: _ask),
        context.t('group_rules'),
      );

  Future<void> _save() async {
    final description = _compose();
    if (description.length > maxDescriptionLength) {
      showToast(context, context.t('group_rules_too_long', {'n': '${description.length - maxDescriptionLength}'}));
      return;
    }
    setState(() => _saving = true);
    final ok = await guard(context, () async {
      await widget.account.send<td.Ok>(td.SetChatDescription(chatId: widget.chat.id, description: description));
      return true;
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok == true) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final hint = Theme.of(context).hintColor;
    final left = maxDescriptionLength - _compose().length;
    return Scaffold(
      appBar: AppBar(title: Text(s.t('group_rules'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Center(child: _RulesBadge()),
        const SizedBox(height: 12),
        Text(s.t('group_rules_hint', {'title': widget.chat.title}), textAlign: TextAlign.center, style: TextStyle(color: hint)),
        const SizedBox(height: 16),
        for (final (i, controller) in _rules.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              CircleAvatar(radius: 12, backgroundColor: Colors.orange, child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontSize: 12))),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: controller,
                  maxLength: 80,
                  decoration: InputDecoration(isDense: true, counterText: '', hintText: s.t('group_rule_hint')),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              IconButton(
                tooltip: s.t('delete'),
                icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.redAccent),
                onPressed: () => setState(() => _rules.removeAt(i).dispose()),
              ),
            ]),
          ),
        if (_rules.length < maxGroupRules)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.add_circle_rounded),
            title: Text(s.t('group_rule_add')),
            onTap: () => setState(() => _rules.add(TextEditingController())),
          ),
        Text(s.t('group_rules_storage_hint', {'n': '$maxGroupRules'}), style: TextStyle(color: hint, fontSize: 12)),
        Text(s.t('group_rules_left', {'n': '$left'}), style: TextStyle(color: left < 0 ? Colors.redAccent : hint, fontSize: 12)),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _ask,
          title: Text(s.t('group_rules_ask')),
          subtitle: Text(s.t('group_rules_ask_sub')),
          onChanged: (v) => setState(() => _ask = v),
        ),
        const SizedBox(height: 16),
        FilledButton(onPressed: _saving ? null : _save, child: Text(s.t('group_rules_save'))),
      ]),
    );
  }
}
