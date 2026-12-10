import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum GuardRestoreCause { manual, guardOff, proxyStopped, leftover }

typedef GuardChange = ({
  String? fromTimezone,
  String? toTimezone,
  String? fromLanguage,
  String? toLanguage,
});

GuardChange guardChangeTo(EnvironmentSnapshot? now, EnvironmentProfile exit) =>
    (
      fromTimezone: now?.currentTimezone,
      toTimezone: exit.timezone,
      fromLanguage: now?.currentLanguage,
      toLanguage: exit.language,
    );

GuardChange guardChangeBetween(
  EnvironmentSnapshot? before,
  EnvironmentSnapshot? after,
) => (
  fromTimezone: before?.currentTimezone,
  toTimezone: after?.currentTimezone,
  fromLanguage: before?.currentLanguage,
  toLanguage: after?.currentLanguage,
);

extension GuardChangeMoves on GuardChange {
  bool get movesNothing =>
      fromTimezone == toTimezone && fromLanguage == toLanguage;
}

String guardExitLabel(AppLocalizations strings, EnvironmentProfile exit) =>
    exit.fromAiTrace
    ? strings.macEnvExitOfAi(exit.source!)
    : strings.macEnvExitGeneral;

typedef _Row = (String label, String? from, String to);

List<_Row> _moves(AppLocalizations strings, GuardChange change) => [
  if (change.toTimezone case final to?)
    (strings.macEnvTimezone, change.fromTimezone, to),
  if (change.toLanguage case final to?)
    (strings.language, change.fromLanguage, to),
];

/// Each setting on a line of its own, so a zone name is never broken at its
/// slash the way running text breaks it.
class _GuardDialogBody extends StatelessWidget {
  const _GuardDialogBody({
    this.lead,
    this.caution,
    required this.rows,
    this.foot,
  });

  final String? lead;
  final String? caution;
  final List<_Row> rows;
  final String? foot;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final muted = AppTextStyle.footnote
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    final value = AppTextStyle.subheadline.of(context).toTabular;
    final faded = value.copyWith(color: colors.onSurfaceVariant);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (lead case final text?) Text(text, style: muted),
        if (caution case final text?)
          Text(text, style: muted.copyWith(color: colors.warning)),
        DecoratedBox(
          decoration: ShapeDecoration(
            color: SurfaceLevel.block.colorOf(colors),
            shape: AppShape.all(AppCorner.md),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                for (final (label, from, to) in rows)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Text(
                        label,
                        style: AppTextStyle.caption1
                            .of(context)
                            .copyWith(color: colors.onSurfaceVariant),
                      ),
                      if (from == null || from == to)
                        Text(to, style: value)
                      else
                        Wrap(
                          spacing: 6,
                          children: [
                            Text(from, style: faded),
                            Text('→', style: faded),
                            Text(
                              to,
                              style: AppTextStyle.subheadline
                                  .of(context, emphasized: true)
                                  .toTabular,
                            ),
                          ],
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        if (foot case final text?) Text(text, style: muted),
      ],
    );
  }
}

/// Names the exit the change follows, so a time zone is never set from an
/// address the user cannot see.
Future<bool> showGuardChangeDialog({
  BuildContext? context,
  required EnvironmentProfile exit,
  required GuardChange change,
  (String, String)? detail,
}) async {
  final confirmed = await dialogs.showCommonDialog<bool>(
    context: context,
    child: Builder(
      builder: (context) {
        final strings = context.appLocalizations;
        return AlertDialog(
          title: strings.macEnvChangeTitle,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(strings.macEnvChangeLater),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(strings.macEnvChangeNow),
            ),
          ],
          child: _GuardDialogBody(
            lead: strings.macEnvBasis(
              [
                guardExitLabel(strings, exit),
                ?exit.exitIp,
                formatProfileLocation(exit),
              ].join(' · '),
            ),
            caution: exit.fromAiTrace ? null : strings.macEnvExitGeneralHint,
            rows: [
              ..._moves(strings, change),
              if (detail case (final label, final value)) (label, null, value),
            ],
            foot: strings.macEnvChangeHint,
          ),
        );
      },
    ),
  );
  return confirmed == true;
}

Future<void> showGuardRestoredDialog({
  BuildContext? context,
  required GuardRestoreCause cause,
  required GuardChange change,
  List<String> apps = const [],
}) => dialogs.showCommonDialog<void>(
  context: context,
  child: Builder(
    builder: (context) {
      final strings = context.appLocalizations;
      return AlertDialog(
        title: strings.macEnvRestoredTitle,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.confirm),
          ),
        ],
        child: _GuardDialogBody(
          lead: switch (cause) {
            GuardRestoreCause.proxyStopped => strings.macEnvRestoredStopped,
            GuardRestoreCause.guardOff => strings.macEnvRestoredOff,
            GuardRestoreCause.leftover => strings.macEnvRestoredLeftover,
            GuardRestoreCause.manual => null,
          },
          rows: _moves(strings, change),
          foot: apps.isEmpty ? null : strings.macEnvReopenApps(apps.join(', ')),
        ),
      );
    },
  ),
);

/// What the guard shows when it acts without the user asking on its page.
/// The window comes forward first: the proxy may have been started or
/// stopped from the menu bar.
class GuardPrompts {
  const GuardPrompts();

  Future<bool> confirmChange(
    EnvironmentProfile exit,
    GuardChange change,
  ) async {
    unawaited(windowPort?.show());
    return showGuardChangeDialog(exit: exit, change: change);
  }

  Future<void> restored(
    GuardRestoreCause cause,
    GuardChange change,
    List<String> apps,
  ) async {
    unawaited(windowPort?.show());
    await showGuardRestoredDialog(cause: cause, change: change, apps: apps);
  }
}

final guardPromptsProvider = Provider((_) => const GuardPrompts());
