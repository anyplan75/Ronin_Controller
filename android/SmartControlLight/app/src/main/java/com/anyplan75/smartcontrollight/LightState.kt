package com.anyplan75.smartcontrollight

import org.json.JSONArray
import org.json.JSONObject

/**
 * 보드가 보낸 글과 사용자가 고른 값으로 조명 상태를 판단합니다. 아이폰의 `LightState.swift` 와 같은 규칙입니다.
 *
 * 조명은 받은 값을 답해 주지 않습니다. 보드도 그 답을 앱에 넘기지 않습니다. 그래서 「고른 값」과
 * 「보드가 받았거나 조명에 보냈다고 답한 값」을 따로 두고, 조명이 실제로 그 밝기라고는 말하지 않습니다.
 */
class LightState(remembered: List<Light> = emptyList()) {
    enum class Connection { OFFLINE, CONNECTING, ONLINE }
    enum class Board { OFFLINE, CONNECTING, CHECKING, ONLINE, BUSY, SILENT, WRONG }
    enum class Link { UNKNOWN, LINKED, LOST }
    enum class Phase { NONE, SENDING, HELD, FAILED, TAKEN, PASSED, STALE }
    enum class Kind {
        STATE, SET, SCAN, PAIR, AUTO;

        /** 보드가 몇 초씩 다른 일을 못 하는 명령입니다. 혼자 보냅니다. */
        val alone get() = this == SCAN || this == PAIR || this == AUTO
    }

    data class Value(val brightness: Int, val kelvin: Int, val on: Boolean) {
        val text get() = if (on) "밝기 ${brightness}% · ${kelvin}K" else "끄기"
    }

    data class Light(
        val index: Int,
        val id: String,
        /** 보드가 아는 블루투스 이름입니다. 사용자가 붙인 이름은 `LightDesk` 에 있습니다. */
        val name: String,
        /** 고른 값입니다. 앱을 막 켰을 때는 켜졌는지 모르므로 `on` 이 비어 있습니다. */
        val brightness: Int = 40,
        val kelvin: Int = 4500,
        val on: Boolean? = null,
        val linked: Boolean? = null,
        val rssi: Int? = null,
        /** 아직 보내지 못한 값이 있으면 마지막으로 만진 때입니다. */
        val owedAt: Double? = null,
        /** 보드가 받았다고 답한 마지막 값입니다. */
        val told: Value? = null,
        val toldAt: Double = 0.0,
        /** 보드가 조명에 보내기까지 마쳤는지입니다. 예약만 했으면 다음 상태 답에서 정해집니다. */
        val settled: Boolean = false,
        /** 값을 보낸 뒤 조명이 끊긴 적이 있습니다. */
        val stale: Boolean = false,
        val error: String = "",
    ) {
        val shownOn get() = if (stale) null else told?.on
        val link get() = when (linked) {
            null -> Link.UNKNOWN
            true -> Link.LINKED
            false -> Link.LOST
        }
    }

    data class Found(val id: String, val name: String)

    data class Request(
        val kind: Kind,
        val id: String = "",
        val name: String = "",
        val value: Value? = null,
        val at: Double = 0.0,
        /** 사용자가 이 값을 만진 때입니다. */
        val since: Double = 0.0,
    )

    data class Note(val id: String, val text: String)

    var connection = Connection.OFFLINE
        private set
    var lights = remembered
        private set
    var found = emptyList<Found>()
        private set
    var choreNote = ""
        private set
    var firmware = ""
        private set

    /** 보드는 받은 순서대로 답하고 답에 번호가 없습니다. 맨 앞이 다음 답의 주인입니다. */
    private var flights = emptyList<Request>()
    private var chore: Request? = null
    private var job = ""
    private var greeted = false
    private var hasList = false
    private var silent = false
    private var onlineAt = 0.0
    private var listAt = 0.0

    /** 화면을 다시 그릴 만큼 바뀌었는지 견줄 때 씁니다. */
    fun snapshot() = listOf(connection, lights, found, choreNote, firmware, flights, chore, job, hasList, silent)

    // 보기

    val board get() = when {
        connection == Connection.OFFLINE -> Board.OFFLINE
        connection == Connection.CONNECTING -> Board.CONNECTING
        job.isNotEmpty() && job != "light" -> Board.WRONG
        searching -> Board.BUSY
        silent -> Board.SILENT
        hasList -> Board.ONLINE
        else -> Board.CHECKING
    }

    /** 찾기나 붙이기가 끝나지 않았습니다. */
    val searching get() = chore != null || flights.any { it.kind.alone }

    /** 잠깐 끊긴 동안에도 손을 따라가게 하고, 마지막 값은 다시 붙은 뒤 보냅니다. */
    val canChoose get() = board != Board.OFFLINE && board != Board.WRONG

    fun light(id: String) = lights.firstOrNull { it.id == id }
    fun count(link: Link) = lights.count { it.link == link }

