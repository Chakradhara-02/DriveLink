import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'trusted_pc.dart';

class TrustedPcStore {
  const TrustedPcStore(this.directory);
  final Future<Directory?> Function() directory;
  static const platform = TrustedPcStore(_privateDirectory);
  static const _storage = MethodChannel('drivelink/layout_storage');

  static Future<Directory?> _privateDirectory() async {
    if (!Platform.isAndroid) return null;
    final path = await _storage.invokeMethod<String>('pairingDirectory');
    return path == null ? null : Directory(path);
  }

  Future<List<TrustedPc>> load() async {
    final folder = await directory();
    if (folder == null) return const [];
    final saved = File.fromUri(folder.uri.resolve('trusted-pcs.json'));
    if (!await saved.exists()) return const [];
    if (await saved.length() > 16384) {
      throw const FormatException('Trusted PC list is too large.');
    }
    final json = jsonDecode(await saved.readAsString());
    if (json is! Map<String, dynamic> ||
        json['version'] != 1 ||
        json['pcs'] is! List ||
        (json['pcs'] as List).length > 10) {
      throw const FormatException('Invalid trusted PC list.');
    }
    final pcs = (json['pcs'] as List)
        .map(TrustedPc.decode)
        .toList(growable: false);
    if (pcs.map((pc) => pc.ticket.fingerprint).toSet().length != pcs.length) {
      throw const FormatException('Duplicate trusted PC.');
    }
    return pcs;
  }

  Future<void> save(List<TrustedPc> pcs) async {
    final folder = await directory();
    if (folder == null) return;
    await folder.create(recursive: true);
    final staged = File.fromUri(folder.uri.resolve('trusted-pcs.pending'));
    await staged.writeAsString(
      jsonEncode({'version': 1, 'pcs': pcs.map((pc) => pc.encode()).toList()}),
      flush: true,
    );
    await staged.rename(
      File.fromUri(folder.uri.resolve('trusted-pcs.json')).path,
    );
  }
}
