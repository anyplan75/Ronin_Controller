package com.anyplan75.smartcontrolgopro

import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 진짜 웹소켓으로 이 컴퓨터 안의 가짜 보드(`test/fake_olimex_hub.py`)에 붙어 봅니다. 실제 보드에는 닿지 않습니다. */
class GoProDeskTest {
    private val g1 = "d4:32:60:aa:00:01"
    private val g2 = "d4:32:60:aa:00:02"
    private val a5 = "e0:7a:34:bb:00:03"

    private val thread = Executors.newSingleThreadScheduledExecutor()
    private val loop = object : Loop {
        override fun post(delayMs: Long, work: () -> Unit): () -> Unit {
            val job = thread.schedule(work, delayMs, TimeUnit.MILLISECONDS)
            return { job.cancel(false) }
        }
    }
    private val saved = mutableMapOf<String, String>()
    private val store = object : Store {
        override fun read(key: String) = saved[key]
        override fun write(key: String, value: String) { saved[key] = value }
    }
    private var board: FakeBoard? = null

    @After
    fun stop() {
        thread.shutdownNow()
        board?.stop()
    }

    private fun <T> on(work: () -> T): T = thread.submit(Callable { work() }).get()

    private fun start(vararg options: String): Pair<GoProDesk, FakeBoard> {
        val fake = FakeBoard(options.toList()).also { board = it }
        val desk = on { GoProDesk(store, loop, "127.0.0.1" to fake.port).also { it.setActive(true) } }
        return desk to fake
    }

    private fun wait(what: String, seconds: Int = 5, done: () -> Boolean) {
        val end = System.nanoTime() + seconds * 1_000_000_000L
        while (!on(done)) {
            check(System.nanoTime() < end) { "기다려도 오지 않음: $what" }
            Thread.sleep(20)
        }
    }

    private fun GoProDesk.quiet() = hub.cameras.none { it.busy }

    @Test
    fun recordStopSettingAndGroups() {
        val (desk, fake) = start("--cameras", "3")
        wait("목록") { desk.hub.board == HubState.Board.ONLINE && desk.hub.cameras.size == 3 }
        assertEquals(3, on { desk.hub.count(HubState.Record.UNKNOWN) })
        assertEquals("보내기만 해서는 녹화 중이 아닙니다", 0, on {
            desk.recordTarget(true)
            desk.hub.count(HubState.Record.RECORDING)
        })
        wait("모두 녹화") { desk.hub.count(HubState.Record.RECORDING) == 3 && desk.quiet() }
        wait("녹화 뒤 LED 켜기", 8) { desk.hub.camera(g1)?.tally == true && desk.hub.camera(g2)?.tally == true }
        on {
            desk.toggle(g1, "A")
            desk.toggle(a5, "A")
            desk.target = "A"
            desk.recordTarget(false)
        }
        wait("묶음 A 정지") { desk.hub.count(HubState.Record.STOPPED) == 2 && desk.hub.count(HubState.Record.RECORDING) == 1 }
        wait("정지 뒤 LED 끄기") { desk.hub.camera(g1)?.tally == false && desk.quiet() }
        assertEquals("정지하지 않은 카메라의 LED는 그대로입니다", true, on { desk.hub.camera(g2)?.tally })
        on {
            desk.setSetting(g1, 2, 9)
            desk.setSetting(g1, 3, 8)
            desk.setTally(g1, true)
            desk.setSetting(a5, 0, 1)
        }
        wait("설정") { desk.hub.camera(g1)?.settings == mapOf(2 to 9) && desk.hub.camera(a5)?.settings == mapOf(0 to 1) }
        on {
            desk.setTally(g1, true)
            desk.setTally(a5, true)
        }
        wait("LED") { desk.hub.camera(g1)?.tally == true && desk.quiet() }

        val sent = fake.commands()
        assertEquals(listOf("record", "camera", "camera", "record", "camera", "camera", "camera", "camera"), sent.map { it.getString("op") })
        assertTrue(sent[0].similar(JSONObject("""{"op":"record","group":"all","start":true,"tally":false,"ids":["$g1","$g2","$a5"]}""")))
        assertTrue(sent[3].similar(JSONObject("""{"op":"record","group":"A","start":false,"tally":false,"ids":["$g1","$a5"]}""")))
        assertEquals("mode" to "1", sent[6].get("setting") to sent[6].get("value"))
        assertEquals(listOf("셔터 1", "91=3", "셔터 0", "91=4", "2=9", "91=3"), fake.writes(g1))
        assertEquals(listOf("셔터 1", "91=3"), fake.writes(g2))
        assertEquals("액션 5에는 LED를 보내지 않습니다", listOf("셔터 1", "셔터 0", "0=1"), fake.writes(a5))
    }

