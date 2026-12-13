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
  boolean running, resolving, failed;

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
      nsd.discoverServices("_androidtvremote2._tcp.", NsdManager.PROTOCOL_DNS_SD, this);
      nsd.discoverServices("_googlecast._tcp.", NsdManager.PROTOCOL_DNS_SD, castListener);
    } catch (RuntimeException e) {
      failed = true;
      stop();
    }
  }

  void stop() {
    running = false;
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
          queue.add(service);
          next();
        });
  }

  public void onServiceLost(NsdServiceInfo service) {
    main.post(
        () -> {
          if (!running) return;
          present.remove(service.getServiceName());
          found.remove(service.getServiceName());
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
                      found.put(name, new Remote.TV(name, host.getHostAddress(), s.getPort()));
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
