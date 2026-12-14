import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_chain_delay.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

class AiChainSummary extends StatelessWidget {
  const AiChainSummary({
    super.key,
    required this.chain,
    required this.labels,
    required this.running,
    required this.guarded,
    required this.pending,
    required this.unavailable,
    this.tunMissing = false,
    required this.activeIndex,
    required this.onEdit,
    this.testDelay,
  });

  final AiChain chain;
  final Map<int, String> labels;
  final bool running;
  final bool guarded;
  final bool pending;
  final bool unavailable;
  final bool tunMissing;
  final int? activeIndex;
  final VoidCallback? onEdit;
  final AiChainDelayTest? testDelay;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final index = activeIndex;
    final test = testDelay;
    final current =
        !tunMissing &&
            !unavailable &&
            index != null &&
            index >= 0 &&
            index < chain.fronts.length
        ? chain.fronts[index]
        : null;
    final (message, color) = !guarded
        ? (strings.aiChainOff, colors.onSurfaceVariant)
        : !running
        ? (strings.macEnvProxyInactive, colors.onSurfaceVariant)
        : pending
        ? (strings.macEnvExitPending, colors.warning)
        : tunMissing
        ? (strings.aiChainTunMissing, colors.error)
        : current == null
        ? (strings.aiChainBlocked, colors.error)
        : (strings.aiChainActive, colors.success);
    String source(AiChainRef node) {
      final label = labels[node.profileId];
      final display = label != null && !label.contains('://')
          ? label
          : '#${node.profileId}';
      return '${node.name} · $display';
    }

    final front = current == null
        ? chain.fronts.map(source).join(' / ')
        : source(current);
    return PressSurface(
      onPressed: onEdit,
      shape: AppShape.all(AppCorner.md),
      fill: SurfaceLevel.block.colorOf(colors),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Row(
              spacing: 8,
              children: [
                GlyphIcon(AppGlyphs.link, size: 18, color: colors.primary),
                Expanded(
                  child: Text(
                    strings.aiChainTitle,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
                if (onEdit != null)
                  Tooltip(
                    message: strings.edit,
                    child: GlyphIcon(
                      AppGlyphs.edit,
                      size: 16,
                      color: colors.primary,
                    ),
                  ),
              ],
            ),
            if (chain.isValid) ...[
              TooltipLabel(
                '${strings.aiChainFront} · $front',
                style: AppTextStyle.footnote.of(context),
              ),
              TooltipLabel(
                '${strings.aiChainExit} · ${source(chain.exit)}',
                style: AppTextStyle.footnote.of(context),
              ),
            ],
            if (!chain.isValid || unavailable)
              Text(
                strings.aiChainUnavailable,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: colors.error),
              ),
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  message,
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: color),
                ),
                if (test != null &&
                    running &&
                    guarded &&
                    !pending &&
                    current != null &&
                    chain.isValid)
                  AiChainDelayButton(
                    key: ValueKey((chain, current)),
                    front: current,
                    exit: chain.exit,
                    test: test,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
