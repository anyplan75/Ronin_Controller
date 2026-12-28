package com.anyplan75.smartcontrolgopro

import android.app.Activity
import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * Smart Control - GOPRO: 고프로·액션 5 프로 리모컨(안드로이드폰 전용).
 * 폰 → 와이파이 → 올리맥스 보드 → 블루투스 → 카메라 길만 씁니다. 폰이 카메라에 직접 붙지 않습니다.
 */
class MainActivity : Activity() {
    private lateinit var desk: GoProDesk
    private lateinit var screen: MainScreen
    private lateinit var wifi: ConnectivityManager
    private var sheet: Sheet? = null

    private val watch = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = runOnUiThread { desk.setNetwork(network) }
        override fun onLost(network: Network) = runOnUiThread { desk.setNetwork(null) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        desk = GoProDesk(PhoneStore(this), MainLoop(), fakeBoard())
        screen = MainScreen(
            this, desk,
            openCamera = { show(CameraSheet(this, desk, it)) },
            openSettings = { show(SettingsSheet(this, desk)) },
        )
        setContentView(screen.root)
        edgeToEdge(window, screen.top, screen.bottom)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        desk.onChange = ::refresh
        refresh()
        wifi = getSystemService(ConnectivityManager::class.java)
        wifi.registerNetworkCallback(
            NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build(), watch,
        )
    }

    /** 앱이 뒤로 가면 끊고, 돌아오면 다시 붙습니다. 카메라 녹화는 그대로입니다. */
    override fun onStart() {
        super.onStart()
        desk.setActive(true)
    }

    override fun onStop() {
        desk.setActive(false)
        super.onStop()
    }

    override fun onDestroy() {
        wifi.unregisterNetworkCallback(watch)
        desk.onChange = {}
        sheet?.dismiss()
        super.onDestroy()
    }

    private fun refresh() {
        screen.bind()
        sheet?.takeIf { it.isShowing }?.bind()
    }

    private fun show(next: Sheet) {
        if (sheet?.isShowing == true) return
        sheet = next
        next.show()
    }

    /** 디버그 빌드에서 `127.0.0.1:8181` 처럼 줄 때만 가짜 보드에 붙습니다. */
    private fun fakeBoard(): Pair<String, Int>? {
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return null
        val parts = intent.getStringExtra("SMART_GOPRO_BOARD")?.split(":") ?: return null
        return parts[0] to (parts.getOrNull(1)?.toIntOrNull() ?: return null)
    }
}

private class MainLoop : Loop {
    private val handler = Handler(Looper.getMainLooper())
    override fun post(delayMs: Long, work: () -> Unit): () -> Unit {
        val job = Runnable(work)
        handler.postDelayed(job, delayMs)
        return { handler.removeCallbacks(job) }
    }
}

private class PhoneStore(context: Context) : Store {
    private val saved = context.getSharedPreferences("[스마트고프로]_설정", Context.MODE_PRIVATE)
    override fun read(key: String) = saved.getString(key, null)
    override fun write(key: String, value: String) = saved.edit().putString(key, value).apply()
}

