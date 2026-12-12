package org.tvremote.companion;

import android.media.session.PlaybackState;
import android.os.SystemClock;
import java.io.DataOutputStream;
import java.io.IOException;

final class NowPlaying {
    static final int SEEK = 1, CAPTIONS = 2, PREVIOUS = 4, NEXT = 8;
    static final long MAX = 31536000000L;
    private static final long SET_CAPTIONING_ENABLED = 1L << 20; // PlaybackStateCompat
    final int state, flags;
    private final int session, revision;
    private final long position, duration, updated;
    private final float speed;

    static NowPlaying idle() { return new NowPlaying(null, 0, 0, 0); }

    NowPlaying(PlaybackState source, long length, int id, int version) {
        state = source == null ? 0 : source.getState();
        session = id;
        revision = version;
        position = source == null ? -1 : source.getPosition();
        duration = length > 0 && length <= MAX ? length : 0;
        updated = source == null ? 0 : source.getLastPositionUpdateTime();
        speed = source == null ? 0 : source.getPlaybackSpeed();
        long actions = source == null ? 0 : source.getActions();
        int bits = 0;
        if ((actions & PlaybackState.ACTION_SEEK_TO) != 0 && position >= 0 && position <= MAX &&
                (length <= 0 || position <= duration)) bits |= SEEK;
        if ((actions & SET_CAPTIONING_ENABLED) != 0) bits |= CAPTIONS;
        if ((actions & PlaybackState.ACTION_SKIP_TO_PREVIOUS) != 0) bits |= PREVIOUS;
        if ((actions & PlaybackState.ACTION_SKIP_TO_NEXT) != 0) bits |= NEXT;
        flags = bits;
    }

    void write(DataOutputStream output) throws IOException {
        long value = position;
        if (state == PlaybackState.STATE_PLAYING && updated > 0 && position >= 0 && speed > 0 && speed <= 4) {
            value += (long)(Math.max(0, SystemClock.elapsedRealtime() - updated) * speed);
        }
        output.writeByte(state);
        output.writeByte(flags);
        output.writeInt(session);
        output.writeInt(revision);
        output.writeLong((flags & SEEK) == 0 ? -1 : Math.min(duration > 0 ? duration : MAX, value));
        output.writeLong(duration);
    }
}
