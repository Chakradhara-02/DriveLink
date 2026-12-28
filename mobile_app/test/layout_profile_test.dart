import 'dart:convert';
import 'dart:io';

import 'package:drivelink/controller/controller_input.dart';
import 'package:drivelink/controller/layout_profile.dart';
import 'package:drivelink/controller/layout_store.dart';
import 'package:drivelink/controller/steering_response.dart';
import 'package:drivelink/drivelink_app.dart';
import 'package:drivelink/presentation/layout_canvas.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final custom = LayoutProfile(
  name: 'Test cockpit',
  mode: DriveMode.wheel,
  controls: const [
    ControlPlacement(
      LayoutControl.steering,
      .04,
      .08,
      .45,
      .75,
      color: 0xf0b76f,
    ),
    ControlPlacement(
      LayoutControl.accelerator,
      .75,
      .12,
      .20,
      .75,
      opacity: .7,
    ),
    ControlPlacement(LayoutControl.brake, .52, .12, .20, .75),
  ],
  pedals: const {
    Pedal.accelerator: (
      sensitivity: 1,
      deadZone: .1,
      curve: SteeringCurve.progressive,
    ),
  },
  mapping: LayoutMapping.defaults,
);

class MemoryLayoutStore extends LayoutStore {
  MemoryLayoutStore(this.library) : super(_unused);
  static Future<Directory?> _unused() async => null;

  LayoutLibrary library;

  @override
  Future<LayoutLibrary> load() async => library;

