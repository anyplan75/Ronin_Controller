package com.anyplan75.smartcontrollight

import android.app.AlertDialog
import android.app.Dialog
import android.content.Context
import android.os.Bundle
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.text.method.DigitsKeyListener
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView

/** 화면을 덮는 아래쪽 창. 위에 제목과 「닫기」가 있습니다. */
abstract class Sheet(context: Context) : Dialog(context, R.style.SmartLight_Sheet) {
    private val top = context.row(8)
    private val title = context.label("", 17f, bold = true).oneLine(TextUtils.TruncateAt.MIDDLE)
    private val body = context.column(10)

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

    protected fun section(title: String, note: String? = null, fill: LinearLayout.() -> Unit) {
        val box = context.column(8).apply {
            pad(12, 12)
            background = context.shape(Theme.card, 8)
        }
        box.addView(context.label(title, 15f, bold = true))
        box.fill()
        if (note != null) box.addView(context.label(note, 12f, Theme.dim))
        body.addView(box, wide())
    }

    protected fun field(label: String) = EditText(context).apply {
        contentDescription = label
        textSize = 16f
        setTextColor(Theme.ink)
        setHintTextColor(Theme.dim)
        gravity = Gravity.CENTER_VERTICAL
        // 글자 종류를 정하면 TextView 의 minHeight 는 지워집니다.
        minimumHeight = context.dp(44)
        pad(10, 4)
        background = context.shape(Theme.box, 6, Theme.line)
    }

    /** 내용이 바뀌었을 때만 다시 채웁니다. 보드 소식이 올 때마다 바꾸면 누르던 단추나 고르던 글이 사라집니다. */
    protected fun <T> LinearLayout.fill(rows: List<T>, add: (T) -> Unit) {
        if (tag == rows) return
        tag = rows
        removeAllViews()
        rows.forEach(add)
    }

    /** 왼쪽은 이름, 오른쪽은 값인 줄들로 채웁니다. */
    protected fun LinearLayout.lines(rows: List<Pair<String, String>>) = fill(rows) { (title, value) ->
        val line = context.row(8).apply { gravity = Gravity.TOP }
        line.addView(context.label(title, 13f, Theme.dim))
        line.addView(context.label(value, 13f).apply {
            gravity = Gravity.END
            setTextIsSelectable(true)
        }, share())
        addView(line, wide())
    }

    protected abstract fun build()
    abstract fun bind()
}

/** 조명 한 대의 이름과 상태입니다. */
class LightSheet(context: Context, private val desk: LightDesk, private val lightId: String) : Sheet(context) {
    private val info = context.column(8)
    private val error = context.label("", 13f)

    override fun build() {
        section("이름", "이 폰에만 저장됩니다. 비우고 저장하면 원래 이름으로 돌아갑니다.") {
            val field = field("조명 이름").apply {
                setText(desk.names[lightId].orEmpty())
                hint = desk.hub.light(lightId)?.name
                inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                imeOptions = EditorInfo.IME_ACTION_DONE
                filters = arrayOf(InputFilter.LengthFilter(LightDesk.NAME_LIMIT))
            }
            addView(field, wide())
            val save = ChoiceView(context, "이름 저장") {
                desk.rename(lightId, field.text.toString())
                dismiss()
            }
            save.choose(true)
            addView(save, wide())
        }
        section("상태", "조명은 받은 값을 답해 주지 않습니다. 여기 값은 보드가 답한 것이고, 조명 단추나 다른 기기로 바꾼 것은 나오지 않습니다.") {
            addView(info, wide())
            addView(error, wide())
        }
    }

    override fun bind() {
        name(desk.name(lightId))
        val light = desk.hub.light(lightId) ?: return
        info.lines(
            listOfNotNull(
                "연결" to Labels.link(light.link).first,
                "보낸 값" to Labels.sent(light, desk.hub.phase(light)).first,
                light.rssi?.let { "블루투스 신호" to "$it dBm" },
                "블루투스 이름" to light.name,
                if (":" in light.id) "고유번호" to light.id else null,
            ),
        )
        error.show(light.error, Theme.waiting)
    }
}

/** 보드 주소, 조명 찾기, 기록. 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 에 둡니다. */
class SettingsSheet(context: Context, private val desk: LightDesk) : Sheet(context) {
    private val scan = ChoiceView(context, "조명 찾기") { desk.search(LightState.Kind.SCAN) }
    private val auto = ChoiceView(context, "자동 붙이기") { askAuto() }
    private val waiting = context.row(8)
    private val said = context.label("", 13f)
    private val found = context.column(8)

