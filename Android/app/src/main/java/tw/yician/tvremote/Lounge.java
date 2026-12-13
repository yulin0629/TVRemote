package tw.yician.tvremote;

import static java.nio.charset.StandardCharsets.UTF_8;

import android.app.*;
import android.net.Uri;
import android.os.*;
import android.widget.*;
import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;

/**
 * Optional YouTube BrowserChannel, scoped to the visible dialog or opted-in foreground controls.
 */
final class Lounge {
  private final MainActivity ui;
  private final Cast cast;
  private final Map<String, String> params = new HashMap<>();
  private final ExecutorService commands = Executors.newSingleThreadExecutor();
  private final Handler main = new Handler(Looper.getMainLooper());
  private final String transport;
  private volatile boolean closed;
  private volatile HttpsURLConnection stream;
  private volatile int ack = -1;
  private int rid = 1;
  private String video = "", captions, lastLanguage = "", quality = "";
  private double speed;
  private Boolean auto;
  private String[] playlist = {};
  private AlertDialog box;
  private LinearLayout controls;
  private TextView message;
  private EditText link;

  Lounge(MainActivity ui, Cast cast) {
    this.ui = ui;
    this.cast = cast;
    transport = cast.target;
  }

  private boolean failed;

  boolean visible() {
    return box != null && box.isShowing();
  }

  void start() {
    if (closed || cast.screenHandler != null || !cast.youtube || !transport.equals(cast.target))
      return;
    cast.screenHandler = this;
    cast.requestScreen();
  }

  void open() {
    if (closed || box != null) return;
    start();
    if (cast.screenHandler != this) return;
    LinearLayout list = ui.row(true);
    message = ui.label("正在連接 YouTube…", 15, ui.sub, false);
    message.setSingleLine(false);
    list.addView(message);
    controls = ui.row(true);
    list.addView(controls, -1, -2);
    list.setPadding(ui.d(18), ui.d(10), ui.d(18), ui.d(8));
    ScrollView scroll = new ScrollView(ui);
    scroll.addView(list);
    AlertDialog.Builder builder =
        ui.dialog().setTitle("YouTube 設定").setView(scroll).setNegativeButton("關閉", null);
    if (!ui.direct()) {
      builder.setNeutralButton("直接顯示", (d, i) -> ui.setDirect(true));
      TextView hint =
          ui.label("直接顯示會在使用遙控器且 YouTube 播放時自動連線到 YouTube。可從「更多」收起。", 13, ui.sub, false);
      hint.setSingleLine(false);
      list.addView(hint, 0);
    }
    box = builder.show();
    box.setOnDismissListener(
        d -> {
          if (closed) return;
          if (!ui.direct() || failed || cast.playing == null) close();
          else {
            box = null;
            link = null;
            controls = null;
            message = null;
          }
        });
    render();
    main.postDelayed(
        () -> {
          if (!closed && !failed && visible() && video.isEmpty())
            message.setText("尚未收到影片資訊，請先在電視播放影片。");
        },
        12000);
  }

  synchronized void close() {
    if (closed) return;
    closed = true;
    if (cast.screenHandler == this) cast.screenHandler = null;
    if (bound)
      commands.execute(
          () -> {
            try {
              Map<String, String> q = query(String.valueOf(++rid));
              q.put("CVER", "1");
              request(
                  "bc/bind",
                  q,
                  fields(
                      "TYPE",
                      "terminate",
                      "ui",
                      "",
                      "clientDisconnectReason",
                      "MDX_SESSION_DISCONNECT_REASON_DISCONNECTED_BY_USER"),
                  false);
            } catch (Exception ignored) {
            }
          });
    commands.shutdown();
    HttpsURLConnection connection = stream;
    if (connection != null) new Thread(connection::disconnect).start();
    main.post(
        () -> {
          if (box != null && box.isShowing()) box.dismiss();
        });
  }

  private static String form(Map<String, String> fields) throws IOException {
    StringJoiner out = new StringJoiner("&");
    for (Map.Entry<String, String> pair : fields.entrySet())
      out.add(
          URLEncoder.encode(pair.getKey(), "UTF-8")
              + "="
              + URLEncoder.encode(pair.getValue(), "UTF-8"));
    return out.toString();
  }

  static Map<String, String> fields(String... pairs) {
    Map<String, String> map = new HashMap<>();
    for (int i = 0; i < pairs.length; i += 2) map.put(pairs[i], pairs[i + 1]);
    return map;
  }

