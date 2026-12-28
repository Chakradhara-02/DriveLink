import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/controller_input.dart';
import '../controller/layout_profile.dart';
import '../controller/layout_store.dart';
import '../controller/steering_response.dart';
import 'design_system.dart';
import 'layout_canvas.dart';

class LayoutEditor extends StatefulWidget {
  const LayoutEditor({
    required this.library,
    required this.persist,
    this.loadError,
    super.key,
  });
  final LayoutLibrary library;
  final Future<void> Function(LayoutLibrary) persist;
  final String? loadError;

  @override
  State<LayoutEditor> createState() => _LayoutEditorState();
}

class _LayoutEditorState extends State<LayoutEditor> {
  final _name = TextEditingController();
  late List<ControlPlacement> _controls;
  late Map<Pedal, InputResponse> _pedals;
  late Map<String, String?> _axes;
  late Map<String, int> _buttons;
  late InputResponse _steering;
  late DriveMode _mode;
  late bool _autoCenter, _overrideMapping;
  LayoutControl? _selected;
  LayoutProfile? _source;
  String? _editingName, _message;
  bool _busy = false;
  int _draft = 0;

  @override
  void initState() {
    super.initState();
    final source = widget.library.active ?? builtInLayouts.first;
    _open(source, source: source);
    _message = widget.loadError;
  }

  void _open(LayoutProfile profile, {LayoutProfile? source}) {
    _source = source;
    _editingName = widget.library.profiles.contains(source)
        ? source?.name
        : null;
    _name.text = builtInLayouts.contains(source)
        ? '${profile.name} copy'
        : profile.name;
    _controls = [...profile.controls];
    _pedals = {...profile.pedals};
    _steering = profile.steering;
    _mode = profile.mode;
    _autoCenter = profile.autoCenter;
    _overrideMapping = profile.mapping != null;
    _axes = {...(profile.mapping ?? LayoutMapping.defaults).axes};
    _buttons = {...(profile.mapping ?? LayoutMapping.defaults).buttons};
    _selected = null;
    _message = null;
    _draft++;
  }

  LayoutProfile _profile() => LayoutProfile(
    name: _name.text.trim(),
    mode: _mode,
    controls: _controls,
    steering: _steering,
    pedals: _pedals,
    autoCenter: _autoCenter,
    mapping: _overrideMapping ? LayoutMapping(_axes, _buttons) : null,
  );

