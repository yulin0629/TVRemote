package org.tvremote.companion;

import android.app.NotificationManager;
import android.content.ComponentName;
import android.content.Context;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.service.notification.NotificationListenerService;

// Android uses notification access to authorize getActiveSessions. Do not read notifications.
public final class NetflixStatus extends NotificationListenerService {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final MediaSessionManager.OnActiveSessionsChangedListener changed = items -> inspect();
    private MediaSessionManager manager;
    private MediaController active;
    private StatusServer server;
    private int session;
    private int revision;
    private boolean hadMedia;
    private long duration;
    private final MediaController.Callback events = new MediaController.Callback() {
        @Override public void onPlaybackStateChanged(PlaybackState ignored) { revision++; inspect(); }
        @Override public void onMetadataChanged(MediaMetadata ignored) { inspect(); }
        @Override public void onSessionDestroyed() { inspect(); }
    };

    static boolean granted(Context context) {
        return context.getSystemService(NotificationManager.class).isNotificationListenerAccessGranted(
                new ComponentName(context, NetflixStatus.class));
    }

    @Override public void onListenerConnected() {
        detach();
        manager = getSystemService(MediaSessionManager.class);
        try {
            manager.addOnActiveSessionsChangedListener(changed, new ComponentName(this, NetflixStatus.class), main);
            server = new StatusServer(getSharedPreferences("peers", MODE_PRIVATE),
                    (sender, key, id, action, value) -> main.post(() -> {
                        if (sender == server && sender.authorized(key)) perform(id, action, value);
                    }));
            inspect();
            if (server != null) server.start();
        } catch (SecurityException e) { detach(); }
    }

    private void inspect() { snapshot(true); }

    private NowPlaying snapshot(boolean publish) {
        if (manager == null) return null;
        try {
            MediaController next = null;
            for (MediaController c : manager.getActiveSessions(new ComponentName(this, NetflixStatus.class))) {
                if ("com.netflix.ninja".equals(c.getPackageName())) { next = c; break; }
            }
            if (active != null && (next == null || !active.getSessionToken().equals(next.getSessionToken()))) {
                active.unregisterCallback(events);
                active = null;
            }
            if (active == null && next != null) {
                session++;
                active = next;
                active.registerCallback(events, main);
            }
            PlaybackState state = active == null ? null : active.getPlaybackState();
            if (state == null || (state.getState() != PlaybackState.STATE_PLAYING &&
                    state.getState() != PlaybackState.STATE_PAUSED)) {
                if (state == null || state.getState() == PlaybackState.STATE_STOPPED ||
                        state.getState() == PlaybackState.STATE_NONE) hadMedia = false;
                if (publish) server.publish(NowPlaying.idle());
                return null;
            }
            // Never inspect descriptive fields, artwork, text or notification content.
            MediaMetadata metadata = active.getMetadata();
            long length = metadata == null ? 0 : metadata.getLong(MediaMetadata.METADATA_KEY_DURATION);
            if (!hadMedia || length != duration) session++;
            hadMedia = true;
            duration = length;
            NowPlaying value = new NowPlaying(state, duration, session, revision);
            if (publish) server.publish(value);
            return value;
        } catch (SecurityException e) { detach(); return null; }
    }

    private void perform(int id, int action, long value) {
        // Recheck the session and supported actions even when a callback is still queued.
        NowPlaying current = snapshot(false);
        if (current == null || id != session || (current.flags & action) == 0) return;
        try {
            MediaController.TransportControls controls = active.getTransportControls();
            switch (action) {
                case NowPlaying.SEEK:
                    if (value >= 0 && value <= NowPlaying.MAX && (duration <= 0 || value <= duration))
                        controls.seekTo(value);
                    break;
                case NowPlaying.CAPTIONS:
                    if (value != 0 && value != 1) return;
                    // AndroidX MediaSessionCompat's caption action, not a global accessibility setting.
                    Bundle args = new Bundle();
                    args.putBoolean("android.support.v4.media.session.action.ARGUMENT_CAPTIONING_ENABLED", value == 1);
                    controls.sendCustomAction("android.support.v4.media.session.action.SET_CAPTIONING_ENABLED", args);
                    break;
                case NowPlaying.PREVIOUS: controls.skipToPrevious(); break;
                case NowPlaying.NEXT: controls.skipToNext(); break;
            }
        } catch (SecurityException e) { detach(); }
    }

    private void detach() {
        if (server != null) server.shutdown();
        if (manager != null) manager.removeOnActiveSessionsChangedListener(changed);
        if (active != null) active.unregisterCallback(events);
        manager = null;
        active = null;
        hadMedia = false;
        server = null;
    }

    @Override public void onListenerDisconnected() { detach(); }
    @Override public void onDestroy() { detach(); super.onDestroy(); }
}
