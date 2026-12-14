package tw.yician.tvremote;

import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.cert.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.*;
import org.java_websocket.client.WebSocketClient;
import org.java_websocket.drafts.Draft_6455;
import org.java_websocket.handshake.ServerHandshake;
import org.json.JSONObject;

/** A Tizen session uses TV-side approval and a token, never an Android TV client key. */
final class Samsung extends WebSocketClient {
  interface Listener {
    void connected();

    void failed(String reason);
  }

  private static final String SLOT = "tvremote.samsung.aes";
  private final Listener listener;
  private final SharedPreferences prefs;
  private final String slot, pin, previous;
  private boolean ready;
  private volatile boolean stopped;

  static boolean local(String host) {
    if (!host.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}")) return false;
    for (String p : host.split("\\."))
      if (Integer.parseInt(p) > 255 || (p.length() > 1 && p.startsWith("0"))) return false;
    return host.startsWith("192.168.")
        || host.startsWith("10.")
        || host.startsWith("169.254.")
        || host.matches("172\\.(1[6-9]|2[0-9]|3[01])\\..*");
  }

  private static final class Trust implements X509TrustManager {
    final String expected;
    volatile String actual;

    Trust(String expected) {
      this.expected = expected;
    }

    public void checkServerTrusted(X509Certificate[] chain, String auth)
        throws CertificateException {
      if (chain == null || chain.length == 0) throw new CertificateException();
      actual = Identity.fingerprint(chain[0]);
      if (expected != null && !expected.equals(actual)) throw new CertificateException();
    }

    public void checkClientTrusted(X509Certificate[] chain, String auth)
        throws CertificateException {
      throw new CertificateException();
    }

    public X509Certificate[] getAcceptedIssuers() {
      return new X509Certificate[0];
    }

    SSLSocketFactory factory() throws GeneralSecurityException {
      SSLContext ctx = SSLContext.getInstance("TLS");
      ctx.init(null, new TrustManager[] {this}, null);
      return ctx.getSocketFactory();
    }
  }

  static Remote.TV identify(String host) throws Exception {
    if (!local(host)) throw new IOException();
    Trust trust = new Trust(null);
    HttpsURLConnection c =
        (HttpsURLConnection)
            new URL("https://" + host + ":8002/api/v2/").openConnection(Proxy.NO_PROXY);
    c.setInstanceFollowRedirects(false);
    c.setUseCaches(false);
    c.setConnectTimeout(4000);
    c.setReadTimeout(4000);
    c.setSSLSocketFactory(trust.factory());
    c.setHostnameVerifier((name, session) -> host.equals(name) && trust.actual != null);
    try {
      if (c.getResponseCode() != 200 || trust.actual == null) throw new IOException();
      try (InputStream in = c.getInputStream()) {
        ByteArrayOutputStream data = new ByteArrayOutputStream();
        byte[] buffer = new byte[4096];
        int n;
        while ((n = in.read(buffer)) != -1) {
          if (data.size() + n > 65536) throw new IOException();
          data.write(buffer, 0, n);
        }
        JSONObject info = new JSONObject(data.toString("UTF-8"));
        JSONObject device = info.getJSONObject("device"),
            support = new JSONObject(info.getString("isSupport"));
        if (!device.optString("OS").equals("Tizen")
            || !support.optBoolean("remote_available")
            || !support.optBoolean("remote_fourDirections")
            || !device.optBoolean("TokenAuthSupport", support.optBoolean("TokenAuthSupport")))
          throw new IOException();
        String id = device.optString("duid", info.optString("id")).replaceFirst("^uuid:", "");
        if (id.length() != 36 || !UUID.fromString(id).toString().equalsIgnoreCase(id))
          throw new IOException();
        String name =
            device.optString("name", info.optString("name")).replaceAll("\\s+", " ").trim();
        if (name.isEmpty() || name.length() > 80) name = "Samsung TV";
        return new Remote.TV(name, host, "samsung:" + id.toLowerCase(Locale.ROOT), trust.actual);
      }
    } finally {
      c.disconnect();
    }
  }

