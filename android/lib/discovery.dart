// Finds PCs on the LAN with mDNS. This only yields addresses: trust still comes from the pinned certificate.
import 'dart:convert';

import 'package:nsd/nsd.dart' as nsd;

class FoundPc {
  const FoundPc(this.name, this.host, this.port, this.fingerprint);
  final String name, host, fingerprint;
  final int port;
}

Future<List<FoundPc>> findPcs({Duration wait = const Duration(seconds: 3)}) async {
  final discovery = await nsd.startDiscovery('_jevallene._tcp', ipLookupType: nsd.IpLookupType.v4);
  try {
    await Future<void>.delayed(wait);
    return [
      for (final s in discovery.services)
        if (s.port != null && (s.addresses?.isNotEmpty ?? false))
          FoundPc(s.name ?? 'PC', s.addresses!.first.address, s.port!,
              s.txt?['fp'] == null ? '' : utf8.decode(s.txt!['fp']!)),
    ];
  } finally {
    await nsd.stopDiscovery(discovery);
  }
}
