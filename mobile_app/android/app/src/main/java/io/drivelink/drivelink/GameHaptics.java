package io.drivelink.drivelink;

import android.content.Context;
import android.os.Build;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import java.util.List;
import java.util.HashMap;
import java.util.Map;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

final class GameHaptics implements MethodChannel.MethodCallHandler {
    private final Vibrator motor;

    GameHaptics(Context context) {
        if (Build.VERSION.SDK_INT >= 31) {
            VibratorManager manager = context.getSystemService(VibratorManager.class);
            motor = manager == null ? null : manager.getDefaultVibrator();
        } else {
            motor = context.getSystemService(Vibrator.class);
        }
    }

    private boolean available() { return motor != null && motor.hasVibrator(); }

    void cancel() { if (available()) motor.cancel(); }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "capabilities":
                Map<String, Boolean> capabilities = new HashMap<>();
                capabilities.put("available", available());
                capabilities.put("amplitude", available() && Build.VERSION.SDK_INT >= 26 && motor.hasAmplitudeControl());
                result.success(capabilities);
                break;
            case "cancel": cancel(); result.success(null); break;
            case "play":
                if (available()) play(call.argument("times"), call.argument("levels"));
                result.success(null);
                break;
            default: result.notImplemented();
        }
    }

    private void play(List<Integer> times, List<Integer> levels) {
        if (times == null || levels == null || times.isEmpty() || times.size() > 12 || times.size() != levels.size()) return;
        long[] timings = new long[times.size()];
        int[] amplitudes = new int[levels.size()];
        for (int i = 0; i < times.size(); i++) {
            timings[i] = Math.max(1, Math.min(150, times.get(i)));
            amplitudes[i] = Math.max(0, Math.min(255, levels.get(i)));
        }
        if (Build.VERSION.SDK_INT >= 26) {
            motor.vibrate(VibrationEffect.createWaveform(timings, amplitudes, -1));
        } else {
            long[] alternating = new long[timings.length + 1];
            System.arraycopy(timings, 0, alternating, 1, timings.length);
            motor.vibrate(alternating, -1);
        }
    }
}
