import 'dart:async';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';

import 'cast_channel.dart';

/// Finds Cast devices on the local network (they announce themselves over mDNS as
/// `_googlecast._tcp`). One search takes a few seconds; devices are reported as they answer.
class CastDiscovery {
  /// Development aid: ADMITONE_CAST_HOST=host[:port] adds a device that cannot announce itself
  /// (the Android TV emulator behind its own network, with `adb forward tcp:8009 tcp:8009`).
  static List<CastDevice> get manualDevices {
    final spec = Platform.environment['ADMITONE_CAST_HOST'];
    if (spec == null || spec.isEmpty) return const [];
    final parts = spec.split(':');
    return [CastDevice(name: 'Test device', host: parts[0], port: parts.length > 1 ? int.tryParse(parts[1]) ?? 8009 : 8009, model: 'set by ADMITONE_CAST_HOST')];
  }

  /// Search once; [onFound] is called for each device as it answers.
  static Future<List<CastDevice>> search({Duration timeout = const Duration(seconds: 4), void Function(CastDevice device)? onFound}) async {
    final found = <CastDevice>[];
    void add(CastDevice d) {
      if (found.contains(d)) return;
      found.add(d);
      onFound?.call(d);
    }

    manualDevices.forEach(add);
    final client = MDnsClient(
      // reusePort lets this share the mDNS port with the system's own responder (avahi)
      rawDatagramSocketFactory: (dynamic host, int port, {bool reuseAddress = true, bool reusePort = true, int ttl = 1}) =>
          RawDatagramSocket.bind(host, port, reuseAddress: true, reusePort: !Platform.isWindows, ttl: ttl),
    );
    try {
      await client.start();
      const service = '_googlecast._tcp.local';
      await for (final ptr in client.lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer(service), timeout: timeout)) {
        // look each device up without holding up the others
        unawaited(_resolve(client, ptr.domainName).then((d) {
          if (d != null) add(d);
        }, onError: (_) {}));
      }
      await Future<void>.delayed(const Duration(milliseconds: 600)); // let the last look-ups land
    } on Object {
      // no network, or the port is taken: whatever was found (or set by hand) still counts
    } finally {
      client.stop();
    }
    return found;
  }

  static Future<CastDevice?> _resolve(MDnsClient client, String instance) async {
    const wait = Duration(seconds: 2);
    final srv = await client.lookup<SrvResourceRecord>(ResourceRecordQuery.service(instance), timeout: wait)._firstOrNull;
    if (srv == null) return null;
    final address = await client.lookup<IPAddressResourceRecord>(ResourceRecordQuery.addressIPv4(srv.target), timeout: wait)._firstOrNull;
    if (address == null) return null;
    // the TXT record carries the name people know the device by (fn=), its model (md=) and id (id=)
    final txt = await client.lookup<TxtResourceRecord>(ResourceRecordQuery.text(instance), timeout: wait)._firstOrNull;
    final fields = <String, String>{
      for (final line in (txt?.text ?? '').split('\n'))
        if (line.contains('=')) line.substring(0, line.indexOf('=')): line.substring(line.indexOf('=') + 1),
    };
    return CastDevice(
      name: fields['fn']?.isNotEmpty == true ? fields['fn']! : instance.split('.').first,
      host: address.address.address,
      port: srv.port,
      model: fields['md'],
      id: fields['id'],
    );
  }
}

extension<T> on Stream<T> {
  /// The first event, or null if the stream ends without one.
  Future<T?> get _firstOrNull async {
    await for (final event in this) {
      return event;
    }
    return null;
  }
}
