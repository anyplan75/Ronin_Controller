package com.anyplan75.ndimobilecontrol

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/** Control 앱 로컬 장소. 기기(PTZ/Osmo) 프리셋은 절대 안 씀. */
class PlaceStore(context: Context) {
    data class Place(
        val id: String,
        var name: String,
        var updatedAt: Long,
        var slotsJson: String,
    )

    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    var places: MutableList<Place> = mutableListOf()
        private set
    var currentPlaceId: String = ""
        private set

    val currentPlace: Place?
        get() = places.firstOrNull { it.id == currentPlaceId }

    val currentName: String
        get() = currentPlace?.name ?: "장소 없음"

    init {
        load()
        if (places.isEmpty()) {
            val base = Place(id = newId(), name = "기본", updatedAt = System.currentTimeMillis(), slotsJson = "[]")
            places.add(base)
            currentPlaceId = base.id
            persist()
        } else if (currentPlaceId.isEmpty() || currentPlace == null) {
            currentPlaceId = places[0].id
            persist()
        }
        migratePlaceSpeedsIfNeeded()
    }

    /** 스케일 바뀌면 모든 장소 속도단=보통. iPhone≠Wide 시작점 차이 제거. */
    private fun migratePlaceSpeedsIfNeeded() {
        val ver = prefs.getInt(PLACES_SCALE_KEY, 0)
        if (ver == OsmoStickSpeed.SCALE_VERSION) return
        for (p in places) {
            try {
                val arr = JSONArray(p.slotsJson)
                for (i in 0 until arr.length()) {
                    arr.getJSONObject(i).put("speedTier", OsmoStickSpeed.START_TIER)
                }
                p.slotsJson = arr.toString()
            } catch (_: Exception) {
            }
        }
        prefs.edit().putInt(PLACES_SCALE_KEY, OsmoStickSpeed.SCALE_VERSION).apply()
        persist()
    }

    fun saveCurrent(nameOverride: String?, slotsJson: String) {
        val p = currentPlace ?: return
        if (!nameOverride.isNullOrBlank()) p.name = nameOverride.trim().take(24)
        p.slotsJson = slotsJson
        p.updatedAt = System.currentTimeMillis()
        persist()
    }

    fun saveAsNew(name: String, slotsJson: String) {
        val p = Place(
            id = newId(),
            name = name.ifBlank { "장소" }.take(24),
            updatedAt = System.currentTimeMillis(),
            slotsJson = slotsJson,
        )
        places.add(p)
        currentPlaceId = p.id
        persist()
    }

    fun selectPlace(id: String) {
        if (places.any { it.id == id }) {
            currentPlaceId = id
            persist()
        }
    }

    fun deletePlace(id: String) {
        if (places.size <= 1) return
        places.removeAll { it.id == id }
        if (currentPlaceId == id) currentPlaceId = places[0].id
        persist()
    }

    private fun load() {
        currentPlaceId = prefs.getString(CURRENT_KEY, "").orEmpty()
        val raw = prefs.getString(LIST_KEY, "[]").orEmpty()
        places = mutableListOf()
        try {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                places.add(
                    Place(
                        id = o.optString("id"),
                        name = o.optString("name", "장소"),
                        updatedAt = o.optLong("updatedAt"),
                        slotsJson = o.optString("slots", "[]"),
                    ),
                )
            }
        } catch (_: Exception) {
            places = mutableListOf()
        }
    }

    private fun persist() {
        val arr = JSONArray()
        for (p in places) {
            arr.put(
                JSONObject()
                    .put("id", p.id)
                    .put("name", p.name)
                    .put("updatedAt", p.updatedAt)
                    .put("slots", p.slotsJson),
            )
        }
        prefs.edit()
            .putString(LIST_KEY, arr.toString())
            .putString(CURRENT_KEY, currentPlaceId)
            .apply()
    }

    private fun newId(): String = java.util.UUID.randomUUID().toString()

    companion object {
        const val PREFS = "ndi_mobile_control_places"
        const val LIST_KEY = "[로닌컨트롤]_ndi_ctrl_places_v1"
        const val CURRENT_KEY = "[로닌컨트롤]_ndi_ctrl_place_current"
        /** 장소 JSON 속도단 마이그레이션 판(슬롯 prefs와 별도). */
        const val PLACES_SCALE_KEY = "[로닌컨트롤]_osmo_stick_speed_places_v"
    }
}
