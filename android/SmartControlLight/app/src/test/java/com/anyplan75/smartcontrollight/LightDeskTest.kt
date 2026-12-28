package com.anyplan75.smartcontrollight

import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 진짜 웹소켓으로 이 컴퓨터 안의 가짜 보드(`test/fake_s3_light.py`)에 붙어 봅니다. 실제 보드에는 닿지 않습니다. */
class LightDeskTest {
    private val a = "a4:c1:38:cc:67:55"
    private val b = "a4:c1:38:cc:dd:de"
    private val c = "a4:c1:38:cc:12:34"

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
    private val boards = mutableListOf<FakeBoard>()

    @After
    fun stop() {
        thread.shutdownNow()
        boards.forEach { it.stop() }
    }

    private fun <T> on(work: () -> T): T = thread.submit(Callable { work() }).get()

    private fun open(vararg options: String): Pair<LightDesk, FakeBoard> {
        val board = FakeBoard(options.toList()).also { boards += it }
        return on { LightDesk(store, loop, "127.0.0.1" to board.port).also { it.setActive(true) } } to board
    }

    private fun start(vararg options: String) = open(*options).also { (desk, _) ->
        wait("목록") { desk.hub.board == LightState.Board.ONLINE && desk.hub.count(LightState.Link.LINKED) > 0 }
    }

    private fun wait(what: String, seconds: Int = 6, done: () -> Boolean) {
        val end = System.nanoTime() + seconds * 1_000_000_000L
        while (!on(done)) {
            check(System.nanoTime() < end) { "기다려도 오지 않음: $what" }
            Thread.sleep(20)
        }
    }

    private fun LightDesk.settled() =
        hub.lights.all { hub.phase(it) in setOf(LightState.Phase.PASSED, LightState.Phase.NONE) }

    /** 새 펌웨어(예약하고 바로 답함)와 예전 펌웨어(쓴 뒤 답함) 둘 다에서 끝 값이 조명까지 가야 합니다. */
    @Test
    fun dragSendsLastValueOnBothFirmwares() {
        for (firmware in listOf("1.0.93", "1.0.89")) {
            saved.clear()
            val (desk, board) = start("--fw", firmware)
            for (step in 1..50) {
                on {
                    desk.choose(listOf(a), brightness = 40 + step)
                    desk.choose(listOf(b), kelvin = 4500 + step * 20)
                }
                Thread.sleep(8)
            }
            assertEquals("막대 값은 보드 답을 기다리지 않습니다", 90, on { desk.hub.light(a)?.brightness })
            wait("끝 값") { desk.settled() }
            assertEquals("밝기 90% · 4500K", on { desk.hub.light(a)?.told?.text })
            assertEquals("밝기 40% · 5500K", on { desk.hub.light(b)?.told?.text })
            assertEquals("앱이 갑자기 꺼져도 남습니다", 90, on { LightDesk(store, loop, "127.0.0.1" to 9) }.hub.light(a)?.brightness)
            assertTrue("답을 기다리는 동안의 값은 합쳐집니다", board.commands().size < 100)
            assertEquals("밝기 90% · 4500K", board.writes(a).last())
            assertEquals("밝기 40% · 5500K", board.writes(b).last())
            on { desk.setActive(false) }
        }
    }

    @Test
    fun togetherThenLostLightComesBack() {
        val (desk, board) = start()
        assertNull("보내기만 해서는 켜짐이 아닙니다", on {
            desk.choose(listOf(a, b), on = true)
            desk.hub.light(a)?.shownOn
        })
        wait("둘 다") { desk.settled() }
        assertEquals(listOf(true, true), on { desk.hub.lights.map { it.shownOn } })

        board.order(JSONObject().put("lose", JSONArray(listOf(b))))
        wait("끊김") { desk.hub.light(b)?.link == LightState.Link.LOST }
        assertNull(on { desk.hub.light(b)?.shownOn })
        on { desk.choose(listOf(a, b), brightness = 70) }
        wait("한 대만") { desk.hub.light(a)?.told?.brightness == 70 }
        assertEquals(LightState.Phase.HELD, on { desk.hub.phase(desk.hub.light(b)!!) })
        board.order(JSONObject().put("back", JSONArray(listOf(b))))
        wait("다시 붙은 뒤") { desk.settled() && desk.hub.light(b)?.told?.brightness == 70 }
        board.commands()
        assertEquals(listOf("밝기 40% · 4500K", "밝기 70% · 4500K"), board.writes(b))
    }

    @Test
    fun droppedBoardKeepsLastValueAndReconnects() {
        val (desk, board) = start()
        board.order(JSONObject().put("drop", true))
        wait("끊김") { desk.hub.board == LightState.Board.CONNECTING }
        on { desk.choose(listOf(a), brightness = 33) }
        wait("다시 붙어 보냄", 8) { desk.settled() && desk.hub.light(a)?.told?.brightness == 33 }
        board.commands()
        assertEquals(listOf("밝기 33% · 4500K"), board.writes(a))
    }

