package io.github.suryanarayanaa.deviceshare;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Bundle;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Toast;
import com.google.zxing.BinaryBitmap;
import com.google.zxing.DecodeHintType;
import com.google.zxing.RGBLuminanceSource;
import com.google.zxing.common.HybridBinarizer;
import com.google.zxing.qrcode.QRCodeReader;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import org.json.JSONObject;

public final class MainActivity extends Activity {
    private static final String PAGE = "https://deviceshare.local/";
    private static final int PICK_FILE = 1;
    private static final int SAVE_FILE = 2;
    private static final int SCAN_INVITE = 3;
    private static final int WIRE_LIMIT = 12 * 1024 * 1024;
    private static final int FILE_LIMIT = 8 * 1024 * 1024;
    private ValueCallback<Uri[]> picker;
    private byte[] pendingFile;
    private WebView view;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().setStatusBarColor(0xff17283c);
        view = new WebView(this);
        view.getSettings().setJavaScriptEnabled(true);
        view.getSettings().setAllowFileAccess(false);
        view.getSettings().setAllowFileAccessFromFileURLs(false);
        view.getSettings().setAllowUniversalAccessFromFileURLs(false);
        view.addJavascriptInterface(new Bridge(), "DeviceShareNative");
        view.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView web, WebResourceRequest request) {
                return !PAGE.equals(request.getUrl().toString());
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView web, WebResourceRequest request) {
                try {
                    if (PAGE.equals(request.getUrl().toString())) {
                        return new WebResourceResponse("text/html", "UTF-8", getAssets().open("index.html"));
                    }
                } catch (Exception ignored) { }
                return new WebResourceResponse("text/plain", "UTF-8", new ByteArrayInputStream(new byte[0]));
            }
        });
        view.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onShowFileChooser(WebView web, ValueCallback<Uri[]> callback,
                                                       FileChooserParams params) {
                if (picker != null) picker.onReceiveValue(null);
                picker = callback;
                try {
                    startActivityForResult(params.createIntent(), PICK_FILE);
                } catch (RuntimeException error) {
                    picker = null;
                    callback.onReceiveValue(null);
                }
                return true;
            }
        });
        setContentView(view);
        view.loadUrl(PAGE);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == PICK_FILE && picker != null) {
            ValueCallback<Uri[]> callback = picker;
            picker = null;
            callback.onReceiveValue(WebChromeClient.FileChooserParams.parseResult(result, data));
        } else if (request == SCAN_INVITE) {
            if (result == RESULT_OK && data != null && data.getExtras() != null) {
                Object image = data.getExtras().get("data");
                if (image instanceof Bitmap) decodeInvite((Bitmap)image);
            }
        } else if (request == SAVE_FILE) {
            byte[] bytes = pendingFile;
            pendingFile = null;
            if (result != RESULT_OK || bytes == null || data == null || data.getData() == null) return;
            Uri target = data.getData();
            new Thread(() -> {
                try (OutputStream output = getContentResolver().openOutputStream(target, "wt")) {
                    if (output == null) throw new IllegalStateException("No output stream");
                    output.write(bytes);
                    toast("File saved.");
                } catch (Exception error) { toast("Could not save the file."); }
            }).start();
        }
    }

    private void decodeInvite(Bitmap image) {
        int width = image.getWidth(), height = image.getHeight();
        if (width <= 0 || height <= 0 || (long)width * height > 2000000) {
            toast("Could not read the photo. Copy and paste the invite instead.");
            return;
        }
        try {
            int[] pixels = new int[width * height];
            image.getPixels(pixels, 0, width, 0, 0, width, height);
            RGBLuminanceSource source = new RGBLuminanceSource(width, height, pixels);
            String invite = new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(source)),
                Collections.singletonMap(DecodeHintType.TRY_HARDER, Boolean.TRUE)).getText();
            if (!invite.startsWith("DS1.") || invite.length() > 2048) throw new IllegalArgumentException();
            view.evaluateJavascript("window.joinScannedInvite(" + JSONObject.quote(invite) + ")", null);
        } catch (Exception error) { toast("No DeviceShare invite found. Fill the camera frame with the QR code."); }
    }

    @Override protected void onDestroy() {
        if (picker != null) picker.onReceiveValue(null);
        view.removeJavascriptInterface("DeviceShareNative");
        view.destroy();
        super.onDestroy();
    }

    private void toast(String text) {
        runOnUiThread(() -> Toast.makeText(this, text, Toast.LENGTH_SHORT).show());
    }

    private void saveToDownloads(String name, byte[] bytes) {
        if (Build.VERSION.SDK_INT < 29) {
            toast("No file picker is available.");
            return;
        }
        new Thread(() -> {
            Uri target = null;
            try {
                ContentValues details = new ContentValues();
                details.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
                details.put(MediaStore.MediaColumns.MIME_TYPE, "application/octet-stream");
                details.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/DeviceShare");
                details.put(MediaStore.MediaColumns.IS_PENDING, 1);
                target = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, details);
                if (target == null) throw new IllegalStateException("No file destination");
                try (OutputStream stream = getContentResolver().openOutputStream(target)) {
                    if (stream == null) throw new IllegalStateException("No output stream");
                    stream.write(bytes);
                }
                ContentValues finished = new ContentValues();
                finished.put(MediaStore.MediaColumns.IS_PENDING, 0);
                getContentResolver().update(target, finished, null, null);
                toast("Saved in Downloads / DeviceShare.");
            } catch (Exception error) {
                if (target != null) getContentResolver().delete(target, null, null);
                toast("Could not save the file.");
            }
        }).start();
    }

    private static String response(int code, String body) {
        try {
            return new JSONObject().put("code", code).put("body", body).toString();
        } catch (Exception impossible) { return "{\"code\":500,\"body\":\"Relay unavailable.\"}"; }
    }

    private static String readResponse(InputStream input) throws Exception {
        if (input == null) return "";
        try (InputStream source = input; ByteArrayOutputStream result = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[16384];
            int length;
            while ((length = source.read(buffer)) != -1) {
                if (result.size() + length > WIRE_LIMIT) throw new IllegalStateException("Oversized response");
                result.write(buffer, 0, length);
            }
            return new String(result.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static boolean privateAddress(String host) throws Exception {
        return host.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}") &&
            InetAddress.getByName(host).isSiteLocalAddress();
    }

    public final class Bridge {
        @JavascriptInterface public void scan() {
            runOnUiThread(() -> {
                try { startActivityForResult(new Intent(MediaStore.ACTION_IMAGE_CAPTURE), SCAN_INVITE); }
                catch (RuntimeException error) { toast("Camera unavailable. Paste the invite instead."); }
            });
        }
        @JavascriptInterface public String request(String raw) {
            if (raw.length() > WIRE_LIMIT + 4096) return response(400, "Transfer too large.");
            HttpURLConnection connection = null;
            try {
                JSONObject input = new JSONObject(raw);
                URL relay = new URL(input.getString("relay"));
                String route = input.getString("path");
                String method = input.getString("method");
                if (relay.getUserInfo() != null || relay.getQuery() != null || relay.getRef() != null ||
                    (!relay.getPath().isEmpty() && !"/".equals(relay.getPath())) ||
                    (!"https".equals(relay.getProtocol()) &&
                        (!"http".equals(relay.getProtocol()) || !privateAddress(relay.getHost()))) ||
                    !route.matches("/mailbox/[0-9a-f]{32}(/[0-9a-f]{32})?") ||
                    (!"GET".equals(method) && (!"POST".equals(method) || route.length() != 74))) {
                    return response(400, "Invalid relay address or transfer.");
                }
                URL target = new URL(relay.getProtocol(), relay.getHost(), relay.getPort(), route);
                connection = (HttpURLConnection)target.openConnection();
                connection.setInstanceFollowRedirects(false);
                connection.setConnectTimeout(4000);
                connection.setReadTimeout(12000);
                connection.setRequestMethod(method);
                if ("POST".equals(method)) {
                    byte[] body = input.getString("body").getBytes(StandardCharsets.UTF_8);
                    if (body.length > WIRE_LIMIT) return response(400, "Transfer too large.");
                    connection.setDoOutput(true);
                    connection.setFixedLengthStreamingMode(body.length);
                    try (OutputStream output = connection.getOutputStream()) { output.write(body); }
                }
                int code = connection.getResponseCode();
                return response(code, readResponse(code < 400 ? connection.getInputStream() : connection.getErrorStream()));
            } catch (Exception error) {
                return response(502, "Could not reach the relay.");
            } finally {
                if (connection != null) connection.disconnect();
            }
        }

        @JavascriptInterface public boolean copy(String text) {
            if (text.length() > 65536) return false;
            runOnUiThread(() -> {
                ClipboardManager clipboard = (ClipboardManager)getSystemService(Context.CLIPBOARD_SERVICE);
                clipboard.setPrimaryClip(ClipData.newPlainText("DeviceShare", text));
            });
            return true;
        }

        @JavascriptInterface public String readClipboard() {
            ClipboardManager clipboard = (ClipboardManager)getSystemService(Context.CLIPBOARD_SERVICE);
            ClipData clip = clipboard.getPrimaryClip();
            if (clip == null || clip.getItemCount() == 0 || clip.getItemAt(0).getText() == null) return "";
            return clip.getItemAt(0).getText().toString();
        }

        @JavascriptInterface public boolean save(String name, String encoded) {
            if (name.length() > 160 || encoded.length() > WIRE_LIMIT) return false;
            byte[] file;
            try { file = Base64.decode(encoded, Base64.DEFAULT); }
            catch (IllegalArgumentException error) { return false; }
            if (file.length > FILE_LIMIT) return false;
            runOnUiThread(() -> {
                if (pendingFile != null) { toast("Finish saving the previous file first."); return; }
                pendingFile = file;
                try {
                    Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("application/octet-stream");
                    intent.putExtra(Intent.EXTRA_TITLE, name);
                    startActivityForResult(intent, SAVE_FILE);
                } catch (RuntimeException error) {
                    pendingFile = null;
                    saveToDownloads(name, file);
                }
            });
            return true;
        }
    }
}
