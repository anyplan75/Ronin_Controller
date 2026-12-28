package com.anyplan75.smartcontrolgopro

import java.io.File
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

val roninRoot = File(System.getProperty("ronin.root")!!)

/** 아이폰 `HubStateTests.swift` 와 같은 `test/smart_gopro_cases.json` 을 읽어 두 앱의 판단이 같은지 봅니다. */
class HubStateTest {
    @Test
    fun sharedCases() {
        val cases = JSONArray(roninRoot.resolve("test/smart_gopro_cases.json").readText())
        assertTrue(cases.length() > 20)
        cases.objects().forEach(::run)
    }

    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }
    private fun JSONArray.strings() = (0 until length()).map { getString(it) }
    private fun kind(step: JSONObject) = HubState.JobKind.valueOf(step.getString("kind").uppercase())

    private fun run(item: JSONObject) {
        val hub = HubState(item.getJSONArray("remembered").objects().map {
            HubState.Camera(it.getString("id"), it.getString("name"), it.getString("kind"), it.getString("ble"))
        })
        item.getJSONArray("steps").objects().forEachIndexed { number, step ->
            val now = step.getDouble("at")
            val id = step.optString("id")
            when (step.getString("do")) {
                "connect" -> hub.connect(HubState.Connection.valueOf(step.getString("state").uppercase()))
                "message" -> hub.receive(step.getJSONObject("message"), now)
                "begin" -> hub.begin(
                    id,
                    HubState.Job(
                        kind(step), step.optBoolean("start"), step.optInt("setting"), step.optInt("value"),
                        quiet = step.optBoolean("quiet"),
                    ),
                    now,
                )
                "cancel" -> hub.cancel(id, kind(step))
                "tick" -> hub.tick(now)
                "forget" -> hub.forget(id)
                "expect" -> check(hub, step, now, "${item.getString("name")} · $number")
                else -> error("모르는 단계")
            }
        }
    }

    private fun check(hub: HubState, want: JSONObject, now: Double, at: String) {
        if (want.has("board")) assertEquals(at, want.getString("board"), hub.board.name.lowercase())
        for (record in HubState.Record.entries) {
            val key = record.name.lowercase()
            if (want.has(key)) assertEquals("$at $key", want.getInt(key), hub.count(record))
        }
        want.optJSONArray("ids")?.let { assertEquals(at, it.strings(), hub.cameras.map { camera -> camera.id }) }
        want.optJSONArray("everyoneStart")?.let { assertEquals(at, it.strings().toSet(), hub.everyone(true, now).toSet()) }
        want.optJSONArray("everyoneStop")?.let { assertEquals(at, it.strings().toSet(), hub.everyone(false, now).toSet()) }
        if (want.has("lamp")) {
            assertEquals(at, want.opt("lamp") as? String, hub.nextLamp(now)?.id)
            assertEquals(at, want.opt("lampOn") as? Boolean, hub.nextLamp(now)?.lamp)
        }
        for (row in want.optJSONArray("cameras")?.objects().orEmpty()) {
            val id = row.getString("id")
            val camera = hub.camera(id) ?: error("$at $id 없음")
            val spot = "$at $id"
            if (row.has("link")) assertEquals(spot, row.getString("link"), hub.link(camera).name.lowercase())
            if (row.has("record")) assertEquals(spot, row.getString("record"), camera.record.name.lowercase())
            if (row.has("busy")) assertEquals(spot, row.getBoolean("busy"), camera.busy)
            if (row.has("error")) assertTrue("$spot ${camera.error}", row.getString("error") in camera.error)
            if (row.optBoolean("noError")) assertEquals(spot, "", camera.error)
            if (row.has("last")) assertEquals(spot, row.getBoolean("last"), camera.lastStart)
            if (row.has("tally")) assertEquals(spot, row.opt("tally") as? Boolean, camera.tally)
            row.optJSONObject("settings")?.let { settings ->
                assertEquals(spot, settings.keySet().associate { it.toInt() to settings.getInt(it) }, camera.settings.toMap())
            }
            val record = HubState.JobKind.RECORD
            if (row.has("sendRecord")) assertEquals(spot, row.getBoolean("sendRecord"), hub.canSend(id, record, true))
            if (row.has("sendStop")) assertEquals(spot, row.getBoolean("sendStop"), hub.canSend(id, record, false))
            if (row.has("sendSetting")) assertEquals(spot, row.getBoolean("sendSetting"), hub.canSend(id, HubState.JobKind.SETTING))
            if (row.has("sendLed")) assertEquals(spot, row.getBoolean("sendLed"), hub.canSend(id, HubState.JobKind.TALLY))
        }
    }
}
