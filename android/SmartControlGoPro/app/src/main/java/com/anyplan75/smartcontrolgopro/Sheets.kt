package com.anyplan75.smartcontrolgopro

import android.app.AlertDialog
import android.app.Dialog
import android.content.Context
import android.os.Bundle
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.text.method.DigitsKeyListener
import android.view.View
import android.view.WindowManager
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView

/** 화면을 덮는 아래쪽 창. 위에 제목과 「닫기」가 있습니다. */
abstract class Sheet(context: Context) : Dialog(context, R.style.SmartGoPro_Sheet) {
    private val top = context.row(8)
    private val title = context.label("", 17f, bold = true).oneLine(android.text.TextUtils.TruncateAt.MIDDLE)
    protected val body = context.column(10)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val root = context.column()
        root.setBackgroundColor(Theme.panel)
        top.setBackgroundColor(Theme.bar)
        top.pad(12, 6)
        top.addView(title, share())
        top.addView(ChoiceView(context, "닫기", 40) { dismiss() }, LinearLayout.LayoutParams(context.dp(60), WRAP))
        root.addView(top, wide())
        body.pad(12, 12)
        root.addView(ScrollView(context).apply { addView(body) }, LinearLayout.LayoutParams(MATCH, 0, 1f))
        setContentView(root)
        window?.apply {
            setLayout(MATCH, MATCH)
            addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            edgeToEdge(this, top, root)
        }
        build()
        bind()
    }

    protected fun name(text: String) {
        title.text = text
    }

    protected fun section(title: String, note: String? = null, fill: LinearLayout.() -> Unit): View {
        val box = context.column(8).apply {
            pad(12, 12)
            background = context.shape(Theme.card, 8)
        }
        box.addView(context.label(title, 15f, bold = true))
        box.fill()
        if (note != null) box.addView(context.label(note, 12f, Theme.dim))
        body.addView(box, wide())
        return box
    }

    protected abstract fun build()
    abstract fun bind()
}

/** 카메라 한 대의 묶음·LED·설정. 보드가 카메라 값을 읽어 주지 않아, 이 앱이 보내 받아들여진 값만 보여 줍니다. */
class CameraSheet(context: Context, private val desk: GoProDesk, private val cameraId: String) : Sheet(context) {
    private val updates = mutableListOf<(HubState.Camera) -> Unit>()

    override fun build() {
        val camera = desk.hub.camera(cameraId) ?: return
        val note = "보드를 거친 녹화만 압니다. 카메라 버튼으로 바꾼 것은 여기에 나오지 않습니다."
        section("상태", if (camera.controllable) note else null) { status(this) }
        if (camera.controllable) {
            section("묶음", "여러 묶음에 함께 넣을 수 있습니다.") {
                choices(this, GoProDesk.GROUPS.map { GoProOption(0, it) }, 3, null, { _, item -> desk.inGroup(cameraId, item.label) }) {
                    desk.toggle(cameraId, it.label)
                }
            }
            if (camera.isAction) modes() else {
                led()
                settings()
            }
        }
        val remove = context.label("이 카메라를 목록에서 지우기", 15f, Theme.record).apply {
            gravity = android.view.Gravity.CENTER
            minHeight = context.dp(44)
            setOnClickListener {
                dismiss()
                desk.forget(cameraId)
            }
        }
        body.addView(remove, wide())
        updates += { remove.visibility = if (!it.listed && !it.busy) View.VISIBLE else View.GONE }
    }

    override fun bind() {
        val camera = desk.hub.camera(cameraId) ?: return
        name(camera.name)
        updates.forEach { it(camera) }
    }

    private fun status(box: LinearLayout) {
        val line = context.row(7)
        val dot = DotView(context, 9)
        val link = context.label("", 15f).oneLine()
        val spinner = ProgressBar(context)
        val badge = BadgeView(context)
        line.addView(dot)
        line.addView(link, share())
        line.addView(spinner, LinearLayout.LayoutParams(context.dp(20), context.dp(20)))
        line.addView(badge)
        box.addView(line, wide())
        val error = context.label("", 13f)
        box.addView(error, wide())
        updates += { camera ->
            val (text, color) = Labels.link(desk.hub.link(camera))
            dot.paint(color)
            link.text = text
            spinner.visibility = if (camera.busy) View.VISIBLE else View.GONE
            badge.visibility = if (camera.controllable) View.VISIBLE else View.GONE
            badge.bind(camera.record)
            error.show(camera.error, Theme.waiting)
        }
    }

    private fun led() = section("LED 탈리", "녹화를 누르면 켜기가 함께 나가고, 정지가 확인되면 끄기가 나갑니다. 여기서 켜 둔 것도 정지하면 끕니다.") {
        val items = listOf(GoProOption(1, "켜기"), GoProOption(0, "끄기"))
        choices(this, items, 2, HubState.JobKind.TALLY, { camera, item -> camera.tally == (item.value == 1) }) {
            desk.setTally(cameraId, it.value == 1)
        }
    }

    private fun modes() = section("촬영 모드", "파란 칸은 이 앱이 보내 카메라가 받은 값입니다.") {
        choices(this, GoProCatalog.actionModes, 3, HubState.JobKind.SETTING, { camera, item -> camera.settings[0] == item.value }) {
            desk.setSetting(cameraId, 0, it.value)
        }
    }

