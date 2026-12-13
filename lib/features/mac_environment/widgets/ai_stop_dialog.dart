import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import '../ai_stop_guard.dart';

/// Dismissal at either prompt keeps the proxy running.
Future<AiStopDecision> showAiStopDialog(AiStopRisk risk) async {
  if (rootNavigatorKey.currentContext == null) return AiStopDecision.keep;
  return await dialogs.showCommonDialog<AiStopDecision>(
        child: _StopDialog(risk),
      ) ??
      AiStopDecision.keep;
}

class _StopDialog extends StatelessWidget {
  const _StopDialog(this.risk);

  final AiStopRisk risk;

  Future<void> _confirmStop(BuildContext context) async {
    final strings = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: strings.macEnvTitle,
      message: TextSpan(text: strings.macEnvStopRisk),
      cancelText: strings.macEnvStopKeep,
      confirmText: strings.macEnvStopConfirm,
      destructive: true,
    );
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    Navigator.of(
      context,
    ).pop(confirmed == true ? AiStopDecision.override : AiStopDecision.keep);
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final title = risk.apps.isEmpty
        ? strings.macEnvTitle
        : strings.macEnvStopTitle;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16) + MediaQuery.viewInsetsOf(context),
        child: SizedBox(
          width: 540,
          child: Surface(
            color: context.surfaceLevel.colorOf(colors),
            shape: AppShape.all(AppCorner.alert),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  Row(
                    spacing: 10,
                    children: [
                      GlyphIcon(AppGlyphs.warning, color: colors.warning),
                      Expanded(
                        child: Semantics(
                          namesRoute: true,
                          header: true,
                          child: Text(
                            title,
                            style: AppTextStyle.title3.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Flexible(
                    child: SingleChildScrollView(child: _StopDetails(risk)),
                  ),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: 8,
                    overflowSpacing: 6,
                    children: [
                      TextButton(
                        onPressed: () => _confirmStop(context),
                        child: Text(
                          strings.macEnvStopOverride,
                          style: TextStyle(color: colors.destructive),
                        ),
                      ),
                      TonalButton(
                        label: strings.macEnvStopRetry,
                        onPressed: () =>
                            Navigator.of(context).pop(AiStopDecision.retry),
                      ),
                      FilledButton(
                        onPressed: () =>
                            Navigator.of(context).pop(AiStopDecision.keep),
                        child: Text(strings.macEnvStopKeep),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StopDetails extends StatelessWidget {
  const _StopDetails(this.risk);

  final AiStopRisk risk;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final detail = AppTextStyle.footnote
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (risk.unknown) Text(strings.macEnvStopUnknown),
          if (risk.apps.isNotEmpty) ...[
            Text(strings.macEnvStopHint),
            Surface(
              shape: AppShape.all(AppCorner.md),
              color: context.raisedSurfaceLevel.colorOf(colors),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    for (final (index, app) in risk.apps.indexed) ...[
                      if (index > 0) const Divider(height: 1),
                      Wrap(
                        spacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            app.label,
                            style: AppTextStyle.subheadline.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                          if (app.pid > 0)
                            Text('PID ${app.pid}', style: detail.toTabular),
                        ],
                      ),
                      if (app.path.isNotEmpty) Text(app.path, style: detail),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (risk.hosts.isNotEmpty) ...[
            Text(strings.macEnvStopBrowser),
            Text(risk.hosts.join('  ·  '), style: detail),
          ],
        ],
      ),
    );
  }
}
