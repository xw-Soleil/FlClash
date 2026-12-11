import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_widgets.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  var _advanced = false;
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

  Future<void> _syncToExit(
    EnvironmentProfile profile,
    ChromeLanguageMode mode,
    String? chromeProfile,
  ) async {
    final strings = context.appLocalizations;
    final state = ref.read(macEnvironmentProvider);
    final confirmed = await showGuardChangeDialog(
      context: context,
      exit: profile,
      change: guardChangeTo(state.snapshot, profile),
      home: state.prefs.homeTimezone,
      detail: mode == ChromeLanguageMode.policy
          ? (strings.macEnvChromeMode, strings.macEnvChromePolicy)
          : chromeProfile == null
          ? null
          : (strings.macEnvProfile, chromeProfile),
    );
    if (confirmed && mounted) {
      await actions.syncToExitIp();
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
      await actions.applyRegion(region);
    }
  }

  Future<void> _editHome(String? zone) async {
    final strings = context.appLocalizations;
    final raw = await dialogs.showCommonDialog<String>(
      context: context,
      child: InputDialog(
        title: strings.macEnvHomeZone,
        value: zone ?? '',
        hintText: strings.macEnvHomeZoneHint,
        validator: (value) {
          final text = value?.trim() ?? '';
          return text.contains('/') && validTimezone(text)
              ? null
              : strings.macEnvInvalid(text);
        },
      ),
    );
    final picked = raw?.trim();
    if (picked != null && picked != zone && mounted) {
      await actions.setHomeTimezone(picked);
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
    final running = ref.watch(runTimeProvider.select((time) => time != null));
    final writable = !ref.watch(safeModeProvider);
    final status = resolveAiGuardStatus(
      state: state,
      network: ref.watch(guardNetworkChecksProvider),
      running: running,
    );
    ref.listen(macEnvironmentProvider.select((s) => s.notice), (_, notice) {
      if (notice != null) dialogs.showBanner(notice);
    });
    if (state.snapshot == null && state.busy) {
      return Center(
        child: ActivityIndicator.page(semanticLabel: strings.loading),
      );
    }

    void syncToExit(EnvironmentProfile profile) => unawaited(
      _syncToExit(profile, state.prefs.chromeLanguageMode, state.profile),
    );
    final exits = AiExitsCard(
      state: state,
      verification: verification,
      onRefresh: () {
        verification.refresh();
        unawaited(actions.refreshObservation());
      },
    );
    final traffic = AiTrafficCard(observation: state.observation);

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
          constraints: const BoxConstraints(maxWidth: 960),
          child: ExcludeFocus(
            excluding: state.busy,
            child: IgnorePointer(
              ignoring: state.busy,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  if (state.cutOff case final killed?)
                    GuardCutOffCard(
                      killed: killed,
                      writable: writable,
                      onRestart: actions.restartProxy,
                    ),
                  GuardStatusCard(
                    state: state,
                    status: status,
                    writable: writable,
                    onToggleEnabled: (value) =>
                        unawaited(actions.setEnabled(value)),
                    onEditHome: (zone) => unawaited(_editHome(zone)),
                    onSyncToExit: syncToExit,
                    onRestoreAll: () => unawaited(actions.restore()),
                    onOpenBrowser: () => unawaited(actions.openBrowser()),
                    onOpenCleanIp: () => unawaited(actions.openCleanIpCheck()),
                  ),
                  GuardChecklistCard(
                    state: state,
                    status: status,
                    running: running,
                    writable: writable,
                    onEnableTun: actions.enableTun,
                    onDisableIpv6: actions.disableIpv6,
                    onPickAiExit: actions.openAiExitGroup,
                  ),
                  LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth >= 820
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
                  GuardAdvancedHeader(
                    expanded: _advanced,
                    onToggle: () => setState(() => _advanced = !_advanced),
                  ),
                  AnimatedSize(
                    duration: commonDuration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: !_advanced
                        ? const SizedBox(width: double.infinity)
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 16,
                            children: [
                              RegionPresetsCard(
                                state: state,
                                writable: writable,
                                onApplyRegion: (region) => unawaited(
                                  _apply(
                                    region,
                                    state.prefs.chromeLanguageMode,
                                    state.profile,
                                  ),
                                ),
                                onChangeChromeMode: (mode) => unawaited(
                                  actions.setChromeLanguageMode(mode),
                                ),
                                onSelectProfile: (profile) =>
                                    unawaited(actions.selectProfile(profile)),
                              ),
                              SystemDnsCard(
                                state: state,
                                writable: writable,
                                onSelectService: (service) =>
                                    unawaited(actions.selectService(service)),
                                onConfigureDns: (service, dns) =>
                                    unawaited(_configureDns(service, dns)),
                                onTestDns: () => unawaited(actions.testDns()),
                                onRestoreService: (service) => unawaited(
                                  actions.restore(exactKey: 'dns:$service'),
                                ),
                              ),
                              DiagnosticsCenterCard(
                                state: state,
                                onRunDiagnostics: () =>
                                    unawaited(actions.runDiagnostics()),
                                onCopyReport: (text) =>
                                    unawaited(_copyReport(text)),
                              ),
                              RunningAiGuardCard(
                                state: state,
                                onScanNow: () =>
                                    unawaited(actions.scanProcesses()),
                              ),
                              EmergencyRecoveryCard(
                                state: state,
                                writable: writable,
                                terminateAiApps: _terminateAiApps,
                                onToggleTerminateAiApps: (value) =>
                                    setState(() => _terminateAiApps = value),
                                onEmergencyDisconnect: () => unawaited(
                                  actions.forceRecoverAndDisconnect(
                                    _confirmRecovery,
                                  ),
                                ),
                              ),
                            ],
                          ),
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
