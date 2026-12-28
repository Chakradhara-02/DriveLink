import 'dart:convert';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

const performanceTraceEnabled = bool.fromEnvironment('DRIVELINK_PERF_TRACE');

class PerformanceTrace {
  static void registerFrameTimings() {
    if (!performanceTraceEnabled) return;
    final meter = _FrameMeter();
    SchedulerBinding.instance.addTimingsCallback(meter.add);
  }

  static void _log(Map<String, Object> fields) =>
      debugPrint('DriveLinkPerf ${jsonEncode(fields)}');
}

class SensorRateMeter {
  SensorRateMeter(this.sensor);

  final String sensor;
  final _clock = Stopwatch()..start();
  final _gaps = <int>[];
  int _firstSource = 0, _lastSource = 0, _firstArrival = 0, _lastArrival = 0;
  int _count = 0;

  void add(int sourceMicros) {
    final now = _clock.elapsedMicroseconds;
    if (_count == 0) {
      _firstArrival = now;
      _firstSource = sourceMicros;
    } else if (_gaps.length < 2048) {
      _gaps.add(now - _lastArrival);
    }
    _lastArrival = now;
    _lastSource = sourceMicros;
    _count++;
    if (now - _firstArrival < 5000000) return;
    final sourceSpan = _lastSource - _firstSource;
    PerformanceTrace._log({
      'kind': 'sensor',
      'sensor': sensor,
      'events': _count,
      'delivery_hz': (_count - 1) * 1000000 / (now - _firstArrival),
      if (sourceSpan > 0) 'timestamp_hz': (_count - 1) * 1000000 / sourceSpan,
      'delivery_gap_p95_ms': _p95(_gaps) / 1000,
    });
    _count = 0;
    _gaps.clear();
  }
}

class _FrameMeter {
  final _build = <int>[], _raster = <int>[], _total = <int>[];
  int? _firstVsync;
  int _count = 0, _overBudget = 0;

  void add(List<FrameTiming> frames) {
    for (final frame in frames) {
      final vsync = frame.timestampInMicroseconds(FramePhase.vsyncStart);
      _firstVsync ??= vsync;
      final build = frame.buildDuration.inMicroseconds;
      final raster = frame.rasterDuration.inMicroseconds;
      if (_build.length < 2048) {
        _build.add(build);
        _raster.add(raster);
        _total.add(frame.totalSpan.inMicroseconds);
      }
      _count++;
      if (build > 16667 || raster > 16667) _overBudget++;
      final elapsed = vsync - _firstVsync!;
      if (elapsed < 5000000) continue;
      PerformanceTrace._log({
        'kind': 'frames',
        'frames': _count,
        'rendered_hz': (_count - 1) * 1000000 / elapsed,
        'build_p95_ms': _p95(_build) / 1000,
        'raster_p95_ms': _p95(_raster) / 1000,
        'total_p95_ms': _p95(_total) / 1000,
        'frames_over_60hz_budget': _overBudget,
      });
      _firstVsync = null;
      _count = _overBudget = 0;
      _build.clear();
      _raster.clear();
      _total.clear();
    }
  }
}

int _p95(List<int> values) {
  if (values.isEmpty) return 0;
  values.sort();
  return values[(values.length * .95).ceil() - 1];
}
