package tw.yician.tvremote;

import static tw.yician.tvremote.Wire.*;

import java.io.*;
import java.util.*;

public class Checks {
  public static void main(String[] args) throws Exception {
    int[] keys = {19, 20, 21, 22, 23, 164, 178};
    String[] expected = {
      "520408131003",
      "520408141003",
      "520408151003",
      "520408161003",
      "520408171003",
      "520508a4011003",
      "520508b2011003"
    };
    for (int i = 0; i < keys.length; i++)
      assert Arrays.equals(HexFormat.of().parseHex(expected[i]), key(keys[i]));
    for (byte[] bad : new byte[][] {{0}, {3, 1}, {-1, -1, -1, 127}, {2, 10, 127}}) {
      try {
        frame(new DataInputStream(new ByteArrayInputStream(bad)));
        throw new AssertionError("bad frame accepted");
      } catch (IOException correct) {
      }
    }
    byte[] edit = edit(11, 12, "中文測試🎬");
    Msg batch = new Msg(edit).child(21);
    assert batch.get(1) == 11 && batch.get(2) == 12;
    assert batch.child(3).child(2).get(1) == 6;
    assert batch.child(3).child(2).string(3).equals("中文測試🎬");
    long[] clock = {0};
    Events log = new Events(() -> clock[0]);
    log.add("開始連線");
    clock[0] = 60000;
    log.add("已連線");
    assert log.history().contains("開始連線");
    clock[0] = 60001;
    assert !log.history().contains("開始連線");
    for (int i = 0; i < 121; i++) log.add("手機已送出 · 靜音");
    log.add("手機已送出 · 確認");
    assert log.history().split(" 秒前").length == 121 && log.history().contains("確認");
    clock[0] = 121000;
    assert log.history().contains("沒有操作紀錄");
    System.out.println(
        "PASS: key bytes, malformed frames, UTF-16 cursor and text, bounded history");
  }
}
