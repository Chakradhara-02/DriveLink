import 'dart:io';
import 'dart:ui' as ui;

import 'package:drivelink/drivelink_app.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final capture = Platform.environment['DRIVELINK_PREVIEW_DIR'];
  for (final (name, portrait, landscape) in [
    ('compact', const Size(360, 720), const Size(640, 320)),
    ('wide', const Size(430, 900), const Size(960, 440)),
  ]) {
    testWidgets('$name phone keeps the cockpit and USB setup usable', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = portrait;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      if (capture != null) {
        for (final (family, source) in [
          ('Roboto', 'Roboto-Regular.ttf'),
          ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ]) {
          final font = File('$capture/$source');
          if (font.existsSync()) {
            await tester.runAsync(() async {
              final loader = FontLoader(family)
                ..addFont(
                  Future.value(ByteData.sublistView(font.readAsBytesSync())),
                );
              await loader.load();
            });
          }
        }
      }
      final boundary = GlobalKey();
      Future<void> screenshot(String page) async {
        if (capture == null) return;
        final layer =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await layer.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('$capture/$name-$page.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: DriveLinkApp(discover: () async => []),
        ),
      );
      await tester.pumpAndSettle();
      await screenshot('home');
      await tester.tap(find.text('PC offline'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('USB tethering'));
      await tester.pumpAndSettle();
      expect(find.text('Discover receivers'), findsNothing);
      expect(find.text('PC IPv4 address'), findsOneWidget);
      await screenshot('usb');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('ETS2 automatic cockpit'));
      tester.view.physicalSize = landscape;
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Horn'), findsOneWidget);
      expect(find.text('Clutch'), findsNothing);
      expect(tester.takeException(), isNull);
      await screenshot('cockpit');
    });
  }
}
