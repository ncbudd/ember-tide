package app.embertide.solo

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import com.chaquo.python.PyObject
import com.chaquo.python.Python
import org.json.JSONObject
import java.security.SecureRandom
import java.util.TimeZone

/** Runs the Ember & Tide core on this phone. Some beds keep tonight's plan themselves and carry on if this stops; the others
 *  are moved from here all night long. */
class CoreService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var lock: PowerManager.WakeLock? = null
    private var shown = ""
    private val power = object : BroadcastReceiver() { override fun onReceive(c: Context, i: Intent) = Core.charger(i.action == Intent.ACTION_POWER_CONNECTED) }

    override fun onCreate() {
        super.onCreate()
        Update.tidy(this)
        registerReceiver(power, IntentFilter(Intent.ACTION_POWER_CONNECTED).apply { addAction(Intent.ACTION_POWER_DISCONNECTED) })
    }

    /** On a charger or not, also when the battery is full and rests. */
    private fun plugged() = (registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0

    override fun onBind(i: Intent?): IBinder? = null

    override fun onStartCommand(i: Intent?, flags: Int, id: Int): Int {
        try {
            foreground(shown.ifEmpty { getString(R.string.starting) })      // (asked again at every opening and every look: what it says stays)
        } catch (e: Exception) {                     // not allowed from the background right now: the next open starts it
            Log.w(TAG, "could not stay in the foreground: ${e.javaClass.simpleName}")
            stopSelf(); return START_NOT_STICKY
        }
        Core.start(this)
        main.removeCallbacks(look); main.post(look)
        return START_STICKY
    }

    private val look = object : Runnable {
        override fun run() {
            val again = this
            Thread {
                if (Core.stopped()) Core.start(this@CoreService)            // it should never stop; if it does, the night goes on
                Core.charger(plugged())
                val s = Core.status()
                main.post { show(s); main.removeCallbacks(again); main.postDelayed(again, if (s.optBoolean("ready")) 20_000L else 1_000L) }
            }.start()
        }
    }

    private fun show(s: JSONObject) {
        if (!s.optBoolean("ready")) return
        if (!s.optBoolean("on") && !Core.front && System.currentTimeMillis() - Core.seen > 15 * 60_000L) {
            stopForeground(STOP_FOREGROUND_REMOVE); stopSelf(); return      // no bed to look after (not set up, or a server has it now): nothing to stay for
        }
        val text = if (s.optBoolean("on")) s.optString("line") else getString(R.string.not_set_up)
        if (text != shown) { shown = text; getSystemService(NotificationManager::class.java).notify(ID, note(text)) }
        // awake from the evening until the night is over; by day the phone sleeps and is woken for the next look
        val awake = s.optBoolean("on") && s.optBoolean("awake")
        if (awake) {
            val l = lock ?: getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "embertide:night").also { it.setReferenceCounted(false); lock = it }
            l.acquire(10 * 60_000L)                  // renewed at every look; ends by itself if this ever hangs
        } else lock?.let { if (it.isHeld) it.release() }
        if (s.optBoolean("on")) wakeAt(System.currentTimeMillis() + (s.optDouble("next_look_s", 1800.0) * 1000).toLong())
    }

    private fun wakeAt(at: Long) {
        val pi = PendingIntent.getBroadcast(this, 1, Intent(this, Wake::class.java).setAction("look"), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
    }

    private fun note(text: String): Notification {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CHANNEL, getString(R.string.channel), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) })
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_bed).setContentTitle(getString(R.string.app_name))
            .setContentText(text).setOngoing(true).setContentIntent(open).setShowWhen(false).build()
    }

    private fun foreground(text: String) {
        if (Build.VERSION.SDK_INT >= 29) startForeground(ID, note(text), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE) else startForeground(ID, note(text))
    }

    override fun onDestroy() {
        main.removeCallbacks(look)
        unregisterReceiver(power)
        lock?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }

    companion object {
        const val TAG = "EmberTideSolo"
        private const val ID = 7
        private const val CHANNEL = "bed"
        fun start(c: Context) { c.startForegroundService(Intent(c, CoreService::class.java)) }
    }
}

/** After a restart or an update of the app, and for a look at the bed by day. */
class Wake : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        try { CoreService.start(c) } catch (e: Exception) { Log.w(CoreService.TAG, "not started now: ${e.javaClass.simpleName}") }
        if (i.action == "look") {                    // stay awake long enough for one reading of the bed
            c.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "embertide:look").acquire(45_000L)
        }
    }
}

/** What Python calls back into. */
interface Listener { fun signedIn() }

/** The Python core: one per process. */
object Core {
    @Volatile var failed: String? = null
        private set
    @Volatile var port = 0
        private set
    val secret: String = ByteArray(24).also { SecureRandom().nextBytes(it) }.joinToString("") { "%02x".format(it) }
    @Volatile var onSignedIn: (() -> Unit)? = null
    private var thread: Thread? = null
    private val boot: PyObject by lazy { Python.getInstance().getModule("solo_boot") }

    private var began = 0L

    /** It ended by itself at least half a minute after it was started. */
    @Synchronized fun stopped() = thread?.isAlive == false && System.currentTimeMillis() - began > 30_000

    @Synchronized fun start(c: Context) {
        if (thread?.isAlive == true) return
        val files = c.applicationContext.filesDir.path
        failed = null
        port = 0
        began = System.currentTimeMillis()
        thread = Thread({
            try {
                port = boot.callAttr("free_port").toInt()
                boot.callAttr("run", files, port, secret, TimeZone.getDefault().id, object : Listener { override fun signedIn() { onSignedIn?.invoke() } }, JSONObject(BuildConfig.PRETEND).put("ET_SOLO_VERSION", BuildConfig.VERSION_NAME).toString(), Ble(c.applicationContext))
            } catch (e: Throwable) {
                failed = e.message?.take(300) ?: e.javaClass.simpleName
                Log.e(CoreService.TAG, "core stopped", e)
            }
        }, "core").also { it.start() }
    }

    fun ready(): Boolean = try { port != 0 && boot.callAttr("ready").toBoolean() } catch (e: Throwable) { false }
    fun status(): JSONObject = try { if (port == 0) JSONObject() else JSONObject(boot.callAttr("status").toString()) } catch (e: Throwable) { JSONObject() }
    fun charger(on: Boolean) { Thread { try { if (ready()) boot.callAttr("charger", on) } catch (e: Throwable) { Log.w(CoreService.TAG, "charger: ${e.message}") } }.start() }
    /** The app is on the screen, and when it last was. A sign-in page in the browser counts for a while: the person comes back. */
    @Volatile var front = false
        private set
    @Volatile var seen = 0L
        private set
    fun opened(yes: Boolean) { front = yes; seen = System.currentTimeMillis(); Thread { try { if (ready()) boot.callAttr("opened", yes) } catch (e: Throwable) { Log.w(CoreService.TAG, "opened: ${e.message}") } }.start() }
}
