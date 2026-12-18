package tw.yician.tvremote;

import android.content.SharedPreferences;
import java.io.IOException;
import java.util.*;

/** Saved receivers, including the original untyped Google "last" key. */
final class TVLibrary {
  private final SharedPreferences prefs;

  TVLibrary(SharedPreferences prefs) {
    this.prefs = prefs;
  }

  boolean hasLast() {
    return prefs.contains("last");
  }

  void clearLast() {
    prefs.edit().remove("last").remove("typedLast").apply();
  }

  private String lastKey() {
    return (prefs.getBoolean("typedLast", false) ? "" : "g:") + prefs.getString("last", "");
  }

  List<Remote.TV> savedTVs() {
    List<Remote.TV> result = new ArrayList<>();
    for (String key : prefs.getAll().keySet()) {
      if (key.startsWith("tizen.") && key.endsWith(".addr")) {
        String id = key.substring(6, key.length() - 5);
        String slot = "tizen." + id + ".";
        if (prefs.contains(slot + "token") && prefs.contains(slot + "pin"))
          result.add(
              new Remote.TV(
                  prefs.getString(slot + "name", "Samsung TV"),
                  prefs.getString(key, ""),
                  id,
                  null));
        continue;
      }
      if (!key.startsWith("tv.") || !key.endsWith(".addr") || key.length() <= 8) continue;
      String name = key.substring(3, key.length() - 5);
      String slot = "tv." + name + ".";
      if (prefs.contains(slot + "pin") && prefs.contains(slot + "key"))
        result.add(
            new Remote.TV(name, prefs.getString(key, ""), prefs.getInt(slot + "port", 6466)));
    }
    String last = lastKey();
    result.sort(
        Comparator.comparingLong(
                (Remote.TV tv) ->
                    tv.key().equals(last) ? Long.MAX_VALUE : prefs.getLong(tv.slot() + "seen", 0))
            .reversed());
    return result;
  }

  Remote.TV preferred(Map<String, Remote.TV> nearby) {
    String last = lastKey();
    Remote.TV fallback = null;
    for (Remote.TV tv : savedTVs()) {
      Remote.TV live = nearby.get(tv.key());
      if (live != null) return live;
      if (tv.key().equals(last)) fallback = tv;
    }
    return fallback;
  }

  boolean hasPairing(Remote.TV tv) {
    return prefs.contains(tv.slot() + (tv.samsung ? "token" : "key"));
  }

  String room(Remote.TV tv) {
    return prefs.getString(tv.roomKey(), tv.name);
  }

  String alias(Remote.TV tv) {
    return prefs.getString(tv.roomKey(), "");
  }

  void rename(Remote.TV tv, String label) {
    prefs.edit().putString(tv.roomKey(), label.isEmpty() || label.equals(tv.name) ? null : label).apply();
  }

  void forget(Remote.TV tv) throws Exception {
    String slot = tv.slot();
    if (!tv.samsung) Identity.remove(key(tv));
    SharedPreferences.Editor edit = prefs.edit().remove(tv.roomKey());
    for (String field : new String[] {"key", "token", "pin", "addr", "name", "port", "seen"})
      edit.remove(slot + field);
    if (tv.key().equals(lastKey())) edit.remove("last").remove("typedLast");
    if (!edit.commit()) throw new IOException();
  }

  String pin(Remote.TV tv) {
    return prefs.getString(tv.slot() + "pin", null);
  }

  String token(Remote.TV tv) {
    return prefs.getString(tv.slot() + "token", "");
  }

  String key(Remote.TV tv) {
    return prefs.getString(tv.slot() + "key", null);
  }

  void storeKey(Remote.TV tv, String alias, String pin) throws IOException {
    String slot = tv.slot();
    if (!prefs.edit().putString(slot + "key", alias).putString(slot + "pin", pin).commit())
      throw new IOException();
  }

  void remember(Remote.TV tv, String sealed) throws IOException {
    String slot = tv.slot();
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
  }
}
