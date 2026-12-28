package ir.kala.studio;

import android.app.DownloadManager;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.webkit.*;
import java.io.*;

/** Adds in-app download of the two Qwen models. */
public class Studio extends Main {
  @Override protected void onCreate(Bundle b) {
    super.onCreate(b);
    web.setWebViewClient(new WebViewClient() {
      @Override public void onPageFinished(WebView v, String url) {
        v.evaluateJavascript("var s=document.createElement('script');s.src='models.js';document.body.append(s)", null);
      }
    });
  }

  File ext(String n) { return new File(getExternalFilesDir(null), n); }

  @Override File model(String name) {
    File f = ext(name + ".gguf");
    return f.exists() ? f : super.model(name);
  }

  @Override String handle(String cmd, String arg) {
    if (!cmd.equals("dl") && !cmd.equals("prog")) return super.handle(cmd, arg);
    try {
      DownloadManager dm = getSystemService(DownloadManager.class);
      android.content.SharedPreferences p = getPreferences(MODE_PRIVATE);
      if (cmd.equals("dl")) {
        String name = arg.substring(0, arg.indexOf('|'));
        long old = p.getLong(name, -1);
        if (old >= 0) dm.remove(old);
        ext(name + ".part").delete();
        long id = dm.enqueue(new DownloadManager.Request(Uri.parse(arg.substring(name.length() + 1)))
          .setTitle(name).setDestinationInExternalFilesDir(this, null, name + ".part"));
        p.edit().putLong(name, id).apply();
        return "";
      }
      long id = p.getLong(arg, -1);
      if (id < 0) return "";
      try (Cursor c = dm.query(new DownloadManager.Query().setFilterById(id))) {
        if (!c.moveToFirst()) { p.edit().remove(arg).apply(); return "fail"; }
        int st = c.getInt(c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS));
        if (st == DownloadManager.STATUS_FAILED) { p.edit().remove(arg).apply(); return "fail"; }
        if (st == DownloadManager.STATUS_SUCCESSFUL) {
          p.edit().remove(arg).apply();
          return ext(arg + ".part").renameTo(ext(arg + ".gguf")) ? "done" : "fail";
        }
        long got = c.getLong(c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR));
        return String.valueOf(got / 1000000);
      }
    } catch (Exception e) { return "fail"; }
  }
}
