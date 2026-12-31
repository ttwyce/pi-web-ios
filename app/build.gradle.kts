plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}
android {
    namespace = "io.github.agegr.piweb"
    compileSdk = 35
    defaultConfig {
        applicationId = "io.github.agegr.piweb"
        minSdk = 29
        targetSdk = 35
        versionCode = 12
        versionName = "0.9.0"
        ndk { abiFilters += "arm64-v8a" }
    }
    // The key of the releases (scripts/new-key.sh), which only the release workflow has.
    val key = System.getenv("SIGNING_KEY_FILE")
    if (key != null) signingConfigs.create("release") {
        storeFile = file(key)
        storeType = "PKCS12"
        storePassword = System.getenv("SIGNING_PASSWORD")
        keyAlias = "pi-web"
        keyPassword = storePassword
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName(if (key != null) "release" else "debug")
        }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    // Compressed in the APK: a smaller download, unpacked at install.
    packaging { jniLibs { useLegacyPackaging = true } }
}
dependencies {
    implementation("androidx.activity:activity-ktx:1.9.3")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.webkit:webkit:1.12.1")
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
