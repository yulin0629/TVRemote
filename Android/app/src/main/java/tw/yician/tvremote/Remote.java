package tw.yician.tvremote;

import static tw.yician.tvremote.Wire.*;

import android.content.SharedPreferences;
import android.media.*;
import android.os.*;
import java.io.*;
import java.security.interfaces.RSAPublicKey;
import java.util.*;
import java.util.concurrent.*;
import javax.net.ssl.SSLSocket;

/** One owner per connection. Old sessions cannot write to a newly selected device. */
final class Remote {
  static final class TV {
    final String name, host, id, pin;
    final boolean samsung;
    final int port;

    TV(String name, String host, int port) {
      this.name = name;
      this.host = host;
      this.port = port;
      this.id = name;
      this.samsung = false;
      this.pin = null;
    }

    TV(String name, String host, String id, String pin) {
      this.name = name;
      this.host = host;
      this.id = id;
      this.pin = pin;
      this.port = 8002;
      this.samsung = true;
    }

    String slot() {
      return (samsung ? "tizen." : "tv.") + id + ".";
    }

    String roomKey() {
      return (samsung ? "samsung-room." : "room.") + id;
    }

    String key() {
      return (samsung ? "s:" : "g:") + id;
    }
  }

  interface Listener {
    void refresh(Remote r);

    void showKeyboard(Remote r, String app);
  }

  volatile TV tv;
  private volatile Samsung samsung;
  private final SharedPreferences prefs;
  private final Listener ui;
  private final Handler main = new Handler(Looper.getMainLooper());
  private final ExecutorService writer = Executors.newSingleThreadExecutor();
  private final BlockingQueue<String> codes = new ArrayBlockingQueue<>(1);
  volatile boolean online, asking, closed, listening, pending;
  volatile String status = "連線中", app = "";
  volatile int features, level = -1, max = -1, muted = -1;
  private volatile int ime, field;
  private volatile SSLSocket socket;
  private volatile DataOutputStream out;
  private DataInputStream in;
  private Identity identity;
  private String slot;
  private final Events log;
  private volatile int voiceId = -1;
  volatile boolean volumeUnavailable, finishing;
  private volatile boolean acknowledged, cancelled;
  private int requestGeneration;
  final Motion.Timing timing = new Motion.Timing();
  private long configuredAt;

  volatile Cast cast;

  Remote(TV tv, SharedPreferences prefs, Listener ui, Events log) {
    this.tv = tv;
    this.prefs = prefs;
    this.ui = ui;
    this.log = log;
    slot = tv.slot();
  }

  boolean matches(TV target) {
    TV current = tv;
    return current.key().equals(target.key())
        || (current.samsung && current.id.isEmpty() && target.samsung && current.host.equals(target.host));
  }

  void start(boolean renew) {
    new Thread(() -> run(renew), "TVRemote connection").start();
  }

  void attachCast(String id) {
    if (tv.samsung || !online || closed || id == null || cast != null) return;
    cast = new Cast(this, id);
    cast.start();
  }

  void notifyUI() {
    main.post(() -> ui.refresh(this));
  }

  private void state(String message) {
    status = message;
    log.add(message);
    notifyUI();
  }

  private void run(boolean renew) {
    if (tv.samsung) {
      runSamsung(renew);
      return;
    }
    String saved = prefs.getString(slot + "key", null), pin = prefs.getString(slot + "pin", null);
    String temp = null;
    try {
      if (saved == null || pin == null || renew) {
        state("要求配對中");
        identity = new Identity(null, null);
        temp = identity.alias;
        connect(6467);
        pair();
        pin = Identity.fingerprint(identity.peer);
        synchronized (this) {
          if (closed) return;
          if (!prefs.edit().putString(slot + "key", temp).putString(slot + "pin", pin).commit())
            throw new IOException();
        }
        Identity.discard(saved);
        saved = temp;
        temp = null;
        socket.close();
        state("配對成功，正在連線");
      }
      identity = new Identity(saved, pin);
      connect(tv.port);
      while (!closed) {
        Msg msg = frame(in);
        if (!closed) handle(msg);
      }
    } catch (Exception e) {
      if (!closed)
        fail(
            identity != null && identity.changed
                ? "電視身分變更，請確認後重新配對"
                : (asking || temp != null ? "配對失敗，請確認電視有顯示配對碼" : "連線中斷，請檢查 Wi-Fi 或重新配對"));
    } finally {
      Identity.discard(temp);
    }
  }

