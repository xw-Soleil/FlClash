import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_chain_delay.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

Future<void> showAiChainEditor(
  BuildContext context, {
  required AiChain? initial,
  required bool running,
  required bool guarded,
  required Future<List<AiChainNode>> Function() load,
  required Future<void> Function(AiChain?) save,
  AiChainDelayTest? testDelay,
}) => showFormSheet<void>(
  context: context,
  props: nestedPagedSheetProps,
  builder: (_) => NestedPagedSheet(
    builder: (_) => _ChainEditor(
      initial: initial,
      running: running,
      guarded: guarded,
      load: load,
      save: save,
      testDelay: testDelay,
    ),
  ),
);

class _ChainEditor extends StatefulWidget {
  const _ChainEditor({
    required this.initial,
    required this.running,
    required this.guarded,
    required this.load,
    required this.save,
    required this.testDelay,
  });
  final AiChain? initial;
  final bool running;
  final bool guarded;
  final Future<List<AiChainNode>> Function() load;
  final Future<void> Function(AiChain?) save;
  final AiChainDelayTest? testDelay;

  @override
  State<_ChainEditor> createState() => _ChainEditorState();
}

class _ChainEditorState extends State<_ChainEditor> {
  final _delays = AiChainDelays();
  late final _fronts = <AiChainRef>[...?widget.initial?.fronts];
  late AiChainRef? _exit = widget.initial?.isValid == true
      ? widget.initial!.exit
      : null;
  var _enabled = true;
  var _saving = false;
  var _attempted = false;
  var _failed = false;
  Map<AiChainRef, AiChainNode>? _nodes;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    if (widget.running) _load();
  }

  @override
  void dispose() {
    _delays.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final nodes = await widget.load();
      if (mounted) {
        setState(() => _nodes = {for (final node in nodes) node.ref: node});
      }
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _pick({required bool exit, int? index}) async {
    final nodes = _nodes;
    if (nodes == null || _saving) return;
    final strings = context.appLocalizations;
    final current = exit
        ? _exit
        : index == null
        ? null
        : _fronts[index];
    final taken = {..._fronts, ?_exit}..remove(current);
    final groups = <int, List<AiChainRef>>{};
    for (final ref in nodes.keys) {
      if (!taken.contains(ref)) {
        (groups[ref.profileId] ??= []).add(ref);
      }
    }
    final test = widget.testDelay;
    final other = exit ? _fronts.singleOrNull : _exit;
    final picked = await showNestedSheet<AiChainRef>(
      context,
      builder: (context) => SelectionSheet<AiChainRef>(
        title: exit ? strings.aiChainPickExit : strings.aiChainFront,
        sections: [
          for (final items in groups.values)
            SelectionSection(
              label: nodes[items.first]!.profileLabel,
              items: items,
              subtitleBuilder: (_, ref) =>
                  '${nodes[ref]!.profileLabel} · ${nodes[ref]!.type}',
            ),
        ],
        selectedOf: (_) => current,
        labelBuilder: (ref) => ref.name,
        titleBuilder: test == null || other == null || !nodes.containsKey(other)
            ? null
            : (ref, title) => Row(
                spacing: 8,
                children: [
                  Expanded(child: title),
                  AiChainDelayButton(
                    delays: _delays,
                    front: exit ? other : ref,
                    exit: exit ? ref : other,
                    test: test,
                  ),
                ],
              ),
        emptyLabel: strings.aiChainEmpty,
        onSelected: (ref) => Navigator.of(context).pop(ref),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _saveError = null;
      if (exit) {
        _exit = picked;
      } else if (index == null) {
        _fronts.add(picked);
      } else {
        _fronts[index] = picked;
      }
    });
  }

  String? _error() {
    final strings = context.appLocalizations;
    if (_saveError != null) return _saveError;
    if (!_enabled) return null;
    if (!widget.running) return strings.macEnvExitStopped;
    if (_failed) return strings.aiChainLoadFailed;
    final nodes = _nodes;
    if (nodes == null) return null;
    if (nodes.isEmpty) return strings.aiChainEmpty;
    if ([..._fronts, ?_exit].any((ref) => !nodes.containsKey(ref))) {
      return strings.aiChainUnavailable;
    }
    if (_attempted && (_fronts.isEmpty || _exit == null)) {
      return strings.aiChainRequired;
    }
    return null;
  }

  void _setEnabled(bool value) {
    if (!value) _delays.clear();
    setState(() {
      _enabled = value;
      _saveError = null;
    });
  }

  Future<void> _save() async {
    if (_saving || (_enabled && _nodes == null)) return;
    final strings = context.appLocalizations;
    setState(() {
      _attempted = true;
      _saveError = null;
    });
    if (_error() != null) return;
    if (!_enabled || widget.initial == null) {
      final confirmed = await dialogs.showMessage(
        title: _enabled ? strings.aiChainEnable : strings.aiChainDisable,
        message: TextSpan(
          text: _enabled
              ? [strings.aiChainReconnect, strings.aiChainProbe].join('\n\n')
              : strings.aiChainDisableHint,
        ),
        destructive: !_enabled,
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() => _saving = true);
    try {
      await widget.save(
        _enabled ? AiChain(fronts: _fronts, exit: _exit!) : null,
      );
      if (mounted) Navigator.of(context).pop();
    } on MessageException catch (error) {
      if (mounted) setState(() => _saveError = error.message);
    } on Object {
      if (mounted) setState(() => _saveError = strings.aiChainSaveFailed);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final nodes = _nodes;
    final loading = widget.running && nodes == null && !_failed;
    final ready = nodes != null && nodes.isNotEmpty;
    final exit = _exit;
    final test = widget.testDelay;
    final canTest = nodes != null && exit != null && nodes.containsKey(exit);
    return IgnorePointer(
      ignoring: _saving,
      child: FormPage(
        title: strings.aiChainTitle,
        onSave: _save,
        saving: _saving || (_enabled && loading),
        actions: [
          if (widget.running && !loading)
            IconButtonData(
              glyph: AppGlyphs.refresh,
              tooltip: strings.retry,
              onPressed: _saving
                  ? null
                  : () {
                      _delays.clear();
                      setState(() {
                        _nodes = null;
                        _failed = false;
                        _saveError = null;
                      });
                      _load();
                    },
            ),
        ],
        error: _error(),
        children: [
          if (widget.initial != null)
            generateSection(
              items: [
                FormRow(
                  title: strings.proxyChains,
                  leading: const GlyphIcon(AppGlyphs.link),
                  onPressed: () => _setEnabled(!_enabled),
                  trailing: Switch(value: _enabled, onChanged: _setEnabled),
                ),
              ],
            ),
          if (_enabled) ...[
            generateSection(
              title: strings.aiChainFront,
              footer: [
                strings.aiChainFrontHint,
                if (test != null) strings.aiChainTestHint,
              ].join('\n'),
              items: [
                for (final (index, front) in _fronts.indexed)
                  DecorationListItem(
                    title: TooltipLabel('${index + 1} · ${front.name}'),
                    subtitle: TooltipLabel(nodes?[front]?.profileLabel ?? '—'),
                    invalid: nodes != null && !nodes.containsKey(front),
                    leading: EntryButton.remove(
                      onPressed: () => setState(() {
                        _fronts.removeAt(index);
                        _saveError = null;
                      }),
                    ),
                    trailing:
                        test != null && canTest && nodes.containsKey(front)
                        ? AiChainDelayButton(
                            delays: _delays,
                            front: front,
                            exit: exit,
                            test: test,
                          )
                        : null,
                    onPressed: ready
                        ? () => _pick(exit: false, index: index)
                        : null,
                  ),
                if (_fronts.length < aiChainMaxFronts)
                  FormRow(
                    title: strings.aiChainAddFront,
                    titleStyle: AppTextStyle.body
                        .of(context)
                        .copyWith(
                          color: ready
                              ? context.colorScheme.primary
                              : context.colorScheme.onSurfaceVariant,
                        ),
                    leading: const GlyphIcon(AppGlyphs.addCircle),
                    onPressed: ready ? () => _pick(exit: false) : null,
                    invalid: _attempted && _fronts.isEmpty,
                    trailing: loading
                        ? ActivityIndicator(
                            size: 18,
                            semanticLabel: strings.loading,
                          )
                        : null,
                  ),
                if (test != null &&
                    canTest &&
                    _fronts.isNotEmpty &&
                    _fronts.every(nodes.containsKey))
                  ListenableBuilder(
                    listenable: _delays,
                    builder: (context, _) => FormRow(
                      title: strings.aiTestAll,
                      leading: const GlyphIcon(AppGlyphs.bolt),
                      onPressed: _delays.busy
                          ? null
                          : () => _delays.run(
                              AiChain(fronts: _fronts, exit: exit),
                              test,
                            ),
                    ),
                  ),
              ],
            ),
            generateSection(
              title: strings.aiChainExit,
              items: [
                FormRow(
                  leading: const GlyphIcon(AppGlyphs.lock),
                  title: exit?.name ?? strings.aiChainPickExit,
                  onPressed: ready ? () => _pick(exit: true) : null,
                  invalid: exit == null
                      ? _attempted
                      : nodes != null && !nodes.containsKey(exit),
                  trailing: exit == null
                      ? const GlyphIcon(AppGlyphs.chevronForward)
                      : TooltipLabel(nodes?[exit]?.profileLabel ?? '—'),
                ),
              ],
              last: true,
              footer: [
                if (!widget.guarded) strings.aiChainOff,
                strings.aiChainScope,
                strings.aiChainProbe,
              ].join('\n'),
            ),
          ],
        ],
      ),
    );
  }
}
