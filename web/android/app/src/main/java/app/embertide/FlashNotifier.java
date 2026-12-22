package app.embertide;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;

/**
 * The ongoing "Hot flash · 11:20 left" notification with "+N min" (the person's own setting) and Stop. Public visibility, so the buttons work on
 * the lock screen even when the phone hides other notifications' content.
 */
public final class FlashNotifier {
    static final String CHANNEL = "flash";
    static final int ID = 4401;

    private FlashNotifier() {}

    static void channel(Context c) {
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationChannel ch = new NotificationChannel(CHANNEL, "Flash running", NotificationManager.IMPORTANCE_DEFAULT);
            ch.setDescription("Shows a running hot or cold flash with buttons for more time and Stop");
            ch.setSound(null, null);
            ch.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            c.getSystemService(NotificationManager.class).createNotificationChannel(ch);
        }
    }

    static PendingIntent action(Context c, String act, int req) {
        Intent i = new Intent(c, Receiver.class).setAction(act);
        return PendingIntent.getBroadcast(c, req, i, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    /** extendMin: what "more time" adds, from the person's settings; 0 = the caller doesn't know it. */
    static void show(Context c, String kind, long endMillis, String name, int extendMin) {
        Ember.prefs(c).edit().putString("flash_kind", kind).putLong("flash_end", endMillis).putString("flash_name", name)
                .putInt("flash_extend", extendMin).apply();
        post(c, kind, endMillis, (name == null || name.isEmpty() ? "" : name + " · ") + "then back to the rhythm");
    }

    /** A button didn't get through: put the running flash back with its buttons and say so, instead of letting
     *  "Working…" disappear as if it had worked. */
    static void failed(Context c) {
        SharedPreferences p = Ember.prefs(c);
        long end = p.getLong("flash_end", 0);
        if (end <= System.currentTimeMillis()) { clear(c); return; }
        post(c, p.getString("flash_kind", "hot"), end, "Couldn't reach Ember & Tide. Please try again.");
    }

    private static void post(Context c, String kind, long endMillis, String text) {
        channel(c);
        Intent open = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent tap = PendingIntent.getActivity(c, 1, open, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        boolean hot = "hot".equals(kind);
        int extend = Ember.prefs(c).getInt("flash_extend", 0);
        Notification.Builder b = Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(c, CHANNEL) : new Notification.Builder(c);
        b.setSmallIcon(R.drawable.ic_stat_flash)
                .setContentTitle(hot ? "Hot flash" : "Cold flash")
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setContentIntent(tap)
                .setWhen(endMillis)
                .setShowWhen(true)
                .setUsesChronometer(true)
                .setColor(hot ? 0xFF5FB8B0 : 0xFFEE8A55)
                .addAction(new Notification.Action.Builder(null, extend > 0 ? "+" + extend + " min" : "More time", action(c, "app.embertide.FLASH_EXTEND", 2)).build())
                .addAction(new Notification.Action.Builder(null, "Stop", action(c, "app.embertide.FLASH_STOP", 3)).build());
        if (Build.VERSION.SDK_INT >= 24) b.setChronometerCountDown(true);
        long left = endMillis - System.currentTimeMillis();
        if (Build.VERSION.SDK_INT >= 26 && left > 0) b.setTimeoutAfter(left);   // don't sit at 0:00 if nothing else clears it
        if (Build.VERSION.SDK_INT >= 31) b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
        c.getSystemService(NotificationManager.class).notify(ID, b.build());
    }

    /** Replace the flash notification with a button-less "Working…" until the call finishes and the real state is shown. */
    static void working(Context c) {
        channel(c);
        Notification.Builder b = Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(c, CHANNEL) : new Notification.Builder(c);
        b.setSmallIcon(R.drawable.ic_stat_flash).setContentTitle("Working…").setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PUBLIC);
        if (Build.VERSION.SDK_INT >= 26) b.setTimeoutAfter(20000);
        c.getSystemService(NotificationManager.class).notify(ID, b.build());
    }

    static void clear(Context c) {
        c.getSystemService(NotificationManager.class).cancel(ID);
    }

    /** Buttons on the notification and the widget land here. */
    public static class Receiver extends BroadcastReceiver {
        @Override
        public void onReceive(Context c, Intent intent) {
            final String act = intent.getAction() == null ? "" : intent.getAction();
            final Context app = c.getApplicationContext();
            final PendingResult pending = goAsync();
            if (act.equals("app.embertide.FLASH_EXTEND") || act.equals("app.embertide.FLASH_STOP")) working(app);   // no second tap while the call runs
            new Thread(() -> {
                try {
                    String pid = Ember.person(app);
                    switch (act) {
                        case "app.embertide.FLASH_EXTEND": Ember.deviceCall(app, "POST", "/api/people/" + pid + "/flash/extend?source=notification", null); break;
                        case "app.embertide.FLASH_STOP": Ember.deviceCall(app, "POST", "/api/people/" + pid + "/flash/stop?source=notification", null); clear(app); break;
                        case "app.embertide.HOT_FLASH": Ember.deviceCall(app, "POST", "/api/people/" + pid + "/flash", "{\"kind\":\"hot\",\"source\":\"widget\"}"); break;
                        case "app.embertide.COLD_FLASH": Ember.deviceCall(app, "POST", "/api/people/" + pid + "/flash", "{\"kind\":\"cold\",\"source\":\"widget\"}"); break;
                        case "app.embertide.POWER": EmberWidget.togglePower(app); break;
                        case "app.embertide.ADJ_UP": EmberWidget.adjust(app, 1); break;
                        case "app.embertide.ADJ_DOWN": EmberWidget.adjust(app, -1); break;
                        case "app.embertide.NOTIF_ACT":
                            EmberPush.act(app, String.valueOf(intent.getStringExtra("act")), intent.getIntExtra("minutes", 0),
                                    String.valueOf(intent.getStringExtra("label")), String.valueOf(intent.getStringExtra("person")), intent.getIntExtra("nid", 0),
                                    intent.getStringExtra("ref") == null ? "" : intent.getStringExtra("ref"));
                            return;
                        default: break;
                    }
                    if ("app.embertide.FLASH_STOP".equals(act)) EmberWidget.refreshAll(app);
                    else EmberWidget.refreshFlash(app);
                } catch (Exception e) {
                    android.util.Log.w("EmberTide", "action " + act + " failed: " + e.getMessage());
                    if (act.equals("app.embertide.FLASH_EXTEND") || act.equals("app.embertide.FLASH_STOP")) FlashNotifier.failed(app);
                    try { EmberWidget.refreshFlash(app); } catch (Exception ignored) {}   // puts the real notification back after "Working…"
                } finally {
                    pending.finish();
                }
            }).start();
        }
    }
}
