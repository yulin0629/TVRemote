package org.tvremote.companion;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

public final class Setup extends Activity {
    private final Handler main = new Handler(Looper.getMainLooper());
    private TextView code;
    private TextView message;
    private Button action;
    private int pairing;

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER);
        root.setBackgroundColor(Color.rgb(19, 28, 33));
        setContentView(root);
        label(root, "TVRemote  ·  Netflix 播放同步", 27);
        message = label(root, "", 19);
        code = label(root, "", 48);
        code.setTextColor(Color.rgb(95, 231, 200));
        code.setLetterSpacing(0.14f);
        action = new Button(this);
        root.addView(action);
        action.setOnClickListener(v -> {
            if (NetflixStatus.granted(this)) {
                int attempt = ++pairing;
                code.setText(StatusServer.beginPairing(() -> main.post(() -> {
                    if (attempt != pairing) return;
                    update();
                    message.setText("已配對。按返回鍵回到 Netflix。");
                })));
                message.setText("請在手機點選電視名稱 → Netflix 播放同步，輸入下方六碼。");
                action.setText("更新配對碼");
                main.removeCallbacksAndMessages(null);
                main.postDelayed(this::update, 120000);
            } else {
                try { startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)); }
                catch (android.content.ActivityNotFoundException e) {
                    Toast.makeText(this, "請至設定中的特殊應用程式存取權允許 TVRemote。", Toast.LENGTH_LONG).show();
                }
            }
        });
        Button reset = new Button(this);
        reset.setText("解除所有手機配對");
        reset.setOnClickListener(v -> new android.app.AlertDialog.Builder(this)
            .setMessage("所有手機都需要重新配對。")
            .setNegativeButton("取消", null)
            .setPositiveButton("解除配對", (dialog, which) -> {
                update();
                getSharedPreferences("peers", MODE_PRIVATE).edit().clear().apply();
            }).show());
        root.addView(reset);
        label(root, "允許配對的手機取得播放進度並控制 Netflix。不讀片名或通知內容。", 15);
        action.requestFocus();
    }

    private TextView label(LinearLayout root, String text, int size) {
        TextView v = new TextView(this);
        v.setText(text);
        v.setTextSize(size);
        v.setGravity(Gravity.CENTER);
        v.setTextColor(Color.WHITE);
        v.setPadding(12, 9, 12, 9);
        root.addView(v);
        return v;
    }

    private void update() {
        pairing++;
        main.removeCallbacksAndMessages(null);
        StatusServer.endPairing();
        boolean enabled = NetflixStatus.granted(this);
        code.setText("");
        message.setText(enabled ? "已啟用。配對後，按返回鍵回到 Netflix。" :
            "請允許 TVRemote 存取媒體工作階段。Android 將此權限列為通知存取權。");
        action.setText(enabled ? "顯示配對碼" : "開啟通知存取設定");
    }

    @Override protected void onResume() { super.onResume(); update(); }
    @Override protected void onPause() {
        pairing++;
        main.removeCallbacksAndMessages(null);
        StatusServer.endPairing();
        code.setText("");
        super.onPause();
    }
}
