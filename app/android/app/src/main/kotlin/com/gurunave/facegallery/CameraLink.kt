package com.gurunave.facegallery

import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Reads new photos from a camera on the phone's USB port (OTG cable) and saves them to the
 * phone's gallery, in "Pictures/Face Gallery". DSLR mode then uploads them like any other
 * new photo.
 *
 * Speaks PTP, the protocol every camera uses over USB. A Canon EOS is also put in its
 * "remote" mode, so it can keep shooting while plugged in and tells us about each new photo.
 * Other cameras are asked for their list of photos every few seconds.
 *
 * Photos already on the card the first time a camera is plugged in are left alone.
 */
class CameraLink(private val context: Context, private val report: (Map<String, Any?>) -> Unit) {
    private val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val prefs = context.getSharedPreferences("camera_link", Context.MODE_PRIVATE)

    @Volatile private var running = false
    private var thread: Thread? = null
    @Volatile private var connection: UsbDeviceConnection? = null

    private var bulkIn: UsbEndpoint? = null
    private var bulkOut: UsbEndpoint? = null
    private var transaction = 0
    private var saved = 0

    /** While paused, photos taken are not copied, now or later. */
    @Volatile private var paused = false
    /** Paused while the camera was unplugged: what it took meanwhile is not sent either. */
    @Volatile private var discardCatchUp = false
    /** "Send missed photos": how many of the newest photos to copy again (0 = all), or null. */
    @Volatile private var resend: Int? = null

    fun setPaused(value: Boolean) {
        paused = value
        if (value && connection == null) discardCatchUp = true
    }

    /** Copies the newest [count] JPEGs on the card again (all of them when 0). */
    fun sendAgain(count: Int): Boolean {
        if (connection == null) return false
        resend = count
        return true
    }

