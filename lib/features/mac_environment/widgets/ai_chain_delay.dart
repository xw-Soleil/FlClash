import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

typedef AiChainDelayTest = Future<List<int>> Function(AiChain chain);

/// Results belong to a pair of subscription references, never a node name.
class AiChainDelays extends ChangeNotifier {
  final _values = <(AiChainRef, AiChainRef), int>{};
  AiChain? _pending;

  bool get busy => _pending != null;

  Future<void> run(AiChain chain, AiChainDelayTest test) async {
    if (busy || !chain.isValid) return;
    _pending = chain;
    notifyListeners();
    List<int>? values;
    try {
      values = await test(chain);
    } on Object {
      // Keep configuration, transport and credential errors out of the UI.
    }
    if (!identical(_pending, chain)) return;
    _pending = null;
    for (final (index, front) in chain.fronts.indexed) {
      final delay = values != null && values.length == chain.fronts.length
          ? values[index]
          : -2;
      _values[(front, chain.exit)] = delay;
    }
    notifyListeners();
  }

  void clear() {
    _pending = null;
    _values.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _pending = null;
    super.dispose();
  }
}

class AiChainDelayButton extends StatefulWidget {
  const AiChainDelayButton({
    super.key,
    required this.front,
    required this.exit,
    required this.test,
    this.delays,
  });

  final AiChainRef front;
  final AiChainRef exit;
  final AiChainDelayTest test;
  final AiChainDelays? delays;

  @override
  State<AiChainDelayButton> createState() => _AiChainDelayButtonState();
}

class _AiChainDelayButtonState extends State<AiChainDelayButton> {
  AiChainDelays? _local;

  @override
  void dispose() {
    _local?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final delays = widget.delays ?? (_local ??= AiChainDelays());
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final front = widget.front;
    final exit = widget.exit;
    return ListenableBuilder(
      listenable: delays,
      builder: (context, _) {
        final pending = delays._pending;
        final testing =
            pending != null &&
            pending.exit == exit &&
            pending.fronts.contains(front);
        final delay = testing ? null : delays._values[(front, exit)];
        final label = switch (delay) {
          null => widget.delays == null ? strings.aiChainTestAction : null,
          > 0 => '$delay ms',
          _ => delayFailureText(delay, strings),
        };
        return Tooltip(
          message:
              '${strings.aiChainTestAction} · ${front.name} → ${exit.name}',
          child: PressSurface(
            shape: AppShape.full,
            fill: context.raisedSurfaceLevel.colorOf(colors),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            minimum: const BoxConstraints(minWidth: 32, minHeight: 32),
            onPressed: () =>
                delays.run(AiChain(fronts: [front], exit: exit), widget.test),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                if (testing)
                  ActivityIndicator(size: 14, semanticLabel: strings.loading)
                else
                  GlyphIcon(
                    AppGlyphs.bolt,
                    size: 14,
                    color: delays.busy
                        ? colors.onSurfaceVariant
                        : colors.primary,
                  ),
                if (label != null)
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .toTabular
                          .copyWith(color: colors.delayColor(delay)),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