    @Test
    fun leavingAppFlushesLastValueAndRemembersIt() {
        val (desk, board) = start("--fw", "1.0.89")
        on {
            desk.choose(listOf(a), brightness = 50)
            desk.choose(listOf(a), brightness = 64)
            desk.rename(a, "  정면 조명  ")
            desk.rename(b, "가".repeat(30))
            desk.setActive(false)
        }
        assertEquals(LightState.Board.OFFLINE, on { desk.hub.board })
        Thread.sleep(1_200)
        board.commands()
        assertEquals(listOf("밝기 50% · 4500K", "밝기 64% · 4500K"), board.writes(a))

        val next = on { LightDesk(store, loop, "127.0.0.1" to 9) }
        assertEquals(64, next.hub.light(a)?.brightness)
        assertNull("켜졌는지는 다시 확인하기 전까지 모릅니다", next.hub.light(a)?.shownOn)
        assertEquals("정면 조명", next.name(a))
        assertEquals(20, next.name(b).length)
        on { next.rename(a, " ") }
        assertEquals("Ulanzi light(6755)", next.name(a))
    }

    @Test
    fun scanPairAndAuto() {
        val (desk, board) = start("--lights", "1", "--scan-time", "0.3")
        assertEquals(LightState.Board.BUSY, on {
            desk.search(LightState.Kind.SCAN)
            desk.hub.board
        })
        wait("찾기") { desk.hub.found.map { it.id } == listOf(b, c) && !desk.hub.searching }
        on { desk.search(LightState.Kind.PAIR, c, "Ulanzi light(1234)") }
        wait("붙이기") { desk.hub.lights.map { it.id } == listOf(a, c) && !desk.hub.searching }
        on { desk.choose(listOf(c), on = false) }
        wait("새 조명 끄기") { desk.settled() && desk.hub.light(c)?.shownOn == false }
        on { desk.search(LightState.Kind.AUTO) }
        wait("자동") { desk.hub.lights.map { it.id } == listOf(b) && !desk.hub.searching }
        assertEquals(listOf("scan", "pair", "set", "auto"), board.commands().map { it.getString("action") })
    }

    @Test
    fun otherBoardGetsNoLightCommand() {
        val (desk, board) = open("--job", "ronin")
        wait("다른 보드") { desk.hub.board == LightState.Board.WRONG }
        on { desk.search(LightState.Kind.SCAN) }
        Thread.sleep(200)
        assertEquals(0, board.commands().size)
    }

    @Test
    fun boardAddressFollowsFirmwareRange() {
        val desk = LightDesk(store, loop)
        assertEquals("192.168.10.153", desk.address)
        for (host in listOf("", "192.168.10.1", "192.168.10.254")) assertTrue(host, LightDesk.usableHost(host))
        for (host in listOf("192.168.10.0", "192.168.10.255", "192.168.10.07", "192.168.10.", "10.0.0.1", "5", "192.168.10.5/x")) {
            assertFalse(host, LightDesk.usableHost(host))
        }
        desk.setLink(BoardLane.AP, "")
        assertEquals("192.168.4.1", desk.address)
        desk.setLink(BoardLane.LAN, "192.168.10.77")
        assertEquals("192.168.10.77", LightDesk(store, loop).address)
    }
}

/** 가짜 보드를 자식 프로그램으로 띄웁니다. 빈 포트를 스스로 고릅니다. */
private class FakeBoard(options: List<String>) {
    private val process = ProcessBuilder(listOf("python3", roninRoot.resolve("test/fake_s3_light.py").path) + options)
        .redirectError(ProcessBuilder.Redirect.INHERIT).start()
    private val lines = process.inputStream.bufferedReader()
    val port = JSONObject(lines.readLine()).getInt("port")
    private val heard = mutableListOf<JSONObject>()

    fun order(message: JSONObject) {
        process.outputStream.write("$message\n".toByteArray())
        process.outputStream.flush()
    }

    /** 지금까지 받은 조명 명령입니다. 상태만 묻는 글은 적지 않습니다. */
    fun commands(): List<JSONObject> {
        while (lines.ready()) heard += JSONObject(lines.readLine())
        return heard.filter { it.has("op") }
    }

    /** `commands()` 로 읽어 둔 것 가운데, 보드가 이 조명에 쓴 값을 쓴 순서대로 봅니다. */
    fun writes(id: String) = heard.map { it.optString("wrote") }.filter { it.startsWith("$id ") }.map { it.removePrefix("$id ") }

    fun stop() {
        process.destroy()
    }
}
