package tw.yician.tvremote;

import java.util.*;
import java.util.function.LongSupplier;

final class Events {
  static final String SAMSUNG_APPROVAL = "請在三星電視上允許 TVRemote";
  private final LongSupplier clock;

  Events(LongSupplier clock) {
    this.clock = clock;
  }

  private static final class Entry {
    final long time;
    final String label;

    Entry(long time, String label) {
      this.time = time;
      this.label = label;
    }
  }

  private final ArrayDeque<Entry> rows = new ArrayDeque<>();

  private void trim(long time) {
    while (!rows.isEmpty() && (rows.getLast().time < time - 60000 || rows.size() > 120)) rows.removeLast();
  }

  static String keyName(int code) {
    switch (code) {
      case 3: return "首頁";
      case 4: return "返回";
      case 19: return "上";
      case 20: return "下";
      case 21: return "左";
      case 22: return "右";
      case 23: return "確認";
      case 24: return "音量＋";
      case 25: return "音量－";
      case 164: return "靜音";
      case 26: return "電源";
      case 178: return "輸入來源";
      case 126: return "播放";
      case 127: return "暫停";
      case 85: return "播放或暫停";
      case 89: return "倒轉";
      case 90: return "快轉";
      case 67: return "鍵盤";
      default: return null;
    }
  }

  synchronized void add(String label) {
    switch (label) {
      case "語音助理未回應":
      case "語音未確認，請再試一次":
      case "麥克風無法使用":
        return;
      case SAMSUNG_APPROVAL:
        label = "開始配對";
        break;
      case "開始配對":
      case "開始連線":
      case "等待輸入配對碼":
      case "配對驗證未通過":
      case "手機傳送失敗":
      case "使用鍵盤傳送文字":
      case "使用 App 捷徑":
      case "已連線":
      case "電視拒絕操作":
      case "連線結束":
        break;
      default:
        if (!label.startsWith("電視回報 · ") && !label.startsWith("點按 · ")
            && !label.startsWith("手機已送出 · ")) label = "連線或配對發生錯誤";
    }
    long now = clock.getAsLong();
    rows.addFirst(new Entry(now, label));
    trim(now);
  }

  synchronized String history() {
    long now = clock.getAsLong();
    trim(now);
    StringBuilder s = new StringBuilder();
    for (Entry row : rows) {
      long age = (now - row.time) / 100;
      s.append(age / 10).append('.').append(age % 10).append(" 秒前  ").append(row.label).append('\n');
    }
    if (rows.isEmpty()) s.append("這段時間沒有操作紀錄");
    return s.toString().trim();
  }
}