  @override
  Future<void> save(LayoutLibrary value) async {
    library = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Android document transfer exchanges a versioned JSON profile',
    () async {
      const storage = MethodChannel('drivelink/layout_storage');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? exported;
      messenger.setMockMethodCallHandler(storage, (call) async {
        switch (call.method) {
          case 'exportProfile':
            exported = call.arguments as String;
            return true;
          case 'importProfile':
            return Uint8List.fromList(utf8.encode(exported!));
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
      expect(await LayoutStore.exportDocument(custom.encode()), isTrue);
      final restored = LayoutProfile.decode(
        (await LayoutStore.importDocument())!,
      );
      expect(restored.toJson(), custom.toJson());
    },
  );

  test(
    'built-in and custom profiles round-trip with complete vJoy mappings',
    () {
      for (final profile in [...builtInLayouts, custom]) {
        expect(
          LayoutProfile.decode(profile.encode()).toJson(),
          profile.toJson(),
        );
      }
      expect(builtInLayouts.map((profile) => profile.name), [
        'Truck simulator',
        'Racing simulator',
        'Generic gamepad',
      ]);
      final source = custom.controls.first;
      final moved = source.move(-2, 2);
      expect(moved.x, 0);
      expect(moved.y + moved.height, closeTo(1, .000001));
      final resized = source.resize(-2, 3);
      expect(resized.width, ControlPlacement.minimumSide);
      expect(resized.y + resized.height, closeTo(1, .000001));
    },
  );

  test('mobile mapping matches the receiver fixture', () {
    final fixture = jsonDecode(
      File('../protocol/fixtures/layout-v1.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final mapping = LayoutMapping.fromJson(fixture['mapping']);
    expect(mapping.axes['steering'], 'Slider');
    expect(mapping.buttons['horn'], 15);
    expect(mapping.toJson(), fixture['mapping']);
  });

  test('rejects unknown versions, bounds, overlaps, duplicate assignments and invalid response', () {
    final json = custom.toJson();
    final first = custom.controls.first.toJson();
    final invalid = [
      {...json, 'version': 2},
      {
        ...json,
        'controls': [
          {...first, 'x': .99},
        ],
      },
      {
        ...json,
        'controls': [
          {...first, 'opacity': 0},
        ],
      },
      {
        ...json,
        'controls': [first, first],
      },
      {
        ...json,
        'controls': [
          first,
          {...first, 'kind': 'clutch'},
        ],
      },
      {
        ...json,
        'steering': {'sensitivity': 1, 'dead_zone': .95, 'curve': 'linear'},
      },
      {
        ...json,
        'vjoy': {
          'axes': {...LayoutMapping.defaults.axes, 'brake': 'X'},
          'buttons': LayoutMapping.defaults.buttons,
        },
      },
      {
        ...json,
        'vjoy': {
          'axes': LayoutMapping.defaults.axes,
          'buttons': {...LayoutMapping.defaults.buttons, 'horn': 200},
        },
      },
    ];
    for (final profile in invalid) {
      expect(
        () => LayoutProfile.decode(jsonEncode(profile)),
        throwsFormatException,
      );
    }
  });

  test('persists multiple profiles and restores the factory selection without deleting them', () async {
    final folder = await Directory.systemTemp.createTemp(
      'drivelink-layout-test-',
    );
    addTearDown(() => folder.delete(recursive: true));
    final store = LayoutStore(() async => folder);
    final saved = LayoutLibrary()
        .save(custom)
        .save(
          LayoutProfile(
            name: 'Second cockpit',
            mode: DriveMode.joystick,
            controls: custom.controls,
          ),
        );
    await store.save(saved);
    final reloaded = await LayoutStore(() async => folder).load();
    expect(reloaded.activeName, 'Second cockpit');
    expect(reloaded.profiles.first.toJson(), custom.toJson());
    await store.save(reloaded.select(null));
    final restored = await store.load();
    expect(restored.active, isNull);
    expect(restored.profiles.length, 2);
    expect(
      await File.fromUri(folder.uri.resolve('controller-layouts.pending'))
          .exists(),
      isFalse,
    );
  });

  testWidgets(
    'editor drag is silent and saved layout keeps three independent touches',
    (tester) async {
      final input = ControllerInput();
      final storage = MemoryLayoutStore(LayoutLibrary().save(custom));
      await tester.pumpWidget(
        DriveLinkApp(controllerInput: input, layoutStore: storage),
      );
      await tester.pumpAndSettle();
      final edit = find.text('Controller layouts · Test cockpit');
      await tester.dragFrom(const Offset(755, 520), const Offset(0, -375));
      await tester.pumpAndSettle();
      await tester.tap(edit);
      await tester.pumpAndSettle();
      expect(find.text('Layout editor'), findsOneWidget);
      final canvas = find.byType(LayoutCanvas);
      await tester.ensureVisible(canvas);
      await tester.pumpAndSettle();
      final rect = tester.getRect(canvas);
      await tester.dragFrom(
        Offset(rect.left + rect.width * .26, rect.top + rect.height * .35),
        const Offset(0, 45),
      );
      await tester.pumpAndSettle();
      final handle = find.bySemanticsLabel('Resize Steering');
      await tester.drag(handle, const Offset(0, -42));
      await tester.pumpAndSettle();
      expect(input.frame().steering, 0);
      final save = find.text('Save and use');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(storage.library.active!.controls.first.y, greaterThan(.08));
      expect(storage.library.active!.controls.first.height, lessThan(.75));
      final cockpit = find.text('Open cockpit');
      await tester.ensureVisible(cockpit);
      await tester.pumpAndSettle();
      await tester.tap(cockpit);
      await tester.pumpAndSettle();
      final wheel = tester.getRect(
        find.byKey(const ValueKey('steering-wheel')),
      );
      final accelerator = tester.getRect(
        find.byKey(const ValueKey(Pedal.accelerator)),
      );
      final brake = tester.getRect(find.byKey(const ValueKey(Pedal.brake)));
      final a = await tester.startGesture(
        wheel.center.translate(0, -wheel.shortestSide / 4),
        pointer: 1,
      );
      final b = await tester.startGesture(
        accelerator.topCenter.translate(0, accelerator.height * .2),
        pointer: 2,
      );
      final c = await tester.startGesture(brake.center, pointer: 3);
      await a.moveTo(wheel.center.translate(wheel.shortestSide / 4, 0));
      expect(input.frame().steering, greaterThan(.5));
      expect(input.frame().accelerator, closeTo(.66, .04));
      expect(input.frame().brake, closeTo(.5, .01));
      await b.cancel();
      expect(input.frame().accelerator, 0);
      expect(input.frame().brake, closeTo(.5, .01));
      await a.cancel();
      await c.up();
      expect(input.frame().brake, 0);
    },
  );
}