/** 세로 한 화면. 위는 상태, 가운데는 카메라, 엄지가 닿는 아래는 전체 녹화·정지입니다. */
class MainScreen(
    private val context: Context,
    private val desk: GoProDesk,
    private val openCamera: (String) -> Unit,
    openSettings: () -> Unit,
) {
    val root = context.column()
    val top = context.row(6)
    val bottom = context.column(8)

    private val boardDot = DotView(context, 9)
    private val boardText = context.label("", 15f, bold = true).oneLine()
    private val boardHost = context.label("", 12f, Theme.dim).oneLine()
    private val counts = listOf(
        Triple("녹화 중", HubState.Record.RECORDING, Theme.record),
        Triple("정지", HubState.Record.STOPPED, Theme.ink),
        Triple("모름", HubState.Record.UNKNOWN, Theme.waiting),
    ).map { (title, record, color) -> CountView(title, record, color) }
    private val list = context.column(8)
    private val empty = context.label("", 15f, Theme.dim).apply {
        gravity = Gravity.CENTER
        pad(0, 40)
    }
    private val cards = mutableMapOf<String, CameraCard>()
    private val targets = GoProDesk.TARGETS.map { item ->
        item to ChoiceView(context, Labels.target(item), 40) { desk.target = item }.apply {
            contentDescription = if (item == "all") "모두" else "묶음 $item"
        }
    }
    private val targetNote = context.label("", 12f, Theme.dim).oneLine().apply { gravity = Gravity.CENTER }
    private val shutters = listOf(true, false).map { start ->
        start to ShutterView(context, start, 64) { desk.recordTarget(start) }
    }

    init {
        root.setBackgroundColor(Theme.panel)
        top.setBackgroundColor(Theme.bar)
        top.pad(12, 6)
        top.addView(context.label("Smart Control - GOPRO", 16f, bold = true).oneLine(), share())
        val gear = ImageView(context).apply {
            setImageResource(R.drawable.icon_settings)
            scaleType = ImageView.ScaleType.CENTER
            background = context.pressable(Theme.box, 6, Theme.line)
            contentDescription = "설정"
            setOnClickListener { openSettings() }
        }
        top.addView(gear, LinearLayout.LayoutParams(context.dp(48), context.dp(40)))
        root.addView(top, wide())

        val status = context.column(8).apply { pad(12, 8) }
        val board = context.row(7)
        board.addView(boardDot)
        board.addView(boardText)
        board.addView(boardHost, share())
        board.addView(ChoiceView(context, "다시 연결", 36) { desk.reopen() })
        status.addView(board, wide())
        val numbers = context.row(6)
        counts.forEach { numbers.addView(it.view, share()) }
        status.addView(numbers, wide())
        root.addView(status, wide())

        list.setPadding(context.dp(12), 0, context.dp(12), context.dp(10))
        list.addView(empty, wide())
        root.addView(ScrollView(context).apply { addView(list) }, LinearLayout.LayoutParams(MATCH, 0, 1f))

        bottom.setBackgroundColor(Theme.bar)
        bottom.pad(12, 8, 6)
        val pick = context.row(6)
        targets.forEach { pick.addView(it.second, share()) }
        bottom.addView(pick, wide())
        bottom.addView(targetNote, wide())
        val fire = context.row(8)
        shutters.forEach { fire.addView(it.second, share()) }
        bottom.addView(fire, wide())
        root.addView(bottom, wide())
    }

    fun bind() {
        val hub = desk.hub
        val (text, color) = Labels.board(hub.board)
        boardDot.paint(color)
        boardText.text = text
        boardHost.text = desk.address
        counts.forEach { it.bind(hub.count(it.record)) }

        empty.visibility = if (hub.cameras.isEmpty()) View.VISIBLE else View.GONE
        empty.text = if (hub.board == HubState.Board.ONLINE) {
            "보드가 아직 카메라를 찾지 못했습니다.\n카메라를 켜고 블루투스(무선 연결)가 켜져 있는지 확인하세요."
        } else {
            "보드에 붙으면 카메라가 여기에 나옵니다.\n폰이 보드와 같은 와이파이인지 확인하세요."
        }
        val gone = cards.keys - hub.cameras.map { it.id }.toSet()
        gone.forEach { list.removeView(cards.remove(it)?.view) }
        for (camera in hub.cameras) {
            val card = cards.getOrPut(camera.id) {
                CameraCard(context, desk, camera.id, openCamera).also { list.addView(it.view, wide()) }
            }
            card.bind(camera)
        }

        targets.forEach { (item, view) -> view.choose(item == desk.target) }
        val name = if (desk.target == "all") "모두" else "묶음 ${desk.target}"
        val count = desk.targetIds(true).size
        targetNote.text = when {
            count > 0 -> "$name · 카메라 ${count}대에 보냅니다"
            desk.target == "all" -> "보낼 카메라가 없습니다"
            else -> "${name}이 비어 있습니다. 카메라 이름을 눌러 넣으세요"
        }
        for ((start, view) in shutters) {
            val ids = desk.targetIds(start)
            view.bind(
                waiting = ids.any { hub.camera(it)?.pending(HubState.JobKind.RECORD)?.start == start },
                enabled = ids.any { hub.canSend(it, HubState.JobKind.RECORD, start) },
                label = "${Labels.target(desk.target)} ${if (start) "녹화" else "정지"}",
            )
        }
    }

    private inner class CountView(title: String, val record: HubState.Record, private val color: Int) {
        private val number = context.label("0", 17f, Theme.idle, true)
        val view = context.row(5).apply {
            gravity = Gravity.CENTER
            background = context.shape(Theme.box, 6, Theme.line)
            pad(4, 5)
            addView(context.label(title, 13f, Theme.dim).oneLine())
            addView(number)
        }

        fun bind(count: Int) {
            number.text = count.toString()
            number.setTextColor(if (count > 0) color else Theme.idle)
        }
    }
}