    fun phase(light: Light) = when {
        flying(light.id) -> Phase.SENDING
        light.owedAt != null ->
            if (connection == Connection.ONLINE && light.linked == true) Phase.SENDING else Phase.HELD
        light.error.isNotEmpty() -> Phase.FAILED
        light.told == null -> Phase.NONE
        light.stale -> Phase.STALE
        light.settled -> Phase.PASSED
        else -> Phase.TAKEN
    }

    private fun flying(id: String) = flights.any { it.kind == Kind.SET && it.id == id }

    private fun edit(id: String, work: Light.() -> Light) {
        lights = lights.map { if (it.id == id) it.work() else it }
    }

    // 사용자가 고름

    /**
     * 막대를 움직이면 값이 달라졌을 때만, 켜기·끄기를 누르면 언제나 보냅니다.
     * 꺼 둔 조명의 막대는 값만 기억했다가 켤 때 함께 보냅니다.
     */
    fun choose(id: String, brightness: Int? = null, kelvin: Int? = null, on: Boolean? = null, now: Double) {
        val before = light(id)
        if (!canChoose || before == null) return
        val next = before.copy(
            brightness = (brightness ?: before.brightness).coerceIn(BRIGHTNESS),
            kelvin = (kelvin ?: before.kelvin).coerceIn(KELVIN),
        )
        edit(id) { next }
        if (on == null && (next == before || before.on == false)) return
        edit(id) { copy(on = on ?: true, owedAt = now, error = "") }
    }

    fun search(kind: Kind, id: String = "", name: String = "", now: Double) {
        if (!kind.alone || board != Board.ONLINE) return
        chore = Request(kind, id, name, since = now)
        choreNote = ""
    }

    // 보내기

    /** 지금 보낼 글 하나를 꺼냅니다. 조명마다 답을 기다리는 명령은 하나뿐이고, 그동안 고른 값은 마지막 것만 남습니다. */
    fun next(now: Double): JSONObject? {
        if (connection != Connection.ONLINE || !greeted || board == Board.WRONG || flights.any { it.kind.alone }) return null
        chore?.let {
            if (flights.isNotEmpty()) return null
            chore = null
            return launch(it, now)
        }
        if (hasList) ready().firstOrNull { !flying(it.id) }?.let { return launch(take(it), now) }
        if (flights.isNotEmpty() || now < pollAt()) return null
        return launch(Request(Kind.STATE, since = now), now)
    }

    /** 앱이 뒤로 갈 때 답을 기다리지 않고 내보낼 마지막 값들입니다. 끊긴 조명의 값은 버립니다. */
    fun leave(): List<JSONObject> {
        val last = ready().map { message(take(it)) }
        lights = lights.map { it.copy(owedAt = null) }
        chore = null
        return last
    }

    /** 오래 기다린 조명부터 보냅니다. 끊긴 조명에 보내면 보드가 붙느라 다른 조명까지 몇 초씩 멈추므로 기다립니다. */
    private fun ready() = lights.filter { it.owedAt != null && it.linked == true }.sortedBy { it.owedAt }

    private fun pollAt(): Double {
        if (!hasList) return onlineAt
        val unsettled = lights.filter { it.told != null && !it.settled && !it.stale }.maxOfOrNull { it.toldAt }
        val gap = if (lights.any { it.owedAt != null }) 1.0 else 3.0
        return minOf(listAt + gap, unsettled?.let { maxOf(it, listAt) + 0.5 } ?: Double.MAX_VALUE)
    }

    private fun take(light: Light): Request {
        edit(light.id) { copy(owedAt = null) }
        return Request(
            Kind.SET, light.id, light.name, Value(light.brightness, light.kelvin, light.on ?: true),
            since = light.owedAt ?: 0.0,
        )
    }

    private fun launch(request: Request, now: Double): JSONObject {
        flights = flights + request.copy(at = now)
        return message(request)
    }

    private fun message(request: Request): JSONObject {
        // 보드가 모르는 op 입니다. 조명은 건드리지 않고 「받지 않는 명령」이라는 답에 저장된 조명 목록을 붙여 줍니다.
        if (request.kind == Kind.STATE) return JSONObject().put("op", "state")
        val message = JSONObject().put("op", "light").put("action", request.kind.name.lowercase())
        if (":" in request.id) message.put("id", request.id)
        if (request.name.isNotEmpty()) message.put("name", request.name)
        request.value?.let {
            message.put("index", light(request.id)?.index ?: 0)
            message.put("brightness", it.brightness).put("kelvin", it.kelvin).put("on", it.on)
        }
        return message
    }

    // 소식