  private void runSamsung(boolean renew) {
    try {
      boolean savedOnly = tv.pin == null && !tv.id.isEmpty() && !renew;
      TV identified = Samsung.identify(tv.host);
      if (!tv.id.isEmpty() && !identified.id.equals(tv.id))
        throw new java.security.cert.CertificateException();
      if (closed) return;
      tv = identified;
      slot = tv.slot();
      Samsung client =
          Samsung.open(
              tv,
              prefs,
              renew,
              savedOnly,
              new Samsung.Listener() {
                public void connected(String sealed) throws IOException {
                  features = 2 | 64;
                  remember(sealed);
                }

                public void failed(String reason) {
                  fail(reason);
                }
              });
      synchronized (this) {
        if (closed) return;
        samsung = client;
        if (renew || !prefs.contains(slot + "token")) state("請在三星電視上允許 TVRemote");
        client.connect();
      }
      main.postDelayed(
          () -> {
            if (!closed && !online) fail("三星電視連線逾時，請重新配對");
          },
          60000);
    } catch (java.security.cert.CertificateException e) {
      fail("電視身分變更，請確認後重新配對");
    } catch (Exception e) {
      fail("請確認三星電視支援加密遙控及 IP 位址正確");
    }
  }

  private void connect(int port) throws Exception {
    if (closed) throw new IOException();
    SSLSocket s = identity.socket(tv.host, port);
    socket = s;
    if (closed) {
      s.close();
      throw new IOException();
    }
    in = new DataInputStream(s.getInputStream());
    out = new DataOutputStream(s.getOutputStream());
  }

  private void exchange(byte[] data, int expected) throws IOException {
    write(data);
    Msg m = frame(in);
    if (m.get(1) != 2 || m.get(2) != 200 || !m.has(expected)) throw new IOException();
  }

  private void pair() throws Exception {
    byte[] mode = bytes(1, cat(num(1, 3), num(2, 6)));
    exchange(Wire.pair(10, cat(text(1, "atvremote"), text(2, "TVRemote"))), 11);
    exchange(Wire.pair(20, cat(mode, num(3, 1))), 20);
    exchange(Wire.pair(30, cat(mode, num(2, 1))), 31);
    asking = true;
    state("請輸入電視上的 6 碼");
    for (int t = 0; t < 120 && !closed; t++) {
      String code = codes.poll(1, TimeUnit.SECONDS);
      if (code == null) continue;
      if (closed) break;
      byte[] digest =
          proof(
              (RSAPublicKey) identity.client.getPublicKey(),
              (RSAPublicKey) identity.peer.getPublicKey(),
              code);
      if (digest == null) {
        state("配對碼不符，請重新輸入");
        continue;
      }
      exchange(digest, 41);
      asking = false;
      return;
    }
    throw new IOException();
  }

  void submit(String code) {
    if (asking) codes.offer(code);
  }

  private void write(byte[] data) throws IOException {
    if (closed) throw new IOException();
    out.write(cat(var(data.length), data));
    out.flush();
  }

  private void send(byte[] data, String action) {
    if (closed) return;
    try {
      writer.execute(
          () -> {
            if (closed) return;
            try {
              write(data);
              if (action != null) log.add("手機已送出 · " + action);
            } catch (IOException e) {
              fail("傳送失敗，請重新連線");
            }
          });
    } catch (RejectedExecutionException ignored) {
    }
  }

