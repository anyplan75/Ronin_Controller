package com.anyplan75.smartcontrollight

import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import org.json.JSONArray
import org.json.JSONObject

/** 폰에 남기는 글. 앱에서는 SharedPreferences, 시험에서는 표 하나입니다. */
interface Store {
    fun read(key: String): String?
    fun write(key: String, value: String)
}

/** S3 보드 한 대와 그 보드에 붙은 울란지 조명들입니다. 폰은 조명에 직접 붙지 않습니다. */
class LightDesk(
    private val store: Store,
    private val loop: Loop,
    /** 디버그 빌드에서 가짜 보드에 붙일 때만 줍니다. 이 값이 있으면 실제 보드에 붙지 않습니다. */
    private val fake: Pair<String, Int>? = null,
    private val clock: () -> Double = { System.currentTimeMillis() / 1000.0 },
) {
    val hub = LightState(loadLights(store))
    val names = loadNames(store)
    val log = mutableListOf<String>()
    var onChange: () -> Unit = {}

    var lane = BoardLane.of(store.read(KEY_LANE))
        private set
    var lanHost = store.read(KEY_HOST) ?: ""
        private set

    private val link = BoardLink(loop, ::follow, ::receive)
    private var active = false
    private var cancelTick: () -> Unit = {}
    private val macs = mutableMapOf<String, String>()

    // 연결

    val address get() = fake?.first ?: if (lane == BoardLane.LAN && lanHost.isNotEmpty()) lanHost else lane.host
    private val port get() = fake?.second ?: BoardLane.PORT

    /** 설정 화면의 「보드 정보」 줄. 보드가 알려 준 것만 넣습니다. */
    val boardInfo
        get() = listOf(
            "주소" to "$address:$port",
            "펌웨어" to hub.firmware,
            "와이파이 MAC" to macs["wifiMac"].orEmpty(),
            "핫스팟 MAC" to macs["apMac"].orEmpty(),
        ).filter { it.second.isNotEmpty() }

    fun setActive(on: Boolean) {
        if (on == active) return
        active = on
        if (on) {
            link.connect(address, port)
            tick()
        } else {
            cancelTick()
            var last = emptyList<JSONObject>()
            change { last = leave() }
            link.finish(last)
            saveLights()
        }
    }

    /** 와이파이가 바뀌면 새 와이파이로 다시 붙습니다. */
    fun setNetwork(network: android.net.Network?) {
        if (fake != null || network == link.network) return
        link.network = network
        if (active) reopen()
    }

    fun setLink(next: BoardLane, host: String) {
        if (!usableHost(host)) return
        lane = next
        lanHost = host
        store.write(KEY_LANE, next.key)
        store.write(KEY_HOST, host)
        note("연결 방식: ${next.title} · $address")
        if (active) reopen()
    }

    fun reopen() {
        link.disconnect()
        link.connect(address, port)
    }

    private fun follow(state: LightState.Connection) {
        val before = hub.connection
        change { connect(state, clock()) }
        val online = LightState.Connection.ONLINE
        if (before == online && state != online) note("보드 연결이 끊겼습니다.")
        if (before != online && state == online) note("보드에 붙었습니다. $address")
    }

    private fun receive(message: JSONObject) {
        for (key in listOf("wifiMac", "apMac")) {
            message.optString(key).takeIf { it.isNotEmpty() }?.let { macs[key] = it }
        }
        var said: LightState.Note? = null
        change { said = receive(message, clock()) }
        said?.let {
            note(if (it.id.isEmpty()) it.text else "${name(it.id)}: ${it.text}")
            saveLights()
        }
        pump()
    }

    private fun tick() {
        change { tick(clock()) }
        if (hub.stuck(clock())) {
            note("보드가 답하지 않아 다시 붙습니다.")
            reopen()
        }
        pump()
        cancelTick = loop.post(500) { tick() }
    }

    /** 보낼 수 있는 글을 모두 내보냅니다. */
    private fun pump() {
        while (true) {
            var message: JSONObject? = null
            change { message = next(clock()) }
            link.send(message ?: return)
        }
    }

    private fun change(edit: LightState.() -> Unit) {
        val before = hub.snapshot()
        val ids = hub.lights.map { it.id }
        hub.edit()
        if (hub.lights.map { it.id } != ids) saveLights()
        if (hub.snapshot() != before) onChange()
    }

    private fun note(text: String) {
        log.add(0, "${SimpleDateFormat("HH:mm:ss", Locale.KOREA).format(Date())}  $text")
        while (log.size > 40) log.removeAt(log.size - 1)
        onChange()
    }

    // 폰에 남기는 것

    /** 막대가 지난번 자리에서 시작하도록 값도 남깁니다. 켜졌는지는 알 수 없으므로 남기지 않습니다. */
    private fun saveLights() {
        val rows = hub.lights.map { JSONArray(listOf(it.index, it.id, it.name, it.brightness, it.kelvin)) }
        store.write(KEY_LIGHTS, JSONArray(rows).toString())
    }

    /** 사용자가 붙인 이름입니다. 없으면 보드가 아는 블루투스 이름을 씁니다. */
    fun name(id: String) = names[id] ?: hub.light(id)?.name ?: id

    /** 폰에만 저장합니다. 보드는 블루투스 이름으로 조명을 찾으므로 보드의 이름은 바꾸지 않습니다. */
    fun rename(id: String, text: String) {
        val clean = text.trim().take(NAME_LIMIT)
        if (clean.isEmpty()) names.remove(id) else names[id] = clean
        store.write(KEY_NAMES, JSONObject(names.toMap()).toString())
        onChange()
    }

    // 명령

    fun choose(ids: List<String>, brightness: Int? = null, kelvin: Int? = null, on: Boolean? = null) {
        change { ids.forEach { choose(it, brightness, kelvin, on, clock()) } }
        pump()
    }

    fun search(kind: LightState.Kind, id: String = "", name: String = "") {
        change { search(kind, id, name, clock()) }
        pump()
    }

    companion object {
        const val KEY_LANE = "[스마트조명]_연결방식"
        const val KEY_HOST = "[스마트조명]_보드주소"
        const val KEY_LIGHTS = "[스마트조명]_조명목록"
        const val KEY_NAMES = "[스마트조명]_이름"
        const val NAME_LIMIT = 20

        /** 보드 펌웨어는 192.168.10.1 부터 254 사이의 고정 주소만 받습니다. */
        fun usableHost(text: String): Boolean {
            if (text.isEmpty()) return true
            val last = text.removePrefix("192.168.10.").toIntOrNull() ?: return false
            return last in 1..254 && text == "192.168.10.$last"
        }

        private fun loadLights(store: Store): List<LightState.Light> {
            val rows = JSONArray(store.read(KEY_LIGHTS) ?: "[]")
            return (0 until rows.length()).map { rows.getJSONArray(it) }.filter { it.length() == 5 }
                .map { LightState.Light(it.getInt(0), it.getString(1), it.getString(2), it.getInt(3), it.getInt(4)) }
        }

        private fun loadNames(store: Store): MutableMap<String, String> {
            val saved = JSONObject(store.read(KEY_NAMES) ?: "{}")
            return saved.keys().asSequence().associateWith { saved.getString(it) }.toMutableMap()
        }
    }
}