  Future<void> _save(LayoutLibrary Function() makeLibrary) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.persist(makeLibrary());
      if (mounted) Navigator.of(context).pop();
    } on FormatException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _message = 'Could not save the profiles on this device.',
        );
      }
    } on UnsupportedError catch (error) {
      if (mounted) setState(() => _message = error.message.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste() async {
    String json = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import profile JSON'),
        content: TextField(
          minLines: 4,
          maxLines: 8,
          autocorrect: false,
          maxLength: 16000,
          onChanged: (value) => json = value,
          decoration: const InputDecoration(labelText: 'Paste profile JSON'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, json),
            child: const Text('Load draft'),
          ),
        ],
      ),
    );
    if (result != null && mounted) _loadImport(result);
  }

  void _loadImport(String json) {
    try {
      final profile = LayoutProfile.decode(json);
      setState(() {
        _open(profile);
        _message = 'Imported as a draft. Save to use it.';
      });
    } on FormatException catch (error) {
      setState(() => _message = 'Import failed. ${error.message}');
    }
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: _profile().encode()));
      if (mounted) {
        setState(() => _message = 'Profile JSON copied to the clipboard.');
      }
    } on FormatException catch (error) {
      setState(() => _message = error.message);
    } on PlatformException {
      if (mounted) {
        setState(() => _message = 'Could not copy the profile JSON.');
      }
    }
  }

  Future<void> _transferFile({required bool exporting}) async {
    try {
      if (exporting) {
        final saved = await LayoutStore.exportDocument(_profile().encode());
        if (saved && mounted) {
          setState(() => _message = 'Profile JSON exported.');
        }
      } else {
        final json = await LayoutStore.importDocument();
        if (json != null && mounted) _loadImport(json);
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _message =
              error.message ?? 'Could not access the profile document.',
        );
      }
    } on MissingPluginException {
      if (mounted) {
        setState(
          () => _message = 'File transfer is available on Android. You can copy or paste the JSON here.',
        );
      }
    }
  }

  void _change(ControlPlacement control) {
    final index = _controls.indexWhere((entry) => entry.kind == control.kind);
    setState(() {
      _selected = control.kind;
      _controls[index] = control;
    });
  }

  ControlPlacement _current(LayoutControl kind) =>
      _controls.firstWhere((control) => control.kind == kind);

  Future<void> _customColor(ControlPlacement control) async {
    final form = GlobalKey<FormState>();
    var rgb = (control.color ?? 0x609aff).toRadixString(16).padLeft(6, '0');
    final color = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Control color'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: rgb,
            maxLength: 6,
            decoration: const InputDecoration(
              labelText: 'RGB hex',
              prefixText: '#',
            ),
            onChanged: (text) => rgb = text,
            validator: (value) =>
                RegExp(r'^[a-fA-F0-9]{6}$').hasMatch(value ?? '')
                ? null
                : 'Enter six hexadecimal digits.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, int.parse(rgb, radix: 16));
              }
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (color != null && mounted) {
      _change(control.style(opacity: control.opacity, color: color));
    }
  }

  void _add(LayoutControl kind) {
    for (var y = 0; y <= 18; y++) {
      for (var x = 0; x <= 18; x++) {
        final next = ControlPlacement(kind, x / 20, y / 20, .095, .095);
        if (!_controls.any(next.overlaps)) {
          setState(() {
            _controls.add(next);
            _selected = kind;
            _message = null;
          });
          return;
        }
      }
    }
    setState(() => _message = 'Resize or move a control to make space.');
  }

  Widget _tile(ControlPlacement control, Size canvas) {
    final selected = _selected == control.kind;
    final color = control.color == null
        ? DriveColors.blue
        : Color(0xff000000 | control.color!);
    return Stack(
      fit: StackFit.expand,
      children: [
        _EditDrag(
          onStart: () => setState(() => _selected = control.kind),
          onDelta: (delta) => _change(
            _current(control.kind)
                .move(delta.dx / canvas.width, delta.dy / canvas.height),
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 80),
            padding: const EdgeInsets.all(2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: color.withValues(alpha: .22 * control.opacity),
              border: Border.all(
                color: selected ? color : DriveColors.line,
                width: selected ? 2 : 1,
              ),
            ),
            child: Text(
              control.kind.label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                color: DriveColors.bright.withValues(alpha: control.opacity),
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (selected)
          Align(
            alignment: Alignment.bottomRight,
            child: _EditDrag(
              onDelta: (delta) => _change(
                _current(control.kind)
                    .resize(delta.dx / canvas.width, delta.dy / canvas.height),
              ),
              child: Semantics(
                label: 'Resize ${control.kind.label}',
                child: SizedBox.square(
                  dimension: 30,
                  child: Icon(Icons.open_in_full, size: 20, color: color),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _appearance(ControlPlacement selected) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          selected.kind.label,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        _slider(
          'Opacity',
          selected.opacity,
          .2,
          1,
          (opacity) =>
              _change(selected.style(opacity: opacity, color: selected.color)),
        ),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final (value, label) in [
              (null, 'Default'),
              (0x609aff, 'Blue'),
              (0x6fe3b4, 'Mint'),
              (0xf78087, 'Red'),
              (0xf0b76f, 'Amber'),
              (0xc99aff, 'Violet'),
              (0xffffff, 'White'),
            ])
              ChoiceChip(
                label: Text(label),
                selected: selected.color == value,
                onSelected: (_) => _change(
                  selected.style(opacity: selected.opacity, color: value),
                ),
              ),
          ],
        ),
        TextButton(
          onPressed: () => _customColor(selected),
          child: const Text('Custom color'),
        ),
        TextButton.icon(
          onPressed: () => setState(() {
            _controls.remove(selected);
            _selected = null;
          }),
          icon: const Icon(Icons.remove_circle_outline),
          label: const Text('Remove control'),
        ),
      ],
    ),
  );

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> change,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('$label  ${value.toStringAsFixed(2)}'),
      Slider(
        semanticFormatterCallback: (value) =>
            '$label ${value.toStringAsFixed(2)}',
        value: value,
        min: min,
        max: max,
        divisions: 40,
        onChanged: change,
      ),
    ],
  );

  List<Widget> _response(
    String title,
    InputResponse value,
    ValueChanged<InputResponse> change,
  ) => [
    Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
    _slider(
      'Sensitivity',
      value.sensitivity,
      .5,
      2,
      (gain) => change((
        sensitivity: gain,
        deadZone: value.deadZone,
        curve: value.curve,
      )),
    ),
    _slider(
      'Dead zone',
      value.deadZone,
      0,
      .4,
      (zone) => change((
        sensitivity: value.sensitivity,
        deadZone: zone,
        curve: value.curve,
      )),
    ),
    DropdownButtonFormField<SteeringCurve>(
      initialValue: value.curve,
      decoration: const InputDecoration(labelText: 'Response curve'),
      items: [
        for (final curve in SteeringCurve.values)
          DropdownMenuItem(value: curve, child: Text(curve.label)),
      ],
      onChanged: (curve) => change((
        sensitivity: value.sensitivity,
        deadZone: value.deadZone,
        curve: curve!,
      )),
    ),
    const SizedBox(height: 12),
  ];

  Widget _assignments() => ExpansionTile(
    title: const Text('vJoy assignments'),
    children: [
      SwitchListTile(
        title: const Text('Use this profile’s vJoy assignments'),
        value: _overrideMapping,
        subtitle: const Text(
          'Applies for this cockpit. The receiver keeps its device and safe positions.',
        ),
        onChanged: (value) => setState(() => _overrideMapping = value),
      ),
      if (_overrideMapping) ...[
        for (final axis in LayoutMapping.axisInputs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DropdownButtonFormField<String>(
              key: ValueKey('$_draft-$axis'),
              initialValue: _axes[axis] ?? '',
              decoration: InputDecoration(labelText: '$axis axis'),
              items: [
                const DropdownMenuItem(value: '', child: Text('Off')),
                for (final target in LayoutMapping.availableAxes)
                  DropdownMenuItem(value: target, child: Text(target)),
              ],
              onChanged: (value) =>
                  setState(() => _axes[axis] = value == '' ? null : value),
            ),
          ),
        for (final button in LayoutMapping.buttonInputs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextFormField(
              key: ValueKey('$_draft-$button'),
              initialValue: '${_buttons[button]}',
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: '${button.replaceAll('_', ' ')} button',
                helperText: '0 = Off, 1–128',
              ),
              onChanged: (value) =>
                  _buttons[button] = int.tryParse(value) ?? -1,
            ),
          ),
      ],
    ],
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _controls
        .where((control) => control.kind == _selected)
        .firstOrNull;
    final available = LayoutControl.values.where(
      (kind) => !_controls.any((item) => item.kind == kind),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Layout editor')),
      body: SafeArea(
        child: AbsorbPointer(
          absorbing: _busy,
          child: PageFrame(
            children: [
              DropdownButtonFormField<LayoutProfile>(
                key: ValueKey(_draft),
                initialValue: _source,
                decoration: const InputDecoration(
                  labelText: 'Templates and saved profiles',
                ),
                items: [
                  for (final profile in widget.library.all)
                    DropdownMenuItem(value: profile, child: Text(profile.name)),
                ],
                onChanged: (profile) =>
                    setState(() => _open(profile!, source: profile)),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _name,
                maxLength: 40,
                decoration: const InputDecoration(labelText: 'Profile name'),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: () => _save(
                      () => widget.library.save(
                        _profile(),
                        replaceName: _editingName,
                      ),
                    ),
                    child: const Text('Save and use'),
                  ),
                  if (_source != null)
                    OutlinedButton(
                      onPressed: () =>
                          _save(() => widget.library.select(_source!.name)),
                      child: const Text('Use saved layout'),
                    ),
                  OutlinedButton(
                    onPressed: () => _save(() => widget.library.select(null)),
                    child: const Text('Restore default'),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (action) {
                      switch (action) {
                        case 'import':
                          _transferFile(exporting: false);
                        case 'export':
                          _transferFile(exporting: true);
                        case 'paste':
                          _paste();
                        case 'copy':
                          _copy();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'import',
                        child: Text('Import JSON file'),
                      ),
                      PopupMenuItem(
                        value: 'export',
                        child: Text('Export JSON file'),
                      ),
                      PopupMenuItem(
                        value: 'paste',
                        child: Text('Paste profile JSON'),
                      ),
                      PopupMenuItem(
                        value: 'copy',
                        child: Text('Copy profile JSON'),
                      ),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('Transfer profile'),
                    ),
                  ),
                ],
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_message!),
                ),
              const SizedBox(height: 12),
              const Text(
                'Drag to move. Select a control and drag its corner to resize.',
              ),
              const SizedBox(height: 6),
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Panel(
                  padding: EdgeInsets.zero,
                  color: DriveColors.background,
                  child: LayoutCanvas(controls: _controls, buildControl: _tile),
                ),
              ),
              Row(
                children: [
                  PopupMenuButton<LayoutControl>(
                    enabled: available.isNotEmpty,
                    onSelected: _add,
                    itemBuilder: (_) => [
                      for (final kind in available)
                        PopupMenuItem(value: kind, child: Text(kind.label)),
                    ],
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 14),
                      child: Text('Add control +'),
                    ),
                  ),
                ],
              ),
              if (selected != null) _appearance(selected),
              ExpansionTile(
                title: const Text('Steering and pedal response'),
                children: [
                  DropdownButtonFormField<DriveMode>(
                    key: ValueKey('mode-$_draft'),
                    initialValue: _mode,
                    decoration: const InputDecoration(
                      labelText: 'Preferred steering mode',
                    ),
                    items: [
                      for (final mode in DriveMode.values)
                        DropdownMenuItem(value: mode, child: Text(mode.label)),
                    ],
                    onChanged: (mode) => setState(() => _mode = mode!),
                  ),
                  SwitchListTile(
                    title: const Text('Auto-center touch steering'),
                    value: _autoCenter,
                    onChanged: (value) => setState(() => _autoCenter = value),
                  ),
                  ..._response(
                    'Steering',
                    _steering,
                    (response) => setState(() => _steering = response),
                  ),
                  for (final pedal in Pedal.values)
                    ..._response(
                      pedal.label,
                      _pedals[pedal] ?? pedalResponse,
                      (response) => setState(() => _pedals[pedal] = response),
                    ),
                ],
              ),
              _assignments(),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditDrag extends StatefulWidget {
  const _EditDrag({required this.onDelta, required this.child, this.onStart});
  final ValueChanged<Offset> onDelta;
  final VoidCallback? onStart;
  final Widget child;

  @override
  State<_EditDrag> createState() => _EditDragState();
}

class _EditDragState extends State<_EditDrag> {
  int? _pointer;

  void _end(PointerEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    // A drag starting on the canvas edits a control instead of scrolling the page.
    gestures: {
      EagerGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
    },
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (_pointer != null || (event.buttons & kPrimaryButton) == 0) return;
        _pointer = event.pointer;
        widget.onStart?.call();
      },
      onPointerMove: (event) {
        if (event.pointer == _pointer) widget.onDelta(event.delta);
      },
      onPointerCancel: _end,
      onPointerUp: _end,
      child: widget.child,
    ),
  );
}
