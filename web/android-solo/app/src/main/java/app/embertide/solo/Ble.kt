package app.embertide.solo

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

class BleTrouble(message: String) : Exception(message)

/** This phone's Bluetooth for the core (embertide/drivers/ble.py). Every call waits for its answer, on the core's own worker
 *  threads, and connects by itself when needed. Bytes travel as hex text. Android allows one question at a time per device. */
@SuppressLint("MissingPermission")                       // asked for in the setup of these beds; `able` checks it
class Ble(private val c: Context) {
    private val adapter get() = c.getSystemService(BluetoothManager::class.java)?.adapter
    private val links = ConcurrentHashMap<String, Link>()
    private val closed = ConcurrentHashMap<String, Long>()               // when a link was last closed
    private val known = ConcurrentHashMap<String, BluetoothDevice>()      // as a scan found them: also says what kind of address it is

    private fun able() {
        if (!allowed(c)) throw BleTrouble("Bluetooth isn't allowed for this app")
        if (adapter?.isEnabled != true) throw BleTrouble("Bluetooth is off")
    }

    /** What is around, strongest first: [{address, name, paired}]. */
    fun scan(prefixes: String, services: String, seconds: Double): String {
        able()
        if (!locationOn()) throw BleTrouble("Turn on Location on this phone: Android needs it to look for Bluetooth devices.")
        val starts = prefixes.split(",").filter { it.isNotEmpty() }
        val wanted = services.split(",").filter { it.isNotEmpty() }.map { UUID.fromString(it) }
        val seen = ConcurrentHashMap<String, Triple<String, Int, BluetoothDevice>>()
        look(emptyList(), (seconds * 1000).toLong()) { r ->
            val name = r.scanRecord?.deviceName ?: r.device.name ?: ""
            if (starts.any { name.startsWith(it, true) } || r.scanRecord?.serviceUuids.orEmpty().any { it.uuid in wanted }) seen[r.device.address] = Triple(name, r.rssi, r.device)
            false
        }
        val out = JSONArray()
        val before = adapter?.bondedDevices.orEmpty()                     // by name too: one that was reset can come back with another address
        seen.values.sortedByDescending { it.second }.forEach { known[it.third.address] = it.third; out.put(JSONObject().put("address", it.third.address).put("name", it.first).put("paired", before.any { b -> b.address == it.third.address || b.name == it.first })) }
        return out.toString()
    }

    /** Android 11 and older find nothing over Bluetooth while Location is off, and don't say why. */
    private fun locationOn(): Boolean {
        if (Build.VERSION.SDK_INT >= 31) return true
        val l = c.getSystemService(LocationManager::class.java) ?: return true
        return if (Build.VERSION.SDK_INT >= 28) l.isLocationEnabled else l.isProviderEnabled(LocationManager.GPS_PROVIDER) || l.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
    }