  private void request(
      String path, Map<String, String> query, Map<String, String> body, boolean token)
      throws Exception {
    boolean ending = body != null && "terminate".equals(body.get("TYPE"));
    if (!ending && (closed || !cast.target.equals(transport))) throw new IOException();
    String url = "https://www.youtube.com/api/lounge/" + path + "?" + form(query);
    HttpsURLConnection h = (HttpsURLConnection) new URL(url).openConnection();
    h.setConnectTimeout(8000);
    h.setReadTimeout(body == null ? 70000 : 12000);
    h.setInstanceFollowRedirects(false);
    h.setUseCaches(false);
    try {
      if (body != null) {
        h.setDoOutput(true);
        h.setRequestMethod("POST");
        h.setRequestProperty("Content-Type", "application/x-www-form-urlencoded");
        try (OutputStream out = h.getOutputStream()) {
          out.write(form(body).getBytes(UTF_8));
        }
      } else stream = h;
      if (h.getResponseCode() != 200) throw new IOException();
      try (DataInputStream in = new DataInputStream(new BufferedInputStream(h.getInputStream()))) {
        if (token) {
          ByteArrayOutputStream data = new ByteArrayOutputStream();
          for (int b; (b = in.read()) != -1 && data.size() < 32768; ) data.write(b);
          JSONArray screens = new JSONObject(data.toString("UTF-8")).getJSONArray("screens");
          JSONObject first = screens.getJSONObject(0);
          if (screens.length() != 1 || !body.get("screen_ids").equals(first.getString("screenId")))
            throw new IOException();
          params.put("loungeIdToken", first.getString("loungeToken"));
          return;
        }
        if (ending || (body != null && body.containsKey("req0__sc"))) return;
        while (!closed) {
          int b = in.read();
          if (b < 0) return;
          int length = 0, digits = 0;
          while (b != '\n') {
            if (b < '0' || b > '9' || ++digits > 6) throw new IOException();
            length = length * 10 + b - '0';
            b = in.read();
          }
          if (digits == 0) continue;
          if (length < 1 || length > 524288) throw new IOException();
          byte[] data = new byte[length];
          in.readFully(data);
          JSONArray batch = new JSONArray(new String(data, UTF_8));
          for (int i = 0; i < batch.length(); i++) {
            JSONArray row = batch.getJSONArray(i);
            if (row.getInt(0) <= ack) continue;
            ack = row.getInt(0);
            JSONArray event = row.getJSONArray(1);
            String name = event.getString(0);
            if (name.equals("c") || name.equals("S")) {
              if (body == null) throw new IOException();
              params.put(name.equals("c") ? "SID" : "gsessionid", event.getString(1));
            } else if (name.equals("stop") || name.equals("loungeScreenDisconnected"))
              throw new IOException();
            else if (event.optJSONObject(1) != null)
              main.post(() -> update(name, event.optJSONObject(1)));
          }
        }
      }
    } finally {
      h.disconnect();
    }
  }

  private Map<String, String> query(String request) {
    Map<String, String> q = new HashMap<>(params);
    q.put("RID", request);
    q.put("AID", String.valueOf(ack));
    return q;
  }

  private void send(String cmd, Map<String, String> args) throws Exception {
    Map<String, String> body = fields("count", "1", "ofs", String.valueOf(rid), "req0__sc", cmd);
    for (String key : args.keySet()) body.put("req0_" + key, args.get(key));
    request("bc/bind", query(String.valueOf(++rid)), body, false);
  }

  private void error() {
    main.post(
        () -> {
          if (!closed) {
            failed = true;
            if (visible()) {
              controls.removeAllViews();
              message.setText("YouTube 連線中斷，請關閉後重試。");
            }
            if (ui.direct()) {
              ui.setDirect(false);
              ui.toast("YouTube 連線中斷，已收起操作列。");
            }
          }
        });
  }

  private volatile boolean bound, started;

