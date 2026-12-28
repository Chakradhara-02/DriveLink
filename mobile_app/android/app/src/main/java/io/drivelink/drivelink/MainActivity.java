package io.drivelink.drivelink;

import android.content.Intent;
import android.os.Build;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;

public class MainActivity extends FlutterActivity {
    private EventChannel rotationChannel;
    private DisplayRotationStream rotationStream;
    private MethodChannel layoutStorage;
    private LayoutDocuments layoutDocuments;
    private MethodChannel cockpitWindow;
    private MethodChannel hapticsChannel;
    private GameHaptics haptics;
    private boolean cockpitVisible;
    private int previousSystemUi;

    @Override
    public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        haptics = new GameHaptics(this);
        hapticsChannel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "drivelink/haptics");
        hapticsChannel.setMethodCallHandler(haptics);
        rotationStream = new DisplayRotationStream(this);
        rotationChannel = new EventChannel(
            engine.getDartExecutor().getBinaryMessenger(), "drivelink/display_rotation"
        );
        rotationChannel.setStreamHandler(rotationStream);
        layoutStorage = new MethodChannel(
            engine.getDartExecutor().getBinaryMessenger(), "drivelink/layout_storage"
        );
        layoutDocuments = new LayoutDocuments(this);
        layoutStorage.setMethodCallHandler((call, result) -> {
            if (call.method.equals("filesDirectory")) {
                result.success(getFilesDir().getAbsolutePath());
            } else if (call.method.equals("pairingDirectory")) {
                result.success(getNoBackupFilesDir().getAbsolutePath());
            } else if (call.method.equals("importProfile") || call.method.equals("exportProfile")) {
                layoutDocuments.launch(call, result);
            } else {
                result.notImplemented();
            }
        });
        cockpitWindow = new MethodChannel(
            engine.getDartExecutor().getBinaryMessenger(), "drivelink/cockpit_window"
        );
        cockpitWindow.setMethodCallHandler((call, result) -> {
            if (call.method.equals("show") && call.arguments instanceof Boolean) {
                setCockpitVisible((Boolean) call.arguments);
                result.success(null);
            } else {
                result.notImplemented();
            }
        });
    }

    @Override
    public void cleanUpFlutterEngine(FlutterEngine engine) {
        if (hapticsChannel != null) {
            haptics.cancel();
            hapticsChannel.setMethodCallHandler(null);
            hapticsChannel = null;
        }
        if (cockpitWindow != null) {
            setCockpitVisible(false);
            cockpitWindow.setMethodCallHandler(null);
            cockpitWindow = null;
        }
        if (layoutStorage != null) {
            layoutStorage.setMethodCallHandler(null);
            layoutStorage = null;
            layoutDocuments.close();
            layoutDocuments = null;
        }
        if (rotationStream != null) {
            rotationStream.close();
            rotationChannel.setStreamHandler(null);
            rotationStream = null;
            rotationChannel = null;
        }
        super.cleanUpFlutterEngine(engine);
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (layoutDocuments == null || !layoutDocuments.complete(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data);
        }
    }

    private void setCockpitVisible(boolean visible) {
        if (visible == cockpitVisible) return;
        if (visible && Build.VERSION.SDK_INT < 30) {
            previousSystemUi = getWindow().getDecorView().getSystemUiVisibility();
        }
        cockpitVisible = visible;
        applyCockpitWindow();
    }

    private void applyCockpitWindow() {
        Window window = getWindow();
        if (cockpitVisible) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
        if (Build.VERSION.SDK_INT >= 30) {
            WindowInsetsController controller = window.getInsetsController();
            if (controller == null) return;
            if (cockpitVisible) {
                controller.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                controller.hide(WindowInsets.Type.systemBars());
            } else {
                controller.show(WindowInsets.Type.systemBars());
            }
        } else {
            window.getDecorView().setSystemUiVisibility(cockpitVisible
                ? View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | previousSystemUi
                : previousSystemUi);
        }
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus && cockpitVisible) applyCockpitWindow();
    }
}
