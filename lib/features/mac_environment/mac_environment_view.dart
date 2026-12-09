import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_widgets.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum _AiGuardTab { overview, diagnostics, guard }

class MacEnvironmentView extends ConsumerWidget {
  const MacEnvironmentView({super.key, this.isMacOSOverride});
  final bool? isMacOSOverride;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.appLocalizations;
    final supported = isMacOSOverride ?? system.isMacOS;
    final loading =
        supported &&
        ref.watch(
          macEnvironmentProvider.select(
            (s) => s.busy || s.observing || s.diagnosing,
          ),
        );
    return Scaffold(
      backgroundColor: SurfaceLevel.page.colorOf(context.colorScheme),
      title: strings.macEnvTitle,
      actions: [
        if (supported)
          AppBarActionButton(
            data: IconButtonData(
              glyph: AppGlyphs.refresh,
              tooltip: strings.macEnvRecheck,
              isLoading: loading,
              onPressed: () {
                ref.read(environmentVerificationProvider).refresh();
                unawaited(ref.read(macEnvironmentProvider.notifier).refresh());
              },
            ),
          ),
      ],
      body: supported
          ? const _EnvironmentBody()
          : Center(child: Text(strings.macEnvOnly)),
    );
  }
}

class _EnvironmentBody extends ConsumerStatefulWidget {
  const _EnvironmentBody();
  @override
  ConsumerState<_EnvironmentBody> createState() => _EnvironmentBodyState();
}

class _EnvironmentBodyState extends ConsumerState<_EnvironmentBody> {
  _AiGuardTab _tab = _AiGuardTab.overview;
  var _terminateAiApps = false;

  MacEnvironmentNotifier get actions =>
      ref.read(macEnvironmentProvider.notifier);

  @override
  void initState() {
    super.initState();
    scheduleMicrotask(() {
      if (mounted) unawaited(actions.refresh());
    });
  }

  Future<bool> _confirmStopGuard(List<String> apps) async {
    if (!mounted) return false;
    final strings = context.appLocalizations;
    return await dialogs.showMessage(
          context: context,
          title: strings.macEnvStopGuard,
          message: TextSpan(
            text: strings.macEnvStopGuardConfirm(apps.join(', ')),
          ),
        ) ??
        false;
  }