  void screen(String id) {
    if (started || closed || id.isEmpty() || id.length() > 512) return;
    started = true;
    new Thread(
            () -> {
              try {
                request("pairing/get_lounge_token_batch", fields(), fields("screen_ids", id), true);
                params.putAll(fields("device", "REMOTE_CONTROL", "name", "TVRemote"));
                Map<String, String> reg = new HashMap<>(params);
                reg.putAll(
                    fields(
                        "app",
                        "web",
                        "id",
                        UUID.randomUUID().toString(),
                        "capabilities",
                        "que,dsdtr,atp,vsp",
                        "ui",
                        "false",
                        "theme",
                        "cl",
                        "mdx-version",
                        "3"));
                request(
                    "bc/bind",
                    fields(
                        "RID", "1", "VER", "8", "CVER", "1", "auth_failure_option", "send_error"),
                    reg,
                    false);
                if (!params.containsKey("SID") || !params.containsKey("gsessionid"))
                  throw new IOException();
                params.putAll(fields("app", "youtube-desktop", "VER", "8", "v", "2"));
                if (closed) return;
                send("getNowPlaying", fields());
                bound = true;
                main.post(
                    () -> {
                      if (!closed && ui.direct() && ui.online() && ui.remote.cast == cast)
                        ui.refresh(ui.remote);
                    });
                while (!closed) {
                  Map<String, String> rpc = query("rpc");
                  rpc.putAll(fields("CI", "0", "TYPE", "xmlhttp"));
                  request("bc/bind", rpc, null, false);
                  Thread.sleep(250);
                }
              } catch (Exception e) {
                error();
              }
            },
            "YouTube status")
        .start();
  }

  private synchronized void command(String cmd, String... pairs) {
    if (closed
        || failed
        || !bound
        || !ui.online()
        || ui.remote.cast != cast
        || !cast.accepts(ui.remote.app)) return;
    if (visible()) {
      message.setText("等待電視回報…");
      main.postDelayed(
          () -> {
            if (!closed && visible() && "等待電視回報…".contentEquals(message.getText()))
              message.setText("電視尚未確認變更，請檢查播放畫面。");
          },
          6000);
    }
    commands.execute(
        () -> {
          try {
            send(cmd, fields(pairs));
            send("getNowPlaying", fields());
          } catch (Exception e) {
            error();
          }
        });
  }

  private void option(String text, Runnable action) {
    Button b = new Button(ui, null, android.R.attr.borderlessButtonStyle);
    b.setTextColor(ui.accent);
    b.setText(text);
    b.setAllCaps(false);
    b.setOnClickListener(v -> action.run());
    controls.addView(b, -1, -2);
  }

  static String videoId(String url) {
    Uri uri = Uri.parse(url.trim());
    String host = uri.getHost();
    if (!"https".equalsIgnoreCase(uri.getScheme()) || host == null) return "";
    String id = "";
    if (host.equals("youtu.be")) id = uri.getLastPathSegment();
    else if (host.matches("((www|music|m)\\.)?youtube\\.com")) {
      if ("/watch".equals(uri.getPath())) id = uri.getQueryParameter("v");
      else if (uri.getPathSegments().size() == 2
          && uri.getPathSegments().get(0).matches("shorts|live|embed"))
        id = uri.getLastPathSegment();
    }
    return valid(id) ? id : "";
  }

  static boolean valid(String id) {
    return id != null && id.matches("[a-zA-Z0-9_-]{11}");
  }

  static double playbackSpeed(JSONObject data) {
    double speed = data.optDouble("playbackSpeed", 0);
    if (!Double.isFinite(speed) || speed < 0.25 || speed > 4) return 0;
    Object raw = data.opt("playbackSpeedInfo");
    if (raw == null || raw == JSONObject.NULL || "".equals(raw)) return speed;
    JSONObject info;
    if (raw instanceof JSONObject) {
      info = (JSONObject) raw;
    } else if (raw instanceof String && ((String) raw).length() <= 8192) {
      try {
        info = new JSONObject((String) raw);
      } catch (JSONException invalid) {
        return 0;
      }
    } else {
      return 0;
    }
    return info.optBoolean("isContentSupportVSP", true) ? speed : 0;
  }

