package tw.yician.tvremote;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;
import java.math.BigInteger;
import java.net.*;
import java.security.*;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.security.interfaces.RSAPublicKey;
import java.util.*;
import javax.net.ssl.*;
import javax.security.auth.x500.X500Principal;

/** Each TV has a separate non-exportable private key. Bind the first TLS peer by pairing code. */
final class Identity extends X509ExtendedKeyManager implements X509TrustManager {
  final String alias;
  final X509Certificate client;
  final PrivateKey privateKey;
  final String pin;
  volatile X509Certificate peer;
  volatile boolean changed;

  static KeyStore store() throws Exception {
    KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
    ks.load(null);
    return ks;
  }

  static void remove(String alias) throws Exception {
    if (alias == null) return;
    if (!alias.matches("tvremote[.][0-9a-f-]{36}")) throw new KeyStoreException();
    store().deleteEntry(alias);
  }

  static void discard(String alias) {
    try {
      remove(alias);
    } catch (Exception ignored) {
    }
  }

  Identity(String existing, String pin) throws Exception {
    this.pin = pin;
    if (existing == null) {
      alias = "tvremote." + UUID.randomUUID();
      KeyPairGenerator k = KeyPairGenerator.getInstance("RSA", "AndroidKeyStore");
      k.initialize(
          new KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
              .setKeySize(2048)
              .setCertificateSubject(new X500Principal("CN=TVRemote"))
              .setCertificateSerialNumber(new BigInteger(120, new SecureRandom()).setBit(0))
              .setCertificateNotAfter(new Date(System.currentTimeMillis() + 315360000000L))
              // Conscrypt supplies an already padded digest for TLS client authentication.
              .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
              .setSignaturePaddings(
                  KeyProperties.SIGNATURE_PADDING_RSA_PKCS1,
                  KeyProperties.SIGNATURE_PADDING_RSA_PSS)
              .setDigests(
                  KeyProperties.DIGEST_SHA256,
                  KeyProperties.DIGEST_SHA384,
                  KeyProperties.DIGEST_SHA512,
                  KeyProperties.DIGEST_NONE)
              .build());
      k.generateKeyPair();
    } else {
      alias = existing;
    }
    KeyStore ks = store();
    client = (X509Certificate) ks.getCertificate(alias);
    privateKey = (PrivateKey) ks.getKey(alias, null);
    if (client == null || privateKey == null) throw new KeyStoreException();
  }

  static String fingerprint(X509Certificate cert) throws CertificateException {
    try {
      return Base64.encodeToString(
          MessageDigest.getInstance("SHA-256").digest(cert.getEncoded()), Base64.NO_WRAP);
    } catch (GeneralSecurityException e) {
      throw new CertificateException(e);
    }
  }

  SSLSocket socket(String host, int port) throws Exception {
    if (pin == null && port != 6467) throw new CertificateException();
    SSLContext ctx = SSLContext.getInstance("TLS");
    ctx.init(new KeyManager[] {this}, new TrustManager[] {this}, null);
    SSLSocket s = (SSLSocket) ctx.getSocketFactory().createSocket();
    s.setEnabledProtocols(new String[] {"TLSv1.2"});
    try {
      s.connect(new InetSocketAddress(host, port), 7000);
      s.setTcpNoDelay(true);
      s.setKeepAlive(true);
      s.setSoTimeout(10000);
      s.startHandshake();
      return s;
    } catch (Exception e) {
      s.close();
      throw e;
    }
  }

  public void checkServerTrusted(X509Certificate[] chain, String auth) throws CertificateException {
    if (chain.length == 0 || !(chain[0].getPublicKey() instanceof RSAPublicKey))
      throw new CertificateException();
    if (pin != null && !pin.equals(fingerprint(chain[0]))) {
      changed = true;
      throw new CertificateException("pin");
    }
    peer = chain[0];
  }

  public void checkClientTrusted(X509Certificate[] c, String auth) throws CertificateException {
    throw new CertificateException();
  }

  public X509Certificate[] getAcceptedIssuers() {
    return new X509Certificate[0];
  }

  public String chooseClientAlias(String[] t, Principal[] p, Socket s) {
    return alias;
  }

  public String chooseEngineClientAlias(String[] t, Principal[] p, SSLEngine e) {
    return alias;
  }

  public String[] getClientAliases(String t, Principal[] p) {
    return new String[] {alias};
  }

  public String[] getServerAliases(String t, Principal[] p) {
    return null;
  }

  public String chooseServerAlias(String t, Principal[] p, Socket s) {
    return null;
  }

  public PrivateKey getPrivateKey(String a) {
    return alias.equals(a) ? privateKey : null;
  }

  public X509Certificate[] getCertificateChain(String a) {
    return alias.equals(a) ? new X509Certificate[] {client} : null;
  }
}