  // Keep the token encrypted under a non-exportable Android Keystore key. Binding it to
  // both the TV identifier and certificate prevents preference records being swapped.
  private static synchronized SecretKey key(boolean create) throws Exception {
    KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
    ks.load(null);
    SecretKey existing = (SecretKey) ks.getKey(SLOT, null);
    if (existing != null) return existing;
    if (!create) throw new GeneralSecurityException();
    KeyGenerator g = KeyGenerator.getInstance("AES", "AndroidKeyStore");
    g.init(
        new KeyGenParameterSpec.Builder(
                SLOT, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build());
    return g.generateKey();
  }

  private static String crypt(String slot, String pin, String value, boolean encrypt)
      throws Exception {
    Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
    byte[] input =
        encrypt ? value.getBytes(StandardCharsets.UTF_8) : Base64.decode(value, Base64.NO_WRAP);
    if (encrypt) cipher.init(Cipher.ENCRYPT_MODE, key(true));
    else cipher.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, input, 0, 12));
    cipher.updateAAD((slot + "|" + pin).getBytes(StandardCharsets.UTF_8));
    if (!encrypt)
      return new String(cipher.doFinal(input, 12, input.length - 12), StandardCharsets.UTF_8);
    if (cipher.getIV().length != 12) throw new GeneralSecurityException();
    return Base64.encodeToString(Wire.cat(cipher.getIV(), cipher.doFinal(input)), Base64.NO_WRAP);
  }

  static Samsung open(
      Remote.TV tv, SharedPreferences prefs, boolean renew, boolean savedOnly, Listener listener)
      throws Exception {
    String slot = tv.slot(), pin = prefs.getString(slot + "pin", null), token = null;
    if (!renew && pin != null) {
      if (!pin.equals(tv.pin)) throw new CertificateException();
      token = crypt(slot, pin, prefs.getString(slot + "token", ""), false);
      if (!token.matches("[0-9]{1,256}")) throw new IOException();
    }
    if (token == null && savedOnly) throw new IOException();
    return new Samsung(tv, prefs, token, listener);
  }

  private Samsung(Remote.TV tv, SharedPreferences prefs, String token, Listener listener)
      throws Exception {
    super(
        new URI(
            "wss://"
                + tv.host
                + ":8002/api/v2/channels/samsung.remote.control?name=VFZSZW1vdGU="
                + (token == null ? "" : "&token=" + token)),
        new Draft_6455(Collections.emptyList(), 65536),
        null,
        6000);
    this.listener = listener;
    this.prefs = prefs;
    slot = tv.slot();
    pin = Objects.requireNonNull(tv.pin);
    previous = token;
    setSocketFactory(new Trust(pin).factory());
    setConnectionLostTimeout(25);
  }

  // The exact certificate seen at the verified TV endpoint replaces public DNS trust.
  protected void onSetSSLParameters(SSLParameters params) {
    params.setEndpointIdentificationAlgorithm(null);
  }

  public void onOpen(ServerHandshake response) {}

  public void onClose(int code, String reason, boolean remote) {
    listener.failed("三星電視連線已中斷");
  }

  public void onError(Exception e) {
    listener.failed("無法連線至三星電視，請檢查網路與電視授權");
  }

  public synchronized void onMessage(String text) {
    if (stopped) return;
    try {
      JSONObject m = new JSONObject(text);
      String event = m.getString("event");
      if (event.equals("ms.channel.connect") && !ready) {
        JSONObject data = m.optJSONObject("data");
        String token = data == null ? previous : data.optString("token", previous);
        if (token == null || !token.matches("[0-9]{1,256}")) throw new IOException();
        if (!token.equals(previous)) {
          String sealed = crypt(slot, pin, token, true);
          if (!prefs.edit().putString(slot + "pin", pin).putString(slot + "token", sealed).commit())
            throw new IOException();
        }
        ready = true;
        listener.connected();
      } else if (event.equalsIgnoreCase("ms.channel.timeout")
          || event.equals("ms.channel.unauthorized")) {
        listener.failed("三星電視未允許連線，請選擇重新配對");
      } else if (event.equals("ms.error")) listener.failed("三星電視拒絕操作");
    } catch (Exception e) {
      listener.failed("三星電視授權失敗，請重新配對");
    }
  }

  void stop() {
    stopped = true;
    close();
  }

  void press(int key) throws Exception {
    String name;
    switch (key) {
      case 3:
        name = "HOME";
        break;
      case 4:
        name = "RETURN";
        break;
      case 19:
        name = "UP";
        break;
      case 20:
        name = "DOWN";
        break;
      case 21:
        name = "LEFT";
        break;
      case 22:
        name = "RIGHT";
        break;
      case 23:
        name = "ENTER";
        break;
      case 24:
        name = "VOLUP";
        break;
      case 25:
        name = "VOLDOWN";
        break;
      case 164:
        name = "MUTE";
        break;
      case 178:
        name = "SOURCE";
        break;
      case 126:
        name = "PLAY";
        break;
      case 127:
        name = "PAUSE";
        break;
      case 89:
        name = "REWIND";
        break;
      case 90:
        name = "FF";
        break;
      default:
        throw new IOException();
    }
    JSONObject params =
        new JSONObject()
            .put("Cmd", "Click")
            .put("DataOfCmd", "KEY_" + name)
            .put("Option", "false")
            .put("TypeOfRemote", "SendRemoteKey");
    send(new JSONObject().put("method", "ms.remote.control").put("params", params).toString());
  }
}
