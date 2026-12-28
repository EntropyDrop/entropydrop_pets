package com.entropydrop.pets;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Insets;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.util.Base64;
import android.view.WindowInsets;
import android.webkit.*;
import android.widget.FrameLayout;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.Collections;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;

public final class MainActivity extends Activity {
    private static final String ORIGIN = "https://appassets.androidplatform.net/";
    private static final String EDITOR = ORIGIN + "editor.html";
    private static final int OPEN = 1, SAVE = 2;
    private WebView web;
    private SharedPreferences prefs;
    private ValueCallback<Uri[]> picker;
    private byte[] exportBytes;
    private int exportId, exportEpoch, epoch;
    private final ExecutorService io = Executors.newSingleThreadExecutor();

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        prefs = getSharedPreferences("pets", MODE_PRIVATE);
        FrameLayout content = new FrameLayout(this);
        content.setBackgroundColor(Color.rgb(13, 13, 15));
        web = new WebView(this);
        web.setBackgroundColor(Color.rgb(13, 13, 15));
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            content.setOnApplyWindowInsetsListener((view, insets) -> {
                Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                view.setPadding(safe.left, safe.top, safe.right, safe.bottom);
                return WindowInsets.CONSUMED;
            });
        }
        WebSettings settings = web.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setAllowFileAccess(false);
        // File input reads the specific content URI granted by the system document picker.
        settings.setAllowContentAccess(true);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setBlockNetworkLoads(true);
        web.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest r) {
                return !r.isForMainFrame() || !EDITOR.equals(r.getUrl().toString());
            }
            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest r) {
                String url = r.getUrl().toString();
                if (url.startsWith(ORIGIN)) {
                    String path = url.substring(ORIGIN.length());
                    if (path.equals("editor.html") || path.matches("assets/[a-zA-Z0-9_-]+\\.(css|js|png)")) {
                        String mime = path.endsWith(".js") ? "application/javascript" :
                            path.endsWith(".css") ? "text/css" : path.endsWith(".png") ? "image/png" : "text/html";
                        try {
                            return new WebResourceResponse(mime, "UTF-8", getAssets().open(path));
                        } catch (IOException ignored) { }
                    }
                }
                return new WebResourceResponse("text/plain", "UTF-8", 403, "Forbidden",
                    Collections.emptyMap(), new ByteArrayInputStream(new byte[0]));
            }
        });
        web.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> result, FileChooserParams params) {
                if (picker != null || exportBytes != null || !EDITOR.equals(view.getUrl())) return false;
                boolean json = String.join(",", params.getAcceptTypes()).contains("json");
                Intent open = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
                open.setType(json ? "*/*" : "image/*");
                if (!json) open.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{"image/jpeg","image/png","image/webp"});
                picker = result;
                try { startActivityForResult(open, OPEN); }
                catch (RuntimeException e) { picker = null; result.onReceiveValue(null); }
                return true;
            }
        });
        web.addJavascriptInterface(new Bridge(), "VoxelPetAndroid");
        content.addView(web, new FrameLayout.LayoutParams(-1, -1));
        setContentView(content);
        web.loadUrl(EDITOR);
    }

    private void reply(int id, Object value, String error) {
        if (isDestroyed() || !EDITOR.equals(web.getUrl())) return;
        String result = value instanceof JSONObject ? value.toString() : JSONObject.quote((String)value);
        web.evaluateJavascript("window.voxelPetReply?.(" + id + "," + result + "," + JSONObject.quote(error) + ")", null);
    }

    private final class Bridge {
        @JavascriptInterface public void postMessage(String body) {
            if (body.length() > 17 * 1024 * 1024) return;
            runOnUiThread(() -> {
                if (isDestroyed() || !EDITOR.equals(web.getUrl())) return;
                int id = 0;
                try {
                    JSONObject request = new JSONObject(body);
                    id = request.getInt("id");
                    if (request.getInt("version") != 1) throw new IllegalArgumentException();
                    String type = request.getString("type");
                    if ("ready".equals(type)) {
                        reply(id, new JSONObject().put("version", 1).put("epoch", ++epoch)
                            .put("species", prefs.getString("species", "dog"))
                            .put("dog", prefs.getString("dog", "")).put("cat", prefs.getString("cat", "")), "");
                    } else if (epoch == 0 || request.getInt("epoch") != epoch) {
                        reply(id, "stale", "");
                    } else if ("save".equals(type)) {
                        String kind = request.getString("species"), json = request.getString("json");
                        if (!kind.matches("dog|cat") || json.length() > 65536 ||
                            !new JSONObject(json).getString("preset").matches("[a-zA-Z0-9_-]+")) throw new IllegalArgumentException();
                        prefs.edit().putString("species", kind).putString(kind, json).apply();
                        reply(id, "saved", "");
                    } else if ("exportFile".equals(type)) {
                        export(id, request);
                    } else throw new IllegalArgumentException();
                } catch (Exception e) { reply(id, "", "Invalid request or unavailable file picker"); }
            });
        }
    }

    private void export(int id, JSONObject request) throws Exception {
        String name = request.getString("filename");
        if (picker != null || exportBytes != null || !name.matches("voxel(cat|pup)-[a-zA-Z0-9_-]{1,80}\\.(json|glb)"))
            throw new IllegalArgumentException();
        boolean json = name.endsWith(".json");
        byte[] data = Base64.decode(request.getString("base64"), Base64.NO_WRAP);
        if (json) new JSONObject(new String(data, java.nio.charset.StandardCharsets.UTF_8)).getString("preset");
        else if (data.length < 12 || data[0] != 'g' || data[1] != 'l' || data[2] != 'T' || data[3] != 'F')
            throw new IllegalArgumentException();
        Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType(json ? "application/json" : "model/gltf-binary").putExtra(Intent.EXTRA_TITLE, name);
        startActivityForResult(intent, SAVE);
        exportId = id;
        exportEpoch = epoch;
        exportBytes = data;
    }

    @Override protected void onActivityResult(int code, int status, Intent result) {
        super.onActivityResult(code, status, result);
        Uri uri = status == RESULT_OK && result != null ? result.getData() : null;
        boolean valid = uri != null && "content".equals(uri.getScheme());
        if (code == OPEN && picker != null) {
            picker.onReceiveValue(valid ? new Uri[]{uri} : null);
            picker = null;
        } else if (code == SAVE && exportBytes != null) {
            byte[] data = exportBytes;
            int id = exportId, requestEpoch = exportEpoch;
            exportBytes = null;
            if (requestEpoch != epoch) return;
            if (!valid) { reply(id, "cancelled", ""); return; }
            io.execute(() -> {
                try (OutputStream out = getContentResolver().openOutputStream(uri, "wt")) {
                    if (out == null) throw new IOException();
                    out.write(data);
                } catch (Exception e) {
                    runOnUiThread(() -> { if (requestEpoch == epoch) reply(id, "", "Write failed"); });
                    return;
                }
                runOnUiThread(() -> { if (requestEpoch == epoch) reply(id, "saved", ""); });
            });
        }
    }

    @Override protected void onPause() {
        web.evaluateJavascript("window.voxelPetEditor?.finish()", null);
        web.onPause();
        super.onPause();
    }
    @Override protected void onResume() { super.onResume(); web.onResume(); }
    @Override protected void onDestroy() {
        if (picker != null) picker.onReceiveValue(null);
        io.shutdown();
        web.removeJavascriptInterface("VoxelPetAndroid");
        web.destroy();
        super.onDestroy();
    }
}
