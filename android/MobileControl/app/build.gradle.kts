plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.anyplan75.ndimobilecontrol"
    compileSdk = 35
    ndkVersion = "26.1.10909125"

    buildFeatures {
        buildConfig = true
    }

    flavorDimensions += "device"
    productFlavors {
        create("osmo") {
            dimension = "device"
            isDefault = true
        }
        create("ptz") {
            dimension = "device"
            applicationId = "com.anyplan75.ptzmobilecontrol"
            versionCode = 6
            versionName = "1.5"
        }
    }

    defaultConfig {
        applicationId = "com.anyplan75.ndimobilecontrol"
        minSdk = 26
        // 36 이상으로 올리기 전에 res/values-v35/themes.xml 설명을 볼 것(머리줄 가림).
        targetSdk = 35
        versionCode = 90
        versionName = "3.69"
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
        externalNativeBuild {
            cmake {
                cppFlags += listOf("-std=c++17", "-O2")
                arguments += listOf("-DANDROID_STL=c++_shared")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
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

    testOptions {
        // 화면을 실제로 띄워 보는 시험(MainActivityLaunchTest)에 앱 리소스가 필요하다.
        unitTests.isIncludeAndroidResources = true
    }

    packaging {
        jniLibs {
            keepDebugSymbols += listOf("**/libndi.so", "**/libndimobilecontrol_ndi.so")
        }
    }
}

dependencies {
    // NDI Find/Recv JNI · TCP 클라이언트. 카메라·BLE는 PhoneCam.
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.14.1")
    // PTZ 로컬 피사체 추적(NDI 미리보기 → Visca). Osmo flavor에는 소스 없음.
    "ptzImplementation"("com.google.mlkit:face-detection:16.1.7")
}