    @Test
    fun ledFailureNeitherDelaysNorSpoilsRecordOrStop() {
        val (desk, fake) = start("--cameras", "3", "--fail-time", "1.5", "--led-fail", g1)
        wait("목록") { desk.hub.board == HubState.Board.ONLINE && desk.hub.cameras.size == 3 }

        for (start in listOf(true, false)) {
            val want = if (start) HubState.Record.RECORDING else HubState.Record.STOPPED
            val pressed = System.nanoTime()
            on { desk.recordTarget(start) }
            wait("모두 $want") { desk.hub.count(want) == 3 }
            assertTrue("LED가 녹화·정지를 늦추지 않습니다", System.nanoTime() - pressed < 1_200_000_000L)
            wait("LED 두 번", 10) {
                desk.hub.camera(g2)?.tally == start && desk.hub.nextLamp(Double.MAX_VALUE) == null && desk.quiet()
            }
            assertEquals(3, on { desk.hub.count(want) })
            assertEquals(listOf("", "", ""), on { desk.hub.cameras.map { it.error } })
            assertEquals(null, on { desk.hub.camera(g1)?.tally })
        }

        on { desk.record(g2, false) }
        wait("한 대 정지 뒤 LED") { desk.hub.camera(g2)?.lamp == null && desk.quiet() }
        val sent = fake.commands()
        assertEquals(listOf("record", "camera", "camera", "record", "camera", "camera", "record-one", "camera"), sent.map { it.getString("op") })
        assertEquals(listOf("", g2, g1, "", g2, g1, g2, g2), sent.map { it.optString("id") })
        assertEquals(listOf("셔터 1", "91=3", "셔터 0", "91=4", "셔터 0", "91=4"), fake.writes(g2))
    }

    @Test
    fun failureMissingAndDroppedBoardNeverLookRecording() {
        val (desk, fake) = start("--cameras", "2", "--scan", "0.3", "--fail-time", "0.3", "--fail", g2)
        wait("목록") { desk.hub.board == HubState.Board.ONLINE && desk.hub.cameras.size == 2 }
        on { desk.recordTarget(true) }
        wait("한 대만 녹화") { desk.quiet() }
        assertEquals(HubState.Record.RECORDING, on { desk.hub.camera(g1)?.record })
        assertEquals(HubState.Record.UNKNOWN, on { desk.hub.camera(g2)?.record })
        assertTrue("붙지 못했습니다" in on { desk.hub.camera(g2)!!.error })

        fake.order(JSONObject().put("hide", JSONArray(listOf(g1))))
        wait("안 보임") { desk.hub.camera(g1)?.listed == false }
        fake.order(JSONObject().put("show", JSONArray(listOf(g1))))
        wait("다시 보임") { desk.hub.camera(g1)?.listed == true }
        assertEquals("보드가 녹화 기억을 잃었으므로 정지로 단정하지 않습니다", HubState.Record.UNKNOWN, on { desk.hub.camera(g1)?.record })
        assertEquals(true, on { desk.hub.camera(g1)?.lastStart })

        on { desk.record(g1, true) }
        wait("다시 녹화") { desk.hub.count(HubState.Record.RECORDING) == 1 }
        fake.order(JSONObject().put("drop", true))
        wait("끊김") { desk.hub.board != HubState.Board.ONLINE }
        assertEquals(0, on { desk.hub.count(HubState.Record.RECORDING) })
        wait("저절로 다시 붙음", 8) { desk.hub.board == HubState.Board.ONLINE }
    }

