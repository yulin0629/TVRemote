package tw.yician.tvremote;

import static tw.yician.tvremote.Wire.*;

import java.io.*;
import java.net.DatagramPacket;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

public class Checks {
  private static boolean samsung(String response) {
    byte[] bytes = response.getBytes(StandardCharsets.US_ASCII);
    return SamsungSSDP.matches(new DatagramPacket(bytes, bytes.length));
  }

  private static void discovery() {
    Set<String> services = new HashSet<>();
    for (byte[] query : SamsungSSDP.queries()) {
      String text = new String(query, StandardCharsets.US_ASCII);
      assert text.startsWith("M-SEARCH * HTTP/1.1\r\n") && text.endsWith("\r\n\r\n");
      for (String line : text.split("\r\n")) {
        if (line.startsWith("ST: ")) services.add(line.substring(4));
      }
    }
    String media = "urn:schemas-upnp-org:device:MediaRenderer:1";
    String dial = "urn:dial-multiscreen-org:service:dial:1";
    assert services.equals(Set.of(media, dial)) : "missing Samsung discovery service";
    String reply = "HTTP/1.1 200 OK\r\nServer: Samsung-Linux/4.1, UPnP/1.0\r\nSt: " + dial + "\r\n\r\n";
    assert samsung(reply) && samsung(reply.replace(dial, media));
    assert !samsung(reply.replace("Server:", "Location:"));
    assert !samsung(reply.replace("Samsung-Linux", "NotSamsung-Linux"));
    assert samsung(reply.replace("Samsung-Linux/4.1, UPnP/1.0", "UPnP/1.0, Samsung_UPnP_SDK/1.0"));
    assert samsung(reply.replace("Samsung-Linux/4.1", "UPnP/1.0, Samsung AllShare Server/1.0"));
    assert !samsung(reply.replace("St:", "\r\nSt:"));
    assert !samsung(reply.replace("dial:1", "dial:10"));
    assert !samsung(reply.replace("200 OK", "404 Not Found"));
  }

  public static void main(String[] args) throws Exception {
    discovery();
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
      assert Arrays.equals(HexFormat.of().parseHex(expected[i]), key(keys[i])) : "KEY_ACTION";
    for (byte[] bad : new byte[][] {{0}, {3, 1}, {-1, -1, -1, 127}, {2, 10, 127}}) {
      try {
        frame(new DataInputStream(new ByteArrayInputStream(bad)));
        throw new AssertionError("bad frame accepted");
      } catch (IOException correct) {
      }
    }
    Keyboard keyboard = new Keyboard();
    List<String> frames = Files.readAllLines(Path.of("../TVRemoteTests/Keyboard.tsv"));
    assert !frames.isEmpty();
    for (String line : frames) {
      String[] pair = line.split("\t");
      keyboard.receive(new Msg(HexFormat.ofDelimiter(" ").parseHex(pair[0])));
      assert HexFormat.of().formatHex(keyboard.text("a")).equals(pair[1]) : line;
    }
    byte[] edit = edit(11, 12, "中文測試🎬");
    Msg batch = new Msg(edit).child(21);
    assert batch.get(1) == 11 && batch.get(2) == 12;
    assert batch.child(3).child(2).get(1) == 6;
    assert batch.child(3).child(2).string(3).equals("中文測試🎬");
    assert fixedVolume(new Msg(new byte[] {8, 14, 16, 9, 32, 1}));
    assert !fixedVolume(new Msg(new byte[] {8, 32, 16, 9, 32, 2, 48, 25, 56, 24}));
    assert voiceAck(new Msg(bytes(31, num(1, 4)))) == 4;
    assert voiceAck(new Msg(bytes(31, cat(num(1, 4), bytes(2, new byte[20480]))))) == -1;
    assert voiceAck(new Msg(key(84))) == -1;
    long[] clock = {0};
    Events pairing = new Events(() -> clock[0]);
    pairing.add("請在三星電視上允許 TVRemote");
    assert pairing.history().contains("開始配對") && !pairing.history().contains("錯誤");
    pairing.add("三星電視連線逾時，請重新配對");
    assert pairing.history().contains("連線或配對發生錯誤");
    Events log = new Events(() -> clock[0]);
    log.add("語音未確認，請再試一次");
    assert log.history().contains("沒有操作紀錄") : "voice timeout classified as connection error";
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
    Motion turn = new Motion(0, 0, 333, 0);
    assert turn.move(6, 4, 20) == 0;
    assert turn.move(16, 5, 100) == 1 && turn.key == 22;
    assert turn.move(15, 37, 130) == 1 && turn.key == 20;
    assert turn.move(15, 32, 140) == 0;
    assert turn.move(15, 14, 160) == 1 && turn.key == 19;
    assert turn.coast(161) == 0;
    for (int x : new int[] {0, 144}) {
      Motion fast = new Motion(0, 0, 333, 0), slow = new Motion(0, 0, 333, 0);
      assert fast.move(x, 144 - x, 90) > slow.move(x, 144 - x, 800);
      assert fast.coast(94) == 2 && fast.coast(200) == 0 && slow.coast(802) == 0 : "COAST";
    }
    Motion.Timing timing = new Motion.Timing();
    long original = timing.interval(true, 0);
    timing.adjusting(24, 8, 20);
    timing.reported(7, 180);
    assert timing.interval(true, 0) == original;
    timing.reported(9, 220);
    assert timing.interval(true, 0) > original;
    long fast = timing.interval(false, 1700);
    assert timing.interval(false, 100) > fast;
    timing.startupDelay = 400;
    assert timing.interval(false, 1700) > fast && timing.interval(true, 0) <= 300;
    System.out.println("PASS: key bytes, malformed frames, UTF-16, history, turns, coast, pacing, Samsung discovery");
  }
}
