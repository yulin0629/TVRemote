package tw.yician.tvremote;

import static java.nio.charset.StandardCharsets.UTF_8;

import android.os.*;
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
  interface Listener {
    void updated();
    void failed();
    void closed();
  }

  private final Listener listener;
  private final Cast cast;
  private final Map<String, String> params = new HashMap<>();
  private final ExecutorService commands = Executors.newSingleThreadExecutor();
  private final Handler main = new Handler(Looper.getMainLooper());
  private final String transport;
  volatile boolean closed;
  private volatile HttpsURLConnection stream;
  private volatile int ack = -1;
  private int rid = 1;
  String video = "", captions, lastLanguage = "", quality = "";
  double speed;
  private String pendingSpeedVideo = "";
  private double pendingSpeed;
  private boolean pendingSpeedSet;
  Boolean auto;
  String[] playlist = {};

  Lounge(Cast cast, Listener listener) {
    this.cast = cast;
    this.listener = listener;
    transport = cast.target;
  }

  boolean failed;

  boolean attachedTo(Cast receiver) {
    return !closed && receiver == cast && cast.screenHandler == this && transport.equals(cast.target);
  }

  boolean ready() {
    return !closed && !failed && bound;
  }

  void start() {
    if (closed || cast.closed || cast.screenHandler != null || !cast.youtube || !transport.equals(cast.target))
      return;
    cast.screenHandler = this;
    cast.requestScreen();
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
    pendingSpeedVideo = "";
    pendingSpeed = 0;
    pendingSpeedSet = false;
    HttpsURLConnection connection = stream;
    if (connection != null) new Thread(connection::disconnect).start();
    main.post(listener::closed);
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
    main.post(() -> {
      if (closed || failed) return;
      failed = true;
      listener.failed();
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
                main.post(() -> {
                  if (ready()) listener.updated();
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

  synchronized boolean command(String cmd, String... pairs) {
    if (!ready() || !attachedTo(cast.r.cast) || !cast.r.online || !cast.accepts(cast.r.app))
      return false;
    commands.execute(
        () -> {
          try {
            send(cmd, fields(pairs));
            send("getNowPlaying", fields());
          } catch (Exception e) {
            error();
          }
        });
    return true;
  }

  static boolean valid(String id) {
    return id != null && id.matches("[a-zA-Z0-9_-]{11}");
  }

  static double playbackSpeed(JSONObject data) {
    Object rawSpeed = data.opt("playbackSpeed");
    if (rawSpeed instanceof Boolean) return 0;
    double speed;
    if (rawSpeed instanceof Number) {
      speed = ((Number) rawSpeed).doubleValue();
    } else if (rawSpeed instanceof String) {
      try {
        speed = Double.parseDouble((String) rawSpeed);
      } catch (NumberFormatException invalid) {
        return 0;
      }
    } else {
      return 0;
    }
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

  void update(String event, JSONObject data) {
    if (closed || failed) return;
    String id = data.optString("videoId", "");
    // Repeated receiver snapshots must not rebuild a focused queue editor.
    switch (event) {
      case "nowPlaying":
        String next = valid(id) ? id : "";
        String raw = data.optString("mdxExpandedReceiverVideoIdList", "");
        boolean changed = !video.equals(next);
        boolean queuedSpeed = pendingSpeedSet && pendingSpeedVideo.equals(next);
        double nextSpeed = pendingSpeed;
        if (queuedSpeed || next.isEmpty()) {
          pendingSpeedVideo = "";
          pendingSpeed = 0;
          pendingSpeedSet = false;
        }
        String[] items = changed ? new String[0] : playlist;
        if (!next.isEmpty() && raw.length() < 6000) {
          String[] list = raw.split(",");
          if (Arrays.asList(list).contains(next)) items = list;
        }
        if (!changed && Arrays.equals(playlist, items)) {
          if (queuedSpeed && speed != nextSpeed) {
            speed = nextSpeed;
            listener.updated();
          }
          return;
        }
        if (changed) {
          captions = null;
          lastLanguage = "";
          speed = queuedSpeed ? nextSpeed : 0;
          quality = "";
        } else if (queuedSpeed) {
          speed = nextSpeed;
        }
        video = next;
        playlist = items;
        break;
      case "onPlaybackSpeedChanged":
        if (data.has("videoId") && !valid(id)) return;
        double rate = playbackSpeed(data);
        if (data.has("videoId")) {
          if (!video.equals(id)) {
            pendingSpeedVideo = id;
            pendingSpeed = rate;
            pendingSpeedSet = true;
            return;
          }
        } else if (video.isEmpty()) {
          return;
        }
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
    listener.updated();
  }

  boolean canToggleSubtitles() {
    return captions != null && (!captions.isEmpty() || !lastLanguage.isEmpty());
  }
}
