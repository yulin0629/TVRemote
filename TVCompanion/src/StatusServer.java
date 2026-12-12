package org.tvremote.companion;

import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.os.SystemClock;
import android.util.Base64;
import java.io.BufferedOutputStream;
import java.io.Closeable;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.math.BigInteger;
import java.net.Socket;
import java.net.ServerSocket;
import java.security.KeyPairGenerator;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.security.spec.ECGenParameterSpec;
import java.util.Collections;
import java.util.Date;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocket;
import javax.security.auth.x500.X500Principal;

final class StatusServer extends Thread {
    private static final String ALIAS = "status-tls-v1";
    private final SharedPreferences peers;
    private final Set<Socket> sockets = Collections.newSetFromMap(new ConcurrentHashMap<>());
    private final ThreadPoolExecutor readers = new ThreadPoolExecutor(0, 6, 15, TimeUnit.SECONDS,
            new SynchronousQueue<>());
    private volatile boolean stopped;
    private volatile ServerSocket listener;
    interface Command {
        void perform(StatusServer sender, String key, int session, int action, long value);
    }
    private final Command command;
    private NowPlaying state = NowPlaying.idle();
    private static byte[] challenge;
    private static Runnable onPaired;
    private static long expires;
    private static int tries;

    StatusServer(SharedPreferences peers, Command command) {
        this.peers = peers;
        this.command = command;
    }

    boolean authorized(String key) { return !stopped && peers.getBoolean(key, false); }

    static synchronized String beginPairing(Runnable confirmed) {
        String code = String.format(java.util.Locale.ROOT, "%06d", new SecureRandom().nextInt(1000000));
        challenge = code.getBytes(java.nio.charset.StandardCharsets.US_ASCII);
        onPaired = confirmed;
        tries = 5;
        expires = SystemClock.elapsedRealtime() + 120000;
        return code;
    }

    static synchronized void endPairing() {
        challenge = null;
        onPaired = null;
    }

    private static synchronized boolean accept(byte[] code, SharedPreferences peers, String key) {
        if (challenge == null || SystemClock.elapsedRealtime() >= expires || tries <= 0) return false;
        tries--;
        if (!MessageDigest.isEqual(code, challenge) || !peers.edit().putBoolean(key, true).commit()) return false;
        onPaired.run();
        endPairing();
        return true;
    }

    private static SSLContext context() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (!store.containsAlias(ALIAS)) {
            KeyPairGenerator g = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore");
            g.initialize(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN | KeyProperties.PURPOSE_VERIFY)
                    .setAlgorithmParameterSpec(new ECGenParameterSpec("secp256r1"))
                    // Conscrypt hands the pre-hashed TLS handshake to the Keystore ECDSA signer.
                    .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256,
                            KeyProperties.DIGEST_SHA384, KeyProperties.DIGEST_SHA512)
                    .setCertificateSubject(new X500Principal("CN=TVRemote"))
                    .setCertificateSerialNumber(BigInteger.ONE)
                    .setCertificateNotAfter(new Date(System.currentTimeMillis() + 315360000000L)).build());
            g.generateKeyPair();
        }
        KeyManagerFactory keys = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        keys.init(store, null);
        SSLContext tls = SSLContext.getInstance("TLS");
        tls.init(keys.getKeyManagers(), null, null);
        return tls;
    }

    @Override public void run() {
        try (ServerSocket server = context().getServerSocketFactory().createServerSocket(7961, 6)) {
            listener = server;
            while (!stopped) {
                SSLSocket socket = (SSLSocket)server.accept();
                sockets.add(socket);
                try {
                    readers.execute(() -> serve(socket));
                } catch (java.util.concurrent.RejectedExecutionException e) {
                    sockets.remove(socket);
                    close(socket);
                }
            }
        } catch (Exception e) {
            if (!stopped) android.util.Log.e("TVRemote", "Status unavailable: " + e.getClass().getSimpleName());
        } finally { shutdown(); }
    }

    // Modes 1 and 2 keep the original one-byte, read-only stream for older clients.
    private void serve(SSLSocket socket) {
        try (SSLSocket client = socket) {
            client.setSoTimeout(7000);
            client.setEnabledProtocols(new String[]{"TLSv1.2"});
            client.startHandshake();
            DataInputStream input = new DataInputStream(client.getInputStream());
            int mode = input.readUnsignedByte();
            if (mode < 1 || mode > 4) return;
            byte[] token = new byte[32];
            input.readFully(token);
            String key = Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(token), Base64.NO_WRAP);
            if (mode == 1 || mode == 3) {
                byte[] code = new byte[6];
                input.readFully(code);
                if (!accept(code, peers, key)) {
                    client.getOutputStream().write(255);
                    return;
                }
            }
            if (!peers.getBoolean(key, false)) {
                client.getOutputStream().write(255);
                return;
            }
            if (mode >= 3) {
                client.setSoTimeout(0);
                client.setTcpNoDelay(true);
                // The bounded pool limits active clients. Closing either half unblocks the other.
                Thread incoming = new Thread(() -> receive(client, input, key), "TVRemote commands");
                incoming.start();
            }
            DataOutputStream output = new DataOutputStream(new BufferedOutputStream(client.getOutputStream(), 26));
            while (authorized(key) && !client.isClosed()) {
                NowPlaying value;
                synchronized (this) { value = state; }
                if (mode >= 3) value.write(output);
                else output.writeByte(value.state);
                output.flush();
                synchronized (this) { if (state == value && !stopped && !client.isClosed()) wait(2500); }
            }
        } catch (Exception ignored) {
            // A phone may leave Wi-Fi or suspend at any time.
        } finally { sockets.remove(socket); }
    }

    private void receive(Socket client, DataInputStream input, String key) {
        long last = -100;
        try {
            while (authorized(key)) {
                int action = input.readUnsignedByte();
                int session = input.readInt();
                long value = input.readLong();
                long now = SystemClock.elapsedRealtime();
                if (now - last < 60) continue;
                last = now;
                command.perform(this, key, session, action, value);
            }
        } catch (IOException ignored) {
            // The phone closed the stream.
        } finally {
            close(client);
            synchronized (this) { notifyAll(); }
        }
    }

    synchronized void publish(NowPlaying value) {
        state = value;
        notifyAll();
    }

    synchronized void shutdown() {
        stopped = true;
        close(listener);
        for (Socket socket : sockets) close(socket);
        readers.shutdownNow();
        notifyAll();
    }

    private static void close(Closeable c) {
        if (c != null) try { c.close(); } catch (IOException ignored) {}
    }
}
