package com.anyplan75.smartcontrollight

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

val roninRoot = File(System.getProperty("ronin.root")!!)

/** 아이폰 `LightStateTests.swift` 와 같은 `test/smart_light_cases.json` 을 읽어 두 앱의 판단이 같은지 봅니다. */
class LightStateTest {
    @Test
    fun sharedCases() {
        val cases = JSONArray(roninRoot.resolve("test/smart_light_cases.json").readText())
        assertTrue(cases.length() > 20)
        cases.objects().forEach(::run)
    }

    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }
    private fun JSONArray.strings() = (0 until length()).map { getString(it) }
    private fun JSONObject.number(key: String) = if (has(key)) getInt(key) else null

    private fun same(at: String, want: Any?, got: Any?) = assertTrue(
        "$at\n  바람: $want\n  결과: $got",
        when (want) {
            is JSONObject -> want.similar(got)
            is JSONArray -> want.similar(got)
            else -> got == null
        },
    )

    private fun run(item: JSONObject) {
        val hub = LightState(item.getJSONArray("remembered").objects().map {
            LightState.Light(
                it.getInt("index"), it.getString("id"), it.getString("name"), it.getInt("brightness"), it.getInt("kelvin"),
            )
        })
        var note: LightState.Note? = null
        item.getJSONArray("steps").objects().forEachIndexed { number, step ->
            val now = step.getDouble("at")
            val id = step.optString("id")
            val at = "${item.getString("name")} · $number"
            when (step.getString("do")) {
                "connect" -> hub.connect(LightState.Connection.valueOf(step.getString("state").uppercase()), now)
                "message" -> note = hub.receive(step.getJSONObject("message"), now)
                "choose" -> hub.choose(id, step.number("brightness"), step.number("kelvin"), step.opt("on") as? Boolean, now)
                "search" -> hub.search(LightState.Kind.valueOf(step.getString("kind").uppercase()), id, step.optString("name"), now)
                "next" -> same(at, step.get("want"), hub.next(now))
                "leave" -> same(at, step.get("want"), JSONArray(hub.leave()))
                "tick" -> hub.tick(now)
                "expect" -> check(hub, step, note, now, at)
                else -> error("모르는 단계 $at")
            }
        }
    }

    private fun check(hub: LightState, want: JSONObject, note: LightState.Note?, now: Double, at: String) {
        if (want.has("board")) assertEquals(at, want.getString("board"), hub.board.name.lowercase())
        if (want.has("note")) assertEquals(at, want.opt("note") as? String, note?.text)
        for (link in LightState.Link.entries) {
            want.number(link.name.lowercase())?.let { assertEquals("$at $link", it, hub.count(link)) }
        }
        if (want.has("canChoose")) assertEquals(at, want.getBoolean("canChoose"), hub.canChoose)
        if (want.has("stuck")) assertEquals(at, want.getBoolean("stuck"), hub.stuck(now))
        if (want.has("choreNote")) assertEquals(at, want.getString("choreNote"), hub.choreNote)
        want.optJSONArray("found")?.let { assertEquals(at, it.strings(), hub.found.map { row -> row.id }) }
        want.optJSONArray("ids")?.let { assertEquals(at, it.strings(), hub.lights.map { row -> row.id }) }
        for (row in want.optJSONArray("lights")?.objects().orEmpty()) {
            val light = hub.light(row.getString("id")) ?: error("$at ${row.getString("id")} 없음")
            val spot = "$at ${light.id}"
            if (row.has("phase")) assertEquals(spot, row.getString("phase"), hub.phase(light).name.lowercase())
            if (row.has("link")) assertEquals(spot, row.getString("link"), light.link.name.lowercase())
            row.number("brightness")?.let { assertEquals(spot, it, light.brightness) }
            row.number("kelvin")?.let { assertEquals(spot, it, light.kelvin) }
            if (row.has("told")) assertEquals(spot, row.getString("told"), light.told?.text)
            if (row.has("error")) assertEquals(spot, row.getString("error"), light.error)
            if (row.has("shownOn")) assertEquals(spot, row.opt("shownOn") as? Boolean, light.shownOn)
        }
    }
}
