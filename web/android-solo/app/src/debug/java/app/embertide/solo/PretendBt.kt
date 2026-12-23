package app.embertide.solo

import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.content.Intent
import android.os.Bundle
import android.os.ParcelUuid
import android.os.SystemClock
import android.util.Log
import android.view.WindowManager
import android.widget.TextView
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/** Test build only. Plays a BedJet (`--es kind bedjet`) or an OOLER to another emulator. What it answers comes from the same
 *  pretend beds the tests use, on this computer: core/tests/beds_over_http.py on port 8899 (adb reverse tcp:8899). */
@SuppressLint("MissingPermission")
class PretendBt : Activity() {
    private var server: BluetoothGattServer? = null
    private val listening = ConcurrentHashMap.newKeySet<BluetoothDevice>()
    private val long = ConcurrentHashMap<String, ByteArrayOutputStream>()
    @Volatile private var alive = true
    @Volatile private var deafUntil = 0L                       // `--ei deaf 45`: the link stays open and nothing answers for so many seconds
    private val deaf get() = SystemClock.elapsedRealtime() < deafUntil
    private lateinit var kind: String
    private lateinit var text: TextView

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        kind = intent.getStringExtra("kind") ?: "bedjet"
        text = TextView(this).apply { textSize = 24f; setPadding(40, 200, 40, 40); text = "Pretend $kind" }
        setContentView(text)
        val m = getSystemService(BluetoothManager::class.java)
        val jet = kind == "bedjet"
        m.adapter.name = if (jet) "BEDJET_V3" else "OOLER-1234"
        val s = m.openGattServer(this, calls)
        server = s
        val service = BluetoothGattService(if (jet) UUID.fromString("00001000-bed0-0080-aa55-4265644a6574") else UUID.fromString("7a2623ff-bd92-4c13-be9f-7023aa4ecb00"), BluetoothGattService.SERVICE_TYPE_PRIMARY)
        for (id in (intent.getStringExtra("chars") ?: "").split(",").filter { it.isNotEmpty() }) {
            val tells = jet && id.startsWith("00002000")
            val c = BluetoothGattCharacteristic(UUID.fromString(id), BluetoothGattCharacteristic.PROPERTY_READ or BluetoothGattCharacteristic.PROPERTY_WRITE or if (tells) BluetoothGattCharacteristic.PROPERTY_NOTIFY else 0,
                BluetoothGattCharacteristic.PERMISSION_READ or if (intent.getBooleanExtra("paired", false)) BluetoothGattCharacteristic.PERMISSION_WRITE_ENCRYPTED else BluetoothGattCharacteristic.PERMISSION_WRITE)
            if (tells) c.addDescriptor(BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
            service.addCharacteristic(c)
        }
        s.addService(service)
        m.adapter.bluetoothLeAdvertiser.startAdvertising(AdvertiseSettings.Builder().setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY).setConnectable(true).setTimeout(0).build(),
            AdvertiseData.Builder().apply { if (jet) addServiceUuid(ParcelUuid(service.uuid)) }.build(), AdvertiseData.Builder().setIncludeDeviceName(true).build(),
            object : AdvertiseCallback() {
                override fun onStartSuccess(x: AdvertiseSettings?) { say("advertising") }
                override fun onStartFailure(code: Int) { say("advertising failed $code") }
            })
        if (jet) Thread {
            val c = service.characteristics.first { it.uuid.toString().startsWith("00002000") }
            while (alive) {
                try { if (!deaf && listening.isNotEmpty()) { val v = http("GET", "heard", c.uuid, null); listening.forEach { @Suppress("DEPRECATION") run { c.value = v; server?.notifyCharacteristicChanged(it, c, false) } } } } catch (e: Exception) { say("heard: $e") }
                Thread.sleep(300)
            }
        }.start()
    }

    override fun onNewIntent(i: Intent) { super.onNewIntent(i); deafUntil = SystemClock.elapsedRealtime() + i.getIntExtra("deaf", 0) * 1000L; say("deaf for ${i.getIntExtra("deaf", 0)} s") }

    private fun say(x: String) { Log.i("PretendBt", x); runOnUiThread { text.text = "Pretend $kind\n$x" } }

    private fun http(how: String, what: String, char: UUID, data: ByteArray?): ByteArray {
        val u = URL("http://127.0.0.1:8899/$kind/$what?char=$char").openConnection() as HttpURLConnection
        u.requestMethod = how; u.connectTimeout = 3000; u.readTimeout = 3000
        if (data != null) { u.doOutput = true; u.outputStream.use { it.write(data) } }
        if (u.responseCode != 200) throw IllegalStateException("${u.responseCode}")
        return u.inputStream.use { it.readBytes() }
    }

    private val calls = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(d: BluetoothDevice, status: Int, state: Int) { if (state == 0) listening.remove(d); say("link $state") }
        override fun onCharacteristicReadRequest(d: BluetoothDevice, id: Int, off: Int, c: BluetoothGattCharacteristic) {
            if (deaf) return
            Thread {
                try { val v = http("GET", "read", c.uuid, null); say("read ${c.uuid.toString().take(8)} $off"); server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, off, v.copyOfRange(minOf(off, v.size), v.size)) }
                catch (e: Exception) { say("read: $e"); server?.sendResponse(d, id, BluetoothGatt.GATT_FAILURE, off, null) }
            }.start()
        }
        override fun onCharacteristicWriteRequest(d: BluetoothDevice, id: Int, c: BluetoothGattCharacteristic, part: Boolean, answer: Boolean, off: Int, v: ByteArray) {
            if (deaf) return
            if (part) { long.getOrPut(c.uuid.toString()) { ByteArrayOutputStream() }.write(v); server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, off, v); return }
            Thread { val ok = put(c.uuid, v); if (answer) server?.sendResponse(d, id, if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE, off, v) }.start()
        }
        override fun onExecuteWrite(d: BluetoothDevice, id: Int, run: Boolean) {
            Thread { var ok = true; if (run) long.forEach { (k, v) -> ok = put(UUID.fromString(k), v.toByteArray()) && ok }; long.clear(); server?.sendResponse(d, id, if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE, 0, null) }.start()
        }
        override fun onDescriptorWriteRequest(d: BluetoothDevice, id: Int, x: BluetoothGattDescriptor, part: Boolean, answer: Boolean, off: Int, v: ByteArray) {
            if (deaf) return
            if (v.firstOrNull()?.toInt() == 1) listening.add(d) else listening.remove(d)
            if (answer) server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, off, v)
        }
        override fun onDescriptorReadRequest(d: BluetoothDevice, id: Int, off: Int, x: BluetoothGattDescriptor) { server?.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, off, byteArrayOf(if (d in listening) 1 else 0, 0)) }
    }

    private fun put(char: UUID, v: ByteArray): Boolean = try { http("POST", "write", char, v); say("write ${char.toString().take(8)} ${v.size}"); true } catch (e: Exception) { say("write: $e"); false }

    override fun onDestroy() { alive = false; server?.close(); super.onDestroy() }

    companion object { private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb") }
}
