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
    else if (r.tv.samsung && Events.SAMSUNG_APPROVAL.equals(r.status)) s.append(Events.SAMSUNG_APPROVAL);
    else s.append("連線中");
    s.append("\n\n最近 60 秒（最多 120 筆，由新到舊）\n").append(events.history());
    snapshot = s.toString();
  }

  void show() {
    owner.dialog().setTitle("回報問題").setItems(issues, (s, i) -> preview(issues[i])).show();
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
            .setTitle("回報內容預覽")
            .setView(scroll)
            .setMessage(
                cloud
                    ? "按送出後才透過 Cloudflare 傳給開發者。報告加密保存 14 天，不含配對碼、網路位址或輸入文字。"
                    : "僅分享下方內容，請自行選擇收件人。")
            .setNegativeButton("關閉", null)
            .setNeutralButton(
                "分享",
                (s, i) ->
                    owner.startActivity(
                        Intent.createChooser(
                            new Intent(Intent.ACTION_SEND)
                                .setType("text/plain")
                                .putExtra(Intent.EXTRA_TEXT, text),
                            "分享診斷紀錄")));
    if (cloud) builder.setPositiveButton("送出回報", null);
    AlertDialog box = builder.show();
    if (!cloud) return;
    Button send = box.getButton(-1);
    send.setOnClickListener(
        v -> {
          send.setEnabled(false);
          send.setText("傳送中");
          new Thread(
                  () -> {
                    String id = send(endpoint, text);
                    owner.runOnUiThread(
                        () -> {
                          if (!box.isShowing() || owner.isDestroyed()) return;
                          if (id == null) {
                            send.setEnabled(true);
                            send.setText("重試");
                            box.setMessage("未收到確認，可稍後重試或改用分享。");
                          } else {
                            send.setVisibility(android.view.View.GONE);
                            box.setMessage("已收到回報 · " + id);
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
