package tw.yician.tvremote;

import static android.view.ViewGroup.LayoutParams.*;
import static tw.yician.tvremote.Controls.*;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.content.res.*;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.text.*;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.widget.*;
import java.net.*;
import java.util.*;

public final class MainActivity extends Activity implements Remote.Listener {
  Remote remote;
  Discovery discovery;
  final Events events = new Events(SystemClock::elapsedRealtime);
  SharedPreferences prefs;
  TextView title, status, notice, yt, nf, volumeHelp;
  LinearLayout volumeRow, shortcuts;
  Controls.Pad pad;
  Controls.Icon mic, power, keyboard, mute, minus, plus, home, back;
  Controls.Gestures volume;
  ProgressBar level;
  LinearLayout player;
  TextView mediaText, clock;
  Icon toggle;
  SeekBar timeline;
  boolean tracking;
  int seekSession;
  boolean dark, active;
  int ink, face, sub, accent, bg, gap;
  AlertDialog pairBox, deviceBox;
  LinearLayout list;

  int d(float x) {
    return dp(this, x);
  }

  boolean online() {
    return remote != null && remote.online;
  }

  boolean supports(int mask) {
    return online() && (remote.features & mask) != 0;
  }

  @Override
  public void onCreate(Bundle saved) {
    super.onCreate(saved);
    prefs = getSharedPreferences("remote", MODE_PRIVATE);
    buildUI();
  }

  @Override
  protected void onStart() {
    super.onStart();
    active = true;
    discover();
    String last = prefs.getString("last", null);
    if (last != null && prefs.contains("tv." + last + ".key")) {
      String slot = "tv." + last + ".";
      connect(
          new Remote.TV(
              last, prefs.getString(slot + "addr", ""), prefs.getInt(slot + "port", 6466)),
          false);
    }
  }

  @Override
  protected void onPause() {
    if (remote != null) remote.stopVoice();
    super.onPause();
  }

  @Override
  protected void onStop() {
    active = false;
    discovery.stop();
    disconnect();
    super.onStop();
  }

  @Override
  public void onConfigurationChanged(Configuration cfg) {
    super.onConfigurationChanged(cfg);
    buildUI();
    refresh(remote);
  }

  void discover() {
    if (discovery != null) discovery.stop();
    discovery = new Discovery(this, this::devicesChanged);
    discovery.start();
  }

  void devicesChanged() {
    if (!active) return;
    if (deviceBox != null && deviceBox.isShowing()) listTVs();
    if (online()) remote.attachCast(discovery.castIds.get(remote.tv.host));
    if (remote != null && remote.closed && prefs.contains("tv." + remote.tv.name + ".key")) {
      Remote.TV fresh = discovery.found.get(remote.tv.name);
      if (fresh != null && !fresh.host.equals(remote.tv.host)) connect(fresh, false);
    }
  }

  void disconnect() {
    if (pairBox != null) {
      pairBox.dismiss();
      pairBox = null;
    }
    if (remote != null) {
      remote.close();
      events.add("連線結束");
      remote = null;
    }
    if (active) refresh(null);
  }

  void connect(Remote.TV tv, boolean renew) {
    disconnect();
    events.add("開始連線");
    remote = new Remote(tv, prefs, this, events);
    refresh(remote);
    remote.start(renew);
  }

