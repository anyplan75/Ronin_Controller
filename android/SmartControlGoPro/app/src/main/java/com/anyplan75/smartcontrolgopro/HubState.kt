package com.anyplan75.smartcontrolgopro

import org.json.JSONArray
import org.json.JSONObject

/**
 * 올리맥스 보드가 알려 준 것만으로 만든 화면 상태입니다. 통신도 화면도 모르는 순수한 계산입니다.
 * 아이폰의 `HubState.swift` 와 같은 규칙이고, 두 쪽 모두 `test/smart_gopro_cases.json` 으로 시험합니다.
 *
 * 보드가 주는 녹화 값에는 빈틈이 있습니다.
 * - 보드는 카메라에 녹화 여부를 묻지 않습니다. 보드를 거친 녹화 명령만 기억합니다.
 * - 카메라가 스캔에서 한 번 빠지면 그 기억도 지워져, 녹화 중이어도 `false` 로 돌아옵니다.
 * 그래서 `false` 를 곧바로 「정지」로 읽지 않고, 확인한 적이 없으면 「모름」으로 둡니다.
 */
class HubState(remembered: List<Camera> = emptyList()) {
    enum class Connection { OFFLINE, CONNECTING, ONLINE }

    enum class Board { OFFLINE, CONNECTING, CHECKING, ONLINE }

    enum class Link {
        /** 보드에 붙지 않아 알 수 없음. */
        UNKNOWN,

        /** 보드의 최신 목록에 있음. 카메라가 명령에 답했다는 뜻은 아닙니다. */
        FOUND,

        /** 최근 명령에 카메라가 상태 0으로 답함. */
        ANSWERED,

        /** 보드의 최신 목록에 없음. */
        MISSING,
    }

    enum class Record { RECORDING, STOPPED, UNKNOWN }

    enum class JobKind { RECORD, SETTING, TALLY }

    data class Job(
        val kind: JobKind,
        val start: Boolean = false,
        val setting: Int = 0,
        val value: Int = 0,
        val deadline: Double = 0.0,
        /** 답이 오기 전에 반대 명령을 또 보냈는지. 그러면 먼저 온 답 하나는 앞 명령의 것일 수 있습니다. */
        var overlapped: Boolean = false,
        /** 녹화·정지에 딸려 앱이 스스로 보낸 LED 명령. 실패해도 카메라 오류로 보이지 않고 기록에만 남습니다. */
        val quiet: Boolean = false,
    )

    data class Camera(
        val id: String,
        var name: String,
        var kind: String,
        var ble: String,
        var listed: Boolean = false,
        var seenAt: Double? = null,
        var record: Record = Record.UNKNOWN,
        /** 마지막으로 확인한 녹화 명령과 시각. 「모름」일 때 참고로만 보여 줍니다. */
        var lastStart: Boolean? = null,
        var lastAt: Double? = null,
        var answeredAt: Double? = null,
        var error: String = "",
        val jobs: MutableList<Job> = mutableListOf(),
        /** 이 앱이 보내고 카메라가 받은 설정 값. 카메라에서 읽어 온 값이 아닙니다. */
        val settings: MutableMap<Int, Int> = mutableMapOf(),
        var tally: Boolean? = null,
        /** 이 앱이 보낸 녹화·정지를 카메라가 받아, 차례를 기다리는 LED 켜기(true)·끄기(false). */
        var lamp: Boolean? = null,
    ) {
        val isAction get() = ble == "FFF0"

        /** 인스타360은 보드가 이름만 알려 주고 명령은 거절합니다. */
        val controllable get() = ble != "CE80"
        val busy get() = jobs.isNotEmpty()
        fun pending(kind: JobKind) = jobs.firstOrNull { it.kind == kind }
    }

    var connection = Connection.OFFLINE
        private set
    private var hasList = false
    val cameras: MutableList<Camera> = remembered.toMutableList()
    var firmware = ""
        private set
    private var recordAt = 0.0

    val board
        get() = when (connection) {
            Connection.OFFLINE -> Board.OFFLINE
            Connection.CONNECTING -> Board.CONNECTING
            Connection.ONLINE -> if (hasList) Board.ONLINE else Board.CHECKING
        }

    fun camera(id: String) = cameras.firstOrNull { it.id == id }

    fun link(camera: Camera) = when {
        board != Board.ONLINE -> Link.UNKNOWN
        camera.answeredAt != null -> Link.ANSWERED
        camera.listed -> Link.FOUND
        else -> Link.MISSING
    }

