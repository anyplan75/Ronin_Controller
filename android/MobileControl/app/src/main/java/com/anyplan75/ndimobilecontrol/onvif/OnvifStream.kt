package com.anyplan75.ndimobilecontrol.onvif

import android.content.Context
import android.util.Base64
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.URL
import java.nio.charset.Charset
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.Executors
/** PTZ ONVIF 미디어: RTSP·스냅샷 URI. 비밀번호는 앱 로컬 prefs에만. */
object OnvifStream {
    data class Found(val host: String, val endpoint: String)
    data class MediaURLs(
        val rtsp: String?,
        val snapshot: String?,
        val profileToken: String,
        val deviceEndpoint: String,
    )

    fun saveCredentials(context: Context, host: String, user: String, password: String) {
        val h = host.trim()
        if (h.isEmpty()) return
        context.getSharedPreferences("ptz_onvif_cred", Context.MODE_PRIVATE)
            .edit()
            .putString("$h.user", user)
            .putString("$h.pass", password)
            .apply()
    }

    fun loadCredentials(context: Context, host: String): Pair<String, String> {
        val h = host.trim()
        if (h.isEmpty()) return "" to ""
        val p = context.getSharedPreferences("ptz_onvif_cred", Context.MODE_PRIVATE)
        return (p.getString("$h.user", "") ?: "") to (p.getString("$h.pass", "") ?: "")
    }

    fun discover(includeDefault: String = "192.168.10.203"): List<Found> {
        val hosts = linkedSetOf<String>()
        hosts.addAll(multicast())
        hosts.addAll(sweep())
        if (includeDefault.isNotBlank()) hosts.add(includeDefault)
        return hosts.sorted().map { h ->
            val door = open(h, "", "", "")
            Found(h, door?.device ?: "")
        }
    }

    fun resolveMedia(
        context: Context,
        host: String,
        endpoint: String = "",
        user: String = "",
        password: String = "",
    ): MediaURLs? {
        val clean = host.trim()
        if (clean.isEmpty()) return null
        var u = user
        var pw = password
        if (u.isEmpty() && pw.isEmpty()) {
            val saved = loadCredentials(context, clean)
            u = saved.first
            pw = saved.second
        }
        val door = open(clean, endpoint, u, pw)
        if (door == null) {
            return MediaURLs("rtsp://$clean:554/stream1", null, "", endpoint)
        }
        val profiles = post(door.media, u, pw, """<trt:GetProfiles xmlns:trt="http://www.onvif.org/ver10/media/wsdl"/>""")
        val token = firstToken(profiles) ?: "Profile_1"
        var rtsp: String? = null
        var snap: String? = null
        if (u.isNotEmpty() || profiles.contains("token=", ignoreCase = true)) {
            val stream = post(
                door.media, u, pw,
                """<trt:GetStreamUri xmlns:trt="http://www.onvif.org/ver10/media/wsdl"><trt:StreamSetup><tt:Stream xmlns:tt="http://www.onvif.org/ver10/schema">RTP-Unicast</tt:Stream><tt:Transport xmlns:tt="http://www.onvif.org/ver10/schema"><tt:Protocol>RTSP</tt:Protocol></tt:Transport></trt:StreamSetup><trt:ProfileToken>${xml(token)}</trt:ProfileToken></trt:GetStreamUri>""",
            )
            rtsp = firstUrl(stream, "rtsp")
            val snapBody = post(
                door.media, u, pw,
                """<trt:GetSnapshotUri xmlns:trt="http://www.onvif.org/ver10/media/wsdl"><trt:ProfileToken>${xml(token)}</trt:ProfileToken></trt:GetSnapshotUri>""",
            )
            snap = firstUrl(snapBody, "http") ?: firstUrl(snapBody, "https")
        }
        if (rtsp == null) rtsp = "rtsp://$clean:554/stream1"
        if (u.isNotEmpty() && rtsp != null && !rtsp.contains("@")) {
            rtsp = injectCred(rtsp, u, pw)
        }
        return MediaURLs(rtsp, snap, token, door.device)
    }

    fun fetchSnapshot(url: String, user: String, password: String): ByteArray? {
        return getAuthed(url, user, password)
    }

    private data class Door(val device: String, val media: String)

    private fun open(host: String, endpoint: String, user: String, password: String): Door? {
        val candidates = mutableListOf<String>()
        if (endpoint.isNotBlank()) candidates += endpoint
        candidates += listOf(
            "http://$host:2000/onvif/device_service",
            "http://$host/onvif/device_service",
            "http://$host:8080/onvif/device_service",
        )
        val body =
            """<tds:GetCapabilities xmlns:tds="http://www.onvif.org/ver10/device/wsdl"><tds:Category>All</tds:Category></tds:GetCapabilities>"""
        val seen = HashSet<String>()
        for (url in candidates) {
            if (!seen.add(url)) continue
            var text = post(url, "", "", body)
            if (!okSoap(text) && user.isNotEmpty()) {
                text = post(url, user, password, body)
            }
            if (!okSoap(text)) continue
            val media = firstKeyedUrl(text, "Media") ?: "http://$host:2000/onvif/Media"
            return Door(url, media)
        }
        return null
    }