    /** Deletes a photo this app copied from the camera, by its gallery id. */
    fun deleteCopy(id: Long): Boolean {
        val key = id.toString()
        val copied = HashSet(prefs.getStringSet("copied", emptySet()) ?: emptySet())
        if (!copied.remove(key)) return false
        prefs.edit().putStringSet("copied", copied).apply()
        return try {
            val uri = android.content.ContentUris.withAppendedId(
                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), id)
            context.contentResolver.delete(uri, null, null) > 0
        } catch (_: Exception) {
            false
        }
    }

    fun start() {
        if (running) return
        running = true
        thread = Thread({ loop() }, "camera-link").also { it.start() }
    }

    fun stop() {
        running = false
        try { connection?.close() } catch (_: Exception) {}
        thread?.interrupt()
        thread = null
    }

    // ---- reporting -------------------------------------------------------
    private var lastState = ""

    private fun state(state: String, message: String) {
        val key = "$state|$message"
        if (key == lastState) return
        lastState = key
        report(mapOf("state" to state, "message" to message, "saved" to saved))
    }

    private fun log(line: String) = report(mapOf("log" to line, "saved" to saved))

    // ---- finding and opening the camera ----------------------------------
    private fun stillImage(device: UsbDevice): UsbInterface? {
        for (i in 0 until device.interfaceCount) {
            val intf = device.getInterface(i)
            if (intf.interfaceClass == UsbConstants.USB_CLASS_STILL_IMAGE) return intf
        }
        return null
    }

    private fun loop() {
        var asked: String? = null
        var askedAt = 0L
        while (running) {
            try {
                val device = usb.deviceList.values.firstOrNull { stillImage(it) != null }
                if (device == null) {
                    asked = null
                    if (paused) discardCatchUp = true
                    state("waiting", "No camera on the USB port. Plug it in with the OTG cable and switch it on.")
                    pause(1500)
                    continue
                }
                val name = device.productName ?: "camera"
                if (!usb.hasPermission(device)) {
                    val now = System.currentTimeMillis()
                    if (asked != device.deviceName || now - askedAt > 20000) {
                        asked = device.deviceName
                        askedAt = now
                        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                        val intent = Intent("com.gurunave.facegallery.USB_PERMISSION").setPackage(context.packageName)
                        usb.requestPermission(device, PendingIntent.getBroadcast(context, 0, intent, flags))
                    }
                    state("permission", "Allow Face Gallery to use the $name (tap OK on the question).")
                    pause(1000)
                    continue
                }
                session(device, name)
            } catch (e: InterruptedException) {
                break
            } catch (e: Exception) {
                if (!running) break
                log("Camera link lost: ${e.message ?: e.javaClass.simpleName}")
                state("waiting", "The camera went away. Checking again…")
                close()
                pause(1500)
            }
        }
        close()
    }

    private fun pause(ms: Long) {
        try { Thread.sleep(ms) } catch (e: InterruptedException) { if (!running) throw e }
    }

    private fun close() {
        try { connection?.close() } catch (_: Exception) {}
        connection = null
    }

    private fun session(device: UsbDevice, name: String) {
        val intf = stillImage(device) ?: throw IOException("no camera interface")
        val conn = usb.openDevice(device) ?: throw IOException("couldn't open the camera")
        connection = conn
        if (!conn.claimInterface(intf, true)) throw IOException("the camera is in use by another app")
        bulkIn = null
        bulkOut = null
        for (i in 0 until intf.endpointCount) {
            val ep = intf.getEndpoint(i)
            if (ep.type != UsbConstants.USB_ENDPOINT_XFER_BULK) continue
            if (ep.direction == UsbConstants.USB_DIR_IN) bulkIn = ep else bulkOut = ep
        }
        if (bulkIn == null || bulkOut == null) throw IOException("camera endpoints not found")
        transaction = 0

        val open = op(OPEN_SESSION, intArrayOf(1))
        if (open.code != OK && open.code != SESSION_ALREADY_OPEN) throw IOException("camera refused (0x%04x)".format(open.code))
        log("Connected to $name")

        val cameraId = "${device.vendorId}:${device.productId}:${device.serialNumberOrEmpty()}"
        val known = HashSet(prefs.getStringSet("seen:$cameraId", emptySet()) ?: emptySet())
        val firstTime = !prefs.getBoolean("met:$cameraId", false)

        // Photos taken while the camera was unplugged.
        var handles = listHandles()
        if (firstTime) {
            handles.forEach { known.add(it.toString()) }
            remember(cameraId, known)
            prefs.edit().putBoolean("met:$cameraId", true).apply()
            log("${handles.size} files already on the card are left alone")
        } else if (paused || discardCatchUp) {
            val n = skip(handles, known, cameraId)
            if (n > 0) log("$n photos taken while paused were not sent")
        } else {
            fetchNew(handles, known, cameraId)
        }
        discardCatchUp = false

        val canon = device.vendorId == CANON
        var live = false
        if (canon) {
            val remote = op(EOS_SET_REMOTE_MODE, intArrayOf(1)).code
            val events = op(EOS_SET_EVENT_MODE, intArrayOf(1)).code
            live = remote == OK && events == OK
            log("Canon remote mode: 0x%04x, events: 0x%04x".format(remote, events))
        }
        if (live) {
            state("live", "$name connected. Take photos: each one is copied and uploaded.")
        } else {
            state("batch", "$name connected. New photos are copied now; unplug to shoot, plug in again to send.")
        }

        var quiet = 0
        while (running) {
            resend?.let { count ->
                resend = null
                sendAgain(count, known, cameraId)
            }
            if (live) {
                val added = eosEvents()
                for (item in added) {
                    if (!known.add(item.handle.toString())) continue
                    if (paused) {
                        if (item.transfer) op(EOS_TRANSFER_COMPLETE, intArrayOf(item.handle))
                        log("${item.name.ifBlank { "A photo" }} not sent (paused)")
                    } else {
                        fetch(item.handle, item.name, item.transfer)
                    }
                    remember(cameraId, known)
                }
                // Now and then, look at the card as well, in case an event was missed.
                quiet = if (added.isEmpty()) quiet + 1 else 0
                if (quiet % 16 == 15) op(EOS_KEEP_DEVICE_ON, intArrayOf())  // or it switches itself off
                if (quiet >= 40) {
                    quiet = 0
                    if (paused) skip(listHandles(), known, cameraId) else fetchNew(listHandles(), known, cameraId)
                }
                pause(500)
            } else {
                pause(3000)
                handles = listHandles()
                if (paused) skip(handles, known, cameraId) else fetchNew(handles, known, cameraId)
            }
        }
    }

    private fun UsbDevice.serialNumberOrEmpty(): String = try { serialNumber ?: "" } catch (_: Exception) { "" }

    private fun remember(cameraId: String, known: Set<String>) {
        prefs.edit().putStringSet("seen:$cameraId", HashSet(known)).apply()
    }

    // ---- photos ----------------------------------------------------------
    private fun listHandles(): List<Int> {
        val r = op(GET_OBJECT_HANDLES, intArrayOf(-1, 0, 0), wantData = true)
        if (r.code != OK) {
            log("Couldn't list the card (0x%04x)".format(r.code))
            return emptyList()
        }
        val b = ByteBuffer.wrap(r.data).order(ByteOrder.LITTLE_ENDIAN)
        if (b.remaining() < 4) return emptyList()
        val n = b.int
        val out = ArrayList<Int>(n)
        for (i in 0 until n) {
            if (b.remaining() < 4) break
            out.add(b.int)
        }
        return out
    }

    /** Marks photos as dealt with, without copying them. Returns how many were new. */
    private fun skip(handles: List<Int>, known: MutableSet<String>, cameraId: String): Int {
        val n = handles.count { known.add(it.toString()) }
        if (n > 0) remember(cameraId, known)
        return n
    }

    private fun sendAgain(count: Int, known: MutableSet<String>, cameraId: String) {
        val handles = listHandles()
        val picked = ArrayList<Pair<Int, String>>()
        // Newest first, until there are enough JPEGs.
        for (handle in handles.asReversed()) {
            if (!running || (count > 0 && picked.size >= count)) break
            val info = op(GET_OBJECT_INFO, intArrayOf(handle), wantData = true)
            if (info.code != OK || info.data.size <= 53) continue
            val fileName = ptpString(info.data, 52)
            val lower = fileName.lowercase()
            if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) picked.add(handle to fileName)
        }
        log("Sending ${picked.size} photos from the card again")
        for ((handle, fileName) in picked.asReversed()) {
            if (!running) return
            known.add(handle.toString())
            fetch(handle, fileName, false)
        }
        remember(cameraId, known)
        log("Done: ${picked.size} photos sent again")
    }

    private fun fetchNew(handles: List<Int>, known: MutableSet<String>, cameraId: String) {
        for (handle in handles) {
            if (!running) return
            if (!known.add(handle.toString())) continue
            val info = op(GET_OBJECT_INFO, intArrayOf(handle), wantData = true)
            if (info.code == OK && info.data.size > 53) {
                val b = ByteBuffer.wrap(info.data).order(ByteOrder.LITTLE_ENDIAN)
                val format = b.getShort(4).toInt() and 0xffff
                val fileName = ptpString(info.data, 52)
                if (format != FORMAT_FOLDER) fetch(handle, fileName, false)
            }
            remember(cameraId, known)
        }
    }

    private fun ptpString(data: ByteArray, at: Int): String {
        if (at >= data.size) return ""
        val chars = data[at].toInt() and 0xff
        val sb = StringBuilder()
        var i = at + 1
        for (c in 0 until chars) {
            if (i + 1 >= data.size) break
            val ch = (data[i].toInt() and 0xff) or ((data[i + 1].toInt() and 0xff) shl 8)
            if (ch != 0) sb.append(ch.toChar())
            i += 2
        }
        return sb.toString()
    }

    /** Copies one photo from the camera into the phone's gallery (JPEG only). */
    private fun fetch(handle: Int, fileName: String, transfer: Boolean) {
        val name = if (fileName.isBlank()) "IMG_%08X.JPG".format(handle) else fileName
        val lower = name.lowercase()
        if (!(lower.endsWith(".jpg") || lower.endsWith(".jpeg"))) {
            if (transfer) op(EOS_TRANSFER_COMPLETE, intArrayOf(handle))
            log("$name skipped (not a JPEG)")
            return
        }
        val tmp = File(context.cacheDir, "camera-$handle.part")
        try {
            val started = System.currentTimeMillis()
            val r = tmp.outputStream().use { op(GET_OBJECT, intArrayOf(handle), wantData = true, sink = it) }
            if (transfer) op(EOS_TRANSFER_COMPLETE, intArrayOf(handle))
            if (r.code != OK) {
                log("$name couldn't be copied (0x%04x)".format(r.code))
                return
            }
            val head = ByteArray(2)
            tmp.inputStream().use { it.read(head) }
            if (head[0] != 0xFF.toByte() || head[1] != 0xD8.toByte()) {
                log("$name skipped (not a JPEG)")
                return
            }
            save(tmp, name)
            saved += 1
            val kb = tmp.length() / 1024
            log("$name copied ($kb KB in ${(System.currentTimeMillis() - started) / 100 / 10.0} s)")
        } finally {
            tmp.delete()
        }
    }

    private fun save(file: File, name: String) {
        val resolver = context.contentResolver
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Face Gallery")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                ?: throw IOException("couldn't save to the phone's gallery")
            resolver.openOutputStream(uri)?.use { out -> file.inputStream().use { it.copyTo(out) } }
                ?: throw IOException("couldn't save to the phone's gallery")
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            // Remembered, so the copy can be deleted once it is uploaded.
            val copied = HashSet(prefs.getStringSet("copied", emptySet()) ?: emptySet())
            copied.add(android.content.ContentUris.parseId(uri).toString())
            prefs.edit().putStringSet("copied", copied).apply()
        } else {
            throw IOException("this needs Android 10 or newer")
        }
    }

    // ---- Canon EOS events --------------------------------------------------
    private class Added(val handle: Int, val name: String, val transfer: Boolean)

    private fun eosEvents(): List<Added> {
        val r = op(EOS_GET_EVENT, intArrayOf(), wantData = true)
        if (r.code != OK) throw IOException("camera stopped answering (0x%04x)".format(r.code))
        val d = r.data
        val b = ByteBuffer.wrap(d).order(ByteOrder.LITTLE_ENDIAN)
        val out = ArrayList<Added>()
        var at = 0
        while (at + 8 <= d.size) {
            val size = b.getInt(at)
            val type = b.getInt(at + 4)
            if (size < 8 || at + size > d.size) break
            when (type) {
                // A photo was saved to the card.
                EOS_OBJECT_ADDED -> if (size >= 0x2c) out.add(Added(b.getInt(at + 8), ascii(d, at + 0x28, at + size), false))
                // The camera wants to hand a photo over (it isn't saving to the card).
                EOS_REQUEST_TRANSFER -> if (size >= 0x20) out.add(Added(b.getInt(at + 8), ascii(d, at + 0x1c, at + size), true))
            }
            at += size
        }
        return out
    }

    private fun ascii(d: ByteArray, from: Int, to: Int): String {
        val sb = StringBuilder()
        var i = from
        while (i < to && i < d.size && d[i].toInt() != 0) {
            val c = d[i].toInt() and 0xff
            if (c < 0x20 || c > 0x7e) return ""
            sb.append(c.toChar())
            i++
        }
        return sb.toString()
    }

    // ---- PTP over USB --------------------------------------------------------
    private class Reply(val code: Int, val data: ByteArray)

    /** One PTP operation: command, an optional data phase from the camera, then its reply. */
    private fun op(code: Int, params: IntArray, wantData: Boolean = false, sink: OutputStream? = null): Reply {
        val conn = connection ?: throw IOException("not connected")
        val out = bulkOut!!
        val inp = bulkIn!!
        val id = transaction++
        val cmd = ByteBuffer.allocate(12 + 4 * params.size).order(ByteOrder.LITTLE_ENDIAN)
        cmd.putInt(12 + 4 * params.size).putShort(1).putShort(code.toShort()).putInt(id)
        params.forEach { cmd.putInt(it) }
        if (conn.bulkTransfer(out, cmd.array(), cmd.capacity(), 5000) < 0) throw IOException("camera not answering")

        val buf = ByteArray(CHUNK)
        val data = if (sink == null) ByteArrayOutputStream() else null
        while (true) {
            var n = read(conn, inp, buf, CHUNK)
            if (n < 12) throw IOException("short answer from the camera")
            val head = ByteBuffer.wrap(buf, 0, 12).order(ByteOrder.LITTLE_ENDIAN)
            val length = head.int.toLong() and 0xffffffffL
            val type = head.short.toInt() and 0xffff
            val what = head.short.toInt() and 0xffff
            if (type == 3) return Reply(what, data?.toByteArray() ?: ByteArray(0))
            if (type != 2) throw IOException("unexpected answer from the camera")
            // The data phase: the first packet starts with the 12-byte header.
            var got = (n - 12).toLong()
            val total = length - 12
            (sink ?: data!!).write(buf, 12, n - 12)
            while (got < total) {
                val want = minOf(CHUNK.toLong(), total - got).toInt()
                n = read(conn, inp, buf, want)
                (sink ?: data!!).write(buf, 0, n)
                got += n
            }
        }
    }

    private fun read(conn: UsbDeviceConnection, ep: UsbEndpoint, buf: ByteArray, want: Int): Int {
        var empty = 0
        while (true) {
            val n = conn.bulkTransfer(ep, buf, want, 8000)
            if (n > 0) return n
            if (n < 0) throw IOException("camera not answering")
            if (++empty > 3) throw IOException("camera sent nothing")
        }
    }

    companion object {
        private const val CHUNK = 16384
        private const val CANON = 0x04A9
        private const val OK = 0x2001
        private const val SESSION_ALREADY_OPEN = 0x201E
        private const val OPEN_SESSION = 0x1002
        private const val GET_OBJECT_HANDLES = 0x1007
        private const val GET_OBJECT_INFO = 0x1008
        private const val GET_OBJECT = 0x1009
        private const val FORMAT_FOLDER = 0x3001
        private const val EOS_SET_REMOTE_MODE = 0x9114
        private const val EOS_SET_EVENT_MODE = 0x9115
        private const val EOS_GET_EVENT = 0x9116
        private const val EOS_TRANSFER_COMPLETE = 0x9117
        private const val EOS_KEEP_DEVICE_ON = 0x911D
        private const val EOS_OBJECT_ADDED = 0xC181
        private const val EOS_REQUEST_TRANSFER = 0xC186
    }
}