    fun count(record: Record) = cameras.count { it.controllable && it.record == record }

    // 보드 소식

    fun connect(next: Connection) {
        if (next == connection) return
        if (connection == Connection.ONLINE || next == Connection.ONLINE) forgetLive()
        connection = next
    }

    private fun forgetLive() {
        hasList = false
        for (camera in cameras) {
            if (camera.jobs.any { !it.quiet }) camera.error = "보드 연결이 끊겨 결과를 확인하지 못했습니다."
            camera.jobs.clear()
            camera.lamp = null
            camera.listed = false
            camera.seenAt = null
            camera.answeredAt = null
            camera.record = Record.UNKNOWN
        }
    }

    fun receive(message: JSONObject, now: Double) {
        if (connection != Connection.ONLINE) return
        (message.opt("fw") as? String)?.let { firmware = it }
        val rows = message.optJSONArray("cameras")
        val ok = message.opt("ack") as? Boolean
        val id = message.opt("id") as? String
        if (rows != null) {
            readList(rows, now)
        } else if (ok != null && id != null) {
            val reason = message.opt("reason") as? String
                ?: message.optJSONObject("tally")?.opt("note") as? String ?: ""
            readAnswer(id, ok, reason, message.optBoolean("recording", false), now)
        }
    }

    private fun readList(rows: JSONArray, now: Double) {
        hasList = true
        val seen = mutableSetOf<String>()
        for (at in 0 until rows.length()) {
            val row = rows.optJSONObject(at) ?: continue
            val id = row.optString("id")
            val name = row.optString("name").trim()
            if (id.isEmpty() || name.isEmpty() || looksLikeRoninGimbal(name)) continue
            val kind = row.optString("kind")
            val ble = row.opt("ble") as? String ?: bleFor(kind)
            seen += id
            val camera = camera(id) ?: Camera(id, name, kind, ble).also { cameras += it }
            camera.name = name
            camera.kind = kind
            camera.ble = ble
            val wasListed = camera.listed
            camera.listed = true
            camera.seenAt = now
            if (row.optBoolean("recording", false)) {
                if (camera.record != Record.RECORDING) confirm(camera, true, now)
            } else if (camera.record == Record.RECORDING) {
                // 목록에 계속 있던 카메라가 꺼졌으면 누군가 보드로 정지한 것입니다.
                // 빠졌다 돌아온 것이면 보드가 잊은 것일 수 있어 「모름」입니다.
                if (wasListed) confirm(camera, false, now) else camera.record = Record.UNKNOWN
            }
        }
        for (camera in cameras) {
            if (camera.id in seen) continue
            // 보이던 카메라가 빠지면 앞서 받은 응답도 지금 상태로 보지 않습니다.
            if (camera.listed) camera.answeredAt = null
            if (camera.answeredAt == null) camera.record = Record.UNKNOWN
            camera.listed = false
        }
    }

    private fun confirm(camera: Camera, start: Boolean, now: Double) {
        camera.record = if (start) Record.RECORDING else Record.STOPPED
        camera.lastStart = start
        camera.lastAt = now
        if (camera.lamp != start) camera.lamp = null
    }

    /** 보드의 답에는 어떤 명령의 답인지가 없어, 글과 보낸 순서로 가립니다. */
    private fun answerKind(reason: String) = when {
        "고프로 설정 $LED_SETTING " in reason -> JobKind.TALLY
        "고프로 설정" in reason -> JobKind.SETTING
        "셔터" in reason || "고프로가 상태 0으로" in reason -> JobKind.RECORD
        else -> null
    }

