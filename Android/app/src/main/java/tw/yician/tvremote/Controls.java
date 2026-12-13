package tw.yician.tvremote;

import android.content.*;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.view.*;
import android.widget.*;

final class Controls {
  interface Action {
    void run(int code);
  }

  static int dp(Context c, float n) {
    return Math.round(n * c.getResources().getDisplayMetrics().density);
  }

  static GradientDrawable pill(int color, int radius) {
    GradientDrawable d = new GradientDrawable();
    d.setShape(GradientDrawable.RECTANGLE);
    d.setCornerRadius(radius);
    d.setColor(color);
    return d;
  }

  static class Icon extends View {
    String kind;
    int color;
    final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);

    Icon(Context ctx, String kind, int color, String label) {
      super(ctx);
      this.kind = kind;
      this.color = color;
      setContentDescription(label);
      setFocusable(true);
      setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
    }

    public CharSequence getAccessibilityClassName() {
      return Button.class.getName();
    }

    @Override
    protected void drawableStateChanged() {
      super.drawableStateChanged();
      setAlpha(!isEnabled() ? 0.38f : isPressed() ? 0.58f : 1f);
    }

    void path(Canvas c, boolean fill, float... pts) {
      Path a = new Path();
      a.moveTo(pts[0], pts[1]);
      for (int i = 2; i < pts.length; i += 2) a.lineTo(pts[i], pts[i + 1]);
      if (fill) a.close();
      p.setStyle(fill ? Paint.Style.FILL : Paint.Style.STROKE);
      c.drawPath(a, p);
    }

