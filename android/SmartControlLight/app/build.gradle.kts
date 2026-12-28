plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.anyplan75.smartcontrollight"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.anyplan75.smartcontrollight"
        minSdk = 26
        targetSdk = 35
        versionCode = 1
        versionName = "1.0"
    }

    buildTypes {
        release {
            // 기존 안드로이드 앱들과 같은 맥미니 로컬 키로 서명합니다. 키는 저장소에 넣지 않습니다.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
    // 안드로이드에 들어 있는 org.json 은 컴퓨터에서 도는 시험에는 빈 껍데기라 진짜를 넣습니다.
    testImplementation("org.json:json:20240303")
}

tasks.withType<Test>().configureEach {
    // 두 앱이 함께 읽는 시험 자료와 가짜 보드 위치입니다.
    systemProperty("ronin.root", rootDir.parentFile.parentFile.absolutePath)
    inputs.files(fileTree(rootDir.parentFile.parentFile.resolve("test")) { include("smart_light_cases.json", "fake_s3_light.py", "fake_olimex_hub.py") })
}
