package tw.yician.tvremote;

import android.os.Looper;
import org.json.*;

public class PlaybackSpeedChecks {
  private static int count;

  private static void check(Object info, double expected) throws Exception {
    JSONObject fields = new JSONObject().put("playbackSpeed", "1.5").put("playbackSpeedInfo", info);
    double value = Lounge.playbackSpeed(fields);
    if (value != expected)
      throw new AssertionError("case " + count + " expected " + expected + ", got " + value);
    count++;
  }

  private static void require(boolean condition, String reason) {
    if (!condition) throw new AssertionError(reason);
  }

  private static void sessions() throws Exception {
    if (Looper.getMainLooper() == null) Looper.prepareMainLooper();
    Remote.Listener listener = new Remote.Listener() {
      public void connected(Remote r) {}
      public void refresh(Remote r) {}
      public void showKeyboard(Remote r, String app) {}
    };
    Remote remote = new Remote(new Remote.TV("Test", "127.0.0.1", 6466), null, listener, new Events(() -> 0));
    remote.online = true;
    Cast first = new Cast(remote, "first");
    remote.cast = first;
    first.target = "app";
    try {
      JSONObject media = new JSONObject().put("streamType", "BUFFERED").put("duration", 90);
      JSONObject item = new JSONObject().put("mediaSessionId", 42).put("playerState", "PAUSED")
          .put("supportedMediaCommands", 3).put("currentTime", 30).put("media", media);
      JSONObject status = new JSONObject().put("type", "MEDIA_STATUS").put("status", new JSONArray().put(item));
      first.handle("app", Cast.MEDIA, status);
      require(first.duration == 90 && Boolean.FALSE.equals(first.playing), "buffered");
      item.remove("media");
      first.handle("app", Cast.MEDIA, status);
      require(first.duration == 90, "incremental");
      item.put("mediaSessionId", 43);
      first.handle("app", Cast.MEDIA, status);
      require(first.duration == 0, "new session");
      item.put("media", media).put("breakStatus", new JSONObject());
      first.handle("app", Cast.MEDIA, status);
      require(first.duration == 0, "ad break");
      item.remove("breakStatus");
      media.put("streamType", "LIVE");
      first.handle("app", Cast.MEDIA, status);
      require(first.duration == 0, "live");

      Lounge lounge = new Lounge(first, new Lounge.Listener() {
        public void updated() {}
        public void failed() { throw new AssertionError("unexpected network"); }
        public void closed() {}
      });
      JSONObject a = new JSONObject().put("videoId", "testvideo01").put("playbackSpeed", "1.5");
      lounge.update("nowPlaying", a);
      lounge.update("onPlaybackSpeedChanged", a);
      lounge.update("nowPlaying", a);
      require(lounge.speed == 1.5, "same video");
      lounge.update("nowPlaying", new JSONObject().put("videoId", "testvideo02"));
      require(lounge.speed == 0, "video switched");
      lounge.update("onPlaybackSpeedChanged", a);
      require(lounge.speed == 0, "stale rate");

      Lounge ordered = new Lounge(first, new Lounge.Listener() {
        public void updated() {}
        public void failed() { throw new AssertionError("unexpected network"); }
        public void closed() {}
      });
      ordered.update("onPlaybackSpeedChanged", a);
      ordered.update("nowPlaying", new JSONObject().put("videoId", "testvideo01"));
      require(ordered.speed == 1.5, "early rate applied");
      JSONObject future = new JSONObject().put("videoId", "testvideo02").put("playbackSpeed", "1.25");
      ordered.update("onPlaybackSpeedChanged", future);
      require(ordered.speed == 1.5, "future rate pending");
      ordered.update("nowPlaying", new JSONObject().put("videoId", "testvideo01"));
      require(ordered.speed == 1.5, "future rate survives snapshot");
      ordered.update("nowPlaying", new JSONObject().put("videoId", "testvideo02"));
      require(ordered.speed == 1.25, "pending rate applied");
      ordered.update("onPlaybackSpeedChanged", new JSONObject().put("videoId", "testvideo01").put("playbackSpeed", "2"));
      require(ordered.speed == 1.25, "stale rate ignored");
      ordered.update("onPlaybackSpeedChanged", new JSONObject().put("playbackSpeed", true));
      require(ordered.speed == 0, "boolean rate rejected");
      ordered.close();
      lounge.close();

      first.close();
      remote.attachCast("first");
      require(remote.cast == first, "discovery bypassed retry delay");
      remote.retryCast(first);
      Cast replacement = remote.cast;
      require(replacement != null && replacement != first && remote.online, "retry");
      remote.attachCast("second");
      Cast current = remote.cast;
      remote.retryCast(replacement);
      require(current != replacement && remote.cast == current && replacement.closed, "stale retry");
      remote.close();
      remote.retryCast(current);
      require(remote.cast == null, "retry after close");
    } finally {
      if (!remote.closed) remote.close();
    }
  }

  public static void main(String[] args) throws Exception {
    check(null, 1.5);
    check("{\"isContentSupportVSP\":true}", 1.5);
    check("{\"isContentSupportVSP\":false}", 0);
    check("{\n\"isContentSupportVSP\": false\n}", 0);
    check(new JSONObject().put("isContentSupportVSP", false), 0);
    check("{\"note\":\"isContentSupportVSP:false\"}", 1.5);
    check("{}", 1.5);
    check("invalid", 0);
    check(new String(new char[8193]), 0);
    require(Lounge.playbackSpeed(new JSONObject().put("playbackSpeed", true)) == 0, "boolean speed");
    sessions();
    System.out.println("Passed " + count + " playbackSpeed checks and receiver lifecycle");
  }
}
