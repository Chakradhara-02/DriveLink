package io.drivelink.drivelink;

import android.app.Activity;
import android.hardware.display.DisplayManager;
import android.os.Handler;
import android.os.Looper;
import android.view.Display;
import io.flutter.plugin.common.EventChannel;

final class DisplayRotationStream implements EventChannel.StreamHandler, DisplayManager.DisplayListener {
    private final Activity activity;
    private final DisplayManager displays;
    private EventChannel.EventSink sink;
    private int previousRotation = -1;

    DisplayRotationStream(Activity activity) {
        this.activity = activity;
        displays = activity.getSystemService(DisplayManager.class);
    }

    @Override
    public void onListen(Object arguments, EventChannel.EventSink events) {
        close();
        sink = events;
        displays.registerDisplayListener(this, new Handler(Looper.getMainLooper()));
        publishRotation();
    }

    @Override
    public void onCancel(Object arguments) {
        close();
    }

    void close() {
        if (sink != null) {
            displays.unregisterDisplayListener(this);
            sink = null;
        }
        previousRotation = -1;
    }

    @SuppressWarnings("deprecation") // The activity's display is available on all supported API levels.
    private void publishRotation() {
        Display display = activity.getWindowManager().getDefaultDisplay();
        int rotation = display.getRotation();
        if (sink != null && rotation != previousRotation) {
            previousRotation = rotation;
            sink.success(rotation);
        }
    }

    @Override
    public void onDisplayAdded(int displayId) {}

    @Override
    public void onDisplayRemoved(int displayId) {}

    @Override
    public void onDisplayChanged(int displayId) {
        publishRotation();
    }
}
