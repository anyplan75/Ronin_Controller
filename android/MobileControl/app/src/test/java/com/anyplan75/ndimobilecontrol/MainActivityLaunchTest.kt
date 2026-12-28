package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Rect
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

/**
 * 앱을 휴대폰·태블릿 크기로 실제로 켜 본다.
 * 저장된 카메라가 없는 첫 실행 상태라 장비에 연결하거나 명령을 보내지 않는다.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class MainActivityLaunchTest {
    /** PTZ 앱의 얼굴 인식(ML Kit)은 실제 기기에서 앱보다 먼저 준비된다. osmo에는 이 클래스가 없다. */
    @Before
    fun prepareFaceDetection() {
        if (!AppDeviceMode.IS_PTZ_APP) return
        Class.forName("com.google.mlkit.common.sdkinternal.MlKitContext")
            .getMethod("initializeIfNeeded", Context::class.java)
            .invoke(null, RuntimeEnvironment.getApplication())
    }

    @Test
    @Config(qualifiers = "w891dp-h411dp-land-420dpi")
    fun phone() = launchRotateAndReturn(slots = 1)

    @Test
    @Config(qualifiers = "w640dp-h360dp-land-xhdpi")
    fun smallPhone() = launchRotateAndReturn(slots = 1)

    @Test
    @Config(qualifiers = "w1280dp-h800dp-land-xhdpi")
    fun tablet() = launchRotateAndReturn(slots = 3)

    private fun launchRotateAndReturn(slots: Int) {
        val app = Robolectric.buildActivity(MainActivity::class.java)
        app.setup()
        assertControlsOnScreen(app, slots)

        // 화면 돌리기: 매니페스트 설정대로 다시 만들지 않고 onConfigurationChanged만 온다.
        app.configurationChange(RuntimeEnvironment.getApplication().resources.configuration)
        assertControlsOnScreen(app, slots)

        app.pause().stop()
        app.restart().start().resume().visible()
        assertControlsOnScreen(app, slots)

        app.pause().stop().destroy()
    }

    private fun assertControlsOnScreen(app: ActivityController<MainActivity>, slots: Int) {
        shadowOf(Looper.getMainLooper()).idle()
        val root = app.get().window.decorView
        val views = root.descendants().filter { it.isShown }
        fun text(label: String) = views.filter { it is TextView && it.text.toString() == label }

        val previews = views.filter { it.javaClass.name.contains("SlotUi\$preview") }
        val pads = views.filterIsInstance<ControlPadView>()
        val zooms = views.filterIsInstance<ZoomFaderView>()
        for (group in listOf(previews, pads, zooms, text("홈"), text("REC"), text("PHOTO"))) {
            assertEquals(slots, group.size)
            group.forEach { assertFullyVisible(it, root) }
        }
        text("설정").also { assertEquals(1, it.size) }.forEach { assertFullyVisible(it, root) }
        previews.forEach { assertEquals(16f / 9f, it.width.toFloat() / it.height, 0.03f) }
        for (i in 0 until slots) {
            assertTrue("미리보기와 패드가 겹침", !Rect.intersects(previews[i].onScreen(), pads[i].onScreen()))
        }
    }

    private fun assertFullyVisible(v: View, root: View) {
        val seen = Rect()
        val name = (v as? TextView)?.text ?: v.javaClass.simpleName
        assertTrue("$name 안 보임", v.getGlobalVisibleRect(seen) && v.width > 0 && v.height > 0)
        assertEquals("$name 너비 잘림", v.width, seen.width())
        assertEquals("$name 높이 잘림", v.height, seen.height())
        assertTrue("$name 화면 밖", Rect(0, 0, root.width, root.height).contains(seen))
    }

    private fun View.onScreen(): Rect {
        val at = IntArray(2)
        getLocationInWindow(at)
        return Rect(at[0], at[1], at[0] + width, at[1] + height)
    }

    private fun View.descendants(): List<View> =
        listOf(this) + ((this as? ViewGroup)?.let { g -> (0 until g.childCount).flatMap { g.getChildAt(it).descendants() } } ?: emptyList())
}
