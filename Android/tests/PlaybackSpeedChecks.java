package tw.yician.tvremote;

import org.json.JSONObject;

public class PlaybackSpeedChecks {
  private static int count;

  private static void check(Object info, double expected) throws Exception {
    JSONObject fields = new JSONObject().put("playbackSpeed", "1.5").put("playbackSpeedInfo", info);
    double value = Lounge.playbackSpeed(fields);
    if (value != expected)
      throw new AssertionError("case " + count + " expected " + expected + ", got " + value);
    count++;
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
    System.out.println("Passed " + count + " playbackSpeed checks");
  }
}
