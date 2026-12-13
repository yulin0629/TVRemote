package tw.yician.tvremote;

/** Distances are in dp and times in monotonic milliseconds. */
final class Motion {
  private float x, y, cross, reverse, travel, remainder;
  private long last;
  private final float stride;
  int key;
  float speed;

  Motion(float x, float y, float width, long time) {
    this.x = x;
    this.y = y;
    last = time;
    stride = Math.max(29, Math.min(54, width / 9));
  }

  int move(float x, float y, long time) {
    float dx = x - this.x, dy = y - this.y;
    if (Math.max(Math.abs(dx), Math.abs(dy)) < (key == 0 ? 12 : .5f)) return 0;
    long elapsed = Math.max(4, time - last);
    last = time;
    this.x = x;
    this.y = y;
    boolean horizontal = key == 0 ? Math.abs(dx) > Math.abs(dy) : key == 21 || key == 22;
    float along = horizontal ? dx : dy, across = horizontal ? dy : dx;
    cross = Math.abs(across) > 1.4f * Math.abs(along) ? cross + across : 0;
    boolean turn = key != 0 && Math.abs(cross) >= 24;
    if (turn) {
      horizontal = !horizontal;
      along = cross;
    }
    if (along == 0) {
      speed = 0;
      return 0;
    }
    int next = horizontal ? (along > 0 ? 22 : 21) : (along > 0 ? 20 : 19);
    if (key != 0 && next != key && !turn) {
      reverse += Math.abs(along);
      speed = 0;
      if (reverse < 13) return 0;
      along = reverse;
    }
    reverse = 0;
    boolean changed = next != key;
    float instant = Math.min(2400, Math.abs(along) * 1000 / elapsed);
    speed = changed ? instant : .6f * speed + .4f * instant;
    if (changed) {
      key = next;
      cross = travel = 0;
      remainder = -12;
    }
    travel += Math.abs(along);
    remainder += Math.abs(along);
    float spacing = stride * (1.12f - .36f * Math.min(1, speed / 1200));
    int steps = (int) (Math.max(0, remainder) / spacing);
    remainder -= steps * spacing;
    return Math.min(5, steps + (changed ? 1 : 0));
  }

  int coast(long time) {
    if (time - last >= 75 || travel < 2 * stride || speed < 650) return 0;
    return speed >= 1350 && travel >= 3 * stride ? 2 : 1;
  }

  static final class Timing {
    volatile long startupDelay;
    private volatile long volumeDelay;
    private long sent;
    private int level, direction;

    synchronized void adjusting(int code, int value, long now) {
      int next = code == 24 ? 1 : -1;
      if (direction == next && now - sent < 600) return;
      sent = now;
      level = value;
      direction = value < 0 ? 0 : next;
    }

    synchronized void reported(int value, long now) {
      if (direction == 0 || value < 0 || Integer.signum(value - level) != direction) return;
      direction = 0;
      long sample = now - sent;
      if (sample <= 0 || sample >= 600) return;
      volumeDelay = volumeDelay == 0 ? sample : (volumeDelay * 7 + sample * 3) / 10;
    }

    long interval(boolean volume, float speed) {
      // Remote v2 has no individual navigation acknowledgements. The configure/start
      // exchange bounds the initial pace; only volume has a measurable status echo.
      if (volume) return Math.min(300, Math.max(85, Math.max(startupDelay, volumeDelay * 11 / 10)));
      return Math.min(
          240, Math.max(145 - Math.round(65 * Math.min(1, speed / 1200)), startupDelay + 40));
    }
  }
}
