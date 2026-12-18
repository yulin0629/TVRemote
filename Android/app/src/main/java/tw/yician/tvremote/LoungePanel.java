package tw.yician.tvremote;

import android.app.AlertDialog;
import android.net.Uri;
import android.os.*;
import android.widget.*;
import java.util.*;

final class LoungePanel implements Lounge.Listener {
  private final MainActivity ui;
  private final Lounge session;
  private final Cast cast;
  private final Handler main = new Handler(Looper.getMainLooper());
  private AlertDialog box;
  private LinearLayout controls;
  private TextView message;
  private EditText link;

  LoungePanel(MainActivity ui, Cast cast) {
    this.ui = ui;
    this.cast = cast;
    session = new Lounge(cast, this);
    session.start();
  }

  boolean attachedTo(Cast receiver) {
    return session.attachedTo(receiver);
  }

  void close() {
    session.close();
  }

  @Override
  public void closed() {
    if (visible()) box.dismiss();
  }

  @Override
  public void updated() {
    if (visible()) render();
    if (ui.direct() && ui.online() && ui.remote.cast == cast) ui.refresh(ui.remote);
  }

  @Override
  public void failed() {
    if (visible()) {
      controls.removeAllViews();
      message.setText("YouTube 連線中斷，請關閉後重試。");
    }
    if (ui.direct() && ui.online() && ui.remote.cast == cast) {
      ui.setDirect(false);
      ui.toast("YouTube 連線中斷，已收起操作列。");
    }
  }

  boolean visible() {
    return box != null && box.isShowing();
  }

  void open() {
    if (box != null || !attachedTo(cast)) return;
    LinearLayout list = ui.row(true);
    message = ui.label("正在連接 YouTube…", 15, ui.sub, false);
    message.setSingleLine(false);
    list.addView(message);
    controls = ui.row(true);
    list.addView(controls, -1, -2);
    list.setPadding(ui.d(18), ui.d(10), ui.d(18), ui.d(8));
    ScrollView scroll = new ScrollView(ui);
    scroll.addView(list);
    AlertDialog.Builder builder =
        ui.dialog().setTitle("YouTube 設定").setView(scroll).setNegativeButton("關閉", null);
    if (!ui.direct()) {
      builder.setNeutralButton("直接顯示", (d, i) -> ui.setDirect(true));
      TextView hint =
          ui.label("直接顯示會在使用遙控器且 YouTube 播放時自動連線到 YouTube。可從「更多」收起。", 13, ui.sub, false);
      hint.setSingleLine(false);
      list.addView(hint, 0);
    }
    box = builder.show();
    box.setOnDismissListener(
        d -> {
          if (session.closed) return;
          if (!ui.direct() || session.failed || cast.playing == null) close();
          else {
            box = null;
            link = null;
            controls = null;
            message = null;
          }
        });
    render();
    main.postDelayed(
        () -> {
          if (!session.closed && !session.failed && visible() && session.video.isEmpty())
            message.setText("尚未收到影片資訊，請先在電視播放影片。");
        },
        12000);
  }

  private void command(String cmd, String... pairs) {
    if (!session.command(cmd, pairs)) return;
    if (visible()) {
      message.setText("等待電視回報…");
      main.postDelayed(
          () -> {
            if (!session.closed && visible() && "等待電視回報…".contentEquals(message.getText()))
              message.setText("電視尚未確認變更，請檢查播放畫面。");
          },
          6000);
    }
  }

  private void option(String text, Runnable action) {
    Button b = new Button(ui, null, android.R.attr.borderlessButtonStyle);
    b.setTextColor(ui.accent);
    b.setText(text);
    b.setAllCaps(false);
    b.setOnClickListener(v -> action.run());
    controls.addView(b, -1, -2);
  }