    fun connect(next: Connection, now: Double) {
        connection = next
        if (next == Connection.ONLINE) {
            onlineAt = now
            return
        }
        // 답을 못 받은 값은 닿았는지 모르므로 다시 보낼 것으로 돌려놓습니다.
        flights.filter { it.kind == Kind.SET }.forEach { owe(it.id, it.since) }
        if (searching) choreNote = "보드 연결이 끊겨 끝내지 못했습니다."
        flights = emptyList()
        chore = null
        job = ""
        greeted = false
        hasList = false
        silent = false
        lights = lights.map { it.copy(linked = null, rssi = null) }
    }

    /** 돌려주는 글은 기록에 남길 만한 것뿐입니다. 막대를 움직이는 동안의 답은 남기지 않습니다. */
    fun receive(message: JSONObject, now: Double): Note? {
        if (connection != Connection.ONLINE) return null
        (message.opt("job") as? String)?.let { job = it }
        (message.opt("fw") as? String)?.let { firmware = it }
        if (message.opt("hello") == true) greeted = true
        val list = message.optJSONArray("savedLightsList")
        val ack = message.opt("ack") as? Boolean
        if (message.has("hello") || ack == null || flights.isEmpty()) {
            if (list != null) merge(list, now, now)
            return null
        }
        silent = false
        val request = flights.first()
        flights = flights.drop(1)
        if (list != null) merge(list, request.at, now)
        val reason = message.optString("reason").ifEmpty { if (ack) "보드가 받았습니다." else "보드가 받지 않았습니다." }
        when (request.kind) {
            Kind.STATE -> return null
            Kind.SET -> return finish(request, ack, reason, now)
            Kind.SCAN -> found = rows(message.optJSONArray("lights"))
                .map { Found(it.optString("id"), it.optString("name")) }
                .filter { it.id.isNotEmpty() && it.name.isNotEmpty() }
            Kind.PAIR, Kind.AUTO -> Unit
        }
        choreNote = reason
        return Note("", reason)
    }

    private fun finish(request: Request, ack: Boolean, reason: String, now: Double): Note? {
        val light = light(request.id) ?: return null
        val value = request.value ?: return null
        if (ack) {
            edit(light.id) { copy(told = value, toldAt = now, settled = "예약" !in reason, stale = false, error = "") }
            return if (light.owedAt == null) Note(light.id, "${value.text} 보드가 받음") else null
        }
        if (light.owedAt == null) edit(light.id) { copy(error = reason) }
        if (light.linked != true) owe(light.id, request.since)
        return Note(light.id, reason)
    }

    private fun owe(id: String, since: Double) = edit(id) { copy(owedAt = owedAt ?: since) }

    private fun rows(list: JSONArray?) = (0 until (list?.length() ?: 0)).mapNotNull { list?.optJSONObject(it) }

    private fun merge(list: JSONArray, asked: Double, now: Double) {
        lights = rows(list).filter { it.optString("name").isNotEmpty() }.map { row ->
            val index = row.optInt("index")
            val id = row.optString("id").ifEmpty { "칸 $index" }
            val name = row.optString("name")
            val linked = row.opt("linked") as? Boolean
            var light = (light(id) ?: Light(index, id, name))
                .copy(index = index, name = name, rssi = (row.opt("rssi") as? Number)?.toInt())
            if (linked == true && light.told != null && asked >= light.toldAt) light = light.copy(settled = true)
            if (linked == false && light.linked != false) {
                // 예약만 하고 끊겼으면 조명에 닿지 않았을 수 있습니다.
                if (light.told != null && !light.settled && light.owedAt == null) light = light.copy(owedAt = light.toldAt)
                light = light.copy(stale = light.told != null, on = if (light.owedAt == null) null else light.on)
            }
            light.copy(linked = linked)
        }
        hasList = true
        listAt = now
    }

    fun tick(now: Double) {
        silent = flights.firstOrNull()?.let { !it.kind.alone && now - it.at > QUIET } ?: false
        lights = lights.map {
            if (it.owedAt == null || now - it.owedAt <= KEEP) it
            else it.copy(owedAt = null, on = null, error = "1분 안에 다시 붙지 않아 보내지 않았습니다.")
        }
    }

    /**
     * 보드가 너무 오래 답하지 않습니다. 끊고 다시 붙어야 합니다.
     * 끊긴 조명에 붙는 동안 보드는 몇 초씩 답하지 못하므로 넉넉히 기다립니다.
     */
    fun stuck(now: Double): Boolean {
        if (connection != Connection.ONLINE || board == Board.WRONG) return false
        if (!greeted) return now - onlineAt > 8
        val first = flights.firstOrNull() ?: return false
        return now - first.at > if (first.kind == Kind.AUTO) 45 else if (first.kind.alone) 30 else 25
    }

    companion object {
        val BRIGHTNESS = 0..100
        val KELVIN = 2700..6500

        /** 이만큼 답이 없으면 연결됨으로 보이지 않습니다. */
        const val QUIET = 5.0

        /** 이보다 오래된 값은 조명이 다시 붙어도 보내지 않습니다. 잊을 때쯤 갑자기 켜지면 안 됩니다. */
        const val KEEP = 60.0
    }
}
