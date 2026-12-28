package ir.kala.studio;

import android.app.Activity;
import android.content.*;
import android.net.Uri;
import android.os.Bundle;
import android.provider.MediaStore;
import android.webkit.*;
import java.io.*;

public class Main extends Activity {
  WebView web; java.lang.Process server; String slot = "lite";

  @Override protected void onCreate(Bundle b) {
    super.onCreate(b);
    web = new WebView(this);
    WebSettings s = web.getSettings();
    s.setJavaScriptEnabled(true);
    s.setDomStorageEnabled(true);
    s.setAllowUniversalAccessFromFileURLs(true);
    // Bridge uses prompt(): sandboxed game frames cannot open prompts, so games cannot call it.
    web.setWebChromeClient(new WebChromeClient() {
      @Override public boolean onJsPrompt(WebView v, String url, String cmd, String arg, JsPromptResult r) {
        r.confirm(handle(cmd, arg)); return true;
      }
    });
    web.loadUrl("file:///android_asset/index.html");
    setContentView(web);
  }

  File model(String name) { return new File(getFilesDir(), name + ".gguf"); }

  String handle(String cmd, String arg) {
    try {
      if (cmd.equals("has")) return model(arg).exists() ? "1" : "";
      if (cmd.equals("pick")) {
        slot = arg;
        startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*"), 1);
      }
      if (cmd.equals("start")) {
        stop();
        ProcessBuilder p = new ProcessBuilder(getApplicationInfo().nativeLibraryDir + "/libllamaserver.so",
          "-m", model(arg).getPath(), "--host", "127.0.0.1", "--port", "8089", "-c", "8192", "--jinja");
        p.redirectErrorStream(true);
        p.redirectOutput(new File(getFilesDir(), "server.log"));
        server = p.start();
      }
      if (cmd.equals("alive")) return server != null && server.isAlive() ? "1" : "";
      if (cmd.equals("log")) {
        try (RandomAccessFile f = new RandomAccessFile(new File(getFilesDir(), "server.log"), "r")) {
          f.seek(Math.max(0, f.length() - 1500));
          byte[] d = new byte[(int) (f.length() - f.getFilePointer())];
          f.readFully(d); return new String(d);
        }
      }
      if (cmd.equals("save")) {
        ContentValues v = new ContentValues();
        v.put(MediaStore.Downloads.DISPLAY_NAME, "kala-" + System.currentTimeMillis() + ".html");
        v.put(MediaStore.Downloads.MIME_TYPE, "text/html");
        Uri u = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
        try (OutputStream o = getContentResolver().openOutputStream(u)) { o.write(arg.getBytes("UTF-8")); }
        return "1";
      }
    } catch (Exception e) { return "ERR " + e.getMessage(); }
    return "";
  }

  @Override protected void onActivityResult(int req, int res, Intent data) {
    if (res != RESULT_OK || data == null) return;
    final Uri u = data.getData(); final String name = slot;
    js("status('در حال کپی مدل…')");
    new Thread(() -> {
      File tmp = new File(getFilesDir(), name + ".part");
      try (InputStream in = getContentResolver().openInputStream(u); OutputStream out = new FileOutputStream(tmp)) {
        byte[] buf = new byte[1 << 20]; int n;
        while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
      } catch (Exception e) { tmp.delete(); js("status('کپی مدل ناموفق بود')"); return; }
      tmp.renameTo(model(name));
      js("status('مدل اضافه شد')");
    }).start();
  }

  void js(String code) { runOnUiThread(() -> web.evaluateJavascript(code, null)); }
  void stop() { if (server != null) server.destroy(); server = null; }
  @Override protected void onDestroy() { stop(); super.onDestroy(); }
}
