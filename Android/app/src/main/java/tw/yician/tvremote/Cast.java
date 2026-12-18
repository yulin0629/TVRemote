package tw.yician.tvremote;

import static tw.yician.tvremote.Wire.*;

import java.io.*;
import java.net.*;
import java.security.cert.*;
import java.util.concurrent.*;
import javax.net.ssl.*;
import org.json.*;

/** Attach only to a session already advertised by the paired TV. */
final class Cast {
  static final String NS = "urn:x-cast:com.google.cast.";
  static final String RECEIVER = NS + "receiver", MEDIA = NS + "media", BEAT = NS + "tp.heartbeat";
  final Remote r;
  final String id;
  final ScheduledExecutorService queue = Executors.newSingleThreadScheduledExecutor();
  volatile Lounge screenHandler;
  volatile boolean youtube;
  static final String YT = "urn:x-cast:com.google.youtube.mdx";

  void requestScreen() {
    if (!youtube || closed) return;
    try {
      queue.execute(() -> send(YT, target, "getMdxSessionStatus", null));
    } catch (RejectedExecutionException ignored) {
    }
  }

  void leaveYouTube() {
    Lounge old = screenHandler;
    if (old != null) old.close();
    youtube = false;
  }

  volatile SSLSocket socket;
  volatile boolean closed;
  volatile String target = "", name = "", title = "";
  volatile int session, seconds, duration;
  private double mediaLength;
  volatile Boolean playing;
  volatile long last;
  int request;

  Cast(Remote r, String id) {
    this.r = r;
    this.id = id;
  }

  void start() {
    new Thread(this::run, "TVRemote Cast").start();
  }

  void run() {
    try {
      SSLContext ctx = SSLContext.getInstance("TLS");
      ctx.init(
          null,
          new TrustManager[] {
            new X509TrustManager() {
              public X509Certificate[] getAcceptedIssuers() {
                return new X509Certificate[0];
              }

              public void checkClientTrusted(X509Certificate[] c, String a)
                  throws CertificateException {
                throw new CertificateException();
              }

              public void checkServerTrusted(X509Certificate[] c, String a)
                  throws CertificateException {
                if (c.length == 0) throw new CertificateException();
                String dn = c[0].getSubjectX500Principal().getName();
                for (String part : dn.split(","))
                  if (part.startsWith("CN=")
                      && id.equalsIgnoreCase(part.substring(3).replace("-", ""))) return;
                throw new CertificateException("Cast ID");
              }
            }
          },
          null);
      SSLSocket s = (SSLSocket) ctx.getSocketFactory().createSocket();
      socket = s;
      if (closed) {
        s.close();
        return;
      }
      s.connect(new InetSocketAddress(r.tv.host, 8009), 5000);
      s.setSoTimeout(12000);
      s.startHandshake();
      DataInputStream input = new DataInputStream(s.getInputStream());
      attach("receiver-0");
      queue.scheduleAtFixedRate(
          () -> {
            if (last != 0 && System.nanoTime() - last > 9000000000L) reset();
            send(BEAT, "receiver-0", "PING", null);
            send(RECEIVER, "receiver-0", "GET_STATUS", null);
            if (!target.isEmpty()) send(MEDIA, target, "GET_STATUS", null);
          },
          0,
          2,
          TimeUnit.SECONDS);
      while (!closed) {
        int n = input.readInt();
        if (n <= 0 || n > 65536) throw new IOException();
        byte[] b = new byte[n];
        input.readFully(b);
        Msg msg = new Msg(b);
        JSONObject body = new JSONObject(msg.string(6));
        queue.execute(() -> handle(msg.string(2), msg.string(4), body));
      }
    } catch (Exception ignored) {
    } finally {
      close();
    }
  }

  void send(String ns, String to, String type, JSONObject data) {
    if (closed) return;
    try {
      JSONObject json = data == null ? new JSONObject() : data;
      json.put("type", type).put("requestId", ++request);
      byte[] payload =
          cat(
              num(1, 0),
              text(2, "sender-0"),
              text(3, to),
              text(4, ns),
              num(5, 0),
              text(6, json.toString()));
      DataOutputStream out = new DataOutputStream(socket.getOutputStream());
      out.writeInt(payload.length);
      out.write(payload);
      out.flush();
    } catch (Exception e) {
      close();
    }
  }

  void attach(String to) {
    try {
      send(NS + "tp.connection", to, "CONNECT", new JSONObject().put("origin", new JSONObject()));
    } catch (JSONException ignored) {
    }
  }

  boolean accepts(String app) {
    if (closed || app.contains("launcher")) return false;
    if (app.equals("com.google.android.youtube.tv")) return "YouTube".equals(name);
    if (app.equals("com.netflix.ninja")) return "Netflix".equals(name);
    return app.isEmpty() || app.equals("com.google.android.apps.mediashell");
  }

