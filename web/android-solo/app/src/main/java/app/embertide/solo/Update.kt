package app.embertide.solo

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** A newer version of this app, without leaving it: download the file, check it, hand it to Android's own installer. The page
 *  only names a version; the address is always this project's own releases, and only a newer app signed with the same key gets through.
 *  Android asks the person before it installs anything, and starts the core again afterwards (Wake). */
object Update {
    private val VERSION = Regex("""\d{1,3}\.\d{1,3}\.\d{1,3}""")
    private val SHA256 = Regex("[0-9a-f]{64}")
    private const val FILE = "ember-tide-solo-android.apk"
    private const val MOST = 200L * 1024 * 1024
    private const val DAMAGED = "The download was damaged. Try again."

    /** idle, loading, ready (checked, only Android's question is left) or failed */
    private class State(val phase: String, val version: String = "", val percent: Int = 0, val error: String = "")
    @Volatile private var now = State("idle")
    private class Wrong(message: String) : Exception(message)

    fun state(): String = now.let { JSONObject().put("phase", it.phase).put("version", it.version).put("percent", it.percent).put("error", it.error).toString() }

    private fun file(c: Context) = File(File(c.cacheDir, "updates"), "update.apk")

    /** After an update, or when one was left lying around: the file isn't needed any more. */
    @Synchronized fun tidy(c: Context) { if (now.phase == "idle") file(c).delete() }

    @Synchronized fun start(context: Context, version: String, sha256: String, size: Long) {
        val c = context.applicationContext
        if (now.phase == "loading") return
        if (now.phase == "ready" && now.version == version && file(c).length() == size) return install(c)
        if (!VERSION.matches(version) || !SHA256.matches(sha256) || size !in 1 until MOST) { now = State("failed", version, error = "Couldn't update. Try again later."); return }
        now = State("loading", version)
        Thread({
            now = try {
                load(c, version, sha256, size)
                check(c)
                State("ready", version)
            } catch (e: Wrong) {
                State("failed", version, error = e.message!!)
            } catch (e: Exception) {
                Log.w(CoreService.TAG, "update: ${e.javaClass.simpleName}")
                State("failed", version, error = "Couldn't download the update. Check this phone's internet and try again.")
            }
            if (now.phase != "ready") file(c).delete()
            else if (Core.front) Handler(Looper.getMainLooper()).post { install(c) }        // else the button says Install when they are back
        }, "update").start()
    }

    private fun load(c: Context, version: String, sha256: String, size: Long) {
        val to = file(c)
        to.parentFile!!.mkdirs(); to.delete()
        if (c.cacheDir.usableSpace < 3 * size) throw Wrong("There isn't enough free space on this phone for the update.")     // this file, Android's copy and the app
        val conn = open("${BuildConfig.UPDATES}$version/$FILE")
        try {
            val md = MessageDigest.getInstance("SHA-256")
            var total = 0L
            conn.inputStream.use { from -> FileOutputStream(to).use { out ->
                val buf = ByteArray(65536)
                while (true) {
                    val n = from.read(buf)
                    if (n < 0) break
                    total += n
                    if (total > size) throw Wrong(DAMAGED)
                    md.update(buf, 0, n); out.write(buf, 0, n)
                    val pct = (total * 100 / size).toInt()
                    if (pct != now.percent) now = State("loading", version, pct)
                }
                out.fd.sync()
            } }
            if (total != size || hex(md.digest()) != sha256) throw Wrong(DAMAGED)
        } finally { conn.disconnect() }
    }

    /** GitHub sends the download on to another address; every step has to be https (the test build asks this computer). */
    private fun open(start: String): HttpURLConnection {
        var at = URL(start)
        repeat(6) {
            if (at.protocol != "https" && !(BuildConfig.DEBUG && at.host == "127.0.0.1")) throw Wrong("That download isn't safe, so it was stopped.")
            val conn = at.openConnection() as HttpURLConnection
            conn.instanceFollowRedirects = false; conn.connectTimeout = 15_000; conn.readTimeout = 30_000
            conn.setRequestProperty("User-Agent", "ember-tide")
            when (val code = conn.responseCode) {
                200 -> return conn
                301, 302, 303, 307, 308 -> { val to = conn.getHeaderField("Location"); conn.disconnect(); at = URL(at, to ?: throw Wrong("Couldn't download the update. Try again later.")) }
                else -> { conn.disconnect(); Log.w(CoreService.TAG, "update: HTTP $code"); throw Wrong("Couldn't download the update. Try again later.") }
            }
        }
        throw Wrong("Couldn't download the update. Try again later.")
    }

    /** It is this app, signed with the same key, and newer. (Android checks the key again when it installs.) */
    @Suppress("DEPRECATION")
    private fun check(c: Context) {
        val pm = c.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
        val mine = pm.getPackageInfo(c.packageName, flags)
        val path = file(c).path
        val new = pm.getPackageArchiveInfo(path, flags)
        if (new == null || new.packageName != c.packageName) throw Wrong("That download isn't Ember & Tide Solo, so it wasn't installed.")
        // some versions of Android say nothing about a file's key the new way
        val theirs = keys(new).ifEmpty { digests(pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNATURES)?.signatures) }
        if (theirs.isEmpty() || theirs != keys(mine)) throw Wrong("That update isn't signed like this app, so it wasn't installed.")
        if (PackageInfoCompat.getLongVersionCode(new) <= PackageInfoCompat.getLongVersionCode(mine)) throw Wrong("That download isn't newer than this app, so it wasn't installed.")
    }

    @Suppress("DEPRECATION")
    private fun keys(p: PackageInfo): Set<String> =
        digests(if (Build.VERSION.SDK_INT >= 28) p.signingInfo?.let { if (it.hasMultipleSigners()) it.apkContentsSigners else it.signingCertificateHistory } else p.signatures)
    private fun digests(all: Array<out Signature?>?): Set<String> = all.orEmpty().filterNotNull().map { hex(MessageDigest.getInstance("SHA-256").digest(it.toByteArray())) }.toSet()

    private fun install(c: Context) {
        try {
            c.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(FileProvider.getUriForFile(c, "${c.packageName}.files", file(c)), "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (e: Exception) {
            Log.w(CoreService.TAG, "installer: ${e.javaClass.simpleName}")
            now = State("failed", now.version, error = "This phone wouldn't open its installer. Get the update from the release page instead.")
        }
    }

    private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }
}
