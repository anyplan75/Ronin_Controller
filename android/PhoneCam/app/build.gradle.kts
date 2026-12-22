import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.anyplan75.phonecam"
    compileSdk = 35
    // 맥미니에 설치된 NDK와 맞춤(AGP 기본 27과 불일치 방지)
    ndkVersion = "26.1.10909125"

    defaultConfig {
        applicationId = "com.anyplan75.phonecam"
        minSdk = 26
        targetSdk = 35
        versionCode = 114
        versionName = "3.93"
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
        // 시그널링 주소는 local.properties 또는 -P 만. 소스에 값을 적지 않음.
        val localProps = Properties()
        val localFile = rootProject.file("local.properties")
        if (localFile.exists()) localFile.inputStream().use { localProps.load(it) }
        val signalingUrl = (
            (project.findProperty("intercom.signaling.url") as? String)
                ?: localProps.getProperty("intercom.signaling.url")
                ?: ""
        ).trim().trimEnd('/')
        buildConfigField("String", "INTERCOM_SIGNALING_URL", "\"${signalingUrl.replace("\"", "\\\"")}\"")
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

    buildFeatures {
        buildConfig = true
    }

    packaging {
        jniLibs {
            // libndi.so 는 Vendor에서 jniLibs로 복사 · 재배포 라이선스 준수
            keepDebugSymbols += listOf("**/libndi.so", "**/libphonecam_ndi.so")
        }
    }
}

dependencies {
    // 피사체 추적: Face ACCURATE + Pose Lite(STREAM) 폴백
    implementation("com.google.mlkit:face-detection:16.1.7")
    implementation("com.google.mlkit:pose-detection:18.0.0-beta5")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
}

// NDI SDK: android/Vendor/NDI (gitignore). Desktop Install_NDI_SDK_v6_Android 에서 추출.
