package app.embertide.solo

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.View
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.addCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat

/** The same screens as everywhere else, served by the core on this phone. */
class MainActivity : ComponentActivity() {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var web: WebView
    private lateinit var cover: TextView
    private lateinit var root: FrameLayout
    private var loaded = false
    private var began = 0L
    private val ask = registerForActivityResult(ActivityResultContracts.RequestPermission()) { tellPage() }
    private val askBle = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { if (Ble.allowed(this)) bluetoothOn() else tellPage() }
    private val turnOn = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { tellPage() }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, window.decorView).apply { val l = resources.getBoolean(R.bool.light); isAppearanceLightStatusBars = l; isAppearanceLightNavigationBars = l }
        web = WebView(this).apply {
            setBackgroundColor(getColor(R.color.ground))
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            webViewClient = Client()
            addJavascriptInterface(Bridge(), "EtSolo")
            visibility = View.INVISIBLE
        }
        cover = TextView(this).apply { gravity = Gravity.CENTER; textSize = 17f; setTextColor(getColor(R.color.ink)); setPadding(48, 0, 48, 0); text = getString(R.string.starting) }
        root = FrameLayout(this).apply { setBackgroundColor(getColor(R.color.ground)); addView(web); addView(cover) }
        ViewCompat.setOnApplyWindowInsetsListener(root) { v, w ->
            val i = w.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            v.setPadding(i.left, i.top, i.right, i.bottom); WindowInsetsCompat.CONSUMED
        }
        setContentView(root)
        WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG)
        onBackPressedDispatcher.addCallback(this) { if (web.canGoBack()) web.goBack() else moveTaskToBack(true) }
        CoreService.start(this)
        Core.onSignedIn = { main.post { startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)) } }
        began = System.currentTimeMillis()
        waitForCore()
    }

    private fun waitForCore() {
        Thread {
            val ok = Core.ready()
            main.post {
                if (isDestroyed || loaded) return@post
                val secs = (System.currentTimeMillis() - began) / 1000
                when {
                    ok -> { loaded = true; Log.i(CoreService.TAG, "ready after ${System.currentTimeMillis() - began} ms"); web.clearHistory(); web.loadUrl("http://127.0.0.1:${Core.port}/open?k=${Core.secret}"); Core.opened(true) }
                    Core.failed != null -> {                      // the service may start it again by itself, so keep looking
                        cover.text = "${getString(R.string.failed)}\n\n${Core.failed}\n\n${getString(R.string.again)}"
                        cover.setOnClickListener { cover.setOnClickListener(null); cover.text = getString(R.string.starting); began = System.currentTimeMillis(); CoreService.start(this) }
                        main.postDelayed({ waitForCore() }, 1000)
                    }
                    else -> { if (secs > 12) cover.text = getString(R.string.slow); main.postDelayed({ waitForCore() }, 200) }
                }
            }
        }.start()
    }

    override fun onNewIntent(i: Intent) { super.onNewIntent(i); tellPage() }
    override fun onResume() { super.onResume(); web.onResume(); Core.opened(true); tellPage() }
    override fun onPause() { super.onPause(); Core.opened(false); web.onPause() }
    override fun onDestroy() { Core.onSignedIn = null; web.destroy(); super.onDestroy() }

    /** Back from the browser, a permission or the settings: the page looks again. */
    private fun tellPage() { if (loaded) web.evaluateJavascript("window.dispatchEvent(new Event('et-solo-back'))", null) }

    private fun local(u: Uri) = u.scheme == "http" && u.host == "127.0.0.1" && u.port == Core.port

    inner class Client : WebViewClient() {
        override fun shouldOverrideUrlLoading(v: WebView, r: WebResourceRequest): Boolean {
            if (local(r.url)) return false
            if (r.url.scheme == "https" || (BuildConfig.DEBUG && r.url.scheme == "http")) outside(r.url)
            return true
        }
        override fun onRenderProcessGone(v: WebView, d: RenderProcessGoneDetail): Boolean {
            Log.w(CoreService.TAG, "the page was closed by Android (crash=${d.didCrash()}); opening it again")
            main.post { recreate() }                 // the core keeps running; only the screen starts over
            return true
        }
        override fun onPageFinished(v: WebView, url: String) {
            if (!local(Uri.parse(url))) return
            web.visibility = View.VISIBLE; cover.visibility = View.GONE
        }
    }

    private fun bluetoothOn() {
        if (Ble.ready(this)) return tellPage()
        try { turnOn.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)) } catch (e: Exception) { Log.w(CoreService.TAG, "bluetooth: ${e.javaClass.simpleName}"); tellPage() }
    }

    private fun outside(u: Uri) {
        try { CustomTabsIntent.Builder().setShowTitle(true).build().launchUrl(this, u) } catch (e: Exception) { Log.w(CoreService.TAG, "no browser: ${e.javaClass.simpleName}") }
    }

    /** What the page may ask this phone. The WebView only ever loads the core's own pages. */
    inner class Bridge {
        /** The strips behind the status and navigation bars, in the page's own colour. */
        @JavascriptInterface fun bars(color: String, light: Boolean) {
            val c = try { Color.parseColor(color) } catch (e: IllegalArgumentException) { return }
            main.post {
                root.setBackgroundColor(c); web.setBackgroundColor(c)
                WindowInsetsControllerCompat(window, window.decorView).apply { isAppearanceLightStatusBars = light; isAppearanceLightNavigationBars = light }
            }
        }
        @JavascriptInterface fun batteryOk(): Boolean = getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)
        @SuppressLint("BatteryLife")
        @JavascriptInterface fun askBattery() { main.post { try { startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))) } catch (e: Exception) { Log.w(CoreService.TAG, "battery: ${e.javaClass.simpleName}") } } }
        @JavascriptInterface fun notifyOk(): Boolean = Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        @JavascriptInterface fun askNotify() { main.post { if (Build.VERSION.SDK_INT >= 33) ask.launch(Manifest.permission.POST_NOTIFICATIONS) } }
        @JavascriptInterface fun bluetoothOk(): Boolean = Ble.ready(this@MainActivity)
        @JavascriptInterface fun askBluetooth() { main.post { if (Ble.allowed(this@MainActivity)) bluetoothOn() else askBle.launch(Ble.NEEDS) } }
        /** A newer version of this app (Update.kt). The page asks for the state while it runs. */
        @JavascriptInterface fun update(version: String, sha256: String, size: Double) = Update.start(this@MainActivity, version, sha256, size.toLong())
        @JavascriptInterface fun updateState(): String = Update.state()
        /** A sign-in page or an account page. A Home Assistant at home usually has no https. */
        @JavascriptInterface fun open(url: String) { val u = Uri.parse(url); if (u.scheme == "https" || u.scheme == "http") main.post { outside(u) } }
    }
}
