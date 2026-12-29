import 'dart:convert';
import 'dart:io';

import 'package:drivelink/network/protocol.dart';
import 'package:drivelink/network/trusted_pc.dart';
import 'package:drivelink/network/trusted_pc_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixture = jsonDecode(
    File('../protocol/fixtures/pairing-v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('QR accepts only a versioned private PC endpoint and a full token', () {
    final qr = fixture['qr'] as String;
    final parsed = parsePairingQr(qr);
    expect(parsed.address.address, fixture['host']);
    expect(parsed.port, fixture['port']);
    expect(parsed.ticket.fingerprint, fixture['pin']);
    expect(parsed.ticket.field, 'pairing_token');
    expect(parsed.ticket.credential, fixture['token']);
    for (final bad in [
      qr.replaceFirst('/v1', '/v2'),
      qr.replaceFirst('192.168.1.10', '1.1.1.1'),
      qr.replaceFirst('192.168.1.10', '127.0.0.1'),
      '$qr&host=192.168.1.5',
      qr.replaceFirst('48100', '65536'),
      qr.substring(0, qr.length - 2),
      '$qr#fragment',
    ]) {
      expect(() => parsePairingQr(bad), throwsFormatException);
    }
  });

  test('trusted PC store round trips, forgets entries and rejects malformed credentials', () async {
    final folder = await Directory.systemTemp.createTemp(
      'drivelink-trust-test',
    );
    addTearDown(() => folder.delete(recursive: true));
    final store = TrustedPcStore(() async => folder);
    final pc = TrustedPc(
      'Test PC',
      InternetAddress(fixture['host'] as String),
      48100,
      PairingTicket.resume(fixture['pin'] as String, '${'a' * 98}=='),
    );
    expect(await store.load(), isEmpty);
    await store.save([pc]);
    final stored = (await store.load()).single;
    expect(stored.encode(), pc.encode());
    expect(stored.ticket.trusted, isTrue);
    expect(
      () => TrustedPc.decode({...stored.encode(), 'resume': 'bad'}),
      throwsFormatException,
    );
    final oldEntry = stored.encode()..remove('usb');
    expect(TrustedPc.decode(oldEntry).usb, isFalse);
    expect(
      () => TrustedPc.decode({...oldEntry, 'usb': 'yes'}),
      throwsFormatException,
    );
    final wired = TrustedPc(
      pc.name,
      InternetAddress('192.168.42.25'),
      48210,
      pc.ticket,
      usb: true,
    );
    await store.save([pc, wired]);
    final endpoints = await store.load();
    expect(endpoints.map((entry) => entry.encode()), [
      pc.encode(),
      wired.encode(),
    ]);
    await store.save([pc, pc]);
    await expectLater(store.load(), throwsFormatException);
    await store.save([]);
    expect(await store.load(), isEmpty);
  });
}