    @Test
    fun missingCameraIsSentOneByOneAndRememberedNextLaunch() {
        val (desk, fake) = start("--cameras", "2", "--scan", "0.3", "--fail-time", "0.2")
        wait("목록") { desk.hub.board == HubState.Board.ONLINE && desk.hub.cameras.size == 2 }
        fake.order(JSONObject().put("hide", JSONArray(listOf(g2))))
        wait("안 보임") { desk.hub.camera(g2)?.listed == false }
        on { desk.recordTarget(true) }
        wait("끝") { desk.quiet() }
        val sent = fake.commands()
        assertEquals(listOf("record", "record-one"), sent.map { it.getString("op") })
        assertEquals("GoPro 7730", sent[1].getString("name"))
        on { desk.setActive(false) }
        assertEquals(HubState.Board.OFFLINE, on { desk.hub.board })

        val next = on { GoProDesk(store, loop, "127.0.0.1" to 9) }
        assertEquals(listOf("GoPro 4821", "GoPro 7730"), next.hub.cameras.map { it.name })
        assertEquals(2, next.hub.count(HubState.Record.UNKNOWN))
        on { next.forget(g2) }
        assertEquals(1, next.hub.cameras.size)
    }

    @Test
    fun stopPressedRightAfterRecordArrivesLast() {
        val (desk, fake) = start("--cameras", "2")
        wait("목록") { desk.hub.board == HubState.Board.ONLINE && desk.hub.cameras.size == 2 }
        on {
            desk.recordTarget(true)
            desk.recordTarget(false)
        }
        wait("끝") { desk.quiet() }
        assertEquals(2, on { desk.hub.count(HubState.Record.STOPPED) })
        assertEquals(listOf(true, false), fake.commands().map { it.getBoolean("start") })
    }

    @Test
    fun boardAddressFollowsFirmwareRange() {
        val desk = GoProDesk(store, loop)
        assertEquals("192.168.10.151", desk.address)
        for (host in listOf("", "192.168.10.1", "192.168.10.254")) assertTrue(host, GoProDesk.usableHost(host))
        for (host in listOf("192.168.10.0", "192.168.10.255", "192.168.10.07", "192.168.10.", "10.0.0.1", "5", "192.168.10.5/x")) {
            assertFalse(host, GoProDesk.usableHost(host))
        }
        desk.setLink(BoardLane.POE, "")
        assertEquals("192.168.10.150", desk.address)
        desk.setLink(BoardLane.AP, "")
        assertEquals("192.168.4.1", desk.address)
        desk.setLink(BoardLane.LAN, "192.168.10.77")
        assertEquals("192.168.10.77", GoProDesk(store, loop).address)
    }
}

/** 가짜 보드를 자식 프로그램으로 띄웁니다. 빈 포트를 스스로 고릅니다. */
private class FakeBoard(options: List<String>) {
    private val process = ProcessBuilder(
        listOf("python3", roninRoot.resolve("test/fake_olimex_hub.py").path, "--job-time", "0.1") + options,
    ).redirectError(ProcessBuilder.Redirect.INHERIT).start()
    private val lines = process.inputStream.bufferedReader()
    val port = JSONObject(lines.readLine()).getInt("port")

    fun order(message: JSONObject) {
        process.outputStream.write("$message\n".toByteArray())
        process.outputStream.flush()
    }

    private val heard = mutableListOf<JSONObject>()

    /** 지금까지 받은 명령. 가짜 보드는 명령을 받는 즉시 적습니다. */
    fun commands(): List<JSONObject> {
        while (lines.ready()) heard += JSONObject(lines.readLine())
        return heard.filter { it.has("op") }
    }

    /** `commands()` 로 읽어 둔 것 가운데, 보드가 이 카메라에 쓴 값을 쓴 순서대로 봅니다. */
    fun writes(id: String) = heard.map { it.optString("wrote") }.filter { it.startsWith("$id ") }.map { it.removePrefix("$id ") }

    fun stop() {
        process.destroy()
    }
}