  Future<void> _syncToExit(
    EnvironmentProfile profile,
    ChromeLanguageMode mode,
    String? chromeProfile,
  ) async {
    final strings = context.appLocalizations;
    final location = profile.city != null && profile.city!.isNotEmpty
        ? '${profile.countryCode} (${profile.city})'
        : profile.countryCode;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: strings.macEnvExitMatchTitle,
      message: TextSpan(
        text: [
          strings.macEnvSyncToExitConfirm(
            profile.timezone,
            profile.language,
            location,
          ),
          if (mode == ChromeLanguageMode.policy)
            '${strings.macEnvChromeMode}: ${strings.macEnvChromePolicy}'
          else if (chromeProfile != null)
            '${strings.macEnvProfile}: $chromeProfile',
        ].join('\n'),
      ),
    );
    if (confirmed == true && mounted) {
      await actions.syncToExitIp(confirmStopGuard: _confirmStopGuard);
    }
  }

  Future<void> _apply(
    EnvironmentRegion region,
    ChromeLanguageMode mode,
    String? profile,
  ) async {
    final strings = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: strings.macEnvPreset,
      message: TextSpan(
        text: [
          strings.macEnvApply(region.label(strings)),
          if (mode == ChromeLanguageMode.policy)
            '${strings.macEnvChromeMode}: ${strings.macEnvChromePolicy}'
          else if (profile != null)
            '${strings.macEnvProfile}: $profile',
        ].join('\n'),
      ),
    );
    if (confirmed == true && mounted) {
      await actions.applyRegion(region, confirmStopGuard: _confirmStopGuard);
    }
  }

  Future<void> _configureDns(String service, List<String> dns) async {
    final strings = context.appLocalizations;
    final raw = await dialogs.showCommonDialog<String>(
      context: context,
      child: InputDialog(
        title: strings.macEnvConfigureDns,
        value: dns.join(', '),
        hintText: strings.macEnvDnsHint,
        validator: (value) {
          try {
            parseDnsIpList(value ?? '');
            return null;
          } on MessageException catch (error) {
            return error.message;
          }
        },
      ),
    );
    if (raw != null && mounted) await actions.configureDns(service, raw);
  }

  Future<RecoveryConfirmation> _confirmRecovery(List<String> apps) async {
    if (!mounted) return const RecoveryConfirmation(confirmed: false);
    final strings = context.appLocalizations;
    final confirmed =
        await dialogs.showMessage(
          context: context,
          destructive: true,
          title: strings.macEnvDisconnect,
          message: TextSpan(
            text: [
              strings.macEnvConfirmDisconnect,
              if (_terminateAiApps) strings.macEnvTerminateAiOption,
              if (apps.isNotEmpty) strings.macEnvRunningApps(apps.join(', ')),
            ].join('\n\n'),
          ),
        ) ??
        false;
    return RecoveryConfirmation(
      confirmed: confirmed,
      terminateAiApps: confirmed && _terminateAiApps,
    );
  }

  Future<void> _copyReport(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      dialogs.showBanner(context.appLocalizations.macEnvReportCopied);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final state = ref.watch(macEnvironmentProvider);
    final verification = ref.watch(environmentVerificationProvider);
    final writable = !ref.watch(safeModeProvider);
    ref.listen(macEnvironmentProvider.select((s) => s.notice), (_, notice) {
      if (notice != null) dialogs.showBanner(notice);
    });
    if (state.snapshot == null && state.busy) {
      return Center(
        child: ActivityIndicator.page(semanticLabel: strings.loading),
      );
    }

    final tabContent = switch (_tab) {
      _AiGuardTab.overview => _OverviewTab(
        state: state,
        verification: verification,
        writable: writable,
        onSyncToExit: (profile) => unawaited(
          _syncToExit(profile, state.prefs.chromeLanguageMode, state.profile),
        ),
        onApplyRegion: (region) => unawaited(
          _apply(region, state.prefs.chromeLanguageMode, state.profile),
        ),
        onRestoreAll: () =>
            unawaited(actions.restore(confirmStopGuard: _confirmStopGuard)),
        onToggleAutoMatch: (value) =>
            unawaited(actions.setAutoMatchExitIp(value)),
        onChangeChromeMode: (mode) =>
            unawaited(actions.setChromeLanguageMode(mode)),
        onSelectProfile: (profile) => unawaited(actions.selectProfile(profile)),
        onToggleAutoRestore: (value) =>
            unawaited(actions.setAutoRestoreOnStop(value)),
        onRefreshExits: () {
          verification.refresh();
          unawaited(actions.refreshObservation());
        },
      ),
      _AiGuardTab.diagnostics => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          DiagnosticsCenterCard(
            state: state,
            onRunDiagnostics: () => unawaited(actions.runDiagnostics()),
            onCopyReport: (text) => unawaited(_copyReport(text)),
          ),
          SystemDnsCard(
            state: state,
            writable: writable,
            onSelectService: (svc) => unawaited(actions.selectService(svc)),
            onConfigureDns: (svc, dns) => unawaited(_configureDns(svc, dns)),
            onTestDns: () => unawaited(actions.testDns()),
            onRestoreService: (svc) =>
                unawaited(actions.restore(exactKey: 'dns:$svc')),
          ),
        ],
      ),
      _AiGuardTab.guard => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          RunningAiGuardCard(
            state: state,
            onScanNow: () => unawaited(actions.scanProcesses()),
            onToggleStopGuard: (value) =>
                unawaited(actions.setStopGuardEnabled(value)),
          ),
          EmergencyRecoveryCard(
            state: state,
            writable: writable,
            terminateAiApps: _terminateAiApps,
            onToggleTerminateAiApps: (value) =>
                setState(() => _terminateAiApps = value),
            onEnableNetworkTime: () => unawaited(actions.enableNetworkTime()),
            onEmergencyDisconnect: () =>
                unawaited(actions.forceRecoverAndDisconnect(_confirmRecovery)),
          ),
        ],
      ),
    };

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        20,
        context.contentTopPadding,
        20,
        28 + context.bottomInset,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: ExcludeFocus(
            excluding: state.busy,
            child: IgnorePointer(
              ignoring: state.busy,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  AiGuardHeroCard(
                    state: state,
                    verification: verification,
                    writable: writable,
                    onSyncToExit: (profile) => unawaited(
                      _syncToExit(
                        profile,
                        state.prefs.chromeLanguageMode,
                        state.profile,
                      ),
                    ),
                    onRecheck: () {
                      verification.refresh();
                      unawaited(actions.refresh());
                    },
                    onOpenBrowser: () => unawaited(actions.openBrowser()),
                    onOpenCleanIp: () => unawaited(actions.openCleanIpCheck()),
                  ),
                  SegmentedControl<_AiGuardTab>(
                    size: TonalButtonSize.section,
                    stretches: true,
                    value: _tab,
                    onChanged: (next) => setState(() => _tab = next),
                    segments: [
                      (_AiGuardTab.overview, strings.macEnvTabOverview),
                      (_AiGuardTab.diagnostics, strings.macEnvTabDiagnostics),
                      (_AiGuardTab.guard, strings.macEnvTabGuard),
                    ],
                  ),
                  tabContent,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.state,
    required this.verification,
    required this.writable,
    required this.onSyncToExit,
    required this.onApplyRegion,
    required this.onRestoreAll,
    required this.onToggleAutoMatch,
    required this.onChangeChromeMode,
    required this.onSelectProfile,
    required this.onToggleAutoRestore,
    required this.onRefreshExits,
  });

  final MacEnvironmentState state;
  final EnvironmentVerification verification;
  final bool writable;
  final ValueChanged<EnvironmentProfile> onSyncToExit;
  final ValueChanged<EnvironmentRegion> onApplyRegion;
  final VoidCallback onRestoreAll;
  final ValueChanged<bool> onToggleAutoMatch;
  final ValueChanged<ChromeLanguageMode> onChangeChromeMode;
  final ValueChanged<String?> onSelectProfile;
  final ValueChanged<bool> onToggleAutoRestore;
  final VoidCallback onRefreshExits;

  @override
  Widget build(BuildContext context) {
    final exits = AiExitsCard(
      state: state,
      verification: verification,
      onRefresh: onRefreshExits,
    );
    final traffic = AiTrafficCard(observation: state.observation);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        ExitIpMatchCard(
          state: state,
          writable: writable,
          onSyncToExit: onSyncToExit,
          onRestoreAll: onRestoreAll,
          onToggleAutoMatch: onToggleAutoMatch,
          onToggleAutoRestore: onToggleAutoRestore,
          onChangeChromeMode: onChangeChromeMode,
          onSelectProfile: onSelectProfile,
        ),
        LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= 860
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 16,
                  children: [
                    Expanded(flex: 3, child: exits),
                    Expanded(flex: 2, child: traffic),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [exits, traffic],
                ),
        ),
        RegionPresetsCard(
          state: state,
          writable: writable,
          onApplyRegion: onApplyRegion,
        ),
      ],
    );
  }
}