/** 카메라 한 대. 윗부분을 누르면 설정·묶음이 열립니다. */
class CameraCard(
    private val context: Context,
    private val desk: GoProDesk,
    private val id: String,
    open: (String) -> Unit,
) {
    val view = context.column(8).apply { pad(10, 10) }
    private val name = context.label("", 17f, bold = true).oneLine(android.text.TextUtils.TruncateAt.MIDDLE)
    private val badge = BadgeView(context)
    private val dot = DotView(context, 8)
    private val link = context.label("", 13f).oneLine()
    private val extra = context.label("", 13f, Theme.dim).oneLine()
    private val note = context.label("", 13f)
    private val fire = context.row(8)
    private val shutters: List<Pair<Boolean, ShutterView>> = listOf(true, false).map { start ->
        start to ShutterView(context, start, 52) { desk.record(id, start) }
    }

    init {
        val summary = context.column(5)
        val first = context.row(8)
        first.addView(name, share())
        first.addView(badge)
        first.addView(context.label("›", 20f, Theme.dim, true))
        summary.addView(first, wide())
        val second = context.row(6)
        second.addView(dot)
        second.addView(link)
        second.addView(extra, share())
        summary.addView(second, wide())
        summary.addView(note, wide())
        summary.background = context.pressable(Theme.card, 6)
        summary.setOnClickListener { open(id) }
        view.addView(summary, wide())
        shutters.forEach { fire.addView(it.second, share()) }
        view.addView(fire, wide())
    }

    fun bind(camera: HubState.Camera) {
        val recording = camera.record == HubState.Record.RECORDING
        view.background = context.shape(
            Theme.card, 8, if (recording) Theme.record else Theme.line, if (recording) 2 else 1,
        )
        name.text = camera.name
        badge.visibility = if (camera.controllable) View.VISIBLE else View.GONE
        badge.bind(camera.record)
        val (text, color) = Labels.link(desk.hub.link(camera))
        dot.paint(color)
        link.text = text
        val groups = GoProDesk.GROUPS.filter { desk.inGroup(id, it) }
        extra.text = "· ${Labels.kind(camera)}" + if (groups.isEmpty()) "" else " · 묶음 ${groups.joinToString(" ")}"
        note.show(
            when {
                !camera.controllable -> "이 보드로는 조작할 수 없습니다."
                camera.error.isNotEmpty() -> camera.error
                else -> Labels.last(camera)
            },
            if (camera.controllable && camera.error.isNotEmpty()) Theme.waiting else Theme.dim,
        )
        fire.visibility = if (camera.controllable) View.VISIBLE else View.GONE
        for ((start, button) in shutters) {
            button.bind(
                waiting = camera.pending(HubState.JobKind.RECORD)?.start == start,
                enabled = desk.hub.canSend(id, HubState.JobKind.RECORD, start),
                label = "${camera.name} ${if (start) "녹화" else "정지"}",
            )
        }
    }
}

fun TextView.show(text: String?, color: Int) {
    visibility = if (text.isNullOrEmpty()) View.GONE else View.VISIBLE
    this.text = text
    setTextColor(color)
}
