import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.anyplan75.ndimobilecontrol"
    compileSdk = 35
    ndkVersion = "26.1.10909125"

    defaultConfig {
        applicationId = "com.anyplan75.ndimobilecontrol"
        minSdk = 26
        targetSdk = 35
        versionCode = 102
        versionName = "3.81"
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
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
            keepDebugSymbols += listOf("**/libndi.so", "**/libndimobilecontrol_ndi.so")
        }
    }
}

dependencies {
    // NDI Find/Recv JNI · TCP 클라이언트. 카메라·BLE는 PhoneCam.
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
}