  private void update(String event, JSONObject data) {
    if (closed || failed) return;
    String id = data.optString("videoId", "");
    // Repeated receiver snapshots must not rebuild a focused queue editor.
    switch (event) {
      case "nowPlaying":
        String next = valid(id) ? id : "";
        String raw = data.optString("mdxExpandedReceiverVideoIdList", "");
        boolean changed = !video.equals(next);
        String[] items = changed ? new String[0] : playlist;
        if (!next.isEmpty() && raw.length() < 6000) {
          String[] list = raw.split(",");
          if (Arrays.asList(list).contains(next)) items = list;
        }
        if (!changed && Arrays.equals(playlist, items)) return;
        if (changed) {
          captions = null;
          lastLanguage = "";
          speed = 0;
          quality = "";
        }
        video = next;
        playlist = items;
        break;
      case "onPlaybackSpeedChanged":
        double rate = playbackSpeed(data);
        if (rate == speed) return;
        speed = rate;
        break;
      case "onAutoplayModeChanged":
        String mode = data.optString("autoplayMode");
        Boolean autoplay =
            mode.matches("ENABLED|DISABLED") ? Boolean.valueOf(mode.equals("ENABLED")) : null;
        if (Objects.equals(auto, autoplay)) return;
        auto = autoplay;
        break;
      case "onSubtitlesTrackChanged":
        if (!video.equals(id)) return;
        String language = data.optString("languageCode", "");
        if (language.length() > 31 || language.equals(captions)) return;
        captions = language;
        if (!captions.isEmpty()) lastLanguage = captions;
        break;
      case "onVideoQualityChanged":
        if (!video.equals(id)) return;
        int h = data.optInt("qualityLevel");
        String resolution = h > 0 && h <= 8640 ? h + "p" : "";
        if (resolution.equals(quality)) return;
        quality = resolution;
        break;
      default:
        return;
    }
    if (visible()) render();
    if (ui.direct() && ui.online() && ui.remote.cast == cast) ui.refresh(ui.remote);
  }

  private boolean canToggleSubtitles() {
    return captions != null && (!captions.isEmpty() || !lastLanguage.isEmpty());
  }

  private void chooseSpeed() {
    String current = video;
    String[] rates = {"0.5", "0.75", "1", "1.25", "1.5", "1.75", "2"};
    ui.dialog()
        .setTitle("播放速度")
        .setItems(
            rates,
            (d, i) -> {
              if (video.equals(current) && speed > 0)
                command("setPlaybackSpeed", "playbackSpeed", rates[i]);
            })
        .show();
  }

  private void toggleSubtitles() {
    if (canToggleSubtitles())
      command(
          "setSubtitlesTrack",
          "videoId",
          video,
          "languageCode",
          captions.isEmpty() ? lastLanguage : "");
  }

  boolean renderActions() {
    if (closed || failed || video.isEmpty() || !bound) return false;
    boolean cc = canToggleSubtitles();
    ui.subtitle.setVisibility(cc ? android.view.View.VISIBLE : android.view.View.GONE);
    if (cc) {
      boolean on = !captions.isEmpty();
      ui.subtitle.setText(on ? "✓ 字幕" : "字幕");
      ui.subtitle.setTextColor(on ? ui.accent : ui.ink);
      ui.subtitle.setContentDescription(on ? "關閉字幕" : "開啟字幕");
      ui.subtitle.setOnClickListener(v -> toggleSubtitles());
    }
    boolean canChange = speed >= .25 && speed <= 4;
    ui.speed.setVisibility(canChange ? android.view.View.VISIBLE : android.view.View.GONE);
    if (canChange) {
      ui.speed.setText(
          (speed == (int) speed ? Integer.toString((int) speed) : Double.toString(speed)) + "×");
      ui.speed.setOnClickListener(v -> chooseSpeed());
    }
    ui.queue.setText(playlist.length == 0 ? "待播清單" : "待播 " + playlist.length);
    ui.queue.setOnClickListener(v -> open());
    return true;
  }

  private void render() {
    controls.removeAllViews();
    if (video.isEmpty()) {
      message.setText("等待電視回報影片資訊…");
      return;
    }
    message.setText(quality.isEmpty() ? "播放設定" : "目前畫質 · " + quality);
    if (speed >= .25 && speed <= 4) option("播放速度 · " + speed + "×", this::chooseSpeed);
    if (canToggleSubtitles()) option(captions.isEmpty() ? "開啟字幕" : "關閉字幕", this::toggleSubtitles);
    if (auto != null)
      option(
          auto ? "關閉自動播放" : "開啟自動播放",
          () -> command("setAutoplayMode", "autoplayMode", auto ? "DISABLED" : "ENABLED"));
    if (link == null) link = ui.input("貼上 YouTube 連結");
    controls.addView(link, -1, -2);
    option(
        "加入待播清單",
        () -> {
          String add = videoId(link.getText().toString());
          if (add.isEmpty() || add.equals(video) || Arrays.asList(playlist).contains(add)) {
            link.setError("請輸入不重複的影片連結");
            return;
          }
          command("addVideo", "videoId", add);
          link.setText("");
        });
    for (int i = 0; i < playlist.length; i++) {
      String item = playlist[i];
      if (valid(item)
          && !item.equals(video)
          && Collections.frequency(Arrays.asList(playlist), item) == 1)
        option("移除第 " + (i + 1) + " 部 · " + item, () -> command("removeVideo", "videoId", item));
    }
  }
}
