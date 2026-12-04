plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// The permanent applicationId is decided before the first public release.
// Override with -Ptakomic.applicationId=... ; the Kotlin namespace stays app.takomic.
val appId = (findProperty("takomic.applicationId") as String?) ?: "io.github.sosakubito_cyber.takomic"

// Release signing comes from the environment only (injected at build time, never stored in git).
val ksPath: String? = System.getenv("TAKOMIC_KEYSTORE")

android {
    namespace = "app.takomic"
    // Compose BOM 2026.12.00 (Compose 1.13) requires compileSdk 37.1 or later; 37.2 is the
    // current stable minor platform. targetSdk stays 36 (see docs/android_app.md).
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = appId
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "1.0.0"
    }

    signingConfigs {
        if (ksPath != null) {
            create("release") {
                storeFile = file(ksPath)
                storePassword = System.getenv("TAKOMIC_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("TAKOMIC_KEY_ALIAS") ?: "takomic"
                keyPassword = System.getenv("TAKOMIC_KEY_PASSWORD") ?: System.getenv("TAKOMIC_KEYSTORE_PASSWORD")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            if (ksPath != null) signingConfig = signingConfigs.getByName("release")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    packaging {
        resources.excludes += setOf("META-INF/*.kotlin_module", "META-INF/versions/**")
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2026.12.00")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended:1.7.8")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.core:core-ktx:1.19.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")

    // TLS 1.3 WebSocket with our own certificate pinning; Conscrypt brings TLS 1.3 to Android 8/9.
    implementation("com.squareup.okhttp3:okhttp:5.5.1")
    implementation("org.conscrypt:conscrypt-android:2.5.3")

    // QR codes: CameraX frames decoded with ZXing (no Google Play services needed).
    implementation("androidx.camera:camera-camera2:1.7.0")
    implementation("androidx.camera:camera-lifecycle:1.7.0")
    implementation("androidx.camera:camera-view:1.7.0")
    implementation("com.google.zxing:core:3.5.4")
}
