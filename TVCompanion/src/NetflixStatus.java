package org.tvremote.companion;

import android.app.NotificationManager;
import android.content.ComponentName;
import android.content.Context;
import android.media.session.MediaController;
import android.media.session.MediaSessionManager;
import android.media.session.PlaybackState;
import android.service.notification.NotificationListenerService;
import android.os.Handler;
import android.os.Looper;

// Android uses notification access to authorize getActiveSessions. Do not read notifications.
public final class NetflixStatus extends NotificationListenerService {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final MediaSessionManager.OnActiveSessionsChangedListener changed = items -> inspect();
    private MediaSessionManager manager;
    private MediaController active;
    private StatusServer server;
    private final MediaController.Callback events = new MediaController.Callback() {
        @Override public void onPlaybackStateChanged(PlaybackState ignored) { inspect(); }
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
            server = new StatusServer(getSharedPreferences("peers", MODE_PRIVATE));
            inspect();
            if (server != null) server.start();
        } catch (SecurityException e) { detach(); }
    }

    private void inspect() {
        if (manager == null) return;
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
                active = next;
                active.registerCallback(events, main);
            }
            PlaybackState state = active == null ? null : active.getPlaybackState();
            int value = state == null ? PlaybackState.STATE_NONE : state.getState();
            server.publish(value == PlaybackState.STATE_PLAYING ? 3 : value == PlaybackState.STATE_PAUSED ? 2 : 0);
        } catch (SecurityException e) { detach(); }
    }

    private void detach() {
        if (server != null) server.shutdown();
        if (manager != null) manager.removeOnActiveSessionsChangedListener(changed);
        if (active != null) active.unregisterCallback(events);
        manager = null;
        active = null;
        server = null;
    }

    @Override public void onListenerDisconnected() { detach(); }
    @Override public void onDestroy() { detach(); super.onDestroy(); }
}