  private void handle(Msg m) throws Exception {
    if (m.has(1)) {
      features = m.child(1).get(1) & 623;
      if ((features & 2) == 0) {
        fail("不支援遙控按鍵");
        return;
      }
      byte[] device = cat(num(3, 1), text(4, "1"), text(5, "atvremote"), text(6, "1.0.0"));
      configuredAt = SystemClock.elapsedRealtime();
      send(bytes(1, cat(num(1, features), bytes(2, device))), null);
    }
    if (m.has(2)) send(bytes(2, num(1, features)), null);
    if (m.has(8)) send(bytes(9, num(1, m.child(8).get(1))), null);
    if (m.has(3)) state("電視拒絕操作");
    if (m.has(20)) {
      Msg info = m.child(20).child(1);
      if (info.has(12)) app = info.string(12);
      ime = info.get(1);
      field = m.child(20).child(2).get(1);
      notifyUI();
    }
    if (m.has(21)) {
      if (ime == 0) ime = m.child(21).get(1);
      if (field == 0) field = m.child(21).get(2);
    }
    if (m.has(22) && m.child(22).has(2) && online && (features & 4) != 0) {
      field = m.child(22).child(2).get(1);
      String owner = app;
      main.post(() -> ui.showKeyboard(this, owner));
    }
    if (m.has(50)) {
      Msg v = m.child(50);
      max = v.get(6);
      level = v.get(7);
      volumeUnavailable = fixedVolume(v);
      muted = volumeUnavailable ? -1 : v.get(8);
      if (max <= 0 || max > 99999 || level < 0 || level > max) max = level = -1;
      timing.reported(level, SystemClock.elapsedRealtime());
      log.add(volume());
      notifyUI();
    }
    if (m.has(40) && !online && (features & 2) != 0) {
      socket.setSoTimeout(0);
      if (configuredAt > 0) timing.startupDelay = SystemClock.elapsedRealtime() - configuredAt;
      remember(null);
    }
    if (m.has(30) && pending && online) {
      int id = m.child(30).get(1);
      main.post(
          () -> {
            if (!closed && pending && online) startAudio(id);
          });
    }
    int ack = voiceAck(m);
    if (ack >= 0 && ack == voiceId) {
      acknowledged = true;
      listening = false;
      finishing = true;
      notifyUI();
    }
    if (m.has(32) && m.child(32).get(1) == voiceId) stopVoice();
  }

  String volume() {
    return "電視回報 · 音量 "
        + (max > 0 ? level + "/" + max : "未知")
        + (muted == 1 ? "，靜音" : muted == 0 ? "，未靜音" : "");
  }

  void press(int code, String label) {
    if (!online) return;
    if (code == 24 || code == 25) timing.adjusting(code, level, SystemClock.elapsedRealtime());
    log.add("點按 · " + label);
    if (tv.samsung) {
      try {
        samsung.press(code);
        log.add("手機已送出 · " + label);
      } catch (Exception e) {
        fail("傳送失敗，請重新連線");
      }
      return;
    }
    send(key(code), label);
  }

  void enter(String value) {
    if (!online || value.isEmpty() || value.length() > 2048 || (features & 4) == 0) return;
    log.add("使用鍵盤傳送文字");
    send(edit(ime, field, value), null);
  }

  void launch(String url) {
    if (!online || (features & 512) == 0) return;
    log.add("使用 App 捷徑");
    send(bytes(90, text(1, url)), null);
  }

  void requestVoice() {
    if (!online || closed || pending || listening || voiceId != -1 || (features & 8) == 0) return;
    int generation = ++requestGeneration;
    status = "已連線";
    pending = true;
    notifyUI();
    send(key(84), null);
    main.postDelayed(
        () -> {
          if (generation == requestGeneration && pending) {
            pending = false;
            state("語音助理未回應");
          }
        },
        5000);
  }

