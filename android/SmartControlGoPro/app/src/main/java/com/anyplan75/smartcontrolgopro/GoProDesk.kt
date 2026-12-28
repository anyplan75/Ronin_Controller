package com.anyplan75.smartcontrolgopro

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

/** 올리맥스 보드 한 대와 그 보드가 보는 카메라들입니다. 폰은 카메라에 직접 붙지 않습니다. */
class GoProDesk(
    private val store: Store,
    private val loop: Loop,
    /** 디버그 빌드에서 가짜 보드에 붙일 때만 줍니다. 이 값이 있으면 실제 보드에 붙지 않습니다. */
    private val fake: Pair<String, Int>? = null,
    private val clock: () -> Double = { System.currentTimeMillis() / 1000.0 },
) {
    val hub = HubState(loadCameras(store))
    val log = mutableListOf<String>()
    var onChange: () -> Unit = {}

    var lane = BoardLane.of(store.read(KEY_LANE))
        private set
    var lanHost = store.read(KEY_HOST) ?: ""
        private set
    var target = store.read(KEY_TARGET)?.takeIf { it in TARGETS } ?: "all"
        set(value) {
            field = value
            store.write(KEY_TARGET, value)
            onChange()
        }

    private val groups = loadGroups(store)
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
            "이더넷 MAC" to macs["ethMac"].orEmpty(),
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
            link.disconnect()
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

    private fun follow(state: HubState.Connection) {
        val before = hub.connection
        change { connect(state) }
        val online = HubState.Connection.ONLINE
        if (before == online && state != online) note("보드 연결이 끊겼습니다.")
        if (before != online && state == online) note("보드에 붙었습니다. $address")
    }

    private fun receive(message: JSONObject) {
        for (key in listOf("wifiMac", "ethMac", "apMac")) {
            message.optString(key).takeIf { it.isNotEmpty() }?.let { macs[key] = it }
        }
        change { receive(message, clock()) }
        val ok = message.opt("ack") as? Boolean ?: return
        note(message.optString("reason").ifEmpty { if (ok) "카메라가 받았습니다." else "카메라가 받지 않았습니다." })
    }

    private fun tick() {
        change { tick(clock()) }
        lampNext()
        cancelTick = loop.post(1_000) { tick() }
    }

    private fun change(edit: HubState.() -> Unit) {
        val before = hub.snapshot()
        val names = identity()
        hub.edit()
        if (identity() != names) store.write(KEY_CAMERAS, identity())
        if (hub.snapshot() != before) onChange()
    }

    private fun identity() = JSONArray(hub.cameras.map { JSONArray(listOf(it.id, it.name, it.kind, it.ble)) }).toString()

    private fun note(text: String) {
        log.add(0, "${SimpleDateFormat("HH:mm:ss", Locale.KOREA).format(Date())}  $text")
        while (log.size > 40) log.removeAt(log.size - 1)
        onChange()
    }

    // 묶음

    fun inGroup(id: String, name: String) = groups[name]?.contains(id) == true

    fun members(name: String) = hub.cameras.filter { it.controllable && inGroup(it.id, name) }.map { it.id }

    fun toggle(id: String, name: String) {
        val ids = groups.getOrPut(name) { mutableListOf() }
        if (!ids.remove(id)) ids += id
        saveGroups()
        onChange()
    }

    fun forget(id: String) {
        change { forget(id) }
        if (hub.camera(id) != null) return
        groups.values.forEach { it.remove(id) }
        saveGroups()
    }

    private fun saveGroups() = store.write(KEY_GROUPS, JSONObject(groups.mapValues { JSONArray(it.value) }).toString())

    // 명령

    fun targetIds(start: Boolean) = if (target == "all") hub.everyone(start, clock()) else members(target)

    fun record(id: String, start: Boolean) {
        val camera = hub.camera(id) ?: return
        if (!hub.canSend(id, HubState.JobKind.RECORD, start)) return
        send(listOf(id), HubState.Job(HubState.JobKind.RECORD, start), HubState.recordMessage(camera, start))
    }

    /** 고른 대상 전부에 보냅니다. 보드 목록에 있는 카메라는 한 번에, 목록에서 빠진 카메라는 이름까지 넣어 따로 보냅니다. */
    fun recordTarget(start: Boolean) {
        val ids = targetIds(start).filter { hub.canSend(it, HubState.JobKind.RECORD, start) }
        val (listed, away) = ids.partition { hub.camera(it)?.listed == true }
        if (listed.isNotEmpty()) {
            send(listed, HubState.Job(HubState.JobKind.RECORD, start), HubState.recordMessage(target, listed, start))
        }
        val near = hub.everyone(start, clock())
        for (id in away) {
            if (id in near) record(id, start) else change { reject(id, "보드가 찾지 못해 보내지 않았습니다.") }
        }
    }

    fun setSetting(id: String, setting: Int, value: Int) {
        val camera = hub.camera(id) ?: return
        if (!hub.canSend(id, HubState.JobKind.SETTING)) return
        send(
            listOf(id), HubState.Job(HubState.JobKind.SETTING, setting = setting, value = value),
            HubState.settingMessage(camera, setting, value),
        )
    }

    fun setTally(id: String, on: Boolean) {
        val camera = hub.camera(id) ?: return
        if (camera.isAction || !hub.canSend(id, HubState.JobKind.TALLY)) return
        send(listOf(id), HubState.Job(HubState.JobKind.TALLY, on), HubState.tallyMessage(camera, on))
    }

    /** 녹화·정지를 마친 고프로의 LED를 한 대씩 켜거나 끕니다. 따로 보내, LED가 실패해도 녹화·정지에는 영향이 없습니다. */
    private fun lampNext() {
        val camera = hub.nextLamp(clock()) ?: return
        val on = camera.lamp ?: return
        send(listOf(camera.id), HubState.Job(HubState.JobKind.TALLY, on, quiet = true), HubState.tallyMessage(camera, on))
    }

    private fun send(ids: List<String>, job: HubState.Job, message: JSONObject) {
        val now = clock()
        change { ids.forEach { begin(it, job, now) } }
        if (!link.send(message)) change { ids.forEach { cancel(it, job.kind) } }
    }

    companion object {
        const val KEY_LANE = "[스마트고프로]_연결방식"
        const val KEY_HOST = "[스마트고프로]_보드주소"
        const val KEY_CAMERAS = "[스마트고프로]_카메라목록"
        const val KEY_GROUPS = "[스마트고프로]_묶음"
        const val KEY_TARGET = "[스마트고프로]_대상"
        val TARGETS = listOf("all", "A", "B", "C")
        val GROUPS = listOf("A", "B", "C")

        /** 보드 펌웨어는 192.168.10.1 부터 254 사이의 고정 주소만 받습니다. */
        fun usableHost(text: String): Boolean {
            if (text.isEmpty()) return true
            val last = text.removePrefix("192.168.10.").toIntOrNull() ?: return false
            return last in 1..254 && text == "192.168.10.$last"
        }

        private fun loadCameras(store: Store): List<HubState.Camera> {
            val rows = JSONArray(store.read(KEY_CAMERAS) ?: "[]")
            return (0 until rows.length()).map { rows.getJSONArray(it) }.filter { it.length() == 4 }
                .map { HubState.Camera(it.getString(0), it.getString(1), it.getString(2), it.getString(3)) }
        }

        private fun loadGroups(store: Store): MutableMap<String, MutableList<String>> {
            val saved = JSONObject(store.read(KEY_GROUPS) ?: "{}")
            return GROUPS.associateWith { name ->
                val ids = saved.optJSONArray(name) ?: JSONArray()
                (0 until ids.length()).map { ids.getString(it) }.toMutableList()
            }.toMutableMap()
        }
    }
}