  void handle(String from, String ns, JSONObject json) {
    if (closed) return;
    String type = json.optString("type");
    if (BEAT.equals(ns) && "PING".equals(type)) send(ns, from, "PONG", null);
    if ((NS + "tp.connection").equals(ns) && "CLOSE".equals(type) && from.equals(target)) {
      leaveYouTube();
      target = "";
      reset();
      return;
    }
    if (RECEIVER.equals(ns) && "receiver-0".equals(from) && "RECEIVER_STATUS".equals(type)) {
      JSONObject receiver = json.optJSONObject("status");
      JSONArray apps = receiver == null ? null : receiver.optJSONArray("applications");
      JSONObject app = null;
      if (apps != null)
        for (int i = 0; i < apps.length() && app == null; i++) {
          JSONObject candidate = apps.optJSONObject(i);
          JSONArray channels = candidate == null ? null : candidate.optJSONArray("namespaces");
          if (channels != null)
            for (int k = 0; k < channels.length(); k++) {
              JSONObject n = channels.optJSONObject(k);
              if (n != null && MEDIA.equals(n.optString("name"))) {
                app = candidate;
                break;
              }
            }
        }
      String next = app == null ? "" : app.optString("transportId");
      if (!target.equals(next)) {
        leaveYouTube();
        reset();
        target = next;
        name = app == null ? "" : app.optString("displayName");
        if (app != null && "YouTube".equals(name) && app.optJSONArray("namespaces") != null) {
          JSONArray namespaces = app.optJSONArray("namespaces");
          for (int i = 0; i < namespaces.length(); i++) {
            JSONObject n = namespaces.optJSONObject(i);
            if (n != null && YT.equals(n.optString("name"))) youtube = true;
          }
        }
        r.notifyUI();
        if (!next.isEmpty()) {
          attach(next);
          send(MEDIA, next, "GET_STATUS", null);
        }
      }
    }
    if (YT.equals(ns) && from.equals(target) && "mdxSessionStatus".equals(type)) {
      Lounge lounge = screenHandler;
      JSONObject data = json.optJSONObject("data");
      if (lounge != null && data != null) lounge.screen(data.optString("screenId", ""));
    }
    if (MEDIA.equals(ns) && from.equals(target) && "MEDIA_STATUS".equals(type) && accepts(r.app)) {
      JSONArray entries = json.optJSONArray("status");
      JSONObject item = entries == null ? null : entries.optJSONObject(0);
      if (item == null) {
        reset();
        return;
      }
      String state = item.optString("playerState");
      if (!"PLAYING".equals(state) && !"PAUSED".equals(state)) {
        reset();
        return;
      }
      int next = item.optInt("mediaSessionId");
      if (next != session) {
        reset();
        session = next;
      }
      JSONObject data = item.optJSONObject("media");
      double length = mediaLength;
      if (data != null) {
        JSONObject meta = data.optJSONObject("metadata");
        title = meta == null ? "" : meta.optString("title", "");
        length = "BUFFERED".equals(data.optString("streamType")) ? data.optDouble("duration") : 0;
      }
      double position = item.optDouble("currentTime");
      if ((item.optInt("supportedMediaCommands") & 2) == 0
          || session <= 0
          || item.has("breakStatus")
          || !Double.isFinite(position)
          || position < 0
          || !Double.isFinite(length)
          || position > length
          || length > 31536000) length = 0;
      mediaLength = length;
      duration = (int) length;
      seconds = Math.max(0, (int) position);
      playing = "PLAYING".equals(state);
      last = System.nanoTime();
      r.notifyUI();
    }
  }

  void seek(int value, int expected, String transport) {
    if (closed) return;
    try {
      queue.execute(
          () -> {
            if (!target.equals(transport)
                || expected != session
                || duration <= 0
                || playing == null
                || !accepts(r.app)
                || target.isEmpty()) return;
            try {
              send(
                  MEDIA,
                  target,
                  "SEEK",
                  new JSONObject()
                      .put("mediaSessionId", session)
                      .put("currentTime", Math.max(0, Math.min(duration, value)))
                      .put("resumeState", playing ? "PLAYBACK_START" : "PLAYBACK_PAUSE"));
            } catch (JSONException ignored) {
            }
          });
    } catch (RejectedExecutionException ignored) {
    }
  }

  void reset() {
    playing = null;
    duration = 0;
    mediaLength = 0;
    last = 0;
    title = "";
    session = 0;
    r.notifyUI();
  }

  synchronized void close() {
    if (closed) return;
    closed = true;
    queue.shutdownNow();
    r.castClosed(this);
    leaveYouTube();
    reset();
    if (socket != null)
      new Thread(
              () -> {
                try {
                  socket.close();
                } catch (IOException ignored) {
                }
              })
          .start();
  }
}
