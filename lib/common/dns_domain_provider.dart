String addDnsDomainProvider(
  Map<String, dynamic> providers,
  String base,
  List<String> payload,
) {
  var name = base;
  for (var suffix = 2; providers.containsKey(name); suffix++) {
    name = '$base-$suffix';
  }
  providers[name] = {
    'type': 'inline',
    'behavior': 'domain',
    'payload': payload,
  };
  return name;
}
