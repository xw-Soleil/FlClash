import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/ai_chain_controller.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_picker.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_widgets.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_chain_editor.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_chain_summary.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/config/enterprise_dns.dart';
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
                unawaited(
                  ref
                      .read(macEnvironmentProvider.notifier)
                      .recheckAiExit(reload: true),
                );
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

enum _Section { overview, activity, region, dns, diagnostics, recovery }

class _EnvironmentBody extends ConsumerStatefulWidget {
  const _EnvironmentBody();
  @override
  ConsumerState<_EnvironmentBody> createState() => _EnvironmentBodyState();
}

class _EnvironmentBodyState extends ConsumerState<_EnvironmentBody>
    with WidgetsBindingObserver, ActivePollingMixin<_EnvironmentBody> {
  var _section = _Section.overview;
  var _terminateAiApps = false;
  @override
  Duration get pollInterval => const Duration(seconds: 4);

  @override
  bool get pollOnStart => false;

  @override
  Future<void> poll(PollGuard isCurrent) async {
    if (_section == _Section.activity || _section == _Section.overview) {
      await actions.refreshTraffic(scanApps: _section == _Section.activity);
    }
  }

  void _choose(_Section section) {
    setState(() {
      _section = section;
      if (section != _Section.recovery) _terminateAiApps = false;
    });
    if (section == _Section.activity) {
      restartPolling();
      unawaited(actions.refreshTraffic(scanApps: true));
    }
  }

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
      detail: state.snapshot?.chromeManaged == true
          ? (strings.macEnvChromeLanguage, strings.macEnvChromeManaged)
          : mode == ChromeLanguageMode.policy
          ? (strings.macEnvChromeMode, strings.macEnvChromePolicy)
          : chromeProfile == null
          ? null
          : (strings.macEnvProfile, chromeProfile),
    );
    if (confirmed && mounted) {
      final latest = ref.read(macEnvironmentProvider);
      if (latest.detectedExitProfile != profile ||
          latest.profile != chromeProfile ||
          latest.prefs.chromeLanguageMode != mode) {
        dialogs.showBanner(strings.macEnvRecheck);
        return;
      }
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
          '${strings.macEnvTimezone} · ${region.timezone}',
          '${strings.language} · ${region.language}',
          '${strings.macEnvRegionFormat} · ${region.locale}',
          if (ref.read(macEnvironmentProvider).snapshot?.chromeManaged == true)
            strings.macEnvChromeManaged
          else if (mode == ChromeLanguageMode.policy)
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
    ref.listen(macEnvironmentProvider.select((s) => s.error), (_, error) {
      if (error != null && _section == _Section.activity) {
        dialogs.showBanner(error);
      }
    });
    if (state.snapshot == null && state.busy) {
      return Center(
        child: ActivityIndicator.page(semanticLabel: strings.loading),
      );
    }

    void syncToExit(EnvironmentProfile profile) => unawaited(
      _syncToExit(profile, state.prefs.chromeLanguageMode, state.profile),
    );
    void openCleanIp() => unawaited(actions.openCleanIpCheck());
    final chain = ref.watch(aiChainProvider);
    final active = running && state.cutOff == null;
    final index =
        chain != null &&
            active &&
            status.network.guarded &&
            !status.network.aiChainUnavailable &&
            !status.network.aiExitPending
        ? ref.watch(aiChainActiveIndexProvider)
        : null;
    void editChain() {
      final controller = ref.read(aiChainProvider.notifier);
      unawaited(
        showAiChainEditor(
          context,
          initial: chain,
          running: active,
          guarded: status.network.guarded,
          load: () async => (await controller.loadCatalog()).nodes,
          save: controller.save,
          testDelay: controller.testDelay,
        ),
      );
    }

    final exits = AiExitsCard(
      state: state,
      verification: verification,
      network: status.network,
      running: running,
      writable: writable,
      onPick: () => unawaited(showAiExitPicker(context)),
      onOpenCleanIp: openCleanIp,
      onRefresh: () => unawaited(actions.recheckAiExit()),
      onChain: writable && active ? editChain : null,
      chainReady: index != null,
      chainSummary: chain == null
          ? null
          : AiChainSummary(
              chain: chain,
              labels: {
                for (final profile in ref.watch(profilesProvider))
                  profile.id: profile.realLabel,
              },
              running: active,
              guarded: status.network.guarded,
              pending: status.network.aiExitPending,
              unavailable: status.network.aiChainUnavailable,
              tunMissing: status.network.aiChainTunMissing,
              activeIndex: index,
              onEdit: writable && !state.busy ? editChain : null,
              testDelay: writable && !state.busy
                  ? ref.read(aiChainProvider.notifier).testDelay
                  : null,
            ),
    );
    final sample = active ? state.routeSample : null;
    final chainWaiting =
        chain != null && status.network.guarded && index == null;
    final routeStatus = status[GuardCheckId.routes].status;
    final traffic = AiTrafficCard(
      onOpen: () => _choose(_Section.activity),
      sample: sample ?? const AiRouteSample(),
      compact: !exits.showsProbes,
      status:
          sample == null || (chainWaiting && routeStatus == GuardCheckStatus.ok)
          ? GuardCheckStatus.unknown
          : routeStatus,
    );
    final checklist = GuardChecklistCard(
      state: state,
      status: status,
      running: running,
      writable: writable,
      onEnableTun: actions.enableTun,
      onDisableIpv6: actions.disableIpv6,
    );
    final summary = GuardStatusCard(
      state: state,
      status: status,
      writable: writable,
      onToggleEnabled: (value) => unawaited(actions.setEnabled(value)),
      onSyncToExit: syncToExit,
      onRestoreAll: () => unawaited(actions.restore()),
      onOpenBrowser: () => unawaited(actions.openBrowser()),
      onBackgroundAlerts: _section == _Section.overview
          ? (value) => unawaited(actions.setBackgroundAlerts(value))
          : null,
      onAutoVerify: _section == _Section.region
          ? (value) => unawaited(actions.setAutoVerifyBrowser(value))
          : null,
      onOpenCleanIp: _section == _Section.overview ? null : openCleanIp,
    );
    final home = state.prefs.homeTimezone ?? state.snapshot?.currentTimezone;
    final sections = [
      (_Section.overview, strings.overview),
      (_Section.activity, strings.macEnvAppRoutes),
      (_Section.region, strings.macEnvRegionTab),
      (_Section.dns, 'DNS'),
      (_Section.diagnostics, strings.macEnvTabDiagnostics),
      (_Section.recovery, strings.restore),
    ];
    return SingleChildScrollView(
      key: ValueKey(_section),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        20,
        context.contentTopPadding,
        20,
        20 + context.bottomInset,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1160),
          child: ExcludeFocus(
            excluding: state.busy,
            child: IgnorePointer(
              ignoring: state.busy,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  if (state.cutOff case final killed?)
                    GuardCutOffCard(
                      killed: killed,
                      writable: writable,
                      onRestart: actions.restartProxy,
                    ),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final measure = MeasureScope.of(context);
                      final style = AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      );
                      final width = sections.fold<double>(
                        4,
                        (sum, section) =>
                            sum +
                            28 +
                            measure
                                .computeTextSize(Text(section.$2, style: style))
                                .width
                                .ceil(),
                      );
                      if (constraints.maxWidth < width) {
                        return Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final (key, label) in sections)
                              Chip(
                                label: label,
                                selected: _section == key,
                                onPressed: () => _choose(key),
                              ),
                          ],
                        );
                      }
                      return Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SegmentedControl<_Section>(
                          size: TonalButtonSize.section,
                          segments: sections,
                          value: _section,
                          onChanged: _choose,
                        ),
                      );
                    },
                  ),
                  if (_section == _Section.overview)
                    _GuardOverview(
                      status: summary,
                      checklist: checklist,
                      exits: exits,
                      traffic: traffic,
                      alert: sample != null && sample.hasDirectLeak
                          ? AiDirectAlert(sample: sample)
                          : null,
                    )
                  else if (_section == _Section.activity)
                    AiAppRoutesCard(
                      state: state,
                      sample: sample,
                      running: running,
                      onRefresh: () =>
                          unawaited(actions.refreshTraffic(scanApps: true)),
                    )
                  else
                    summary,
                  if (_section == _Section.region) ...[
                    GuardHomeZoneCard(
                      zone: home,
                      onEdit: writable
                          ? () => unawaited(_editHome(home))
                          : null,
                    ),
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
                      onChangeChromeMode: (mode) =>
                          unawaited(actions.setChromeLanguageMode(mode)),
                      onSelectProfile: (profile) =>
                          unawaited(actions.selectProfile(profile)),
                    ),
                    GuardServiceCard(writable: writable),
                  ],
                  if (_section == _Section.dns) ...[
                    SystemDnsCard(
                      state: state,
                      writable: writable,
                      onSelectService: (service) =>
                          unawaited(actions.selectService(service)),
                      onConfigureDns: (service, dns) =>
                          unawaited(_configureDns(service, dns)),
                      onTestDns: () => unawaited(actions.testDns()),
                      onRestoreService: (service) =>
                          unawaited(actions.restore(exactKey: 'dns:$service')),
                    ),
                    generateGroup(const [EnterpriseDnsItem()]),
                  ],
                  if (_section == _Section.diagnostics)
                    DiagnosticsCenterCard(
                      state: state,
                      onRunDiagnostics: () =>
                          unawaited(actions.runDiagnostics()),
                      onCopyReport: (text) => unawaited(_copyReport(text)),
                    ),
                  if (_section == _Section.recovery) ...[
                    RunningAiGuardCard(
                      state: state,
                      onScanNow: () => unawaited(actions.scanProcesses()),
                    ),
                    EmergencyRecoveryCard(
                      state: state,
                      writable: writable,
                      terminateAiApps: _terminateAiApps,
                      onToggleTerminateAiApps: (value) =>
                          setState(() => _terminateAiApps = value),
                      onEmergencyDisconnect: () => unawaited(
                        actions.forceRecoverAndDisconnect(_confirmRecovery),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GuardOverview extends StatelessWidget {
  const _GuardOverview({
    required this.status,
    required this.checklist,
    required this.exits,
    required this.traffic,
    required this.alert,
  });

  final Widget status;
  final Widget checklist;
  final Widget exits;
  final Widget traffic;
  final Widget? alert;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        status,
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(1);
            if (constraints.maxWidth < 830 * scale) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [exits, traffic],
              );
            }
            return Table(
              columnWidths: const {1: FixedColumnWidth(12)},
              defaultVerticalAlignment:
                  TableCellVerticalAlignment.intrinsicHeight,
              children: [
                TableRow(children: [exits, const SizedBox.shrink(), traffic]),
              ],
            );
          },
        ),
        ?alert,
        checklist,
      ],
    );
  }
}