    /** 고르는 칸들. `kind` 가 있으면 앞 명령의 답이 올 때까지 잠급니다. */
    private fun choices(
        box: LinearLayout, items: List<GoProOption>, columns: Int, kind: HubState.JobKind?,
        chosen: (HubState.Camera, GoProOption) -> Boolean, action: (GoProOption) -> Unit,
    ) {
        for (group in items.chunked(columns)) {
            val line = context.row(6)
            for (item in group) {
                val view = ChoiceView(context, item.label) { action(item) }
                line.addView(view, share())
                updates += { camera ->
                    val ready = kind == null || desk.hub.canSend(cameraId, kind)
                    view.isEnabled = ready
                    view.alpha = if (ready) 1f else 0.4f
                    view.choose(chosen(camera, item))
                }
            }
            box.addView(line, wide())
        }
    }

    private fun settings() = section(
        "촬영 설정", "지금 값은 읽어 올 수 없어, 이 앱이 보내 받아들여진 값만 보입니다. 기종과 모드에 따라 거절될 수 있습니다.",
    ) {
        for (spec in GoProCatalog.settings) {
            val line = context.row(8).apply {
                minimumHeight = context.dp(44)
                pad(10, 4)
                background = context.pressable(Theme.box, 6, Theme.line)
                setOnClickListener { pick(spec) }
            }
            val value = context.label("", 15f).oneLine()
            val spinner = ProgressBar(context)
            line.addView(context.label(spec.title, 15f).oneLine(), share())
            line.addView(value)
            line.addView(spinner, LinearLayout.LayoutParams(context.dp(20), context.dp(20)))
            addView(line, wide())
            updates += { camera ->
                val sent = spec.options.firstOrNull { it.value == camera.settings[spec.id] }
                val waiting = camera.pending(HubState.JobKind.SETTING)?.setting == spec.id
                val ready = desk.hub.canSend(cameraId, HubState.JobKind.SETTING)
                value.text = sent?.label ?: "고르기"
                value.setTextColor(if (sent == null) Theme.dim else Theme.accent)
                value.visibility = if (waiting) View.GONE else View.VISIBLE
                spinner.visibility = if (waiting) View.VISIBLE else View.GONE
                line.isEnabled = ready
                line.alpha = if (ready) 1f else 0.6f
            }
        }
    }

    private fun pick(spec: GoProSettingSpec) {
        val now = desk.hub.camera(cameraId)?.settings?.get(spec.id)
        AlertDialog.Builder(context)
            .setTitle(spec.title)
            .setSingleChoiceItems(
                spec.options.map { it.label }.toTypedArray(), spec.options.indexOfFirst { it.value == now },
            ) { dialog, at ->
                dialog.dismiss()
                desk.setSetting(cameraId, spec.id, spec.options[at].value)
            }
            .setNegativeButton("취소", null)
            .show()
    }
}

/** 보드 주소와 기록. 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 에 둡니다. */
class SettingsSheet(context: Context, private val desk: GoProDesk) : Sheet(context) {
    private var lane = desk.lane
    private val lanes = BoardLane.entries.map { item ->
        item to ChoiceView(context, item.title) {
            lane = item
            bind()
        }
    }
    private val host = EditText(context)
    private val hint = context.label("", 13f, Theme.dim)
    private val save = ChoiceView(context, "저장하고 연결") {
        desk.setLink(lane, host.text.toString())
        dismiss()
    }
    private val info = context.column(6)
    private val log = context.column(6)

    override fun build() {
        name("설정")
        section("보드 연결", "보드 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 앱에서 합니다.") {
            val line = context.row(6)
            lanes.forEach { line.addView(it.second, share()) }
            addView(line, wide())
            host.apply {
                setText(desk.lanHost)
                hint = BoardLane.LAN.host
                contentDescription = "보드 주소"
                textSize = 16f
                setTextColor(Theme.ink)
                setHintTextColor(Theme.dim)
                inputType = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL
                keyListener = DigitsKeyListener.getInstance("0123456789.")
                minHeight = context.dp(44)
                pad(10, 4)
                background = context.shape(Theme.box, 6, Theme.line)
                addTextChangedListener(object : TextWatcher {
                    override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
                    override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
                    override fun afterTextChanged(s: Editable?) = bind()
                })
            }
            addView(host, wide())
            addView(hint, wide())
            addView(save, wide())
        }
        section("보드 정보") { addView(info, wide()) }
        section("기록") { addView(log, wide()) }
    }

    override fun bind() {
        lanes.forEach { (item, view) -> view.choose(item == lane) }
        val onLan = lane == BoardLane.LAN
        val usable = !onLan || GoProDesk.usableHost(host.text.toString())
        host.visibility = if (onLan) View.VISIBLE else View.GONE
        hint.text = when {
            !onLan -> lane.detail
            usable -> "비워 두면 ${BoardLane.LAN.host} 입니다."
            else -> "192.168.10.1 부터 192.168.10.254 까지만 쓸 수 있습니다."
        }
        hint.setTextColor(if (usable) Theme.dim else Theme.waiting)
        save.choose(true)
        save.isEnabled = usable
        save.alpha = if (usable) 1f else 0.4f

        info.removeAllViews()
        for ((title, value) in desk.boardInfo) {
            val line = context.row(8)
            line.addView(context.label(title, 13f, Theme.dim), share())
            line.addView(context.label(value, 13f).apply { setTextIsSelectable(true) })
            info.addView(line, wide())
        }
        log.removeAllViews()
        for (text in desk.log.ifEmpty { listOf("아직 없습니다.") }) log.addView(context.label(text, 13f), wide())
    }
}
