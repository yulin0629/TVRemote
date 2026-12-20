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
import java.util.*;

public final class MainActivity extends Activity implements Remote.Listener {
  Remote remote;
  Discovery discovery;
  final Events events = new Events(SystemClock::elapsedRealtime);
  private SharedPreferences prefs;
  private TVLibrary library;
  private LoungePanel panel;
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
  private Cast seekReceiver;
  private int seekSession;
  private String seekTransport;
  boolean dark, active;
  int ink, face, sub, accent, bg, gap;
  AlertDialog pairBox;
  private DevicePicker picker;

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
    library = new TVLibrary(prefs);
    picker = new DevicePicker(this, library);
    buildUI();
  }

  @Override
  protected void onStart() {
    super.onStart();
    active = true;
    discover();
    if (library.hasLast()) {
      Remote.TV saved = library.preferred(discovery.found);
      if (saved != null) {
        connect(saved, false);
        // Give other saved TVs time to appear only if the last one is unreachable.
        main.postDelayed(restore, 1200);
      }
    }
  }

  private final Handler main = new Handler(Looper.getMainLooper());
  private final Runnable restore = this::reconnect;

  private void reconnect() {
    if (!active || remote == null || remote.online || remote.asking || remote.identityChanged) return;
    Remote.TV target = library.preferred(discovery.found);
    if (target != null && (!remote.matches(target) || !target.host.equals(remote.tv.host)
        || target.port != remote.tv.port)) connect(target, false);
  }

  void forget(Remote.TV tv) {
    main.removeCallbacks(restore);
    if (remote != null && remote.matches(tv)) disconnect();
    try {
      library.forget(tv);
    } catch (Exception e) {
      toast(getString(R.string.forget_failed));
    }
    picker.refresh();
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

  private void deviceMenu() {
    main.removeCallbacks(restore);
    picker.show();
  }

  void renamed() {
    render(remote);
    picker.refresh();
  }

  void devicesChanged() {
    if (!active) return;
    picker.refresh();
    if (online()) connected(remote);
    else if (remote != null && remote.closed) reconnectMoved(remote);
  }

  @Override
  public void connected(Remote r) {
    if (!active || r != remote || !r.online || discovery == null) return;
    main.removeCallbacks(restore);
    r.attachCast(discovery.castIds.get(r.tv.host));
  }

  private boolean reconnectMoved(Remote r) {
    if (r.identityChanged || discovery == null || !library.hasPairing(r.tv)) return false;
    Remote.TV newer = discovery.found.get(r.tv.key());
    if (newer == null || (newer.host.equals(r.tv.host) && newer.port == r.tv.port)) return false;
    connect(newer, false);
    return true;
  }

  void disconnect() {
    main.removeCallbacks(restore);
    if (keyboardBox != null) keyboardBox.dismiss();
    if (pairBox != null) {
      pairBox.dismiss();
      pairBox = null;
    }
    if (panel != null) {
      panel.close();
      panel = null;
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
    remote = new Remote(tv, library, this, events);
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
    Icon tv = new Icon(this, "tv", ink, getString(R.string.choose_tv));
    tv.setBackground(pill(face, d(32)));
    select.addView(tv, d(50), d(50));
    LinearLayout name = row(true);
    name.setPadding(d(12), 0, d(6), 0);
    title = label(getString(R.string.choose_tv) + "  ⌄", 19, ink, true);
    status = label("●  " + getString(R.string.offline), 14, sub, false);
    title.setGravity(Gravity.START);
    status.setGravity(Gravity.START);
    status.setPadding(0, d(3), 0, 0);
    name.addView(title, MATCH_PARENT, WRAP_CONTENT);
    name.addView(status, MATCH_PARENT, WRAP_CONTENT);
    select.addView(name, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
    header.addView(select, new LinearLayout.LayoutParams(0, d(small ? 50 : 60), 1));
    power = button("power", getString(R.string.power), 0xffdb5054, face, () -> press(26));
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
            getString(R.string.play),
            Color.WHITE,
            0xff007569,
            () -> {
              Cast receiver = online() ? remote.cast : null;
              Boolean playing = receiver != null && receiver.accepts(remote.app) ? receiver.playing : null;
              if (playing != null) {
                remote.press(playing ? 127 : 126);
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
    timeline.setLayoutDirection(View.LAYOUT_DIRECTION_LTR);
    timeline.setContentDescription(getString(R.string.position));
    timeline.setProgressTintList(ColorStateList.valueOf(accent));
    timeline.setThumbTintList(ColorStateList.valueOf(accent));
    timeline.setOnSeekBarChangeListener(
        new SeekBar.OnSeekBarChangeListener() {
          public void onStartTrackingTouch(SeekBar view) {
            seekReceiver = online() ? remote.cast : null;
            if (seekReceiver != null) {
              seekSession = seekReceiver.session;
              seekTransport = seekReceiver.target;
            }
          }

          public void onProgressChanged(SeekBar view, int pos, boolean user) {
            if (user) clock.setText(time(pos) + " / " + time(view.getMax()));
          }

          public void onStopTrackingTouch(SeekBar view) {
            if (online() && seekReceiver != null && remote.cast == seekReceiver)
              seekReceiver.seek(view.getProgress(), seekSession, seekTransport);
            seekReceiver = null;
          }
        });
    info.addView(timeline, MATCH_PARENT, d(39));
    player.addView(info, new LinearLayout.LayoutParams(0, WRAP_CONTENT, 1));
    buttons.addView(player, MATCH_PARENT, WRAP_CONTENT);
    LinearLayout quick = row(false);
    back = button("back", getString(R.string.back), ink, face, () -> press(4));
    home = button("home", getString(R.string.home), ink, face, () -> press(3));
    mic = button("mic", getString(R.string.voice_search), Color.WHITE, 0xff007569, this::voice);
    keyboard = button("keyboard", getString(R.string.keyboard), ink, face, this::keyboardDialog);
    Icon more = button("more", getString(R.string.more), ink, face, this::more);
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
    volumeRow.setLayoutDirection(View.LAYOUT_DIRECTION_LTR);
    int surface = dark ? 0xff404448 : 0xffedf2f1;
    minus = button("minus", getString(R.string.quieter), ink, surface, () -> press(25));
    mute = button("unknown", getString(R.string.mute), ink, 0, () -> press(164));
    plus = button("plus", getString(R.string.louder), ink, surface, () -> press(24));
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
    volumeHelp = label(getString(R.string.volume_help), 14, accent, true);
    volumeHelp.setOnClickListener(
        v ->
            dialog()
                .setTitle(R.string.volume_question)
                .setMessage(
                    R.string.volume_guide)
                .setPositiveButton(R.string.got_it, null)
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
              youtubePanel(cast).open();
            } else if (a == nf && netflixToggle) press(85);
            else if (a == nf && remote.app.equals("com.netflix.ninja")) return;
            else remote.launch(a == yt ? "https://www.youtube.com" : "netflix://");
          });
      shortcuts.addView(v, new LinearLayout.LayoutParams(0, d(50), 1));
      if (v == yt) shortcuts.addView(new Space(this), d(15), 1);
    }
    add(buttons, shortcuts, MATCH_PARENT, WRAP_CONTENT, gap);
    samsungPlayback = row(false);
    samsungPlayback.setLayoutDirection(View.LAYOUT_DIRECTION_LTR);
    space(samsungPlayback);
    samsungPlayback.addView(button("play", getString(R.string.play), ink, face, () -> press(126)), d(52), d(52));
    space(samsungPlayback);
    samsungPlayback.addView(button("pause", getString(R.string.pause), ink, face, () -> press(127)), d(52), d(52));
    space(samsungPlayback);
    add(buttons, samsungPlayback, MATCH_PARENT, WRAP_CONTENT, gap);
    inline = row(false);
    subtitle = label(getString(R.string.captions), 16, ink, true);
    speed = label("", 16, ink, true);
    queue = label(getString(R.string.queue_short), 16, ink, true);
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
    seekReceiver = null;
    render(remote);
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

  private LoungePanel youtubePanel(Cast cast) {
    if (panel == null || !panel.attachedTo(cast)) {
      if (panel != null) panel.close();
      panel = new LoungePanel(this, cast);
    }
    return panel;
  }

  @Override
  public void refresh(Remote r) {
    if (remote != r || isDestroyed()) return;
    if (r != null && r.closed && reconnectMoved(r)) return;
    Cast receiver = online() ? r.cast : null;
    boolean youtube = isYouTube(receiver);
    boolean inlinePlayback = youtube && direct() && receiver.playing != null;
    if (panel != null && (!youtube || !panel.attachedTo(receiver) || (!inlinePlayback && !panel.visible()))) {
      panel.close();
      panel = null;
    }
    if (inlinePlayback) youtubePanel(receiver);
    render(r);
  }

  private void render(Remote r) {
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
    title.setText((r == null ? getString(R.string.choose_tv) : library.room(r.tv)) + "  ⌄");
    String state = r == null ? getString(R.string.offline) : getString(r.status);
    if (on) {
      if (r.pending) state = getString(R.string.starting_voice);
      else if (r.finishing) state = getString(R.string.finishing_voice);
      else if (r.listening) state = getString(R.string.listening);
      else if (r.status == R.string.connected) {
        if (samsung) state += " · Samsung";
        else if (r.app.equals("com.netflix.ninja")) state += " · Netflix";
        else if (r.app.equals("com.google.android.youtube.tv")) state += " · YouTube";
        else if (r.app.contains("launcher")) state += " · " + getString(R.string.home);
        else if (r.app.equals("com.google.android.katniss")) state += " · " + getString(R.string.assistant);
      }
    }
    Cast cast = on ? r.cast : null;
    boolean youtube = isYouTube(cast);
    Boolean playing = cast != null && cast.accepts(r.app) ? cast.playing : null;
    boolean showDirect = youtube && direct() && playing != null;
    boolean actions = showDirect && panel != null && panel.attachedTo(cast) && panel.renderActions();
    inline.setVisibility(actions ? View.VISIBLE : View.GONE);
    yt.setText(youtube ? getString(R.string.youtube_settings) : "▶  YouTube");
    boolean netflix = on && r.app.equals("com.netflix.ninja");
    netflixToggle = netflix && playing == null;
    nf.setText(netflixToggle ? getString(R.string.play_pause) : "NETFLIX");
    nf.setTextColor(netflixToggle ? accent : 0xffdf3037);
    nf.setContentDescription(netflixToggle ? getString(R.string.play_pause) : "Netflix");
    nf.setBackground(pill(netflixToggle ? (dark ? 0xff193b38 : 0xffc8eae4) : face, d(30)));
    int side = playing == null ? size : playerSize;
    if (pad.getLayoutParams().height != side) {
      pad.getLayoutParams().height = pad.getLayoutParams().width = side;
      pad.requestLayout();
    }
    player.setVisibility(playing == null ? View.GONE : View.VISIBLE);
    if (playing != null) {
      toggle.kind = playing ? "pause" : "play";
      toggle.setContentDescription(playing ? getString(R.string.pause) : getString(R.string.play));
      toggle.invalidate();
      mediaText.setText(cast.title.isEmpty() ? (playing ? getString(R.string.playing) : getString(R.string.paused)) : cast.title);
      timeline.setVisibility(cast.duration > 0 ? View.VISIBLE : View.GONE);
      if (seekReceiver != cast || !cast.target.equals(seekTransport) || cast.session != seekSession)
        seekReceiver = null;
      if (seekReceiver == null) {
        timeline.setMax(Math.max(cast.duration, 1));
        timeline.setProgress(cast.seconds);
        clock.setText(cast.duration > 0 ? time(cast.seconds) + " / " + time(cast.duration) : "");
      }
    } else {
      seekReceiver = null;
    }
    status.setText("●  " + (r != null && r.closed ? getString(R.string.offline) : state));
    status.setTextColor(on ? accent : sub);
    notice.setText(r == null ? getString(R.string.tap_search) : r.closed ? getString(r.status) + " · " + getString(R.string.retry_hint_short) : "");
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
    mic.setContentDescription(rec ? getString(R.string.stop_voice) : getString(R.string.voice_search));
    volumePanel.setVisibility(!on || supports(64) ? View.VISIBLE : View.GONE);
    shortcuts.setVisibility(
        !actions && (!on || supports(512) || netflixToggle || youtube) ? View.VISIBLE : View.GONE);
    for (int i = 0; i < pad.getChildCount(); i++) pad.getChildAt(i).setEnabled(on);
    for (Icon icon : new Icon[] {minus, mute, plus}) icon.setEnabled(supports(64));
    int m = on ? r.muted : -1;
    mute.kind = m < 0 ? "unknown" : m == 1 ? "mute" : "sound";
    mute.color = m == 1 ? 0xffef4549 : ink;
    mute.invalidate();
    mute.setContentDescription(m == 1 ? getString(R.string.unmute) : getString(R.string.mute));
    volumeValue.setText(m == 1 ? getString(R.string.mute) : on && r.max > 0 ? r.level + " / " + r.max : getString(R.string.volume));
    level.update(m == 1 ? 0 : on ? r.level : -1, on ? r.max : -1);
    if (r != null && r.asking && active) {
      if (pairBox == null) pairDialog(r);
      else pairBox.setMessage(getString(r.status));
    } else if (pairBox != null) {
      pairBox.dismiss();
      pairBox = null;
    }
  }

  void press(int code) {
    if (online()) remote.press(code);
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
          .setTitle(R.string.voice_search)
          .setMessage(R.string.voice_consent)
          .setPositiveButton(
              getString(R.string.continue_action),
              (d, i) ->
                  requestPermissions(new String[] {android.Manifest.permission.RECORD_AUDIO}, 77))
          .setNegativeButton(R.string.cancel, null)
          .show();
      return;
    }
    remote.requestVoice();
  }

  @Override
  public void onRequestPermissionsResult(int request, String[] permissions, int[] results) {
    super.onRequestPermissionsResult(request, permissions, results);
    if (request == 77)
      toast(results.length > 0 && results[0] == 0 ? getString(R.string.tap_mic) : getString(R.string.no_microphone));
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
            .setNegativeButton(R.string.cancel, (s, i) -> disconnect())
            .setOnCancelListener(s -> disconnect())
            .setPositiveButton(R.string.pair, null)
            .show();
    pairBox
        .getButton(-1)
        .setOnClickListener(
            v -> {
              String value = code.getText().toString().trim();
              if (!value.matches("[0-9a-fA-F]{6}")) {
                code.setError(getString(R.string.code_length));
                return;
              }
              code.setText("");
              r.submit(value);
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
    EditText t = input(getString(R.string.focus_tv));
    t.setFilters(new InputFilter[] {new InputFilter.LengthFilter(2048)});
    keyboardBox =
        dialog()
            .setTitle(R.string.keyboard)
            .setView(t)
            .setPositiveButton(
                getString(R.string.send_text),
                (s, i) -> {
                  if (remote == target && owner.equals(target.app))
                    target.enter(t.getText().toString());
                })
            .setNeutralButton(
                getString(R.string.delete),
                (s, i) -> {
                  if (remote == target && owner.equals(target.app)) press(67);
                })
            .setNegativeButton(R.string.close, null)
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
        items.add(getString(R.string.switch_netflix));
        actions.add(
            () -> {
              if (online()) remote.launch("netflix://");
            });
      }
      if (!remote.tv.samsung && direct()) {
        items.add(getString(R.string.hide_youtube));
        actions.add(() -> setDirect(false));
      }
      if (!remote.tv.samsung && !netflixToggle && player.getVisibility() != View.VISIBLE) {
        items.add(getString(R.string.play_pause));
        actions.add(() -> press(85));
      }
      Collections.addAll(items, getString(R.string.rewind), getString(R.string.fast_forward), getString(R.string.switch_input));
      actions.add(() -> press(89));
      actions.add(() -> press(90));
      actions.add(() -> press(178));
    }
    items.add(getString(R.string.report_issue));
    actions.add(this::report);
    dialog()
        .setTitle(R.string.more)
        .setItems(items.toArray(new String[0]), (s, i) -> actions.get(i).run())
        .show();
  }

  void report() {
    new Report(this, remote, events).show();
  }
}
