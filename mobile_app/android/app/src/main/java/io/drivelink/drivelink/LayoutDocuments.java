package io.drivelink.drivelink;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

final class LayoutDocuments {
    private static final int REQUEST = 19394;
    private static final int MAX_BYTES = 32000;
    private final Activity activity;
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private MethodChannel.Result pending;
    private byte[] export;

    LayoutDocuments(Activity activity) {
        this.activity = activity;
    }

    void launch(MethodCall call, MethodChannel.Result result) {
        if (pending != null) {
            result.error("busy", "A document picker is already open.", null);
            return;
        }
        final boolean writing = call.method.equals("exportProfile");
        if (writing) {
            if (!(call.arguments instanceof String)) {
                result.error("invalid", "Expected a JSON profile.", null);
                return;
            }
            export = ((String) call.arguments).getBytes(StandardCharsets.UTF_8);
            if (export.length > MAX_BYTES) {
                export = null;
                result.error("too_large", "The controller profile is too large.", null);
                return;
            }
        }
        Intent picker = new Intent(writing ? Intent.ACTION_CREATE_DOCUMENT : Intent.ACTION_OPEN_DOCUMENT);
        picker.addCategory(Intent.CATEGORY_OPENABLE);
        picker.setType(writing ? "application/json" : "*/*");
        if (writing) picker.putExtra(Intent.EXTRA_TITLE, "DriveLink-profile.json");
        pending = result;
        try {
            activity.startActivityForResult(picker, REQUEST);
        } catch (RuntimeException error) {
            pending = null;
            export = null;
            result.error("picker_unavailable", "Could not open the document picker.", null);
        }
    }

    boolean complete(int requestCode, int resultCode, Intent data) {
        if (requestCode != REQUEST || pending == null) return false;
        MethodChannel.Result result = pending;
        byte[] bytes = export;
        pending = null;
        export = null;
        Uri uri = data == null ? null : data.getData();
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null);
            return true;
        }
        io.execute(() -> {
            try {
                Object value = bytes == null ? read(uri) : write(uri, bytes);
                activity.runOnUiThread(() -> result.success(value));
            } catch (IOException | SecurityException error) {
                activity.runOnUiThread(() -> result.error("document_io", error.getMessage(), null));
            }
        });
        return true;
    }

    private byte[] read(Uri uri) throws IOException {
        try (InputStream stream = activity.getContentResolver().openInputStream(uri)) {
            if (stream == null) throw new IOException("Could not open the profile.");
            ByteArrayOutputStream output = new ByteArrayOutputStream();
            byte[] buffer = new byte[4096];
            int count;
            while ((count = stream.read(buffer)) != -1) {
                if (output.size() + count > MAX_BYTES) throw new IOException("The profile is too large.");
                output.write(buffer, 0, count);
            }
            return output.toByteArray();
        }
    }

    private boolean write(Uri uri, byte[] bytes) throws IOException {
        try (OutputStream stream = activity.getContentResolver().openOutputStream(uri, "wt")) {
            if (stream == null) throw new IOException("Could not write the profile.");
            stream.write(bytes);
        }
        return true;
    }

    void close() {
        if (pending != null) pending.success(null);
        pending = null;
        export = null;
        io.shutdown();
    }
}