    @Override
    protected void onDraw(Canvas c) {
      int w = getWidth(), h = getHeight();
      c.translate(w / 2f, h / 2f);
      float scale = Math.min(dp(getContext(), 25), Math.min(w, h) * 0.57f) / 24;
      c.scale(scale, scale);
      p.setStrokeWidth(2.15f);
      p.setColor(color);
      p.setStrokeCap(Paint.Cap.ROUND);
      p.setStrokeJoin(Paint.Join.ROUND);
      p.setStyle(Paint.Style.STROKE);
      switch (kind) {
        case "tv":
          c.drawRoundRect(-10, -8, 10, 5, 2, 2, p);
          c.drawLine(-4, 9, 4, 9, p);
          break;
        case "power":
          c.drawArc(-8, -8, 8, 8, -57, 294, false, p);
          c.drawLine(0, -10, 0, 0, p);
          break;
        case "back":
          path(c, false, -4, -8, -10, -2, -4, 4);
          c.drawLine(-10, -2, 3, -2, p);
          c.drawArc(-2, -2, 9, 9, -90, 154, false, p);
          break;
        case "home":
          path(
              c, true, -10, -1, 0, -10, 10, -1, 8, -1, 8, 8, 3, 8, 3, 1, -3, 1, -3, 8, -8, 8, -8,
              -1);
          break;
        case "mic":
          c.drawRoundRect(-3, -10, 3, 2, 3, 3, p);
          c.drawArc(-7, -8, 7, 6, 0, 180, false, p);
          c.drawLine(0, 6, 0, 10, p);
          break;
        case "keyboard":
          c.drawRoundRect(-11, -7, 11, 7, 2, 2, p);
          p.setStrokeWidth(1.5f);
          for (int x = -8; x <= 8; x += 4) for (int y = -3; y <= 0; y += 3) c.drawPoint(x, y, p);
          c.drawLine(-4, 4, 4, 4, p);
          break;
        case "more":
          p.setStyle(Paint.Style.FILL);
          for (int i = -6; i <= 6; i += 6) c.drawCircle(i, 0, 1.7f, p);
          break;
        case "plus":
          c.drawLine(0, -7, 0, 7, p);
        case "minus":
          c.drawLine(-7, 0, 7, 0, p);
          break;
        case "mute":
        case "sound":
        case "unknown":
          path(c, true, -10, -3, -6, -3, 0, -9, 0, 9, -6, 3, -10, 3);
          p.setStyle(Paint.Style.STROKE);
          if (kind.equals("mute")) {
            c.drawLine(4, -3, 10, 3, p);
            c.drawLine(4, 3, 10, -3, p);
          }
          if (kind.equals("sound")) {
            c.drawArc(-5, -6, 5, 6, -48, 96, false, p);
            c.drawArc(-9, -10, 9, 10, -48, 96, false, p);
          }
          break;
        case "play":
          path(c, true, -5, -8, 8, 0, -5, 8);
          break;
        case "pause":
          p.setStrokeWidth(4);
          c.drawLine(-4, -7, -4, 7, p);
          c.drawLine(4, -7, 4, 7, p);
          break;
        case "up":
        case "right":
        case "down":
        case "left":
          c.rotate(
              kind.equals("up") ? 0 : kind.equals("right") ? 90 : kind.equals("down") ? 180 : 270);
          path(c, false, -6, 3, 0, -3, 6, 3);
          break;
      }
    }
  }

  /** A tap, a long press and a drag are mutually exclusive. */
  static class Gestures extends FrameLayout {
    final Action action;
    final boolean volume;
    final int slop;
    float startX, startY, anchor;
    int code, axis;
    boolean moved;
    final Runnable repeat =
        new Runnable() {
          public void run() {
            if (code == 0 || code == 23 || code == 164 || !isEnabled()) return;
            moved = true;
            fire(code);
            postDelayed(this, 145);
          }
        };

    Gestures(Context c, boolean volume, Action action) {
      super(c);
      this.volume = volume;
      this.action = action;
      slop = ViewConfiguration.get(c).getScaledTouchSlop();
      setClickable(true);
      setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    void fire(int key) {
      performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK);
      action.run(key);
    }

    int pick(float x, float y) {
      if (volume) return x < getWidth() / 3f ? 25 : x > getWidth() * 2 / 3f ? 24 : 164;
      x -= getWidth() / 2f;
      y -= getHeight() / 2f;
      if (Math.hypot(x, y) < getWidth() * .225f) return 23;
      return Math.abs(x) > Math.abs(y) ? (x < 0 ? 21 : 22) : (y < 0 ? 19 : 20);
    }

    @Override
    public void setEnabled(boolean enabled) {
      super.setEnabled(enabled);
      if (!enabled) {
        removeCallbacks(repeat);
        code = 0;
        moved = true;
      }
    }

    @Override
    public boolean onInterceptTouchEvent(MotionEvent e) {
      return isEnabled();
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
      if (!isEnabled()) return false;
      float x = e.getX(), y = e.getY(), dx = x - startX, dy = y - startY;
      switch (e.getActionMasked()) {
        case MotionEvent.ACTION_DOWN:
          startX = x;
          startY = y;
          moved = false;
          axis = 0;
          anchor = 0;
          code = pick(x, y);
          getParent().requestDisallowInterceptTouchEvent(true);
          postDelayed(repeat, 430);
          break;
        case MotionEvent.ACTION_MOVE:
          if (code == 0) break;
          if (axis == 0 && Math.hypot(dx, dy) > slop) {
            moved = true;
            axis = Math.abs(dx) > Math.abs(dy) ? 1 : 2;
            removeCallbacks(repeat);
          }
          if (axis == 0 || (volume && axis == 2)) break;
          float delta = (axis == 1 ? dx : dy) - anchor;
          int stride = dp(getContext(), volume ? 22 : 30);
          if (Math.abs(delta) >= stride) {
            int d = delta > 0 ? 1 : -1;
            int k = volume ? (d > 0 ? 24 : 25) : axis == 1 ? (d > 0 ? 22 : 21) : (d > 0 ? 20 : 19);
            for (int i = 0; i < 3 && Math.abs(delta) >= stride; i++) {
              fire(k);
              anchor += stride * d;
              delta -= stride * d;
            }
          }
          break;
        case MotionEvent.ACTION_UP:
          if (!moved && code != 0) fire(code);
          stop();
          break;
        case MotionEvent.ACTION_CANCEL:
        case MotionEvent.ACTION_POINTER_DOWN:
          stop();
          break;
      }
      return true;
    }

    void stop() {
      removeCallbacks(repeat);
      code = 0;
      moved = true;
      getParent().requestDisallowInterceptTouchEvent(false);
    }

    @Override
    protected void onDetachedFromWindow() {
      removeCallbacks(repeat);
      super.onDetachedFromWindow();
    }
  }

  static final class Pad extends Gestures {
    final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    final int face, ink, sub;
    final boolean dark;

    Pad(Context ctx, boolean dark, int face, int ink, int sub, Action a) {
      super(ctx, false, a);
      this.dark = dark;
      this.face = face;
      this.ink = ink;
      this.sub = sub;
      setWillNotDraw(false);
      int[] keys = {19, 20, 21, 22, 23};
      String[] names = {"上", "下", "左", "右", "確認"};
      String[] icons = {"up", "down", "left", "right", "ok"};
      for (int i = 0; i < 5; i++) {
        final int key = keys[i];
        Icon b = new Icon(ctx, icons[i], ink, names[i]);
        b.setOnClickListener(v -> fire(key));
        addView(b);
      }
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
      int d = getWidth(), m = d / 2, z = (int) (d * .36), s = (int) (d * .12);
      int[] x = {m, m, m - z, m + z, m}, y = {m - z, m + z, m, m, m};
      for (int i = 0; i < 5; i++) {
        int h = i == 4 ? (int) (d * .19) : s;
        getChildAt(i).layout(x[i] - h, y[i] - h, x[i] + h, y[i] + h);
      }
    }

    @Override
    protected void onDraw(Canvas c) {
      float m = getWidth() / 2f, rad = m - dp(getContext(), 10);
      p.setStyle(Paint.Style.FILL);
      p.setShader(
          new LinearGradient(
              m,
              0,
              m,
              2 * m,
              dark ? 0xff434649 : 0xfffffefb,
              dark ? 0xff25272a : 0xffedeae4,
              Shader.TileMode.CLAMP));
      p.setShadowLayer(dp(getContext(), 9), 0, dp(getContext(), 5), 0x2408191a);
      c.drawCircle(m, m, rad, p);
      p.setShader(null);
      p.setColor(face);
      c.drawCircle(m, m, rad * .44f, p);
      p.clearShadowLayer();
      p.setTextAlign(Paint.Align.CENTER);
      p.setColor(ink);
      p.setTextSize(rad * .195f);
      p.setTypeface(Typeface.DEFAULT_BOLD);
      c.drawText("OK", m, m - 1, p);
      p.setTypeface(Typeface.DEFAULT);
      p.setColor(sub);
      p.setTextSize(rad * .09f);
      c.drawText("全區可滑", m, m + rad * .165f, p);
    }
  }
}