  private void startAudio(int id) {
    if (id < 0 || voiceId != -1) return;
    pending = false;
    cancelled = acknowledged = finishing = false;
    listening = true;
    voiceId = id;
    notifyUI();
    new Thread(
            () -> {
              AudioRecord mic = null;
              byte[] header = num(1, id);
              try {
                int channel = AudioFormat.CHANNEL_IN_MONO,
                    encoding = AudioFormat.ENCODING_PCM_16BIT;
                mic =
                    new AudioRecord(
                        MediaRecorder.AudioSource.VOICE_RECOGNITION,
                        8000,
                        channel,
                        encoding,
                        Math.max(32768, AudioRecord.getMinBufferSize(8000, channel, encoding)));
                if (!listening || closed) return;
                mic.startRecording();
                send(bytes(30, header), null);
                byte[] buffer = new byte[VOICE_BYTES];
                int count = 0;
                long limit = SystemClock.elapsedRealtime() + 10000;
                while (listening && !closed && SystemClock.elapsedRealtime() < limit) {
                  int n = mic.read(buffer, count, Math.min(1600, buffer.length - count));
                  if (!listening || closed) break;
                  if (n <= 0) throw new IOException();
                  count += n;
                  if (count == buffer.length) {
                    send(bytes(31, cat(header, bytes(2, buffer))), null);
                    count = 0;
                  }
                }
                mic.release();
                mic = null;
                if (closed || cancelled) return;
                finishVoice();
                if (!acknowledged && count > 0) {
                  Arrays.fill(buffer, count, buffer.length, (byte) 0);
                  send(bytes(31, cat(header, bytes(2, buffer))), null);
                }
                // Preserve the session after releasing the microphone. The end packet
                // cancels recognition if it precedes the TV's end-of-speech signal.
                byte[] silence = bytes(31, cat(header, bytes(2, new byte[VOICE_BYTES])));
                for (int i = 0; i < 4 && !acknowledged; i++) {
                  if (!waitVoice(1280, true)) return;
                  if (i < 3 && !acknowledged) send(silence, null);
                }
                if (acknowledged) waitVoice(3000, false);
                else if (!closed && !cancelled) state("語音未確認，請再試一次");
              } catch (Exception e) {
                if (!closed) state("麥克風無法使用");
              } finally {
                if (mic != null) mic.release();
                if (!closed) send(bytes(32, header), null);
                listening = finishing = false;
                voiceId = -1;
                notifyUI();
              }
            },
            "TVRemote voice")
        .start();
  }

  private boolean waitVoice(int milliseconds, boolean untilAck) throws InterruptedException {
    long deadline = SystemClock.elapsedRealtime() + milliseconds;
    while (!closed && !cancelled && SystemClock.elapsedRealtime() < deadline) {
      if (untilAck && acknowledged) break;
      Thread.sleep(40);
    }
    return !closed && !cancelled;
  }

  void finishVoice() {
    finishing = true;
    listening = false;
    notifyUI();
  }

  void stopVoice() {
    cancelled = true;
    pending = false;
    finishing = false;
    listening = false;
    notifyUI();
  }

  // Serialize writes with close so late callbacks cannot recreate a forgotten pairing.
  private synchronized void remember(String sealed) throws IOException {
    if (closed) return;
    SharedPreferences.Editor edit =
        prefs.edit()
            .putString("last", tv.key())
            .putBoolean("typedLast", true)
            .putLong(slot + "seen", System.currentTimeMillis())
            .putString(slot + "addr", tv.host);
    if (tv.samsung) edit.putString(slot + "name", tv.name);
    else edit.putInt(slot + "port", tv.port);
    if (sealed != null) {
      if (!edit.putString(slot + "pin", tv.pin).putString(slot + "token", sealed).commit())
        throw new IOException();
    } else edit.apply();
    online = true;
    state("已連線");
  }

  private void fail(String message) {
    if (!closed) {
      close();
      state(message);
    }
  }

  synchronized void close() {
    closed = true;
    if (samsung != null) samsung.stop();
    asking = false;
    online = false;
    pending = false;
    listening = false;
    if (cast != null) cast.close();
    writer.shutdownNow();
    codes.offer("");
    SSLSocket s = socket;
    if (s != null)
      new Thread(
              () -> {
                try {
                  s.close();
                } catch (IOException ignored) {
                }
              })
          .start();
  }
}
