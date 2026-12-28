import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'layout_profile.dart';

class LayoutLibrary {
  LayoutLibrary({List<LayoutProfile> profiles = const [], this.activeName})
    : profiles = List.unmodifiable(profiles) {
    final names = all.map((profile) => profile.name.toLowerCase()).toSet();
    if (names.length != all.length || profiles.length > 24) {
      throw const FormatException(
        'Use unique profile names and keep at most 24 saved profiles.',
      );
    }
    if (activeName != null && active == null) {
      throw const FormatException('Active profile is missing.');
    }
  }

  final List<LayoutProfile> profiles;
  final String? activeName;
  List<LayoutProfile> get all => [...builtInLayouts, ...profiles];
  LayoutProfile? get active =>
      all.where((profile) => profile.name == activeName).firstOrNull;

  LayoutLibrary select(String? name) =>
      LayoutLibrary(profiles: profiles, activeName: name);

  LayoutLibrary save(LayoutProfile profile, {String? replaceName}) {
    final remaining = profiles.where((entry) => entry.name != replaceName);
    return LayoutLibrary(
      profiles: [...remaining, profile],
      activeName: profile.name,
    );
  }

  String encode() => jsonEncode({
    'version': 1,
    'active': activeName,
    'profiles': profiles.map((profile) => profile.toJson()).toList(),
  });

  factory LayoutLibrary.decode(String text) {
    if (text.length > 384000) {
      throw const FormatException('Controller profile library is too large.');
    }
    final json = jsonDecode(text);
    if (json is! Map<String, dynamic> ||
        json['version'] != 1 ||
        json['profiles'] is! List ||
        (json['active'] != null && json['active'] is! String)) {
      throw const FormatException('Unsupported controller profile library.');
    }
    return LayoutLibrary(
      profiles: (json['profiles'] as List).map(LayoutProfile.fromJson).toList(),
      activeName: json['active'] as String?,
    );
  }
}

class LayoutStore {
  const LayoutStore(this.directory);
  final Future<Directory?> Function() directory;
  static const platform = LayoutStore(_appDirectory);
  static const _storage = MethodChannel('drivelink/layout_storage');

  static Future<Directory?> _appDirectory() async {
    if (!Platform.isAndroid) return null;
    final path = await _storage.invokeMethod<String>('filesDirectory');
    return path == null ? null : Directory(path);
  }

  static Future<String?> importDocument() async {
    final bytes = await _storage.invokeMethod<Uint8List>('importProfile');
    return bytes == null ? null : utf8.decode(bytes);
  }

  static Future<bool> exportDocument(String json) async =>
      await _storage.invokeMethod<bool>('exportProfile', json) ?? false;

  Future<LayoutLibrary> load() async {
    final folder = await directory();
    if (folder == null) return LayoutLibrary();
    final file = folder.uri.resolve('controller-layouts.json');
    final saved = File.fromUri(file);
    if (!await saved.exists()) return LayoutLibrary();
    if (await saved.length() > 384000) {
      throw const FormatException('Saved profiles are too large.');
    }
    return LayoutLibrary.decode(await saved.readAsString());
  }

  Future<void> save(LayoutLibrary library) async {
    final folder = await directory();
    if (folder == null) {
      throw UnsupportedError('Profile storage is available on Android.');
    }
    await folder.create(recursive: true);
    final file = folder.uri.resolve('controller-layouts.json');
    final staged = File.fromUri(
      folder.uri.resolve('controller-layouts.pending'),
    );
    await staged.writeAsString(library.encode(), flush: true);
    await staged.rename(File.fromUri(file).path);
  }
}
