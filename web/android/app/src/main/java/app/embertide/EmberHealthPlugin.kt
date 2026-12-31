package app.embertide

import android.content.Intent
import androidx.activity.result.ActivityResult
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import com.getcapacitor.JSObject
import com.getcapacitor.Plugin
import com.getcapacitor.PluginCall
import com.getcapacitor.PluginMethod
import com.getcapacitor.annotation.ActivityCallback
import com.getcapacitor.annotation.CapacitorPlugin
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONObject

/** Health Connect from the web UI: status, connect (permission sheet), sync now, open Health Connect, and writing nights into it. */
@CapacitorPlugin(name = "EmberHealth")
class EmberHealthPlugin : Plugin() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    // A run can end while the settings page is open and did not start it (the app-open sync, the 6-hour job): the page
    // is told, so what it shows is the latest run's.
    private val runEnded: () -> Unit = { notifyListeners("runEnded", JSObject()) }

    override fun load() {
        HealthWriter.onRunEnd = runEnded
    }

    override fun handleOnDestroy() {
        if (HealthWriter.onRunEnd === runEnded) HealthWriter.onRunEnd = null
        scope.cancel()
        super.handleOnDestroy()
    }

    private fun reply(call: PluginCall, o: JSONObject) = call.resolve(JSObject(o.toString()))

    @PluginMethod
    fun status(call: PluginCall) {
        scope.launch {
            try {
                val st = HealthSync.status(context)
                // the 6-hour job is cancelled on sign-out; signed in again, bring it back (KEEP: no-op if already there)
                if (st.optBoolean("connected") && Ember.ready(context)) HealthSync.schedule(context)
                reply(call, st)
            } catch (e: Exception) { call.reject(e.message ?: "status failed") }
        }
    }

    /** Which kinds of data to share: {types: ["hr", "sleep", ...]}. Only these are asked for and read. */
    @PluginMethod
    fun setTypes(call: PluginCall) {
        val arr = call.getArray("types")
        if (arr == null) { call.reject("types missing"); return }
        val keys = (0 until arr.length()).map { arr.getString(it) }
        HealthSync.setEnabled(context, keys)
        scope.launch {
            try { reply(call, HealthSync.status(context)) } catch (e: Exception) { call.reject(e.message ?: "status failed") }
        }
    }

    @PluginMethod
    fun connect(call: PluginCall) {
        when (HealthSync.sdk(context)) {
            "available" -> {
                val want = HealthSync.wanted(context)
                if (want.isEmpty()) {
                    scope.launch { try { reply(call, HealthSync.status(context)) } catch (e: Exception) { call.reject(e.message ?: "status failed") } }
                    return
                }
                val intent = PermissionController.createRequestPermissionResultContract()
                    .createIntent(context, want)
                startActivityForResult(call, intent, "connected")
            }
            "update" -> { openStore(); call.reject("Install or update Health Connect, then try again") }
            else -> call.reject("Health Connect isn't available on this phone")
        }
    }

    @ActivityCallback
    private fun connected(call: PluginCall, result: ActivityResult) {
        scope.launch {
            try {
                val st = HealthSync.status(context)
                if (st.optBoolean("connected")) HealthSync.schedule(context)
                reply(call, st)
            } catch (e: Exception) { call.reject(e.message ?: "connect failed") }
        }
    }

    @PluginMethod
    fun sync(call: PluginCall) {
        val full = call.getBoolean("full", false) == true
        scope.launch {
            var report: JSONObject? = null
            var failed: Exception? = null
            try { report = HealthSync.sync(context, full) } catch (e: Exception) { failed = e }
            // After reading, and before answering: write the nights the person asked to have in Health Connect (its own
            // report says how it went). The page asks for the write status as soon as this call answers, so that
            // status has to be this run's.
            try { HealthWriter.run(context) } catch (e: Exception) { android.util.Log.w("EmberHealth", "write after sync failed: $e") }
            if (report != null) reply(call, report) else call.reject(failed?.message ?: "sync failed")
        }
    }

    /**
     * Writing nights into Health Connect: {sdk, choices: {kind: source}, allowed: [kinds], needs_permission: [kinds],
     * written: {kind: {nights, newest, source}}, report?: {ts, nights: {kind: n}, removed, failed, gone, error?}}.
     */
    @PluginMethod
    fun writeStatus(call: PluginCall) {
        scope.launch {
            try {
                // the 6-hour job is cancelled on sign-out; signed in again with something to write, bring it back
                if (HealthWriter.choices(context).isNotEmpty() && Ember.ready(context)) HealthSync.schedule(context)
                reply(call, HealthWriter.status(context))
            } catch (e: Exception) { call.reject(e.message ?: "status failed") }
        }
    }

    /**
     * What to write and from which source: {choices: {sleep: "orion", hr: "bed"}}; a kind left out is off. Asks
     * Health Connect for the write permission of a chosen kind that has none yet (and for nothing else).
     */
    @PluginMethod
    fun setWrites(call: PluginCall) {
        val o = call.getObject("choices")
        if (o == null) { call.reject("choices missing"); return }
        val choices = LinkedHashMap<String, String>()
        for (k in o.keys()) o.optString(k).takeIf { it.isNotEmpty() }?.let { choices[k] = it }
        // Like the read sync: nothing runs without the account's session. Refused here, before anything is saved and
        // before Health Connect is asked for a permission that could not be used. (Switching everything off always works.)
        if (choices.isNotEmpty() && !Ember.ready(context)) { call.reject("Sign in first"); return }
        // What this phone wrote for another account is still in Health Connect: nothing is written next to it, so
        // nothing is chosen and no permission is asked for until it is removed. The page shows that in place of the switches.
        if (!HealthWriter.mayChoose(context, choices)) { call.reject("Remove what was written for another account first"); return }
        HealthWriter.setChoices(context, choices)
        scope.launch {
            try {
                val need = HealthWriter.missing(context)
                if (need.isEmpty()) { writesSet(call); return@launch }
                val intent = PermissionController.createRequestPermissionResultContract().createIntent(context, need)
                startActivityForResult(call, intent, "writesAllowed")
            } catch (e: Exception) { call.reject(e.message ?: "could not save") }
        }
    }

    @ActivityCallback
    private fun writesAllowed(call: PluginCall, result: ActivityResult) {
        scope.launch { writesSet(call) }
    }

    private suspend fun writesSet(call: PluginCall) {
        try {
            if (HealthWriter.choices(context).isNotEmpty() && Ember.ready(context)) HealthSync.schedule(context)
            reply(call, HealthWriter.status(context))
        } catch (e: Exception) { call.reject(e.message ?: "status failed") }
    }

    /** Write now ({full: true} = "Write again": the last 30 nights, whatever was written before). Answers with the status. */
    @PluginMethod
    fun writeNow(call: PluginCall) {
        val full = call.getBoolean("full", false) == true
        scope.launch {
            try {
                HealthWriter.run(context, full)
                reply(call, HealthWriter.status(context))
            } catch (e: Exception) { call.reject(e.message ?: "write failed") }
        }
    }

    /** Turn writing off and delete everything this app wrote into Health Connect. Answers with the status + not_removed. */
    @PluginMethod
    fun removeWritten(call: PluginCall) {
        scope.launch {
            try { reply(call, HealthWriter.removeAll(context)) } catch (e: Exception) { call.reject(e.message ?: "remove failed") }
        }
    }

    @PluginMethod
    fun openSettings(call: PluginCall) {
        val i = Intent(HealthConnectClient.ACTION_HEALTH_CONNECT_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try { context.startActivity(i) } catch (e: Exception) { openStore() }
        call.resolve()
    }

    /**
     * Gives every Health Connect permission back, the ones for writing too, and turns writing off. After that this app
     * can no longer delete what it wrote there, so {remove: true} deletes it first (and only then gives the
     * permissions back); the answer then carries `write`: the write status with `not_removed` / `not_checked`.
     * Without it, what was written stays in Health Connect.
     */
    @PluginMethod
    fun disconnect(call: PluginCall) {
        val remove = call.getBoolean("remove", false) == true
        scope.launch {
            try {
                val write = if (remove) HealthWriter.removeAll(context) else null
                HealthSync.client(context).permissionController.revokeAllPermissions()
                HealthWriter.setChoices(context, emptyMap())
                HealthSync.unschedule(context)
                val st = HealthSync.status(context)
                if (write != null) st.put("write", write)
                reply(call, st)
            } catch (e: Exception) { call.reject(e.message ?: "disconnect failed") }
        }
    }

    private fun openStore() {
        val uri = android.net.Uri.parse("market://details?id=com.google.android.apps.healthdata&url=healthconnect%3A%2F%2Fonboarding")
        try { context.startActivity(Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: Exception) {}
    }
}
