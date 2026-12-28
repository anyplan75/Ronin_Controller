package com.anyplan75.smartcontrollight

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
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView

/**
 * Smart Control - LIGHT: 울란지 조명 두 대의 리모컨(안드로이드폰 전용).
 * 폰 → 와이파이 → S3 보드 → 블루투스 → 조명 길만 씁니다. 폰이 조명에 직접 붙지 않습니다.
 */
class MainActivity : Activity() {
    private lateinit var desk: LightDesk
    private lateinit var screen: MainScreen
    private lateinit var wifi: ConnectivityManager
    private var sheet: Sheet? = null

    private val watch = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = runOnUiThread { desk.setNetwork(network) }
        override fun onLost(network: Network) = runOnUiThread { desk.setNetwork(null) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        desk = LightDesk(PhoneStore(this), MainLoop(), fakeBoard())
        screen = MainScreen(
            this, desk,
            openLight = { show(LightSheet(this, desk, it)) },
            openSettings = { show(SettingsSheet(this, desk)) },
        )
        setContentView(screen.root)
        edgeToEdge(window, screen.top, screen.root)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        desk.onChange = ::refresh
        refresh()
        wifi = getSystemService(ConnectivityManager::class.java)
        wifi.registerNetworkCallback(
            NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build(), watch,
        )
    }

    /** 앱이 뒤로 가면 끊고, 돌아오면 다시 붙습니다. 조명은 그대로입니다. */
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

