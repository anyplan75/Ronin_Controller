package com.anyplan75.smartcontrolgopro

/**
 * 아이폰 쪽 `GoProCatalog.swift`·`OsmoCatalog` 와 같은 표입니다.
 * 한쪽만 고치면 `test/test_smart_gopro.py` 가 알려 줍니다.
 */
data class GoProOption(val value: Int, val label: String)

data class GoProSettingSpec(val id: Int, val title: String, val options: List<GoProOption>)

object GoProCatalog {
    val settings = listOf(
        GoProSettingSpec(
            2, "영상 해상도",
            listOf(
                GoProOption(1, "4K"),
                GoProOption(9, "1080p"),
                GoProOption(4, "2.7K"),
                GoProOption(12, "720p"),
                GoProOption(7, "1440"),
                GoProOption(18, "4K 4:3"),
                GoProOption(24, "5K"),
                GoProOption(25, "5K 4:3"),
                GoProOption(100, "5.3K"),
                GoProOption(27, "5.3K 4:3"),
                GoProOption(31, "8K"),
                GoProOption(6, "2.7K 4:3"),
                GoProOption(37, "4K 1:1"),
                GoProOption(36, "4K 21:9"),
                GoProOption(109, "4K 9:16"),
                GoProOption(110, "1080 9:16"),
            ),
        ),
        GoProSettingSpec(
            3, "초당 프레임",
            listOf(
                GoProOption(10, "24"),
                GoProOption(9, "25"),
                GoProOption(8, "30"),
                GoProOption(6, "50"),
                GoProOption(5, "60"),
                GoProOption(2, "100"),
                GoProOption(1, "120"),
                GoProOption(13, "200"),
                GoProOption(0, "240"),
                GoProOption(3, "90"),
                GoProOption(17, "300"),
                GoProOption(16, "360"),
                GoProOption(15, "400"),
            ),
        ),
        GoProSettingSpec(
            121, "영상 렌즈",
            listOf(
                GoProOption(0, "와이드"),
                GoProOption(2, "내로우"),
                GoProOption(3, "슈퍼뷰"),
                GoProOption(4, "리니어"),
                GoProOption(7, "맥스 슈퍼뷰"),
                GoProOption(8, "리니어 + 수평"),
                GoProOption(9, "하이퍼뷰"),
                GoProOption(10, "리니어 호라이즌 락"),
                GoProOption(11, "맥스 하이퍼뷰"),
                GoProOption(12, "울트라 슈퍼뷰"),
                GoProOption(13, "울트라 와이드"),
                GoProOption(14, "울트라 리니어"),
                GoProOption(104, "울트라 하이퍼뷰"),
            ),
        ),
        GoProSettingSpec(
            135, "하이퍼스무스",
            listOf(
                GoProOption(0, "끄기"),
                GoProOption(1, "낮음"),
                GoProOption(2, "높음"),
                GoProOption(3, "부스트"),
                GoProOption(4, "자동 부스트"),
                GoProOption(100, "스탠다드"),
            ),
        ),
        GoProSettingSpec(
            108, "영상 화면비",
            listOf(
                GoProOption(0, "4:3"),
                GoProOption(1, "16:9"),
                GoProOption(3, "8:7"),
                GoProOption(4, "9:16"),
                GoProOption(5, "21:9"),
                GoProOption(6, "1:1"),
            ),
        ),
        GoProSettingSpec(
            182, "영상 비트레이트",
            listOf(
                GoProOption(0, "스탠다드"),
                GoProOption(1, "높음"),
                GoProOption(2, "최대"),
            ),
        ),
        GoProSettingSpec(
            150, "영상 수평 유지",
            listOf(
                GoProOption(0, "끄기"),
                GoProOption(2, "잠금"),
            ),
        ),
        GoProSettingSpec(
            173, "영상 성능 모드",
            listOf(
                GoProOption(0, "최대 성능"),
                GoProOption(1, "배터리 연장"),
                GoProOption(2, "삼각대·고정"),
            ),
        ),
        GoProSettingSpec(
            184, "색 프로파일",
            listOf(
                GoProOption(0, "스탠다드"),
                GoProOption(1, "HDR"),
                GoProOption(2, "로그"),
                GoProOption(101, "HLG HDR"),
            ),
        ),
        GoProSettingSpec(
            83, "GPS",
            listOf(
                GoProOption(0, "끄기"),
                GoProOption(1, "켜기"),
            ),
        ),
        GoProSettingSpec(
            167, "하인드사이트",
            listOf(
                GoProOption(4, "끄기"),
                GoProOption(2, "15초"),
                GoProOption(3, "30초"),
            ),
        ),
        GoProSettingSpec(
            175, "컨트롤 모드",
            listOf(
                GoProOption(0, "이지"),
                GoProOption(1, "프로"),
            ),
        ),
        GoProSettingSpec(
            194, "렌즈 구성",
            listOf(
                GoProOption(0, "한 렌즈"),
                GoProOption(1, "360"),
            ),
        ),
    )

    val actionModes = listOf(
        GoProOption(0x00, "슬로 모션"),
        GoProOption(0x01, "비디오"),
        GoProOption(0x02, "타임랩스"),
        GoProOption(0x05, "사진"),
        GoProOption(0x0A, "하이퍼랩스"),
        GoProOption(0x1A, "라이브 스트림"),
        GoProOption(0x23, "UVC 라이브"),
        GoProOption(0x28, "슈퍼나이트"),
        GoProOption(0x34, "피사체 추적"),
    )
}