    /** Listen for a while, or until `hit` says it has what it wants. */
    private fun look(filters: List<ScanFilter>, ms: Long, hit: (ScanResult) -> Boolean) {
        val done = LinkedBlockingQueue<Int>()
        val cb = object : ScanCallback() {
            override fun onScanResult(type: Int, r: ScanResult) { if (hit(r)) done.offer(0) }
            override fun onScanFailed(code: Int) { done.offer(code) }
        }
        val s = adapter?.bluetoothLeScanner ?: throw BleTrouble("Bluetooth is off")
        s.startScan(filters, ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), cb)
        try { val code = done.poll(ms, TimeUnit.MILLISECONDS) ?: 0; if (code != 0) throw BleTrouble("Bluetooth is busy. Try again in a minute") }
        finally { try { s.stopScan(cb) } catch (e: Exception) { Log.w(TAG, "scan: ${e.javaClass.simpleName}") } }
    }

    fun read(address: String, char: String): String = link(address).run { hex(read(UUID.fromString(char))) }
    fun write(address: String, char: String, data: String) = link(address).write(UUID.fromString(char), data.chunked(2).map { it.toInt(16).toByte() }.toByteArray())
    /** The last thing it told by itself, as {"data", "age"}, or nothing. */
    fun heard(address: String, char: String): String? = link(address).heard(UUID.fromString(char))?.let { (b, at) -> JSONObject().put("data", hex(b)).put("age", (SystemClock.elapsedRealtime() - at) / 1000.0).toString() }
    fun release(address: String) { links.remove(address)?.close() }

    private fun link(address: String): Link { able(); return links.getOrPut(address) { Link(address) } }
    private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }

    private class Answer(val what: String, val status: Int, val value: ByteArray = ByteArray(0))

    /** One connection. Whatever still arrives for an old one goes to that old one, not to the next. */
    private inner class Session(val dev: BluetoothDevice) : BluetoothGattCallback() {
        val answers = LinkedBlockingQueue<Answer>()
        val told = ConcurrentHashMap<UUID, Pair<ByteArray, Long>>()
        val listening = HashSet<UUID>()
        @Volatile var up = false
        @Volatile var gatt: BluetoothGatt? = null

        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) {
            up = state == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS
            answers.offer(Answer(if (up) "link" else "gone", status))
        }
        override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) { answers.offer(Answer("mtu", 0)) }
        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) { answers.offer(Answer("services", status)) }
        override fun onCharacteristicWrite(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) { answers.offer(Answer("write", status)) }
        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) { answers.offer(Answer("listen", status)) }
        override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, v: ByteArray, status: Int) { answers.offer(Answer("read", status, v)) }
        override fun onCharacteristicChanged(g: BluetoothGatt, ch: BluetoothGattCharacteristic, v: ByteArray) { told[ch.uuid] = v.copyOf() to SystemClock.elapsedRealtime() }
        @Deprecated("Android 12 and older") override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) { if (Build.VERSION.SDK_INT < 33) answers.offer(Answer("read", status, ch.value ?: ByteArray(0))) }
        @Deprecated("Android 12 and older") override fun onCharacteristicChanged(g: BluetoothGatt, ch: BluetoothGattCharacteristic) { if (Build.VERSION.SDK_INT < 33) told[ch.uuid] = (ch.value ?: return).copyOf() to SystemClock.elapsedRealtime() }

        fun wait(what: String, s: Long): Answer {
            var until = SystemClock.elapsedRealtime() + s * 1000
            var asked = false
            while (true) {
                val a = answers.poll(maxOf(0, until - SystemClock.elapsedRealtime()), TimeUnit.MILLISECONDS)
                if (a == null) {
                    // Android itself pairs when a bed wants that, and the answer waits for the person to say yes
                    if (asked || dev.bondState != BluetoothDevice.BOND_BONDING) throw BleTrouble("No answer over Bluetooth")
                    asked = true; until += 40_000; continue
                }
                if (a.what == what) return a
                if (a.what == "gone") throw BleTrouble("Not in reach")
            }
        }

        fun open() {
            gatt = dev.connectGatt(c, false, this, BluetoothDevice.TRANSPORT_LE) ?: throw BleTrouble("Bluetooth is off")
            wait("link", 15)
            if (gatt!!.requestMtu(247)) try { wait("mtu", 5) } catch (e: BleTrouble) { if (!up) throw e }       // some never answer; short messages then
            if (!gatt!!.discoverServices() || wait("services", 15).status != 0) throw BleTrouble("No answer over Bluetooth")
        }

        fun close() { up = false; gatt?.let { try { it.disconnect(); it.close() } catch (e: Exception) { Log.w(TAG, "close: ${e.javaClass.simpleName}") } }; gatt = null }
    }

    private inner class Link(val address: String) {
        private val turn = ReentrantLock()
        private var now: Session? = null

        private fun session(): Session {
            now?.let { if (it.up) return it }
            drop()
            // Android drops the real link about a second after the last user of it is gone. Sooner than that a "new" one is the
            // same one, with whatever got stuck in it.
            val rest = (closed[address] ?: 0L) + 2500 - SystemClock.elapsedRealtime()
            if (rest > 0) Thread.sleep(rest)
            var last: BleTrouble? = null
            for (round in 0..1) {
                if (round == 1) find()                    // Android forgets what kind of address it was: look for it again
                val s = Session(known[address] ?: adapter!!.getRemoteDevice(address))
                try { s.open(); now = s; return s } catch (e: BleTrouble) { last = e; s.close(); Thread.sleep(2500) }
            }
            throw last!!
        }

        private fun find() = look(listOf(ScanFilter.Builder().setDeviceAddress(address).build()), 6000) { r -> known[address] = r.device; true }

        private fun char(s: Session, id: UUID) = s.gatt?.services.orEmpty().firstNotNullOfOrNull { it.getCharacteristic(id) } ?: throw BleTrouble("That isn't the bed this app knows")

        /** One question and its answer. A link that didn't answer is no good any more, even when Android still calls it
         *  connected: the next question gets a new one. */
        private fun ask(what: String, begin: (Session) -> Boolean): Answer = turn.withLock {
            try { asked(what, begin) } catch (e: BleTrouble) { drop(); throw e }
        }

        /** When the bed wants to be paired first, pair and ask again. */
        private fun asked(what: String, begin: (Session) -> Boolean): Answer {
            var s = session()
            for (round in 0..2) {
                s.answers.clear()
                val a = if (!s.up) null else if (begin(s)) s.wait(what, 10) else null
                if (a?.status == 0) return a
                if (a != null && a.status in LOCKED && round == 0) { pair(s.dev); if (!s.up) s = session(); continue }
                if (round == 2) break
                Thread.sleep(300)                          // busy with something of its own, or it just went away
                if (!s.up) s = session()
            }
            throw BleTrouble("The bed didn't take that")
        }

        private fun pair(d: BluetoothDevice) {
            if (d.bondState == BluetoothDevice.BOND_BONDED || !d.createBond() && d.bondState == BluetoothDevice.BOND_NONE) return
            val until = SystemClock.elapsedRealtime() + 30_000
            while (d.bondState != BluetoothDevice.BOND_BONDED) {
                Thread.sleep(250)
                if (SystemClock.elapsedRealtime() > until || d.bondState == BluetoothDevice.BOND_NONE) throw BleTrouble("Pairing didn't work")
            }
        }

        fun read(id: UUID): ByteArray = ask("read") { it.gatt!!.readCharacteristic(char(it, id)) }.value

        fun write(id: UUID, data: ByteArray) {
            ask("write") { s ->
                val ch = char(s, id)
                val type = if (ch.properties and BluetoothGattCharacteristic.PROPERTY_WRITE != 0) BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT else BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                if (Build.VERSION.SDK_INT >= 33) s.gatt!!.writeCharacteristic(ch, data, type) == 0
                else @Suppress("DEPRECATION") { ch.writeType = type; ch.value = data; s.gatt!!.writeCharacteristic(ch) }
            }
        }

        fun heard(id: UUID): Pair<ByteArray, Long>? {
            turn.withLock {
                val s = session()
                if (id !in s.listening) {
                    ask("listen") { x ->
                        val ch = char(x, id)
                        val d = ch.getDescriptor(CCCD) ?: throw BleTrouble("That isn't the bed this app knows")
                        x.gatt!!.setCharacteristicNotification(ch, true)
                        if (Build.VERSION.SDK_INT >= 33) x.gatt!!.writeDescriptor(d, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) == 0
                        else @Suppress("DEPRECATION") { d.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE; x.gatt!!.writeDescriptor(d) }
                    }
                    now?.listening?.add(id)
                }
            }
            repeat(50) { now?.told?.get(id)?.let { return it }; Thread.sleep(100) }
            return null
        }

        private fun drop() { now?.let { it.close(); closed[address] = SystemClock.elapsedRealtime() }; now = null }
        fun close() = turn.withLock { drop() }
    }

    companion object {
        private const val TAG = CoreService.TAG
        private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private val LOCKED = setOf(BluetoothGatt.GATT_INSUFFICIENT_AUTHENTICATION, BluetoothGatt.GATT_INSUFFICIENT_ENCRYPTION, 8, 137)
        val NEEDS: Array<String> = if (Build.VERSION.SDK_INT >= 31) arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT) else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        fun allowed(c: Context) = NEEDS.all { c.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
        fun ready(c: Context) = allowed(c) && c.getSystemService(BluetoothManager::class.java)?.adapter?.isEnabled == true
    }
}