    private var lane = desk.lane
    private val lanes = BoardLane.entries.map { item ->
        item to ChoiceView(context, item.title) {
            lane = item
            bind()
        }
    }
    private val host = field("보드 주소")
    private val hint = context.label("", 13f, Theme.dim)
    private val save = ChoiceView(context, "저장하고 연결") {
        desk.setLink(lane, if (lane == BoardLane.LAN) host.text.toString() else desk.lanHost)
        dismiss()
    }
    private val info = context.column(8)
    private val log = context.column(8)

    override fun build() {
        name("설정")
        section(
            "조명 찾기",
            "찾는 동안 몇 초쯤 조명 조절이 멈춥니다. 이미 붙은 조명은 목록에 안 나올 수 있습니다. 칸은 두 개뿐이라, 다 찼을 때 새 조명을 붙이면 둘째 칸이 바뀝니다.",
        ) {
            val line = context.row(6)
            line.addView(scan, share())
            line.addView(auto, share())
            addView(line, wide())
            waiting.addView(ProgressBar(context), LinearLayout.LayoutParams(context.dp(20), context.dp(20)))
            waiting.addView(context.label("보드의 답을 기다리는 중", 13f, Theme.dim))
            addView(waiting, wide())
            addView(said, wide())
            addView(found, wide())
        }
        section("보드 연결", "보드 와이파이 첫 설정과 펌웨어 올리기는 RoninControl 앱에서 합니다.") {
            val line = context.row(6)
            lanes.forEach { line.addView(it.second, share()) }
            addView(line, wide())
            host.apply {
                setText(desk.lanHost)
                hint = BoardLane.LAN.host
                inputType = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL
                keyListener = DigitsKeyListener.getInstance("0123456789.")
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
        bindSearch()
        lanes.forEach { (item, view) -> view.choose(item == lane) }
        val onLan = lane == BoardLane.LAN
        val usable = !onLan || LightDesk.usableHost(host.text.toString())
        host.visibility = if (onLan) View.VISIBLE else View.GONE
        hint.text = when {
            !onLan -> lane.detail
            usable -> "비워 두면 ${BoardLane.LAN.host} 입니다."
            else -> "192.168.10.1 부터 192.168.10.254 까지만 쓸 수 있습니다."
        }
        hint.setTextColor(if (usable) Theme.dim else Theme.waiting)
        save.choose(true)
        save.allow(usable)
        info.lines(desk.boardInfo)
        log.fill(desk.log.toList().ifEmpty { listOf("아직 없습니다.") }) { log.addView(context.label(it, 13f), wide()) }
    }

    private fun bindSearch() {
        val hub = desk.hub
        val ready = hub.board == LightState.Board.ONLINE
        scan.choose(true)
        scan.allow(ready)
        auto.allow(ready)
        waiting.visibility = if (hub.searching) View.VISIBLE else View.GONE
        said.show(hub.choreNote.takeUnless { hub.searching }, Theme.ink)
        found.visibility = if (hub.found.isEmpty()) View.GONE else View.VISIBLE
        found.fill(hub.found) { item ->
            val line = context.row(8)
            val words = context.column(2)
            words.addView(context.label(desk.names[item.id] ?: item.name, 15f).oneLine(), wide())
            words.addView(context.label(item.id, 11f, Theme.dim).oneLine(), wide())
            line.addView(words, share())
            val pair = ChoiceView(context, "붙이기") { desk.search(LightState.Kind.PAIR, item.id, item.name) }
            pair.contentDescription = "${item.name} 붙이기"
            line.addView(pair, LinearLayout.LayoutParams(context.dp(84), WRAP))
            found.addView(line, wide())
        }
        for (at in 0 until found.childCount) (found.getChildAt(at) as LinearLayout).getChildAt(1).allow(ready)
    }

    private fun View.allow(on: Boolean) {
        isEnabled = on
        alpha = if (on) 1f else 0.4f
    }

    private fun askAuto() {
        AlertDialog.Builder(context)
            .setTitle("자동 붙이기")
            .setMessage("보드에 저장된 조명을 지우고, 지금 찾은 조명으로 두 칸을 다시 채웁니다.")
            .setNegativeButton("취소", null)
            .setPositiveButton("다시 채우기") { _, _ -> desk.search(LightState.Kind.AUTO) }
            .show()
    }
}