    private fun okSoap(text: String): Boolean {
        if (text.isBlank()) return false
        if (text.contains("NotAuthorized", ignoreCase = true)) return false
        return text.contains("Capabilities", ignoreCase = true) || text.contains("XAddr", ignoreCase = true)
    }

    private fun post(url: String, user: String, password: String, body: String): String {
        return try {
            postOnce(url, user, password, body, null, 0)
        } catch (_: Exception) {
            ""
        }
    }

    private fun postOnce(
        url: String,
        user: String,
        password: String,
        body: String,
        authorization: String?,
        attempt: Int,
    ): String {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 4000
            readTimeout = 4000
            requestMethod = "POST"
            doOutput = true
            setRequestProperty("Content-Type", "application/soap+xml; charset=utf-8")
            if (authorization != null) setRequestProperty("Authorization", authorization)
        }
        val soapUser = if (attempt >= 3) user else ""
        val soapPass = if (attempt >= 3) password else ""
        val envelope = envelope(soapUser, soapPass, body)
        conn.outputStream.use { it.write(envelope.toByteArray(Charsets.UTF_8)) }
        val code = conn.responseCode
        val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
            ?.bufferedReader()?.readText().orEmpty()
        val challenge = conn.getHeaderField("WWW-Authenticate").orEmpty()
        conn.disconnect()
        if (code == 401 && attempt < 3 && user.isNotEmpty()) {
            if (attempt == 0) {
                digestHeader(url, user, password, challenge, "POST")?.let {
                    return postOnce(url, user, password, body, it, 1)
                }
            }
            if (attempt < 2) {
                val basic = "Basic " + Base64.encodeToString(
                    "$user:$password".toByteArray(Charsets.UTF_8),
                    Base64.NO_WRAP,
                )
                return postOnce(url, user, password, body, basic, 2)
            }
            return postOnce(url, user, password, body, null, 3)
        }
        return text
    }

    private fun getAuthed(url: String, user: String, password: String, authorization: String? = null, attempt: Int = 0): ByteArray? {
        return try {
            val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 4000
                readTimeout = 4000
                requestMethod = "GET"
                if (authorization != null) setRequestProperty("Authorization", authorization)
            }
            val code = conn.responseCode
            if (code == 401 && attempt < 2 && user.isNotEmpty()) {
                val challenge = conn.getHeaderField("WWW-Authenticate").orEmpty()
                conn.disconnect()
                if (attempt == 0) {
                    digestHeader(url, user, password, challenge, "GET")?.let {
                        return getAuthed(url, user, password, it, 1)
                    }
                }
                val basic = "Basic " + Base64.encodeToString(
                    "$user:$password".toByteArray(Charsets.UTF_8),
                    Base64.NO_WRAP,
                )
                return getAuthed(url, user, password, basic, 2)
            }
            if (code !in 200..299) {
                conn.disconnect()
                return null
            }
            val bytes = conn.inputStream.use { readAll(it) }
            conn.disconnect()
            bytes
        } catch (_: Exception) {
            null
        }
    }

    private fun readAll(input: java.io.InputStream): ByteArray {
        val buf = ByteArrayOutputStream()
        BufferedInputStream(input).use { src ->
            val tmp = ByteArray(8192)
            while (true) {
                val n = src.read(tmp)
                if (n <= 0) break
                buf.write(tmp, 0, n)
            }
        }
        return buf.toByteArray()
    }

    private fun digestHeader(url: String, user: String, password: String, challenge: String, method: String): String? {
        if (!challenge.lowercase(Locale.US).contains("digest")) return null
        fun field(name: String): String {
            val re = Regex("$name=\"?([^\",]+)\"?", RegexOption.IGNORE_CASE)
            return re.find(challenge)?.groupValues?.getOrNull(1).orEmpty()
        }
        val realm = field("realm")
        val nonce = field("nonce")
        if (realm.isEmpty() || nonce.isEmpty()) return null
        val qop = field("qop")
        val opaque = field("opaque")
        val path = try {
            URL(url).path.ifEmpty { "/" }
        } catch (_: Exception) {
            "/"
        }
        val ha1 = md5("$user:$realm:$password")
        val ha2 = md5("$method:$path")
        val cnonce = UUID.randomUUID().toString().replace("-", "").take(16)
        val nc = "00000001"
        val response = if (qop.isEmpty()) {
            md5("$ha1:$nonce:$ha2")
        } else {
            md5("$ha1:$nonce:$nc:$cnonce:auth:$ha2")
        }
        var header =
            """Digest username="$user", realm="$realm", nonce="$nonce", uri="$path", algorithm=MD5, response="$response""""
        if (qop.isNotEmpty()) header += """, qop=auth, nc=$nc, cnonce="$cnonce""""
        if (opaque.isNotEmpty()) header += """, opaque="$opaque""""
        return header
    }

    private fun md5(text: String): String {
        val dig = MessageDigest.getInstance("MD5").digest(text.toByteArray(Charsets.UTF_8))
        return dig.joinToString("") { "%02x".format(it) }
    }

    private fun envelope(user: String, password: String, body: String): String {
        val header = security(user, password)
        return """<?xml version="1.0" encoding="UTF-8"?><s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope">$header<s:Body>$body</s:Body></s:Envelope>"""
    }

    private fun security(user: String, password: String): String {
        if (user.isEmpty()) return ""
        val nonce = ByteArray(16).also { java.security.SecureRandom().nextBytes(it) }
        val created = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }.format(Date())
        val material = nonce + created.toByteArray(Charsets.UTF_8) + password.toByteArray(Charsets.UTF_8)
        val digest = Base64.encodeToString(MessageDigest.getInstance("SHA-1").digest(material), Base64.NO_WRAP)
        val nonceText = Base64.encodeToString(nonce, Base64.NO_WRAP)
        val digestType =
            "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordDigest"
        val nonceType =
            "http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-soap-message-security-1.0#Base64Binary"
        return """<s:Header><wsse:Security s:mustUnderstand="1" xmlns:wsse="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd" xmlns:wsu="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd"><wsse:UsernameToken><wsse:Username>${xml(user)}</wsse:Username><wsse:Password Type="$digestType">$digest</wsse:Password><wsse:Nonce EncodingType="$nonceType">$nonceText</wsse:Nonce><wsu:Created>$created</wsu:Created></wsse:UsernameToken></wsse:Security></s:Header>"""
    }

    private fun xml(text: String): String =
        text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

    private fun firstToken(text: String): String? {
        Regex("""token="([^"]+)"""").find(text)?.groupValues?.getOrNull(1)?.let { return it }
        Regex("""<tt:ProfileToken>([^<]+)</tt:ProfileToken>""").find(text)?.groupValues?.getOrNull(1)?.let { return it }
        return null
    }

    private fun firstUrl(text: String, scheme: String): String? {
        val re = Regex("""$scheme://[^<\s"']+""", RegexOption.IGNORE_CASE)
        return re.find(text)?.value
    }

    private fun firstKeyedUrl(text: String, key: String): String? {
        val re = Regex("""$key[\s\S]{0,180}?(http://[^\s<]+)""")
        return re.find(text)?.groupValues?.getOrNull(1)
    }

    private fun injectCred(rtsp: String, user: String, password: String): String {
        return try {
            val u = URL(rtsp.replace("rtsp://", "http://"))
            "rtsp://${user}:${password}@${u.host}:${if (u.port > 0) u.port else 554}${u.path}${if (u.query != null) "?" + u.query else ""}"
        } catch (_: Exception) {
            rtsp
        }
    }

    private fun multicast(): Set<String> {
        val hosts = linkedSetOf<String>()
        try {
            DatagramSocket().use { sock ->
                sock.soTimeout = 1200
                val probe = """
                    <e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:dn="http://www.onvif.org/ver10/network/wsdl"><e:Header><w:MessageID>uuid:${UUID.randomUUID()}</w:MessageID><w:To>urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To><w:Action>http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header><e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body></e:Envelope>
                """.trimIndent().toByteArray(Charsets.UTF_8)
                val dest = InetSocketAddress(InetAddress.getByName("239.255.255.250"), 3702)
                sock.send(DatagramPacket(probe, probe.size, dest))
                val buf = ByteArray(4096)
                repeat(6) {
                    try {
                        val packet = DatagramPacket(buf, buf.size)
                        sock.receive(packet)
                        val text = String(packet.data, 0, packet.length, Charset.forName("UTF-8"))
                        Regex("""http://(\d{1,3}(?:\.\d{1,3}){3})""").findAll(text).forEach {
                            hosts.add(it.groupValues[1])
                        }
                    } catch (_: Exception) {
                        return@repeat
                    }
                }
            }
        } catch (_: Exception) {
        }
        return hosts
    }

    private fun sweep(): Set<String> {
        val hosts = linkedSetOf<String>()
        for (last in 200..230) {
            val host = "192.168.10.$last"
            if (probeDevice(host)) hosts.add(host)
        }
        return hosts
    }

    private fun probeDevice(host: String): Boolean {
        return try {
            val conn = (URL("http://$host:2000/onvif/device_service").openConnection() as HttpURLConnection).apply {
                connectTimeout = 350
                readTimeout = 350
                requestMethod = "POST"
                doOutput = true
                setRequestProperty("Content-Type", "application/soap+xml; charset=utf-8")
            }
            val body =
                """<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope"><s:Body><tds:GetSystemDateAndTime xmlns:tds="http://www.onvif.org/ver10/device/wsdl"/></s:Body></s:Envelope>"""
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            conn.disconnect()
            code in 200..499
        } catch (_: Exception) {
            false
        }
    }

    fun discoverAsync(includeDefault: String = "192.168.10.203", done: (List<Found>) -> Unit) {
        Executors.newSingleThreadExecutor().execute {
            val list = try {
                discover(includeDefault)
            } catch (_: Exception) {
                emptyList()
            }
            done(list)
        }
    }
}
