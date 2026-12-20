package tw.yician.tvremote;

import static android.view.ViewGroup.LayoutParams.*;

import android.app.AlertDialog;
import android.text.*;
import android.view.*;
import android.widget.*;
import java.util.*;

final class DevicePicker {
  private final MainActivity ui;
  private final TVLibrary library;
  private AlertDialog deviceBox;
  private LinearLayout list;

  DevicePicker(MainActivity ui, TVLibrary library) {
    this.ui = ui;
    this.library = library;
  }

  private void rename(Remote.TV tv) {
    EditText name = ui.input(tv.name);
    name.setFilters(new InputFilter[] {new InputFilter.LengthFilter(32)});
    name.setText(library.alias(tv));
    name.selectAll();
    ui.dialog()
        .setTitle("重新命名")
        .setMessage(tv.name)
        .setView(name)
        .setNegativeButton("取消", null)
        .setPositiveButton(
            "儲存",
            (d, i) -> {
              String label = name.getText().toString().trim();
              library.rename(tv, label);
              ui.renamed();
            })
        .show();
  }

  private void confirmForget(Remote.TV tv) {
    ui.dialog()
        .setTitle("忘記此裝置？")
        .setMessage("將從本機移除「" + library.room(tv) + "」的配對資料和自訂名稱。下次連線需重新配對。")
        .setNegativeButton("取消", null)
        .setPositiveButton("忘記", (dialog, which) -> ui.forget(tv))
        .show();
  }

  void refresh() {
    if (deviceBox == null || !deviceBox.isShowing()) return;
    Remote remote = ui.remote;
    Discovery discovery = ui.discovery;
    list.removeAllViews();
    if (remote != null) {
      Remote.TV tv = discovery.found.getOrDefault(remote.tv.key(), remote.tv);
      option(
          "中斷連線",
          () -> {
            library.clearLast();
            ui.disconnect();
          });
      option(
          "重新配對",
          () ->
              ui.dialog()
                  .setTitle("重新配對？")
                  .setMessage("請確認電視是「" + tv.name + "」。成功後才會更新這台電視的配對資料。")
                  .setNegativeButton("取消", null)
                  .setPositiveButton("繼續", (s, i) -> ui.connect(tv, true))
                  .show());
    }
    List<Remote.TV> saved = library.savedTVs();
    Map<String, Remote.TV> nearby = new LinkedHashMap<>(discovery.found);
    for (Remote.TV tv : saved) {
      Remote.TV live = nearby.remove(tv.key());
      if (live != null) savedRow(live, true);
    }
    for (Remote.TV tv : nearby.values()) option(tv.name, () -> ui.connect(tv, false));
    for (Remote.TV tv : saved) {
      if (!discovery.found.containsKey(tv.key())) savedRow(tv, false);
    }
    option(
        discovery.failed ? "搜尋失敗 · 重新搜尋" : "重新搜尋",
        () -> {
          ui.discover();
          show();
        });
    option("手動輸入 IP", () -> manual(false));
    option("三星電視 · 手動輸入 IP", () -> manual(true));
    option("回報問題", ui::report);
  }

  private void savedRow(Remote.TV tv, boolean nearby) {
    LinearLayout line = ui.row(false);
    String title = library.room(tv);
    String subline = title.equals(tv.name) ? "" : tv.name;
    if (!nearby) subline = subline.isEmpty() ? "未搜尋到" : subline + " · 未搜尋到";
    Button device =
        menuButton(title + (subline.isEmpty() ? "" : "\n" + subline), () -> ui.connect(tv, false));
    device.setMaxLines(2);
    device.setEllipsize(TextUtils.TruncateAt.END);
    line.addView(device, new LinearLayout.LayoutParams(0, ui.d(64), 1));
    Button edit = new Button(ui, null, android.R.attr.borderlessButtonStyle);
    edit.setText("⋯");
    edit.setTextSize(25);
    edit.setTextColor(ui.ink);
    edit.setContentDescription("管理" + title);
    edit.setOnClickListener(
        v -> {
          PopupMenu menu = new PopupMenu(ui, edit);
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
    line.addView(edit, ui.d(56), ui.d(52));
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
                if (dx > ui.d(44) && dx > Math.abs(startY - e.getY())) {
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

  private void option(String text, Runnable fn) {
    list.addView(menuButton(text, fn), MATCH_PARENT, ui.d(52));
  }

  private Button menuButton(String text, Runnable fn) {
    Button b = new Button(ui, null, android.R.attr.borderlessButtonStyle);
    b.setText(text);
    b.setTextColor(ui.ink);
    b.setAllCaps(false);
    b.setOnClickListener(
        v -> {
          deviceBox.dismiss();
          fn.run();
        });
    return b;
  }

  void show() {
    list = ui.row(true);
    ScrollView scroll = new ScrollView(ui);
    scroll.addView(list);
    deviceBox =
        ui.dialog()
            .setTitle("選擇電視")
            .setMessage("請與 Google TV 或三星電視連上同一個 Wi-Fi。")
            .setView(scroll)
            .setNegativeButton("關閉", null)
            .show();
    refresh();
  }

  private void manual(boolean samsung) {
    EditText address = ui.input("電視的 IP 位址");
    address.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
    AlertDialog box =
        ui.dialog()
            .setTitle(samsung ? "三星電視" : "手動連線")
            .setMessage(samsung ? "輸入電視的區網 IP。電視顯示「TVRemote」時，請選「允許」。" : null)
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
              ui.connect(
                  samsung
                      ? new Remote.TV("Samsung · " + ip, ip, "", null)
                      : new Remote.TV(ip, ip, 6466),
                  false);
            });
  }
}
