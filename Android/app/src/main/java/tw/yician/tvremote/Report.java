package tw.yician.tvremote;

import static java.nio.charset.StandardCharsets.UTF_8;

import android.app.AlertDialog;
import android.content.Intent;
import android.widget.*;
import java.io.*;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONObject;

final class Report {
  final MainActivity owner;
  final String snapshot;
  final String[] issues = {"操作異常", "音量或靜音沒反應", "搜尋或配對失敗", "連線中斷", "按鍵或滑動異常", "播放或進度異常", "其他問題"};

  Report(MainActivity owner, Remote r, Events events) {
    this.owner = owner;
    String version = "";
    try {
      android.content.pm.PackageInfo info = owner.getPackageManager().getPackageInfo(owner.getPackageName(), 0);
      version = " " + info.versionName + " (" + info.getLongVersionCode() + ")";
    } catch (android.content.pm.PackageManager.NameNotFoundException ignored) {
    }
    StringBuilder s = new StringBuilder("TVRemote" + version + " · Android " + android.os.Build.VERSION.SDK_INT + "\n");
    if (r != null && r.online) {
      s.append("已連線\n");
      if ((r.features & 64) == 0) s.append("電視未提供音量控制");
      else s.append(r.muted < 0 ? "尚未收到音量回報" : "最近一次" + r.volume());
    } else if (r == null || r.closed) s.append("未連線");
    else if (r.asking) s.append("等待配對碼");
    else if (r.tv.samsung && r.status == R.string.samsung_approval) s.append(Events.SAMSUNG_APPROVAL);
    else s.append("連線中");
    s.append("\n\n最近 60 秒（最多 120 筆，由新到舊）\n").append(events.history());
    snapshot = s.toString();
  }

  void show() {
    // Show local labels but keep the exact approved report vocabulary.
    CharSequence[] choices = {
      owner.getString(R.string.issue_general),
      owner.getString(R.string.issue_volume),
      owner.getString(R.string.issue_pairing),
      owner.getString(R.string.issue_connection),
      owner.getString(R.string.issue_keys),
      owner.getString(R.string.issue_playback),
      owner.getString(R.string.issue_other)
    };
    owner.dialog().setTitle(R.string.report_issue).setItems(choices, (s, i) -> preview(issues[i])).show();
  }

  void preview(String issue) {
    String text = "TVRemote 問題回報 · " + issue + "\n" + snapshot;
    String endpoint = owner.getString(R.string.report_endpoint);
    boolean cloud = endpoint.startsWith("https://");
    TextView message = new TextView(owner);
    message.setText(text);
    message.setTextColor(owner.ink);
    message.setTextIsSelectable(true);
    message.setTextSize(15);
    message.setPadding(owner.d(20), owner.d(10), owner.d(20), owner.d(10));
    ScrollView scroll = new ScrollView(owner);
    scroll.addView(message);
    AlertDialog.Builder builder =
        owner
            .dialog()
            .setTitle(R.string.report_preview)
            .setView(scroll)
            .setMessage(
                (cloud
                    ? owner.getString(R.string.report_cloud)
                    : owner.getString(R.string.report_share_only)) + "\n" + owner.getString(R.string.report_format))
            .setNegativeButton(R.string.close, null)
            .setNeutralButton(
                owner.getString(R.string.share),
                (s, i) ->
                    owner.startActivity(
                        Intent.createChooser(
                            new Intent(Intent.ACTION_SEND)
                                .setType("text/plain")
                                .putExtra(Intent.EXTRA_TEXT, text),
                            owner.getString(R.string.share_diagnostics))));
    if (cloud) builder.setPositiveButton(R.string.send_report, null);
    AlertDialog box = builder.show();
    if (!cloud) return;
    Button send = box.getButton(-1);
    send.setOnClickListener(
        v -> {
          send.setEnabled(false);
          send.setText(R.string.submitting);
          new Thread(
                  () -> {
                    String id = send(endpoint, text);
                    owner.runOnUiThread(
                        () -> {
                          if (!box.isShowing() || owner.isDestroyed()) return;
                          if (id == null) {
                            send.setEnabled(true);
                            send.setText(R.string.retry);
                            box.setMessage(owner.getString(R.string.no_receipt));
                          } else {
                            send.setVisibility(android.view.View.GONE);
                            box.setMessage(owner.getString(R.string.received, id));
                          }
                        });
                  },
                  "TVRemote report")
              .start();
        });
  }

  private static String send(String endpoint, String text) {
    HttpsURLConnection conn = null;
    try {
      byte[] body = text.getBytes(UTF_8);
      conn = (HttpsURLConnection) new URL(endpoint).openConnection();
      conn.setConnectTimeout(8000);
      conn.setReadTimeout(8000);
      conn.setInstanceFollowRedirects(false);
      conn.setRequestMethod("POST");
      conn.setDoOutput(true);
      conn.setFixedLengthStreamingMode(body.length);
      conn.setRequestProperty("Content-Type", "text/plain; charset=utf-8");
      try (OutputStream out = conn.getOutputStream()) {
        out.write(body);
      }
      if (conn.getResponseCode() != 201) return null;
      ByteArrayOutputStream data = new ByteArrayOutputStream();
      try (InputStream in = conn.getInputStream()) {
        for (int n; (n = in.read()) != -1 && data.size() < 256; ) data.write(n);
      }
      String id = new JSONObject(data.toString("UTF-8")).getString("id");
      return id.matches("[A-F0-9]{12}") ? id : null;
    } catch (Exception e) {
      return null;
    } finally {
      if (conn != null) conn.disconnect();
    }
  }
}
