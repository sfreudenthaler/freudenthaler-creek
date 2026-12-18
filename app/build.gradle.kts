plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.sfreudenthaler.creek"
    compileSdk = 37

    defaultConfig {
        applicationId = "com.sfreudenthaler.creek"
        minSdk = 25 // Fire OS 6+ (Fire TV Stick 4K 1st gen, 2018)
        targetSdk = 34
        versionCode = 8
        versionName = "1.4.1"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            // ponytail: sideload-only, so release is signed with the debug key. Add a real keystore if this ever ships to a store.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true // java.time on Fire OS 6 (API 25); it's built in from API 26
    }

    buildFeatures { compose = true }

    // The shared fixtures both apps must parse alike (see fixtures/README.md). Unit tests only, never the APK.
    sourceSets.getByName("test").resources.directories.add(rootProject.file("fixtures").path)
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")

    val media3 = "1.11.1"
    val coil = "3.6.3"

    implementation(platform("androidx.compose:compose-bom:2026.09.00"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.tv:tv-material:1.1.0")
    implementation("androidx.activity:activity-compose:1.13.0")

    implementation("androidx.media3:media3-exoplayer:$media3")
    implementation("androidx.media3:media3-exoplayer-hls:$media3")
    implementation("androidx.media3:media3-datasource-okhttp:$media3")
    implementation("androidx.media3:media3-ui:$media3")

    implementation("com.squareup.okhttp3:okhttp:5.5.1")
    implementation("io.coil-kt.coil3:coil-compose:$coil")
    implementation("io.coil-kt.coil3:coil-network-okhttp:$coil")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20260814") // real org.json; android.jar only has stubs
    testImplementation("net.sf.kxml:kxml2:2.3.0") // XmlPullParser impl for JVM tests
}