    /** 디버그 빌드에서 `127.0.0.1:8282` 처럼 줄 때만 가짜 보드에 붙습니다. */
    private fun fakeBoard(): Pair<String, Int>? {
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return null
        val parts = intent.getStringExtra("SMART_LIGHT_BOARD")?.split(":") ?: return null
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
    private val saved = context.getSharedPreferences("[스마트조명]_설정", Context.MODE_PRIVATE)
    override fun read(key: String) = saved.getString(key, null)
    override fun write(key: String, value: String) = saved.edit().putString(key, value).apply()
}

/** 세로 한 화면. 위는 상태, 가운데는 조명 한 대씩, 엄지가 닿는 아래는 두 대 함께입니다. */
class MainScreen(
    private val context: Context,
    private val desk: LightDesk,
    private val openLight: (String) -> Unit,
    openSettings: () -> Unit,
) {
    val root = context.column()
    val top = context.row(6)

    private val boardDot = DotView(context, 9)
    private val boardText = context.label("", 15f, bold = true).oneLine()
    private val boardHost = context.label("", 12f, Theme.dim).oneLine()
    private val counts = listOf(
        Triple("연결됨", LightState.Link.LINKED, Theme.online),
        Triple("끊김", LightState.Link.LOST, Theme.waiting),
        Triple("모름", LightState.Link.UNKNOWN, Theme.waiting),
    ).map { (title, link, color) -> CountView(title, link, color) }
    private val list = context.column(8)
    private val empty = context.label("", 15f, Theme.dim).apply {
        gravity = Gravity.CENTER
        pad(0, 40)
    }
    private val cards = mutableMapOf<String, LightCard>()

    /** 두 대 함께. 조명마다 따로 보내므로 한 대만 실패해도 어느 쪽인지 위 칸에 나옵니다. */
    private val together = context.column(4)
    private val bothSwitch = SwitchView(context, 52) { desk.choose(ids(), on = it) }
    private val bothBrightness = SliderView(context, "밝기", "%", LightState.BRIGHTNESS, 1) { desk.choose(ids(), brightness = it) }
    private val bothKelvin = SliderView(context, "색온도", "K", LightState.KELVIN, 100) { desk.choose(ids(), kelvin = it) }

    init {
        root.setBackgroundColor(Theme.panel)
        top.setBackgroundColor(Theme.bar)
        top.pad(12, 6)
        top.addView(context.label(context.getString(R.string.app_title), 16f, bold = true).oneLine(), share())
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

        together.setBackgroundColor(Theme.bar)
        together.pad(12, 8, 6)
        together.addView(context.label("두 대 함께", 12f, Theme.dim).apply { gravity = Gravity.CENTER }, wide())
        for (view in listOf(bothSwitch, bothBrightness, bothKelvin)) together.addView(view, wide())
        root.addView(together, wide())
    }

    private fun ids() = desk.hub.lights.map { it.id }

    fun bind() {
        val hub = desk.hub
        val (text, color) = Labels.board(hub.board)
        boardDot.paint(color)
        boardText.text = text
        boardHost.text = desk.address
        counts.forEach { it.bind(hub.count(it.link)) }

        empty.visibility = if (hub.lights.isEmpty()) View.VISIBLE else View.GONE
        empty.text = if (hub.board == LightState.Board.ONLINE) {
            "보드에 저장된 조명이 없습니다.\n조명을 켜고 설정에서 조명 찾기를 누르세요."
        } else {
            "보드에 붙으면 조명이 여기에 나옵니다.\n폰이 보드와 같은 와이파이인지 확인하세요."
        }
        val gone = cards.keys - ids().toSet()
        gone.forEach { list.removeView(cards.remove(it)?.view) }
        hub.lights.forEachIndexed { at, light ->
            val card = cards.getOrPut(light.id) {
                // 맨 앞 칸은 빈 목록 안내입니다.
                LightCard(context, desk, light.id, openLight).also { list.addView(it.view, at + 1, wide()) }
            }
            card.bind(light)
        }
        bindTogether(hub)
    }

    private fun bindTogether(hub: LightState) {
        together.visibility = if (hub.lights.size > 1) View.VISIBLE else View.GONE
        val first = hub.lights.firstOrNull() ?: return
        val ready = hub.canChoose
        together.alpha = if (ready) 1f else 0.4f
        bothSwitch.bind(
            on = hub.lights.map { it.shownOn }.distinct().singleOrNull(),
            waiting = hub.lights.firstNotNullOfOrNull { hub.turning(it) },
            enabled = ready, label = "함께",
        )
        bothBrightness.bind(
            first.brightness.takeIf { value -> hub.lights.all { it.brightness == value } }, first.brightness, ready, "함께 밝기",
        )
        bothKelvin.bind(
            first.kelvin.takeIf { value -> hub.lights.all { it.kelvin == value } }, first.kelvin, ready, "함께 색온도",
        )
    }

    private inner class CountView(title: String, val link: LightState.Link, private val color: Int) {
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

/** 켜기·끄기를 눌러 답을 기다리는 쪽입니다. 밝기만 바꾸는 중이면 비어 있습니다. */
private fun LightState.turning(light: LightState.Light) =
    light.on.takeIf { phase(light) == LightState.Phase.SENDING && it != light.shownOn }

/** 조명 한 대. 윗줄을 누르면 이름과 자세한 상태가 열립니다. */
class LightCard(context: Context, private val desk: LightDesk, private val id: String, open: (String) -> Unit) {
    val view = context.column(6).apply {
        pad(10, 10)
        background = context.shape(Theme.card, 8, Theme.line)
    }
    private val summary = context.column(4)
    private val name = context.label("", 17f, bold = true).oneLine(TextUtils.TruncateAt.MIDDLE)
    private val dot = DotView(context, 8)
    private val link = context.label("", 13f).oneLine()
    private val sent = context.label("", 13f).oneLine()
    private val error = context.label("", 13f)
    private val controls = context.column(2)
    private val switch = SwitchView(context, 40) { desk.choose(listOf(id), on = it) }
    private val brightness = SliderView(context, "밝기", "%", LightState.BRIGHTNESS, 1) { desk.choose(listOf(id), brightness = it) }
    private val kelvin = SliderView(context, "색온도", "K", LightState.KELVIN, 100) { desk.choose(listOf(id), kelvin = it) }

    init {
        val first = context.row(8)
        first.addView(name, share())
        first.addView(dot)
        first.addView(link)
        first.addView(context.label("›", 20f, Theme.dim, true))
        summary.addView(first, wide())
        summary.addView(sent, wide())
        summary.addView(error, wide())
        summary.background = context.pressable(Theme.card, 6)
        summary.setOnClickListener { open(id) }
        view.addView(summary, wide())
        for (part in listOf(switch, brightness, kelvin)) controls.addView(part, wide())
        view.addView(controls, wide())
    }

    fun bind(light: LightState.Light) {
        val ready = desk.hub.canChoose
        val title = desk.name(id)
        name.text = title
        val (linkText, linkColor) = Labels.link(light.link)
        dot.paint(linkColor)
        link.text = linkText
        val (sentText, sentColor) = Labels.sent(light, desk.hub.phase(light))
        sent.show(sentText, sentColor)
        error.show(light.error, Theme.waiting)
        controls.alpha = if (ready) 1f else 0.4f
        switch.bind(light.shownOn, desk.hub.turning(light), ready, title)
        brightness.bind(light.brightness, light.brightness, ready, "$title 밝기")
        kelvin.bind(light.kelvin, light.kelvin, ready, "$title 색온도")
    }
}
