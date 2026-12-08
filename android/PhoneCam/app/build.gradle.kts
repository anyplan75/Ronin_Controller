plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.anyplan75.phonecam"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.anyplan75.phonecam"
        minSdk = 26
        targetSdk = 35
        versionCode = 2
        versionName = "1.1"
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // 배포용 서명은 맥미니 로컬 keystore로만. 비밀키는 저장소에 넣지 않음.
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

// 플랫폼 Camera2·BLE·NSD만 사용(외부 SDK 최소화). NDI .so는 선택 jniLibs.
