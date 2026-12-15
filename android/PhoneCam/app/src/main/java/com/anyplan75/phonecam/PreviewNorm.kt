package com.anyplan75.phonecam

import android.graphics.RectF
import kotlin.math.max

/**
 * 미리보기 FILL(center-crop) ↔ 정규화(0…1) 변환.
 * TextureView·오버레이·탭이 같은 매핑을 써야 탭이 다른 곳에 안 잡힘(준 TF90).
 */
object PreviewNorm {
    /** 뷰 안에 영상(imgAspect=w/h)을 FILL로 그릴 때 대상 Rect. */
    fun contentRect(viewW: Float, viewH: Float, imgAspect: Float): RectF {
        val vw = viewW.coerceAtLeast(1f)
        val vh = viewH.coerceAtLeast(1f)
        val aspect = imgAspect.coerceAtLeast(0.01f)
        val viewAspect = vw / vh
        val drawW: Float
        val drawH: Float
        if (viewAspect > aspect) {
            // 뷰가 더 넓음 → 세로에 맞추고 좌우 잘림
            drawH = vh
            drawW = vh * aspect
        } else {
            drawW = vw
            drawH = vw / aspect
        }
        val left = (vw - drawW) * 0.5f
        val top = (vh - drawH) * 0.5f
        return RectF(left, top, left + drawW, top + drawH)
    }

    /** 뷰 좌표 → 영상 정규화. 콘텐츠 밖이면 clamp. */
    fun viewToNorm(x: Float, y: Float, viewW: Float, viewH: Float, imgAspect: Float): Pair<Float, Float> {
        val r = contentRect(viewW, viewH, imgAspect)
        val nx = ((x - r.left) / max(r.width(), 1f)).coerceIn(0f, 1f)
        val ny = ((y - r.top) / max(r.height(), 1f)).coerceIn(0f, 1f)
        return nx to ny
    }

    /** 영상 정규화 → 뷰 좌표 Rect. */
    fun normToView(
        left: Float,
        top: Float,
        right: Float,
        bottom: Float,
        viewW: Float,
        viewH: Float,
        imgAspect: Float,
    ): RectF {
        val r = contentRect(viewW, viewH, imgAspect)
        return RectF(
            r.left + left * r.width(),
            r.top + top * r.height(),
            r.left + right * r.width(),
            r.top + bottom * r.height(),
        )
    }
}
