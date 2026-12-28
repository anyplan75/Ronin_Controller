package com.anyplan75.phonecam

/** 한 장을 어떻게 돌리고 줄여 보낼지. [width]·[height]는 돌린 뒤 실제로 나가는 크기. */
data class SendPlan(val rotateDeg: Int, val width: Int, val height: Int) {
    companion object {
        /**
         * 1) [uprightDeg]로 기기 기준으로 세움
         * 2) [wantPortrait]와 가로/세로가 안 맞으면 +90
         * 3) 긴 변을 단계 상한까지 줄임(키우지는 않음, 항상 짝수)
         */
        fun of(srcW: Int, srcH: Int, uprightDeg: Int, wantPortrait: Boolean, tier: Int): SendPlan {
            var deg = ((uprightDeg % 360) + 360) % 360
            val portrait = if (deg % 180 == 0) srcH > srcW else srcW > srcH
            if (portrait != wantPortrait) deg = (deg + 90) % 360
            val maxLong = SendAdapt.maxLongEdge(tier)
            val longEdge = maxOf(srcW, srcH)
            var w = srcW
            var h = srcH
            if (longEdge > maxLong) {
                w = (srcW.toLong() * maxLong / longEdge).toInt()
                h = (srcH.toLong() * maxLong / longEdge).toInt()
            }
            w = (w / 2 * 2).coerceAtLeast(2)
            h = (h / 2 * 2).coerceAtLeast(2)
            return if (deg % 180 == 0) SendPlan(deg, w, h) else SendPlan(deg, h, w)
        }
    }
}

/**
 * 송출 해상도 단계 조절. 0=1080p · 1=720p · 2=480p.
 *
 * 카메라가 준 장을 송출이 못 따라가 버릴 때만 내린다.
 * 어두워서 카메라 fps 자체가 떨어진 것은 해상도를 낮춰도 나아지지 않으므로 혼잡으로 보지 않는다.
 * 카메라 스레드에서만 쓴다.
 */
class SendAdapt {
    var tier: Int = START_TIER
        private set

    private var goodSeconds = 0
    /** 각 단계로 올라가려면 이어져야 하는 정상 초. 1080p 재시도를 늦춰도 480p→720p 회복은 늦어지지 않게 따로 둔다. */
    private val climbNeed = IntArray(LOWEST_TIER) { CLIMB_SECONDS }
    /** 마지막으로 올린 뒤 지난 초. 올린 적이 없으면 -1. */
    private var sinceClimb = -1

    fun reset() {
        tier = START_TIER
        goodSeconds = 0
        climbNeed.fill(CLIMB_SECONDS)
        sinceClimb = -1
    }

    /**
     * 약 1초마다 호출.
     * @param captured 카메라가 준 장수
     * @param sent 송출을 마친 장수
     * @param dropped 앞 장 송출이 안 끝나 버린 장수
     * @return 단계 변화. -1=화질 올림, 0=그대로, 1=화질 내림
     */
    fun onSecond(captured: Int, sent: Int, dropped: Int): Int {
        if (sinceClimb >= 0) {
            sinceClimb++
            if (sinceClimb >= CLIMB_HOLD_SECONDS) {
                climbNeed[tier] = CLIMB_SECONDS
                sinceClimb = -1
            }
        }
        // 1/4 이상 버리면 혼잡. 30fps에서는 예전 기준(22장 미만)과 같은 지점.
        if (dropped >= MIN_DROPS && dropped * 4 >= captured) {
            goodSeconds = 0
            if (tier >= LOWEST_TIER) return 0
            if (sinceClimb >= 0) {
                // 올리자마자 못 버팀. 오르내림이 반복되면 그때마다 끊기므로 다음 시도를 늦춘다.
                climbNeed[tier] = (climbNeed[tier] * 2).coerceAtMost(CLIMB_SECONDS_MAX)
                sinceClimb = -1
            }
            tier++
            return 1
        }
        // 30장에 한 장까지는 정상으로 본다. 카메라 fps가 낮아도 따라가고 있으면 회복한다.
        if (sent > 0 && dropped * 30 <= captured) {
            goodSeconds++
            if (tier > 0 && goodSeconds >= climbNeed[tier - 1]) {
                tier--
                goodSeconds = 0
                sinceClimb = 0
                return -1
            }
        } else {
            goodSeconds = 0
        }
        return 0
    }

    companion object {
        /** 송출을 시작하는 단계. 1080p로 시작하려면 여기만 0으로 바꾼다. */
        const val START_TIER = 1
        const val LOWEST_TIER = 2

        private const val MIN_DROPS = 3
        private const val CLIMB_SECONDS = 8
        private const val CLIMB_SECONDS_MAX = 128
        private const val CLIMB_HOLD_SECONDS = 30

        /** 긴 변 상한. 1080p 단계는 캡처 크기 그대로 보낸다. */
        fun maxLongEdge(tier: Int): Int = when (tier) {
            1 -> 1280
            2 -> 854
            else -> Int.MAX_VALUE
        }

        fun tierName(tier: Int): String = when (tier) {
            1 -> "720p"
            2 -> "480p"
            else -> "1080p"
        }
    }
}

/** 카메라 자동 노출이 쓸 fps 범위 고르기. */
object CameraFps {
    const val TARGET = 30

    /** 기기가 30~30 고정을 지원하면 true. 아니면 범위를 정하지 않고 기기 기본값을 둔다. */
    fun supportsFixed(ranges: List<Pair<Int, Int>>): Boolean =
        ranges.any { it.first == TARGET && it.second == TARGET }
}