  static String videoId(String url) {
    Uri uri = Uri.parse(url.trim());
    String host = uri.getHost();
    if (!"https".equalsIgnoreCase(uri.getScheme()) || host == null) return "";
    String id = "";
    if (host.equals("youtu.be")) id = uri.getLastPathSegment();
    else if (host.matches("((www|music|m)\\.)?youtube\\.com")) {
      if ("/watch".equals(uri.getPath())) id = uri.getQueryParameter("v");
      else if (uri.getPathSegments().size() == 2
          && uri.getPathSegments().get(0).matches("shorts|live|embed"))
        id = uri.getLastPathSegment();
    }
    return Lounge.valid(id) ? id : "";
  }

  private void chooseSpeed() {
    String current = session.video;
    String[] rates = {"0.5", "0.75", "1", "1.25", "1.5", "1.75", "2"};
    ui.dialog()
        .setTitle("播放速度")
        .setItems(
            rates,
            (d, i) -> {
              if (session.video.equals(current) && session.speed > 0)
                command("setPlaybackSpeed", "playbackSpeed", rates[i]);
            })
        .show();
  }

  private void toggleSubtitles() {
    if (session.canToggleSubtitles())
      command(
          "setSubtitlesTrack",
          "videoId",
          session.video,
          "languageCode",
          session.captions.isEmpty() ? session.lastLanguage : "");
  }

  boolean renderActions() {
    if (!session.ready() || session.video.isEmpty()) return false;
    boolean cc = session.canToggleSubtitles();
    ui.subtitle.setVisibility(cc ? android.view.View.VISIBLE : android.view.View.GONE);
    if (cc) {
      boolean on = !session.captions.isEmpty();
      ui.subtitle.setText(on ? "✓ 字幕" : "字幕");
      ui.subtitle.setTextColor(on ? ui.accent : ui.ink);
      ui.subtitle.setContentDescription(on ? "關閉字幕" : "開啟字幕");
      ui.subtitle.setOnClickListener(v -> toggleSubtitles());
    }
    boolean canChange = session.speed > 0;
    ui.speed.setVisibility(canChange ? android.view.View.VISIBLE : android.view.View.GONE);
    if (canChange) {
      double rate = session.speed;
      String label = rate == (int) rate ? Integer.toString((int) rate) : Double.toString(rate);
      ui.speed.setText(label + "×");
      ui.speed.setOnClickListener(v -> chooseSpeed());
    }
    ui.queue.setText(session.playlist.length == 0 ? "待播清單" : "待播 " + session.playlist.length);
    ui.queue.setOnClickListener(v -> open());
    return true;
  }

  private void render() {
    controls.removeAllViews();
    if (session.video.isEmpty()) {
      message.setText("等待電視回報影片資訊…");
      return;
    }
    message.setText(session.quality.isEmpty() ? "播放設定" : "目前畫質 · " + session.quality);
    if (session.speed > 0) option("播放速度 · " + session.speed + "×", this::chooseSpeed);
    if (session.canToggleSubtitles()) option(session.captions.isEmpty() ? "開啟字幕" : "關閉字幕", this::toggleSubtitles);
    if (session.auto != null)
      option(
          session.auto ? "關閉自動播放" : "開啟自動播放",
          () -> command("setAutoplayMode", "autoplayMode", session.auto ? "DISABLED" : "ENABLED"));
    if (link == null) link = ui.input("貼上 YouTube 連結");
    controls.addView(link, -1, -2);
    option(
        "加入待播清單",
        () -> {
          String add = videoId(link.getText().toString());
          if (add.isEmpty() || add.equals(session.video) || Arrays.asList(session.playlist).contains(add)) {
            link.setError("請輸入不重複的影片連結");
            return;
          }
          command("addVideo", "videoId", add);
          link.setText("");
        });
    for (int i = 0; i < session.playlist.length; i++) {
      String item = session.playlist[i];
      if (Lounge.valid(item)
          && !item.equals(session.video)
          && Collections.frequency(Arrays.asList(session.playlist), item) == 1)
        option("移除第 " + (i + 1) + " 部 · " + item, () -> command("removeVideo", "videoId", item));
    }
  }
}