    private fun readAnswer(id: String, ok: Boolean, reason: String, recording: Boolean, now: Double) {
        val camera = camera(id) ?: return
        val kind = answerKind(reason)
        // 이 앱은 보드의 `tally` 명령을 쓰지 않으니, 그 답은 다른 기기의 것입니다.
        val others = "LED를" in reason || "LED 91이" in reason
        val job = if (others) null else camera.jobs.firstOrNull { kind == null || it.kind == kind }
        if (ok) {
            camera.answeredAt = now
            if (job?.quiet != true) camera.error = ""
        }
        if (job == null) {
            // 다른 기기가 보낸 명령이거나 늦게 온 답입니다.
            if (ok && recording) confirm(camera, true, now)
            return
        }
        if (job.kind == JobKind.RECORD) recordAt = now
        if (job.kind == JobKind.RECORD && job.overlapped) {
            if (ok && !camera.listed) {
                // 목록에 없는 카메라는 보드의 녹화 값도 늘 false 라, 겹친 두 명령 중 무엇의 답인지 알 수 없습니다.
                camera.record = Record.UNKNOWN
                camera.error = "명령이 겹쳐 결과를 확인하지 못했습니다."
                camera.jobs.remove(job)
                return
            }
            if (ok) accept(camera, recording, now)
            if (!ok || recording != job.start) {
                job.overlapped = false
                return
            }
        }
        if (ok) {
            when (job.kind) {
                JobKind.SETTING -> camera.settings[job.setting] = job.value
                JobKind.TALLY -> camera.tally = job.start
                JobKind.RECORD -> accept(camera, job.start, now)
            }
        } else {
            fail(camera, job, reason.ifEmpty { "카메라가 명령을 받지 않았습니다." })
        }
        camera.jobs.remove(job)
    }

    private fun accept(camera: Camera, start: Boolean, now: Double) {
        confirm(camera, start, now)
        if (!camera.isAction) camera.lamp = start
    }

    /** 실패한 녹화 명령은 카메라가 실제로 어떤지 알 수 없습니다. 보드가 녹화로 알고 있을 때만 그대로 둡니다. */
    private fun fail(camera: Camera, job: Job, reason: String) {
        if (job.quiet) return
        camera.error = reason
        if (job.kind == JobKind.RECORD && camera.record != Record.RECORDING) camera.record = Record.UNKNOWN
    }

    fun tick(now: Double) {
        for (camera in cameras) {
            camera.answeredAt?.let { if (now - it >= ANSWERED_FOR) camera.answeredAt = null }
            val late = camera.jobs.filter { now >= it.deadline }
            late.forEach { fail(camera, it, "보드 답이 오지 않았습니다. 카메라를 확인하세요.") }
            camera.jobs.removeAll(late)
        }
    }

    // 명령

    /**
     * 지금 이 명령을 보내도 되는지. 보드는 같은 카메라의 설정을 하나만 기억해, 겹치면 앞의 것이 사라집니다.
     * LED 도 설정으로 보내므로 촬영 설정과 함께 보내지 않습니다.
     */
    fun canSend(id: String, kind: JobKind, start: Boolean = false): Boolean {
        val camera = camera(id) ?: return false
        if (board != Board.ONLINE || !camera.controllable) return false
        if (kind != JobKind.RECORD) return camera.pending(JobKind.SETTING) == null && camera.pending(JobKind.TALLY) == null
        val job = camera.pending(JobKind.RECORD) ?: return true
        return job.start != start
    }

    /** 보내기 직전에 부릅니다. 답이 먼저 와도 놓치지 않습니다. */
    fun begin(id: String, job: Job, now: Double) {
        val camera = camera(id) ?: return
        val ahead = cameras.sumOf { it.jobs.size }
        val next = job.copy(deadline = now + JOB_WAIT * (ahead + 1))
        if (!job.quiet) camera.error = ""
        if (job.kind == JobKind.RECORD) recordAt = now
        // 반대로 녹화·정지하거나 LED를 손으로 고르면, 남아 있던 LED 명령은 보내지 않습니다.
        if (job.kind == JobKind.TALLY || (job.kind == JobKind.RECORD && camera.lamp != job.start)) camera.lamp = null
        val at = camera.jobs.indexOfFirst { it.kind == job.kind }
        if (at >= 0) camera.jobs[at] = next.copy(overlapped = true) else camera.jobs += next
    }

    /** 웹소켓에 쓰지 못했을 때. 카메라에는 아무것도 가지 않았습니다. */
    fun cancel(id: String, kind: JobKind) {
        val camera = camera(id) ?: return
        val quiet = camera.pending(kind)?.quiet == true
        camera.jobs.removeAll { it.kind == kind }
        if (!quiet) camera.error = "보드에 보내지 못했습니다."
    }

    /**
     * 지금 LED 명령(`lamp`)을 보낼 카메라 한 대. 보드는 명령을 한 번에 하나만 하므로, 기다리는 녹화·정지가
     * 하나라도 있으면 보내지 않고 한 대씩만 보냅니다. 보드가 아직 붙어 있을 마지막 카메라부터 보냅니다.
     */
    fun nextLamp(now: Double): Camera? {
        if (now - recordAt < LAMP_AFTER) return null
        if (cameras.any { it.pending(JobKind.RECORD) != null || it.pending(JobKind.TALLY)?.quiet == true }) return null
        return cameras.filter { it.lamp != null && canSend(it.id, JobKind.TALLY) }.maxByOrNull { it.lastAt ?: 0.0 }
    }

