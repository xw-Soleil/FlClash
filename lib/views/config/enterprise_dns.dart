import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/enterprise_dns.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<Set<String>> _connectedInterfaces() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return {
    for (final network in interfaces)
      if (enterpriseInterface(network.name) &&
          network.addresses.isNotEmpty &&
          !network.addresses.any(
            (ip) =>
                ip.address.startsWith('198.18.') ||
                ip.address.startsWith('198.19.'),
          ))
        network.name,
  };
}

Future<void> showEnterpriseDnsForm(
  BuildContext context,
  WidgetRef ref, {
  Future<Set<String>> Function() interfaces = _connectedInterfaces,
}) async {
  final current = ref.read(patchClashConfigProvider).enterpriseDns;
  final selected = await showFormSheet<EnterpriseDns>(
    context: context,
    builder: (_) =>
        _EnterpriseDnsForm(initial: current, interfaces: interfaces),
  );
  if (selected == null || !context.mounted || selected == current) return;
  ref
      .read(patchClashConfigProvider.notifier)
      .update((config) => config.copyWith(enterpriseDns: selected));
}

class EnterpriseDnsItem extends ConsumerWidget {
  const EnterpriseDnsItem({super.key, this.interfaces = _connectedInterfaces});

  final Future<Set<String>> Function() interfaces;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.appLocalizations;
    final config = ref.watch(
      patchClashConfigProvider.select((config) => config.enterpriseDns),
    );
    return ListItem(
      leading: const GlyphIcon(AppGlyphs.wifi),
      title: Text(strings.enterpriseDns),
      subtitle: Text(config.enabled ? config.interfaceName : strings.disabled),
      onTap: () => showEnterpriseDnsForm(context, ref, interfaces: interfaces),
    );
  }
}

class _EnterpriseDnsForm extends ConsumerStatefulWidget {
  const _EnterpriseDnsForm({required this.initial, required this.interfaces});

  final EnterpriseDns initial;
  final Future<Set<String>> Function() interfaces;

  @override
  ConsumerState<_EnterpriseDnsForm> createState() => _EnterpriseDnsFormState();
}

class _EnterpriseDnsFormState extends ConsumerState<_EnterpriseDnsForm> {
  late var _enabled = widget.initial.enabled;
  late var _domains = widget.initial.domains.join(', ');
  late var _servers = widget.initial.servers.join(', ');
  late var _interface = widget.initial.interfaceName;
  Set<String>? _interfaces;
  var _attempted = false;

  @override
  void initState() {
    super.initState();
    _loadInterfaces();
  }

  Future<void> _loadInterfaces() async {
    try {
      final names = await widget.interfaces();
      if (mounted) setState(() => _interfaces = names);
    } on Exception {
      if (mounted) setState(() => _interfaces = {});
    }
  }

  List<String> _entries(String text) => text
      .split(RegExp(r'[\s,，]+'))
      .where((entry) => entry.isNotEmpty)
      .toSet()
      .toList();

  EnterpriseDns get _config => EnterpriseDns(
    enabled: _enabled,
    domains: _entries(_domains.toLowerCase()),
    servers: _entries(_servers),
    interfaceName: _interface,
  );

  EnterpriseDnsIssue? _issue() {
    if (!_enabled) return null;
    final issue = enterpriseDnsIssue(_config);
    if (issue != null) return issue;
    if (_interfaces?.contains(_interface) != true) {
      return EnterpriseDnsIssue.interface;
    }
    final clash = ref
        .read(groupsProvider)
        .any(
          (group) =>
              group.name == _interface ||
              group.all.any((proxy) => proxy.name == _interface),
        );
    return clash ? EnterpriseDnsIssue.conflict : null;
  }

  void _save() {
    if (_issue() != null) {
      setState(() => _attempted = true);
      return;
    }
    Navigator.of(context).pop(_config);
  }

  void _changed() {
    if (_attempted || widget.initial.enabled) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final issue = _attempted || (widget.initial.enabled && _interfaces != null)
        ? _issue()
        : null;
    return FormPage(
      title: strings.enterpriseDns,
      onSave: _save,
      error: switch (issue) {
        EnterpriseDnsIssue.domain => strings.enterpriseDnsDomainError,
        EnterpriseDnsIssue.protectedDomain => strings.enterpriseDnsAiError,
        EnterpriseDnsIssue.server => strings.enterpriseDnsServerError,
        EnterpriseDnsIssue.interface => strings.enterpriseDnsInterfaceError,
        EnterpriseDnsIssue.conflict => strings.enterpriseDnsConflict,
        null => null,
      },
      children: [
        generateSection(
          footer: strings.enterpriseDnsScope,
          items: [
            FormRow(
              title: strings.status,
              onPressed: () => setState(() => _enabled = !_enabled),
              trailing: Switch(
                value: _enabled,
                onChanged: (value) => setState(() => _enabled = value),
              ),
            ),
            ListItem<String>.options(
              title: Text(strings.interfaceName),
              value: _interface,
              options: {'', ...?_interfaces}.toList(),
              textBuilder: (value) => value.isNotEmpty
                  ? value
                  : _interfaces == null
                  ? strings.loading
                  : strings.select,
              onChanged: (value) => setState(() => _interface = value),
            ),
          ],
        ),
        generateSection(
          last: true,
          footer: strings.enterpriseDnsHint,
          items: [
            FormRow(
              title: strings.enterpriseDnsDomains,
              invalid:
                  issue == EnterpriseDnsIssue.domain ||
                  issue == EnterpriseDnsIssue.protectedDomain,
              trailing: FormRowTextField(
                initialValue: _domains,
                hintText: 'corp.example',
                autocorrect: false,
                textInputAction: TextInputAction.next,
                inputFormatters: TextInputLimits.limit(
                  TextInputLimits.dnsServer,
                ),
                onChanged: (value) {
                  _domains = value;
                  _changed();
                },
              ),
            ),
            FormRow(
              title: strings.enterpriseDnsServers,
              invalid: issue == EnterpriseDnsIssue.server,
              trailing: FormRowTextField(
                initialValue: _servers,
                hintText: '10.0.0.53',
                autocorrect: false,
                inputFormatters: TextInputLimits.limit(
                  TextInputLimits.dnsServer,
                ),
                onChanged: (value) {
                  _servers = value;
                  _changed();
                },
                onFieldSubmitted: (_) => _save(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