  LinearLayout row(boolean vertical) {
    LinearLayout v = new LinearLayout(this);
    v.setOrientation(vertical ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
    v.setGravity(Gravity.CENTER);
    return v;
  }

  TextView label(String text, float size, int color, boolean bold) {
    TextView t = new TextView(this);
    t.setText(text);
    t.setTextSize(size);
    t.setTextColor(color);
    t.setGravity(Gravity.CENTER);
    if (bold) t.setTypeface(Typeface.DEFAULT_BOLD);
    t.setSingleLine();
    t.setEllipsize(TextUtils.TruncateAt.END);
    return t;
  }

  void add(LinearLayout p, View v, int w, int h, int margin) {
    LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(w, h);
    lp.topMargin = margin;
    p.addView(v, lp);
  }

  void space(LinearLayout p) {
    p.addView(new Space(this), new LinearLayout.LayoutParams(0, 1, 1));
  }

  Icon button(String kind, String label, int color, int background, Runnable action) {
    Icon b = new Icon(this, kind, color, label);
    b.setBackground(pill(background, d(40)));
    b.setOnClickListener(
        v -> {
          haptic();
          action.run();
        });
    return b;
  }

  void haptic() {
    getWindow().getDecorView().performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
  }

  void buildUI() {
    Configuration cfg = getResources().getConfiguration();
    dark = (cfg.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
    face = dark ? 0xff2d3033 : 0xfffffefa;
    ink = dark ? 0xfff6f7f8 : 0xff23333a;
    sub = dark ? 0xffb3bebf : 0xff56666d;
    accent = dark ? 0xff70ddc8 : 0xff007569;
    bg = dark ? 0xff0e1013 : 0xffe3eded;
    boolean wide = cfg.screenWidthDp >= 680;
    int size =
        d(
            wide
                ? Math.min(340, cfg.screenHeightDp - 90)
                : Math.min(
                    312,
                    Math.min(
                        cfg.screenWidthDp - 48, Math.max(222, (int) (cfg.screenHeightDp * .39f)))));
    size = Math.max(d(210), size);
    gap = d(cfg.screenHeightDp < 720 ? 13 : 19);
    ScrollView root = new ScrollView(this);
    root.setFillViewport(true);
    root.setClipToPadding(false);
    root.setBackground(
        new GradientDrawable(
            GradientDrawable.Orientation.TOP_BOTTOM,
            new int[] {dark ? 0xff1d2023 : 0xfff4f7f6, bg}));
    root.setOnApplyWindowInsetsListener(
        (v, i) -> {
          v.setPadding(
              i.getSystemWindowInsetLeft(),
              i.getSystemWindowInsetTop(),
              i.getSystemWindowInsetRight(),
              i.getSystemWindowInsetBottom());
          return i;
        });
    getWindow()
        .getDecorView()
        .setSystemUiVisibility(
            dark
                ? 0
                : View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
    LinearLayout center = row(true), content = row(true);
    center.setPadding(d(20), d(16), d(20), d(16));
    root.addView(center, new ScrollView.LayoutParams(MATCH_PARENT, WRAP_CONTENT));
    center.addView(content, Math.min(d(wide ? 760 : 354), d(cfg.screenWidthDp - 40)), WRAP_CONTENT);
    LinearLayout header = row(false);
    LinearLayout select = row(false);
    select.setOnClickListener(v -> deviceMenu());
    select.setFocusable(true);
    Icon tv = new Icon(this, "tv", ink, "選擇電視");
    tv.setBackground(pill(face, d(32)));
    select.addView(tv, d(50), d(50));
    LinearLayout name = row(true);
    name.setPadding(d(12), 0, d(6), 0);
    title = label("選擇電視  ⌄", 19, ink, true);
    status = label("●  未連線", 14, sub, false);
    title.setGravity(Gravity.START);
    status.setGravity(Gravity.START);
    status.setPadding(0, d(3), 0, 0);
    name.addView(title, MATCH_PARENT, WRAP_CONTENT);
    name.addView(status, MATCH_PARENT, WRAP_CONTENT);
    select.addView(name, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
    header.addView(select, new LinearLayout.LayoutParams(0, d(60), 1));
    power = button("power", "電源", 0xffdb5054, face, () -> press(26));
    header.addView(power, d(50), d(50));
    content.addView(header, MATCH_PARENT, WRAP_CONTENT);
    notice = label("", 14, accent, true);
    notice.setOnClickListener(
        v -> {
          if (remote != null && remote.closed)
            connect(discovery.found.getOrDefault(remote.tv.name, remote.tv), false);
          else deviceMenu();
        });
    notice.setSingleLine(false);
    notice.setMinHeight(d(44));
    content.addView(notice, MATCH_PARENT, WRAP_CONTENT);
    LinearLayout work = row(!wide);
    add(content, work, MATCH_PARENT, WRAP_CONTENT, gap);
    pad = new Pad(this, dark, face, ink, sub, this::press);
    work.addView(pad, size, size);
    if (wide) space(work);
    LinearLayout buttons = row(true);
    add(
        work,
        buttons,
        wide ? Math.min(d(337), d(cfg.screenWidthDp - 72) - size) : MATCH_PARENT,
        WRAP_CONTENT,
        wide ? 0 : gap);
    player = row(false);
    player.setBackground(pill(face, d(24)));
    player.setPadding(d(8), d(6), d(12), d(6));
    toggle =
        button(
            "play",
            "播放",
            Color.WHITE,
            0xff007569,
            () -> {
              if (online() && remote.cast != null && remote.cast.playing != null) {
                boolean playing = Boolean.TRUE.equals(remote.cast.playing);
                remote.press(playing ? 127 : 126, playing ? "暫停" : "播放");
              }
            });
    player.addView(toggle, d(46), d(46));
    LinearLayout info = row(true);
    info.setPadding(d(10), 0, 0, 0);
    LinearLayout captions = row(false);
    mediaText = label("", 13, ink, true);
    mediaText.setGravity(Gravity.START);
    clock = label("", 12, sub, false);
    captions.addView(mediaText, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
    captions.addView(clock, WRAP_CONTENT, WRAP_CONTENT);
    info.addView(captions, MATCH_PARENT, WRAP_CONTENT);
    timeline = new SeekBar(this);
    timeline.setContentDescription("影片進度");
    timeline.setOnSeekBarChangeListener(
        new SeekBar.OnSeekBarChangeListener() {
          public void onStartTrackingTouch(SeekBar view) {
            tracking = true;
            seekSession = online() && remote.cast != null ? remote.cast.session : 0;
          }

          public void onProgressChanged(SeekBar view, int pos, boolean user) {
            if (user) clock.setText(time(pos) + " / " + time(view.getMax()));
          }

          public void onStopTrackingTouch(SeekBar view) {
            tracking = false;
            if (online() && remote.cast != null) remote.cast.seek(view.getProgress(), seekSession);
          }
        });
    info.addView(timeline, MATCH_PARENT, d(39));
    player.addView(info, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
    buttons.addView(player, MATCH_PARENT, WRAP_CONTENT);
    LinearLayout quick = row(false);
    back = button("back", "返回", ink, face, () -> press(4));
    home = button("home", "首頁", ink, face, () -> press(3));
    mic = button("mic", "語音搜尋", Color.WHITE, 0xff007569, this::voice);
    keyboard = button("keyboard", "鍵盤", ink, face, this::keyboardDialog);
    Icon more = button("more", "更多", ink, face, this::more);
    for (Icon b : new Icon[] {back, home, mic, keyboard, more}) {
      if (quick.getChildCount() > 0) space(quick);
      quick.addView(b, d(48), d(48));
    }
    add(buttons, quick, MATCH_PARENT, WRAP_CONTENT, 0);
    ((LinearLayout.LayoutParams) player.getLayoutParams()).bottomMargin = gap;
    volume = new Gestures(this, true, this::press);
    volume.setBackground(pill(face, d(35)));
    volumeRow = row(false);
    minus = button("minus", "降低音量", ink, 0, () -> press(25));
    mute = button("unknown", "靜音", ink, 0, () -> press(164));
    plus = button("plus", "提高音量", ink, 0, () -> press(24));
    for (Icon b : new Icon[] {minus, mute, plus})
      volumeRow.addView(b, new LinearLayout.LayoutParams(0, d(52), 1));
    volume.addView(volumeRow, MATCH_PARENT, d(52));
    level = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
    level.setProgressTintList(android.content.res.ColorStateList.valueOf(accent));
    FrameLayout.LayoutParams line =
        new FrameLayout.LayoutParams(MATCH_PARENT, d(8), Gravity.BOTTOM);
    line.setMargins(d(25), 0, d(25), d(5));
    volume.addView(level, line);
    add(buttons, volume, MATCH_PARENT, d(58), gap);
    volumeHelp = label("電視未回報音量 · 查看設定", 14, accent, true);
    volumeHelp.setOnClickListener(v -> dialog().setTitle("手機無法調整音量？")
        .setMessage("在 Google TV 開啟「設定 → 遙控器與配件 → 設定遙控器按鈕 → 音量控制」，選擇 Chromecast 或串流裝置本身。這也會改變實體遙控器控制的音量。部分電視與外接音響仍需用原廠遙控器。")
        .setPositiveButton("知道了", null).show());
    add(buttons, volumeHelp, MATCH_PARENT, d(42), 0);
    shortcuts = row(false);
    yt = label("▶  YouTube", 16, ink, true);
    nf = label("NETFLIX", 16, 0xffdf3037, true);
    for (TextView v : new TextView[] {yt, nf}) {
      v.setBackground(pill(face, d(32)));
      v.setFocusable(true);
      v.setOnClickListener(
          a -> {
            if (!online()) return;
            Cast cast = remote.cast;
            if (a == yt && cast != null && cast.youtube && cast.accepts(remote.app))
              new Lounge(this, cast).open();
            else remote.launch(a == yt ? "https://www.youtube.com" : "netflix://");
          });
      shortcuts.addView(v, new LinearLayout.LayoutParams(0, d(50), 1));
      if (v == yt) shortcuts.addView(new Space(this), d(15), 1);
    }
    add(buttons, shortcuts, MATCH_PARENT, WRAP_CONTENT, gap);
    setContentView(root);
    refresh(remote);
  }

  String time(int t) {
    return String.format(Locale.US, "%d:%02d", t / 60, t % 60);
  }

  void enabled(View v, boolean on) {
    v.setEnabled(on);
    v.setAlpha(on ? 1f : .42f);
  }

  public void refresh(Remote r) {
    if (remote != r || isDestroyed()) return;
    if (r != null && r.closed && discovery != null) {
      Remote.TV newer = discovery.found.get(r.tv.name);
      if (newer != null
          && !newer.host.equals(r.tv.host)
          && prefs.contains("tv." + r.tv.name + ".key")) {
        connect(newer, false);
        return;
      }
    }
    boolean on = online();
    title.setText((r == null ? "選擇電視" : r.tv.name) + "  ⌄");
    String state = r == null ? "未連線" : r.status;
    if (on) {
      if (r.pending) state = "正在喚起語音助理";
      else if (r.finishing) state = "收音結束，等待電視回應…";
      else if (r.listening) state = "聆聽中 · 再點一次結束";
      else if (state.equals("已連線")) {
        if (r.app.equals("com.netflix.ninja")) state += " · Netflix";
        else if (r.app.equals("com.google.android.youtube.tv")) state += " · YouTube";
        else if (r.app.contains("launcher")) state += " · 首頁";
        else if (r.app.equals("com.google.android.katniss")) state += " · 語音助理";
      }
    }
    if (on && discovery != null) r.attachCast(discovery.castIds.get(r.tv.host));
    Cast cast = on ? r.cast : null;
    if (cast != null && !cast.accepts(r.app) && cast.screenHandler != null)
      cast.screenHandler.close();
    yt.setText(cast != null && cast.youtube && cast.accepts(r.app) ? "YouTube 設定" : "▶  YouTube");
    Boolean playing = cast != null && cast.accepts(r.app) ? cast.playing : null;
    player.setVisibility(playing == null ? View.GONE : View.VISIBLE);
    if (playing != null) {
      toggle.kind = playing ? "pause" : "play";
      toggle.setContentDescription(playing ? "暫停" : "播放");
      toggle.invalidate();
      mediaText.setText(cast.title.isEmpty() ? (playing ? "播放中" : "已暫停") : cast.title);
      timeline.setVisibility(cast.duration > 0 ? View.VISIBLE : View.GONE);
      if (!tracking) {
        timeline.setMax(Math.max(cast.duration, 1));
        timeline.setProgress(cast.seconds);
        clock.setText(cast.duration > 0 ? time(cast.seconds) + " / " + time(cast.duration) : "");
      }
    } else tracking = false;
    status.setText("●  " + (r != null && r.closed ? "未連線" : state));
    status.setTextColor(on ? accent : sub);
    notice.setText(r == null ? "點此搜尋同一個 Wi-Fi 的電視" : r.closed ? r.status + " · 點此重連" : "");
    notice.setVisibility(r == null || r.closed ? View.VISIBLE : View.GONE);
    for (View v : new View[] {pad, home, back}) enabled(v, on);
    enabled(power, supports(32));
    enabled(keyboard, supports(4));
    volumeHelp.setVisibility(supports(64) && r.volumeUnavailable ? View.VISIBLE : View.GONE);
    enabled(mic, supports(8) && !r.finishing);
    enabled(volume, supports(64));
    enabled(yt, supports(512));
    enabled(nf, supports(512));
    boolean rec = on && (r.listening || r.pending);
    mic.setBackground(pill(rec ? 0xffc13840 : 0xff007569, d(36)));
    mic.setContentDescription(rec ? "停止語音" : "語音搜尋");
    volume.setVisibility(!on || supports(64) ? View.VISIBLE : View.GONE);
    shortcuts.setVisibility(!on || supports(512) ? View.VISIBLE : View.GONE);
    for (int i = 0; i < pad.getChildCount(); i++) pad.getChildAt(i).setEnabled(on);
    for (int i = 0; i < volumeRow.getChildCount(); i++)
      volumeRow.getChildAt(i).setEnabled(supports(64));
    int m = on ? r.muted : -1;
    mute.kind = m < 0 ? "unknown" : m == 1 ? "mute" : "sound";
    mute.color = m == 1 ? 0xffef4549 : ink;
    mute.invalidate();
    mute.setContentDescription(m == 1 ? "取消靜音" : "靜音");
    level.setVisibility(on && r.max > 0 ? View.VISIBLE : View.INVISIBLE);
    if (on && r.max > 0) {
      level.setMax(r.max);
      level.setProgress(m == 1 ? 0 : r.level);
    }
    if (r != null && r.asking && active) {
      if (pairBox == null) pairDialog(r);
      else pairBox.setMessage(r.status);
    } else if (pairBox != null) {
      pairBox.dismiss();
      pairBox = null;
    }
  }

  void press(int code) {
    if (!online()) return;
    String name;
    switch (code) {
      case 3:
        name = "首頁";
        break;
      case 4:
        name = "返回";
        break;
      case 19:
        name = "上";
        break;
      case 20:
        name = "下";
        break;
      case 21:
        name = "左";
        break;
      case 22:
        name = "右";
        break;
      case 23:
        name = "確認";
        break;
      case 24:
        name = "音量＋";
        break;
      case 25:
        name = "音量－";
        break;
      case 164:
        name = "靜音";
        break;
      case 26:
        name = "電源";
        break;
      case 178:
        name = "輸入來源";
        break;
      case 85:
        name = "播放或暫停";
        break;
      case 89:
        name = "倒轉";
        break;
      case 90:
        name = "快轉";
        break;
      default:
        name = "鍵盤";
    }
    remote.press(code, name);
  }

  void voice() {
    if (!supports(8)) return;
    if (remote.listening) {
      remote.finishVoice();
      return;
    }
    if (remote.pending) {
      remote.stopVoice();
      return;
    }
    if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
        != PackageManager.PERMISSION_GRANTED) {
      dialog()
          .setTitle("語音搜尋")
          .setMessage("點麥克風後，將你的語音傳到電視上的 Google 語音助理。再次點按可停止，最長 10 秒。TVRemote 不保存錄音。")
          .setPositiveButton(
              "繼續",
              (d, i) ->
                  requestPermissions(new String[] {android.Manifest.permission.RECORD_AUDIO}, 77))
          .setNegativeButton("取消", null)
          .show();
      return;
    }
    remote.requestVoice();
  }

  @Override
  public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
    super.onRequestPermissionsResult(request, permissions, results);
    if (request == 77)
      toast(results.length > 0 && results[0] == 0 ? "再點麥克風開始語音搜尋" : "未允許麥克風，仍可使用鍵盤");
  }

  void toast(String s) {
    Toast.makeText(this, s, Toast.LENGTH_SHORT).show();
  }

  AlertDialog.Builder dialog() {
    return new AlertDialog.Builder(
        this,
        dark
            ? android.R.style.Theme_Material_Dialog_Alert
            : android.R.style.Theme_Material_Light_Dialog_Alert);
  }

  EditText input(String hint) {
    EditText e = new EditText(this);
    e.setTextColor(ink);
    e.setHintTextColor(sub);
    e.setSingleLine();
    e.setHint(hint);
    e.setImeOptions(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
    e.setPadding(d(22), d(12), d(22), d(12));
    return e;
  }

  void pairDialog(Remote r) {
    EditText code = input("0–9、A–F");
    code.setInputType(
        InputType.TYPE_CLASS_TEXT
            | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
            | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
    code.setFilters(new InputFilter[] {new InputFilter.LengthFilter(6), new InputFilter.AllCaps()});
    pairBox =
        dialog()
            .setTitle(r.tv.name)
            .setMessage(r.status)
            .setView(code)
            .setNegativeButton("取消", (s, i) -> disconnect())
            .setOnCancelListener(s -> disconnect())
            .setPositiveButton("確認配對", null)
            .show();
    pairBox
        .getButton(-1)
        .setOnClickListener(
            v -> {
              String value = code.getText().toString().trim();
              if (!value.matches("[0-9a-fA-F]{6}")) {
                code.setError("請輸入 6 碼");
                return;
              }
              code.setText("");
              r.submit(value);
            });
  }

  void listTVs() {
    list.removeAllViews();
    if (remote != null) {
      Remote.TV tv = discovery.found.getOrDefault(remote.tv.name, remote.tv);
      option(
          "中斷連線",
          () -> {
            prefs.edit().remove("last").apply();
            disconnect();
          });
      option(
          "重新配對",
          () ->
              dialog()
                  .setTitle("重新配對？")
                  .setMessage("請確認電視是「" + tv.name + "」。成功後才會更新這台電視的配對資料。")
                  .setNegativeButton("取消", null)
                  .setPositiveButton("繼續", (s, i) -> connect(tv, true))
                  .show());
    }
    for (Remote.TV tv : discovery.found.values()) option(tv.name, () -> connect(tv, false));
    option(
        discovery.failed ? "搜尋失敗 · 重新搜尋" : "重新搜尋",
        () -> {
          discover();
          deviceMenu();
        });
    option("手動輸入 IP", this::manual);
    option("回報問題", this::report);
  }

  void option(String text, Runnable fn) {
    Button b = new Button(this, null, android.R.attr.borderlessButtonStyle);
    b.setText(text);
    b.setTextColor(ink);
    b.setAllCaps(false);
    b.setOnClickListener(
        v -> {
          deviceBox.dismiss();
          fn.run();
        });
    list.addView(b, MATCH_PARENT, d(52));
  }

  void deviceMenu() {
    list = row(true);
    ScrollView scroll = new ScrollView(this);
    scroll.addView(list);
    deviceBox =
        dialog()
            .setTitle("選擇電視")
            .setMessage("請與 Google TV 連上同一個 Wi-Fi。")
            .setView(scroll)
            .setNegativeButton("關閉", null)
            .show();
    listTVs();
  }

  void manual() {
    EditText address = input("電視的 IP 位址");
    address.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
    AlertDialog box =
        dialog()
            .setTitle("手動連線")
            .setView(address)
            .setNegativeButton("取消", null)
            .setPositiveButton("連線", null)
            .show();
    box.getButton(-1)
        .setOnClickListener(
            v -> {
              String ip = address.getText().toString().trim();
              if (!android.util.Patterns.IP_ADDRESS.matcher(ip).matches()) {
                address.setError("請輸入有效的 IP");
                return;
              }
              box.dismiss();
              connect(new Remote.TV(ip, ip, 6466), false);
            });
  }

  void keyboardDialog() {
    EditText t = input("請先選取電視上的文字欄位");
    t.setFilters(new InputFilter[] {new InputFilter.LengthFilter(2048)});
    dialog()
        .setTitle("鍵盤")
        .setView(t)
        .setPositiveButton(
            "傳送文字",
            (s, i) -> {
              if (online()) remote.enter(t.getText().toString());
            })
        .setNeutralButton("刪除", (s, i) -> press(67))
        .setNegativeButton("關閉", null)
        .show();
  }

  void more() {
    String[] items =
        online() ? new String[] {"播放或暫停", "倒轉", "快轉", "切換輸入來源", "回報問題"} : new String[] {"回報問題"};
    dialog()
        .setTitle("更多")
        .setItems(
            items,
            (s, i) -> {
              if (i == items.length - 1) report();
              else press(new int[] {85, 89, 90, 178}[i]);
            })
        .show();
  }

  void report() {
    Remote r = remote;
    StringBuilder s =
        new StringBuilder("TVRemote 1.0 (2) · Android " + android.os.Build.VERSION.SDK_INT + "\n");
    if (r != null && r.online) {
      s.append("已連線\n");
      if ((r.features & 64) == 0) s.append("電視未提供音量控制");
      else s.append(r.muted < 0 ? "尚未收到音量回報" : "最近一次" + r.volume());
    } else s.append("未連線");
    s.append("\n\n最近 60 秒（最多 120 筆，由新到舊）\n").append(events.history());
    new Report(this, s.toString()).show();
  }
}
