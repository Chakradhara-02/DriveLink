import 'package:flutter/widgets.dart';

import 'diagnostics/performance_trace.dart';
import 'drivelink_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  PerformanceTrace.registerFrameTimings();
  runApp(const DriveLinkApp());
}