    fun reject(id: String, reason: String) {
        camera(id)?.error = reason
    }

    /** 「모두」가 가리키는 카메라. 정지는 녹화 중이었던 카메라를 안 보여도 넣습니다. */
    fun everyone(start: Boolean, now: Double): List<String> {
        val (listed, rest) = cameras.filter { it.controllable }.partition { it.listed }
        val away = rest.filter { camera ->
            camera.seenAt?.let { now - it <= RECENT_FOR } == true || (!start && camera.lastStart == true)
        }
        return (listed + away).map { it.id }
    }

    /** 목록에 없는 카메라만 지웁니다. 보드가 보고 있는 카메라는 지워도 곧 돌아옵니다. */
    fun forget(id: String) {
        cameras.removeAll { it.id == id && !it.listed && !it.busy }
    }

    /** 화면을 다시 그려야 하는지 견줄 때 씁니다. */
    fun snapshot() = "$connection|$hasList|$firmware|$cameras"

    companion object {
        /** 보드는 마지막 명령 뒤 60초가 지나면 카메라와의 블루투스를 끊습니다. */
        const val ANSWERED_FOR = 60.0

        /** 보드의 1초 스캔은 켜져 있는 카메라도 가끔 놓칩니다. 이 시간까지는 「모두」에 넣습니다. */
        const val RECENT_FOR = 30.0

        /** 보드가 한 대에 붙어 보려고 쓰는 가장 긴 시간에 여유를 더한 값입니다. */
        const val JOB_WAIT = 40.0

        /** 녹화·정지가 오간 뒤 이만큼 조용해야 LED 명령을 보냅니다. 카메라를 잇달아 누를 때 끼어들지 않으려는 틈입니다. */
        const val LAMP_AFTER = 1.0

        /**
         * 고프로 LED 설정 번호와 값(공식 SDK 의 모두 켬 3 · 모두 끔 4). 보드의 `tally` 명령은 켜기에 4, 끄기에 0 을 보내
         * 실기에서 켜지지 않았습니다. 그래서 `tally` 를 쓰지 않고 값을 그대로 넘기는 `camera` 명령으로 보냅니다.
         */
        const val LED_SETTING = 91
        const val LED_ON = 3
        const val LED_OFF = 4

        fun bleFor(kind: String): String {
            val text = kind.lowercase()
            return when {
                "osmo" in text || "dji" in text -> "FFF0"
                "insta" in text -> "CE80"
                else -> "FEA6"
            }
        }

        private val gimbals = listOf(
            "ronin", "dji rs", "rs 2", "rs2", "rsc", "rs 3", "rs3", "rs 4", "rs4",
        )

        fun looksLikeRoninGimbal(name: String): Boolean {
            val text = name.lowercase()
            return gimbals.any { it in text }
        }

        // 보드로 보내는 글

        private fun base(op: String, camera: Camera) = JSONObject()
            .put("op", op).put("id", camera.id).put("name", camera.name).put("kind", camera.kind).put("ble", camera.ble)

        /** `tally` 를 켜면 보드가 셔터 뒤에 LED 값 4 를 스스로 보냅니다. 늘 꺼서 셔터만 보내고, LED 는 확인된 뒤 따로 보냅니다. */
        fun recordMessage(camera: Camera, start: Boolean): JSONObject =
            base("record-one", camera).put("start", start).put("tally", false)

        fun recordMessage(group: String, ids: List<String>, start: Boolean): JSONObject = JSONObject()
            .put("op", "record").put("group", group).put("start", start).put("ids", JSONArray(ids)).put("tally", false)

        fun tallyMessage(camera: Camera, on: Boolean): JSONObject =
            settingMessage(camera, LED_SETTING, if (on) LED_ON else LED_OFF)

        /** 액션 5 프로는 `mode` 하나만 받습니다. 고프로는 Open GoPro 설정 번호입니다. */
        fun settingMessage(camera: Camera, setting: Int, value: Int): JSONObject = base("camera", camera)
            .put("setting", if (camera.isAction) "mode" else setting.toString()).put("value", value.toString())
    }
}
