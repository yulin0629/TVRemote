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
        .setTitle(R.string.rename)
        .setMessage(tv.name)
        .setView(name)
        .setNegativeButton(R.string.cancel, null)
        .setPositiveButton(
            ui.getString(R.string.save),
            (d, i) -> {
              String label = name.getText().toString().trim();
              library.rename(tv, label);
              ui.renamed();
            })
        .show();
  }

  private void confirmForget(Remote.TV tv) {
    ui.dialog()
        .setTitle(R.string.forget_question)
        .setMessage(ui.getString(R.string.forget_body, library.room(tv)))
        .setNegativeButton(R.string.cancel, null)
        .setPositiveButton(R.string.forget, (dialog, which) -> ui.forget(tv))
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
          ui.getString(R.string.disconnect),
          () -> {
            library.clearLast();
            ui.disconnect();
          });
      option(
          ui.getString(R.string.pair_again),
          () ->
              ui.dialog()
                  .setTitle(R.string.pair_again_question)
                  .setMessage(ui.getString(R.string.repairing, tv.name))
                  .setNegativeButton(R.string.cancel, null)
                  .setPositiveButton(R.string.continue_action, (s, i) -> ui.connect(tv, true))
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
        discovery.failed ? ui.getString(R.string.retry_search) : ui.getString(R.string.search_again),
        () -> {
          ui.discover();
          show();
        });
    option(ui.getString(R.string.manual_ip), () -> manual(false));
    option(ui.getString(R.string.samsung_ip), () -> manual(true));
    option(ui.getString(R.string.report_issue), ui::report);
  }

  private void savedRow(Remote.TV tv, boolean nearby) {
    LinearLayout line = ui.row(false);
    String title = library.room(tv);
    String subline = title.equals(tv.name) ? "" : tv.name;
    if (!nearby) subline = (subline.isEmpty() ? "" : subline + " · ") + ui.getString(R.string.not_found);
    Button device =
        menuButton(title + (subline.isEmpty() ? "" : "\n" + subline), () -> ui.connect(tv, false));
    device.setMaxLines(2);
    device.setEllipsize(TextUtils.TruncateAt.END);
    line.addView(device, new LinearLayout.LayoutParams(0, ui.d(64), 1));
    Button edit = new Button(ui, null, android.R.attr.borderlessButtonStyle);
    edit.setText("⋯");
    edit.setTextSize(25);
    edit.setTextColor(ui.ink);
    edit.setContentDescription(ui.getString(R.string.manage, title));
    edit.setOnClickListener(
        v -> {
          PopupMenu menu = new PopupMenu(ui, edit);
          menu.getMenu().add(ui.getString(R.string.rename)).setOnMenuItemClickListener(item -> {
            rename(tv);
            return true;
          });
          menu.getMenu().add(ui.getString(R.string.forget_tv)).setOnMenuItemClickListener(item -> {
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
            .setTitle(R.string.choose_tv)
            .setMessage(R.string.same_network)
            .setView(scroll)
            .setNegativeButton(R.string.close, null)
            .show();
    refresh();
  }

  private void manual(boolean samsung) {
    EditText address = ui.input(ui.getString(R.string.ip_address));
    address.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
    AlertDialog box =
        ui.dialog()
            .setTitle(samsung ? ui.getString(R.string.samsung_tv) : ui.getString(R.string.manual_connection))
            .setMessage(samsung ? ui.getString(R.string.samsung_manual) : null)
            .setView(address)
            .setNegativeButton(R.string.cancel, null)
            .setPositiveButton(R.string.connect, null)
            .show();
    box.getButton(-1)
        .setOnClickListener(
            v -> {
              String ip = address.getText().toString().trim();
              if (samsung
                  ? !Samsung.local(ip)
                  : !android.util.Patterns.IP_ADDRESS.matcher(ip).matches()) {
                address.setError(samsung ? ui.getString(R.string.ipv4_required) : ui.getString(R.string.ip_required));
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
