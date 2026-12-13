package tw.yician.tvremote;

import java.util.*;
import java.util.function.LongSupplier;

final class Events {
  private final LongSupplier clock;

  Events(LongSupplier clock) {
    this.clock = clock;
  }

  private final ArrayDeque<String> rows = new ArrayDeque<>();
  private final ArrayDeque<Long> times = new ArrayDeque<>();

  private void trim(long time) {
    while (!times.isEmpty() && (times.getLast() < time - 60000 || times.size() > 120)) {
      times.removeLast();
      rows.removeLast();
    }
  }

  synchronized void add(String label) {
    switch (label) {
      case "語音助理未回應":
      case "語音未確認，請再試一次":
      case "麥克風無法使用":
        return;
      case "配對成功，正在連線":
        label = "開始連線";
        break;
      case "要求配對中":
        label = "開始配對";
        break;
      case "請輸入電視上的 6 碼":
        label = "等待輸入配對碼";
        break;
      case "配對碼不符，請重新輸入":
        label = "配對驗證未通過";
        break;
      case "傳送失敗，請重新連線":
        label = "手機傳送失敗";
        break;
      default:
        if (!label.startsWith("電視回報 · ")
            && !label.startsWith("點按 · ")
            && !label.startsWith("手機已送出 · ")
            && !Arrays.asList("使用鍵盤傳送文字", "使用 App 捷徑", "已連線", "電視拒絕操作", "連線結束", "開始連線")
                .contains(label)) label = "連線或配對發生錯誤";
    }
    long now = clock.getAsLong();
    times.addFirst(now);
    rows.addFirst(label);
    trim(now);
  }

  synchronized String history() {
    long now = clock.getAsLong();
    trim(now);
    StringBuilder s = new StringBuilder();
    Iterator<Long> iter = times.iterator();
    for (String row : rows) {
      long age = (now - iter.next()) / 100;
      s.append(age / 10).append('.').append(age % 10).append(" 秒前  ").append(row).append('\n');
    }
    if (rows.isEmpty()) s.append("這段時間沒有操作紀錄");
    return s.toString().trim();
  }
}
