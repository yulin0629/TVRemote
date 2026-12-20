package tw.yician.tvremote;

import android.content.Context;
import android.net.nsd.*;
import android.net.wifi.WifiManager;
import android.os.*;
import java.net.*;
import java.util.*;

@SuppressWarnings("deprecation")
final class Discovery implements NsdManager.DiscoveryListener {
  final NsdManager nsd;
  final Handler main = new Handler(Looper.getMainLooper());
  final Map<String, Remote.TV> found = new LinkedHashMap<>();
  final ArrayDeque<NsdServiceInfo> queue = new ArrayDeque<>();
  final Map<String, String> castIds = new HashMap<>();
  final NsdManager.DiscoveryListener castListener =
      new NsdManager.DiscoveryListener() {
        public void onDiscoveryStarted(String type) {}

        public void onDiscoveryStopped(String type) {}

        public void onStartDiscoveryFailed(String type, int error) {}

        public void onStopDiscoveryFailed(String type, int error) {}

        public void onServiceLost(NsdServiceInfo service) {}

        public void onServiceFound(NsdServiceInfo service) {
          main.post(
              () -> {
                if (running) {
                  queue.add(service);
                  next();
                }
              });
        }
      };
  final Set<String> present = new HashSet<>();
  final WifiManager.MulticastLock lock;
  Runnable update;
  volatile boolean running;
  boolean resolving, failed;
  private volatile DatagramSocket samsungSocket;

  private void findSamsung() {
    // Only accept a local sender's own address. Never follow a LOCATION URL.
    try (DatagramSocket socket = new DatagramSocket()) {
      samsungSocket = socket;
      if (!running) return;
      socket.setSoTimeout(600);
      byte[] query =
          ("M-SEARCH * HTTP/1.1\r\n"
               + "HOST: 239.255.255.250:1900\r\n"
               + "MAN: \"ssdp:discover\"\r\n"
               + "MX: 2\r\n"
               + "ST: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n")
              .getBytes(java.nio.charset.StandardCharsets.US_ASCII);
      Set<String> hosts = new HashSet<>();
      for (int round = 0; running && round < 2; round++) {
        socket.send(
            new DatagramPacket(
                query, query.length, InetAddress.getByName("239.255.255.250"), 1900));
        long end = SystemClock.elapsedRealtime() + 2500;
        while (running && SystemClock.elapsedRealtime() < end && hosts.size() < 12) {
          DatagramPacket packet = new DatagramPacket(new byte[4096], 4096);
          try {
            socket.receive(packet);
          } catch (SocketTimeoutException e) {
            continue;
          }
          String ip = packet.getAddress().getHostAddress();
          String reply =
              new String(
                      packet.getData(),
                      0,
                      packet.getLength(),
                      java.nio.charset.StandardCharsets.US_ASCII)
                  .toLowerCase(Locale.ROOT);
          if (!reply.startsWith("http/1.1 200")
              || !reply.contains("samsung")
              || !Samsung.local(ip)
              || !hosts.add(ip)) continue;
          try {
            Remote.TV tv = Samsung.identify(ip);
            main.post(
                () -> {
                  if (running) {
                    found.put(tv.key(), tv);
                    update.run();
                  }
                });
          } catch (Exception ignored) {
          }
        }
      }
    } catch (java.io.IOException | SecurityException ignored) {
    }
  }

  Discovery(Context c, Runnable update) {
    nsd = c.getSystemService(NsdManager.class);
    lock =
        c.getApplicationContext()
            .getSystemService(WifiManager.class)
            .createMulticastLock("tvremote-discovery");
    this.update = update;
  }

  void start() {
    try {
      running = true;
      lock.acquire();
      new Thread(this::findSamsung, "TVRemote SSDP").start();
      nsd.discoverServices("_androidtvremote2._tcp.", NsdManager.PROTOCOL_DNS_SD, this);
      nsd.discoverServices("_googlecast._tcp.", NsdManager.PROTOCOL_DNS_SD, castListener);
    } catch (RuntimeException e) {
      failed = true;
      stop();
    }
  }

  void stop() {
    running = false;
    if (samsungSocket != null) samsungSocket.close();
    try {
      nsd.stopServiceDiscovery(this);
    } catch (RuntimeException ignored) {
    }
    try {
      nsd.stopServiceDiscovery(castListener);
    } catch (RuntimeException ignored) {
    }
    if (lock.isHeld()) lock.release();
    queue.clear();
  }

  public void onDiscoveryStarted(String type) {}

  public void onDiscoveryStopped(String type) {}

  public void onStartDiscoveryFailed(String type, int code) {
    main.post(
        () -> {
          if (running) {
            failed = true;
            stop();
            update.run();
          }
        });
  }

  public void onStopDiscoveryFailed(String type, int code) {}

  public void onServiceFound(NsdServiceInfo service) {
    main.post(
        () -> {
          if (!running) return;
          present.add(service.getServiceName());
          // Resolve TV controls ahead of optional Cast metadata.
          queue.addFirst(service);
          next();
        });
  }

  public void onServiceLost(NsdServiceInfo service) {
    main.post(
        () -> {
          if (!running) return;
          present.remove(service.getServiceName());
          found.remove("g:" + service.getServiceName());
          update.run();
        });
  }

  private void next() {
    if (resolving || !running || queue.isEmpty()) return;
    resolving = true;
    try {
      nsd.resolveService(
          queue.remove(),
          new NsdManager.ResolveListener() {
            public void onResolveFailed(NsdServiceInfo s, int code) {
              main.post(
                  () -> {
                    resolving = false;
                    next();
                  });
            }

            public void onServiceResolved(NsdServiceInfo s) {
              main.post(
                  () -> {
                    if (!running) return;
                    InetAddress host = s.getHost();
                    if (Build.VERSION.SDK_INT >= 34)
                      for (InetAddress addr : s.getHostAddresses())
                        if (addr instanceof Inet4Address) {
                          host = addr;
                          break;
                        }
                    String name = s.getServiceName();
                    if (s.getServiceType().contains("_googlecast")) {
                      byte[] raw = s.getAttributes().get("id");
                      String id =
                          raw == null
                              ? ""
                              : new String(raw, java.nio.charset.StandardCharsets.US_ASCII)
                                  .replace("-", "");
                      if (host != null && s.getPort() == 8009 && id.matches("[0-9a-fA-F]{32}")) {
                        castIds.put(host.getHostAddress(), id);
                        update.run();
                      }
                    } else if (host != null
                        && present.contains(name)
                        && s.getPort() > 0
                        && s.getPort() < 65536) {
                      found.put(
                          "g:" + name, new Remote.TV(name, host.getHostAddress(), s.getPort()));
                      update.run();
                    }
                    resolving = false;
                    next();
                  });
            }
          });
    } catch (RuntimeException e) {
      resolving = false;
      next();
    }
  }
}
