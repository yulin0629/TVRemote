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
  LinearLayout volumeRow, shortcuts, samsungPlayback;
  Controls.Pad pad;
  Controls.Icon mic, power, keyboard, mute, minus, plus, home, back;
  Controls.Gestures volume;
  VolumeTrack level;
  TextView volumeValue, subtitle, speed, queue;
  LinearLayout inline, volumePanel;
  boolean netflixToggle;
  int size, playerSize;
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
    if (prefs.contains("last")) main.postDelayed(restore, 1200);
  }

  private final Handler main = new Handler(Looper.getMainLooper());
  private final Runnable restore = this::reconnect;

  private String lastKey() {
    return (prefs.getBoolean("typedLast", false) ? "" : "g:") + prefs.getString("last", "");
  }

  private List<Remote.TV> savedTVs() {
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

  private void reconnect() {
    if (!active || remote != null) return;
    String last = lastKey();
    Remote.TV fallback = null;
    for (Remote.TV tv : savedTVs()) {
      Remote.TV live = discovery.found.get(tv.key());
      if (live != null) {
        connect(live, false);
        return;
      }
      if (tv.key().equals(last)) fallback = tv;
    }
    if (fallback != null) connect(fallback, false);
  }

  private String room(Remote.TV tv) {
    return prefs.getString(tv.roomKey(), tv.name);
  }

  private void rename(Remote.TV tv) {
    EditText name = input(tv.name);
    String key = tv.roomKey();
    name.setFilters(new InputFilter[] {new InputFilter.LengthFilter(32)});
    name.setText(prefs.getString(key, ""));
    name.selectAll();
    dialog()
        .setTitle("重新命名")
        .setMessage(tv.name)
        .setView(name)
        .setNegativeButton("取消", null)
        .setPositiveButton(
            "儲存",
            (d, i) -> {
              String label = name.getText().toString().trim();
              prefs
                  .edit()
                  .putString(key, label.isEmpty() || label.equals(tv.name) ? null : label)
                  .apply();
              refresh(remote);
              listTVs();
            })
        .show();
  }

  private void confirmForget(Remote.TV tv) {
    dialog()
        .setTitle("忘記此裝置？")
        .setMessage("將從本機移除「" + room(tv) + "」的配對資料和自訂名稱。下次連線需重新配對。")
        .setNegativeButton("取消", null)
        .setPositiveButton("忘記", (dialog, which) -> forget(tv))
        .show();
  }

  private void forget(Remote.TV tv) {
    main.removeCallbacks(restore);
    if (remote != null && remote.matches(tv)) disconnect();
    String slot = tv.slot();
    try {
      if (!tv.samsung) Identity.remove(prefs.getString(slot + "key", null));
      SharedPreferences.Editor edit = prefs.edit().remove(tv.roomKey());
      for (String field : new String[] {"key", "token", "pin", "addr", "name", "port", "seen"})
        edit.remove(slot + field);
      if (tv.key().equals(lastKey())) edit.remove("last").remove("typedLast");
      if (!edit.commit()) throw new java.io.IOException();
    } catch (Exception e) {
      toast("未能清除所有配對資料，請再試一次。");
    }
    listTVs();
  }

  @Override
  protected void onPause() {
    pad.stop();
    volume.stop();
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

  private String lastApp = "";

  @Override
  public boolean dispatchTouchEvent(MotionEvent event) {
    if (event.getActionMasked() == MotionEvent.ACTION_DOWN && pad != null) {
      pad.stop();
      volume.stop();
    }
    return super.dispatchTouchEvent(event);
  }

  private boolean hasPairing(Remote.TV tv) {
    return prefs.contains(tv.slot() + (tv.samsung ? "token" : "key"));
  }

  void devicesChanged() {
    if (!active) return;
    if (deviceBox != null && deviceBox.isShowing()) listTVs();
    if (online()) remote.attachCast(discovery.castIds.get(remote.tv.host));
    if (remote != null && remote.closed && hasPairing(remote.tv)) {
      Remote.TV fresh = discovery.found.get(remote.tv.key());
      if (fresh != null && !fresh.host.equals(remote.tv.host)) connect(fresh, false);
    }
  }

  void disconnect() {
    main.removeCallbacks(restore);
    if (keyboardBox != null) keyboardBox.dismiss();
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
    boolean wide = cfg.screenWidthDp >= 620 && cfg.screenWidthDp > cfg.screenHeightDp;
    boolean tablet = cfg.screenWidthDp >= 680;
    int w = Math.min(cfg.screenWidthDp - 32, wide ? 1030 : tablet ? 720 : 480);
    int h = cfg.screenHeightDp;
    boolean small = !wide && h < 700;
    gap = d(small ? 7 : h < 740 ? 12 : 17);
    if (wide) {
      size = d(Math.min(w * .46f, Math.max(210, h - 150)));
      playerSize = size;
    } else {
      size = d(Math.min(w, Math.max(210, h - (tablet ? 480 : 438))));
      playerSize = Math.min(size, Math.max(d(156), size - d(78)));
    }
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
    center.setPadding(d(16), small ? 0 : d(8), d(16), small ? d(3) : d(8));
    root.addView(center, new ScrollView.LayoutParams(MATCH_PARENT, WRAP_CONTENT));
    center.addView(content, d(w), WRAP_CONTENT);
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
    header.addView(select, new LinearLayout.LayoutParams(0, d(small ? 50 : 60), 1));
    power = button("power", "電源", 0xffdb5054, face, () -> press(26));
    header.addView(power, d(50), d(50));
    content.addView(header, MATCH_PARENT, WRAP_CONTENT);
    notice = label("", 14, accent, true);
    notice.setOnClickListener(
        v -> {
          if (remote != null && remote.closed)
            connect(discovery.found.getOrDefault(remote.tv.key(), remote.tv), false);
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
    add(work, buttons, wide ? d(w - 22) - size : MATCH_PARENT, WRAP_CONTENT, wide ? 0 : gap);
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
    timeline.setProgressTintList(ColorStateList.valueOf(accent));
    timeline.setThumbTintList(ColorStateList.valueOf(accent));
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
    for (Icon b : new Icon[] {back, home, keyboard, mic, more}) {
      if (quick.getChildCount() > 0) space(quick);
      quick.addView(b, d(48), d(48));
    }
    add(buttons, quick, MATCH_PARENT, WRAP_CONTENT, 0);
    ((LinearLayout.LayoutParams) player.getLayoutParams()).bottomMargin = gap;
    volumePanel = row(true);
    volumePanel.setBackground(pill(face, d(26)));
    volumePanel.setPadding(d(12), d(8), d(12), d(10));
    volumeRow = row(false);
    int surface = dark ? 0xff404448 : 0xffedf2f1;
    minus = button("minus", "降低音量", ink, surface, () -> press(25));
    mute = button("unknown", "靜音", ink, 0, () -> press(164));
    plus = button("plus", "提高音量", ink, surface, () -> press(24));
    volumeValue = label("", 18, ink, true);
    volumeValue.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
    volumeValue.setPadding(d(4), 0, 0, 0);
    volumeRow.addView(mute, d(48), d(48));
    volumeRow.addView(volumeValue, new LinearLayout.LayoutParams(0, d(48), 1));
    volumeRow.addView(minus, d(48), d(48));
    volumeRow.addView(new Space(this), d(9), 1);
    volumeRow.addView(plus, d(48), d(48));
    volume = new Gestures(this, true, this::press);
    volume.addView(volumeRow, MATCH_PARENT, d(48));
    level = new VolumeTrack(this, accent, dark);
    FrameLayout.LayoutParams line =
        new FrameLayout.LayoutParams(MATCH_PARENT, d(48), Gravity.BOTTOM);
    volume.addView(level, line);
    volumePanel.addView(volume, MATCH_PARENT, d(103));
    add(buttons, volumePanel, MATCH_PARENT, WRAP_CONTENT, gap);
    volumeHelp = label("電視未回報音量 · 查看設定", 14, accent, true);
    volumeHelp.setOnClickListener(
        v ->
            dialog()
                .setTitle("手機無法調整音量？")
                .setMessage(
                    "在 Google TV 開啟「設定 → 遙控器與配件 → 設定遙控器按鈕 → 音量控制」，選擇 Chromecast"
                        + " 或串流裝置本身。這也會改變實體遙控器控制的音量。部分電視與外接音響仍需用原廠遙控器。")
                .setPositiveButton("知道了", null)
                .show());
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
            if (a == yt && isYouTube(cast)) {
              Lounge current = cast.screenHandler;
              if (current != null) current.open();
              else new Lounge(this, cast).open();
            } else if (a == nf && netflixToggle) press(85);
            else if (a == nf && remote.app.equals("com.netflix.ninja")) return;
            else remote.launch(a == yt ? "https://www.youtube.com" : "netflix://");
          });
      shortcuts.addView(v, new LinearLayout.LayoutParams(0, d(50), 1));
      if (v == yt) shortcuts.addView(new Space(this), d(15), 1);
    }
    add(buttons, shortcuts, MATCH_PARENT, WRAP_CONTENT, gap);
    samsungPlayback = row(false);
    space(samsungPlayback);
    samsungPlayback.addView(button("play", "播放", ink, face, () -> press(126)), d(52), d(52));
    space(samsungPlayback);
    samsungPlayback.addView(button("pause", "暫停", ink, face, () -> press(127)), d(52), d(52));
    space(samsungPlayback);
    add(buttons, samsungPlayback, MATCH_PARENT, WRAP_CONTENT, gap);
    inline = row(false);
    subtitle = label("字幕", 16, ink, true);
    speed = label("", 16, ink, true);
    queue = label("待播", 16, ink, true);
    for (TextView v : new TextView[] {subtitle, speed, queue}) {
      v.setBackground(pill(face, d(30)));
      v.setFocusable(true);
      LinearLayout.LayoutParams params =
          new LinearLayout.LayoutParams(0, d(52), v == queue ? 1.2f : 1f);
      params.setMargins(d(3), 0, d(3), 0);
      inline.addView(v, params);
    }
    add(buttons, inline, MATCH_PARENT, WRAP_CONTENT, gap);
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

  private boolean isYouTube(Cast c) {
    return online() && c != null && c.youtube && !c.closed && c.accepts(remote.app);
  }

  boolean direct() {
    return prefs.getBoolean("directYouTube", false);
  }

  void setDirect(boolean enabled) {
    prefs.edit().putBoolean("directYouTube", enabled).apply();
    refresh(remote);
  }

  public void refresh(Remote r) {
    if (remote != r || isDestroyed()) return;
    if (r != null && r.closed && discovery != null) {
      Remote.TV newer = discovery.found.get(r.tv.key());
      if (newer != null
          && !newer.host.equals(r.tv.host)
          && hasPairing(r.tv)) {
        connect(newer, false);
        return;
      }
    }
    boolean on = online();
    boolean samsung = on && r.tv.samsung;
    samsungPlayback.setVisibility(samsung ? View.VISIBLE : View.GONE);
    for (View v : new View[] {mic, power, keyboard})
      v.setVisibility(samsung ? View.GONE : View.VISIBLE);
    if (keyboardBox != null && (!on || !r.app.equals(keyboardOwner))) keyboardBox.dismiss();
    if (!on || !r.app.equals(lastApp)) {
      pad.stop();
      volume.stop();
      lastApp = on ? r.app : "";
    }
    if (on) pad.timing = volume.timing = r.timing;
    title.setText((r == null ? "選擇電視" : room(r.tv)) + "  ⌄");
    String state = r == null ? "未連線" : r.status;
    if (on) {
      if (r.pending) state = "正在喚起語音助理";
      else if (r.finishing) state = "收音結束，等待電視回應…";
      else if (r.listening) state = "聆聽中 · 再點一次結束";
      else if (state.equals("已連線")) {
        if (samsung) state += " · Samsung";
        else if (r.app.equals("com.netflix.ninja")) state += " · Netflix";
        else if (r.app.equals("com.google.android.youtube.tv")) state += " · YouTube";
        else if (r.app.contains("launcher")) state += " · 首頁";
        else if (r.app.equals("com.google.android.katniss")) state += " · 語音助理";
      }
    }
    if (on && discovery != null) r.attachCast(discovery.castIds.get(r.tv.host));
    Cast cast = on ? r.cast : null;
    boolean youtube = isYouTube(cast);
    Boolean playing = cast != null && cast.accepts(r.app) ? cast.playing : null;
    boolean showDirect = youtube && direct() && playing != null;
    Lounge lounge = cast == null ? null : cast.screenHandler;
    if (lounge != null && (!youtube || (!showDirect && !lounge.visible()))) {
      lounge.close();
      lounge = null;
    }
    if (showDirect && lounge == null) {
      lounge = new Lounge(this, cast);
      lounge.start();
    }
    boolean actions = showDirect && lounge.renderActions();
    inline.setVisibility(actions ? View.VISIBLE : View.GONE);
    yt.setText(youtube ? "YouTube 設定" : "▶  YouTube");
    boolean netflix = on && r.app.equals("com.netflix.ninja");
    netflixToggle = netflix && playing == null;
    nf.setText(netflixToggle ? "播放或暫停" : "NETFLIX");
    nf.setTextColor(netflixToggle ? accent : 0xffdf3037);
    nf.setContentDescription(netflixToggle ? "播放或暫停" : "Netflix");
    nf.setBackground(pill(netflixToggle ? (dark ? 0xff193b38 : 0xffc8eae4) : face, d(30)));
    int side = playing == null ? size : playerSize;
    if (pad.getLayoutParams().height != side) {
      pad.getLayoutParams().height = pad.getLayoutParams().width = side;
      pad.requestLayout();
    }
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
    enabled(yt, youtube || supports(512));
    enabled(nf, netflixToggle || (!netflix && supports(512)));
    nf.setVisibility(netflix && !netflixToggle ? View.GONE : View.VISIBLE);
    boolean rec = on && (r.listening || r.pending);
    mic.setBackground(pill(rec ? 0xffc13840 : 0xff007569, d(36)));
    mic.setContentDescription(rec ? "停止語音" : "語音搜尋");
    volumePanel.setVisibility(!on || supports(64) ? View.VISIBLE : View.GONE);
    shortcuts.setVisibility(
        !actions && (!on || supports(512) || netflixToggle || youtube) ? View.VISIBLE : View.GONE);
    for (int i = 0; i < pad.getChildCount(); i++) pad.getChildAt(i).setEnabled(on);
    for (Icon icon : new Icon[] {minus, mute, plus}) icon.setEnabled(supports(64));
    int m = on ? r.muted : -1;
    mute.kind = m < 0 ? "unknown" : m == 1 ? "mute" : "sound";
    mute.color = m == 1 ? 0xffef4549 : ink;
    mute.invalidate();
    mute.setContentDescription(m == 1 ? "取消靜音" : "靜音");
    volumeValue.setText(m == 1 ? "靜音" : on && r.max > 0 ? r.level + " / " + r.max : "音量");
    level.update(m == 1 ? 0 : on ? r.level : -1, on ? r.max : -1);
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
      case 126:
        name = "播放";
        break;
      case 127:
        name = "暫停";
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
      Remote.TV tv = discovery.found.getOrDefault(remote.tv.key(), remote.tv);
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
    List<Remote.TV> saved = savedTVs();
    Map<String, Remote.TV> nearby = new LinkedHashMap<>(discovery.found);
    for (Remote.TV tv : saved) {
      Remote.TV live = nearby.remove(tv.key());
      if (live != null) savedRow(live, true);
    }
    for (Remote.TV tv : nearby.values()) option(tv.name, () -> connect(tv, false));
    for (Remote.TV tv : saved) {
      if (!discovery.found.containsKey(tv.key())) savedRow(tv, false);
    }
    option(
        discovery.failed ? "搜尋失敗 · 重新搜尋" : "重新搜尋",
        () -> {
          discover();
          deviceMenu();
        });
    option("手動輸入 IP", () -> manual(false));
    option("三星電視 · 手動輸入 IP", () -> manual(true));
    option("回報問題", this::report);
  }

  void savedRow(Remote.TV tv, boolean nearby) {
    LinearLayout line = row(false);
    String title = room(tv);
    String subline = title.equals(tv.name) ? "" : tv.name;
    if (!nearby) subline = subline.isEmpty() ? "未搜尋到" : subline + " · 未搜尋到";
    Button device =
        menuButton(title + (subline.isEmpty() ? "" : "\n" + subline), () -> connect(tv, false));
    device.setMaxLines(2);
    device.setEllipsize(TextUtils.TruncateAt.END);
    line.addView(device, new LinearLayout.LayoutParams(0, d(64), 1));
    Button edit = new Button(this, null, android.R.attr.borderlessButtonStyle);
    edit.setText("⋯");
    edit.setTextSize(25);
    edit.setTextColor(ink);
    edit.setContentDescription("管理" + title);
    edit.setOnClickListener(
        v -> {
          PopupMenu menu = new PopupMenu(this, edit);
          menu.getMenu().add("重新命名").setOnMenuItemClickListener(item -> {
            rename(tv);
            return true;
          });
          menu.getMenu().add("忘記此裝置").setOnMenuItemClickListener(item -> {
            confirmForget(tv);
            return true;
          });
          menu.show();
        });
    line.addView(edit, d(56), d(52));
    // Swiping opens the same choices as the menu. Never pair or delete on a swipe.
    device.setOnTouchListener(
        new View.OnTouchListener() {
          float startX, startY;
          boolean sliding;

          public boolean onTouch(View v, MotionEvent e) {
            float dx = startX - e.getX();
            switch (e.getActionMasked()) {
              case MotionEvent.ACTION_DOWN:
                startX = e.getX();
                startY = e.getY();
                sliding = false;
                break;
              case MotionEvent.ACTION_MOVE:
                if (Math.abs(dx) > ViewConfiguration.get(v.getContext()).getScaledTouchSlop()) {
                  sliding = true;
                  v.setPressed(false);
                }
                break;
              case MotionEvent.ACTION_UP:
                if (dx > d(44) && dx > Math.abs(startY - e.getY())) {
                  v.setPressed(false);
                  edit.performClick();
                  return true;
                }
                return sliding;
            }
            return false;
          }
        });
    list.addView(line, MATCH_PARENT, WRAP_CONTENT);
  }

  void option(String text, Runnable fn) {
    list.addView(menuButton(text, fn), MATCH_PARENT, d(52));
  }

  Button menuButton(String text, Runnable fn) {
    Button b = new Button(this, null, android.R.attr.borderlessButtonStyle);
    b.setText(text);
    b.setTextColor(ink);
    b.setAllCaps(false);
    b.setOnClickListener(
        v -> {
          deviceBox.dismiss();
          fn.run();
        });
    return b;
  }

  void deviceMenu() {
    main.removeCallbacks(restore);
    list = row(true);
    ScrollView scroll = new ScrollView(this);
    scroll.addView(list);
    deviceBox =
        dialog()
            .setTitle("選擇電視")
            .setMessage("請與 Google TV 或三星電視連上同一個 Wi-Fi。")
            .setView(scroll)
            .setNegativeButton("關閉", null)
            .show();
    listTVs();
  }

  void manual(boolean samsung) {
    EditText address = input("電視的 IP 位址");
    address.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
    AlertDialog box =
        dialog()
            .setTitle(samsung ? "三星電視" : "手動連線")
            .setMessage(samsung ? "輸入電視的區網 IP，並在電視上允許 TVRemote。" : null)
            .setView(address)
            .setNegativeButton("取消", null)
            .setPositiveButton("連線", null)
            .show();
    box.getButton(-1)
        .setOnClickListener(
            v -> {
              String ip = address.getText().toString().trim();
              if (samsung
                  ? !Samsung.local(ip)
                  : !android.util.Patterns.IP_ADDRESS.matcher(ip).matches()) {
                address.setError(samsung ? "請輸入區網 IPv4 位址" : "請輸入有效的 IP");
                return;
              }
              box.dismiss();
              connect(
                  samsung
                      ? new Remote.TV("Samsung · " + ip, ip, "", null)
                      : new Remote.TV(ip, ip, 6466),
                  false);
            });
  }

  private AlertDialog keyboardBox;
  private String keyboardOwner;

  public void showKeyboard(Remote r, String owner) {
    if (remote != r
        || !active
        || !supports(4)
        || !r.app.equals(owner)
        || !hasWindowFocus()
        || r.pending
        || r.listening
        || r.finishing) return;
    keyboardDialog();
  }

  void keyboardDialog() {
    if (!supports(4) || (keyboardBox != null && keyboardBox.isShowing())) return;
    Remote target = remote;
    String owner = target.app;
    keyboardOwner = owner;
    EditText t = input("請先選取電視上的文字欄位");
    t.setFilters(new InputFilter[] {new InputFilter.LengthFilter(2048)});
    keyboardBox =
        dialog()
            .setTitle("鍵盤")
            .setView(t)
            .setPositiveButton(
                "傳送文字",
                (s, i) -> {
                  if (remote == target && owner.equals(target.app))
                    target.enter(t.getText().toString());
                })
            .setNeutralButton(
                "刪除",
                (s, i) -> {
                  if (remote == target && owner.equals(target.app)) press(67);
                })
            .setNegativeButton("關閉", null)
            .create();
    keyboardBox.setOnDismissListener(
        d -> {
          if (d == keyboardBox) keyboardBox = null;
        });
    keyboardBox
        .getWindow()
        .setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE);
    t.requestFocus();
    keyboardBox.show();
  }

  void more() {
    List<String> items = new ArrayList<>();
    List<Runnable> actions = new ArrayList<>();
    if (online()) {
      if (inline.getVisibility() == View.VISIBLE && supports(512)) {
        items.add("切換到 Netflix");
        actions.add(
            () -> {
              if (online()) remote.launch("netflix://");
            });
      }
      if (!remote.tv.samsung && direct()) {
        items.add("收起 YouTube 操作列");
        actions.add(() -> setDirect(false));
      }
      if (!remote.tv.samsung && !netflixToggle && player.getVisibility() != View.VISIBLE) {
        items.add("播放或暫停");
        actions.add(() -> press(85));
      }
      Collections.addAll(items, "倒轉", "快轉", "切換輸入來源");
      actions.add(() -> press(89));
      actions.add(() -> press(90));
      actions.add(() -> press(178));
    }
    items.add("回報問題");
    actions.add(this::report);
    dialog()
        .setTitle("更多")
        .setItems(items.toArray(new String[0]), (s, i) -> actions.get(i).run())
        .show();
  }

  void report() {
    Remote r = remote;
    String version = "";
    try {
      android.content.pm.PackageInfo info = getPackageManager().getPackageInfo(getPackageName(), 0);
      version = " " + info.versionName + " (" + info.getLongVersionCode() + ")";
    } catch (PackageManager.NameNotFoundException ignored) {
    }
    StringBuilder s = new StringBuilder("TVRemote" + version + " · Android " + Build.VERSION.SDK_INT + "\n");
    if (r != null && r.online) {
      s.append("已連線\n");
      if ((r.features & 64) == 0) s.append("電視未提供音量控制");
      else s.append(r.muted < 0 ? "尚未收到音量回報" : "最近一次" + r.volume());
    } else s.append("未連線");
    s.append("\n\n最近 60 秒（最多 120 筆，由新到舊）\n").append(events.history());
    new Report(this, s.toString()).show();
  }
}
