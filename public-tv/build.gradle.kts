plugins {
    id("com.android.application") version "8.7.3"
    id("org.jetbrains.kotlin.android") version "2.0.21"
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21"
}

// Credentials only travel via the separately hosted, authenticated phone client.
// With no provisioned origin the local QR only offers a sample clip.
val connectOrigin = providers.gradleProperty("cueConnectOrigin")
    .orElse(providers.environmentVariable("CUE_CONNECT_ORIGIN")).getOrElse("").trimEnd('/')
require(connectOrigin.isEmpty() ||
    Regex("""https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?""").matches(connectOrigin)) {
    "Set a dedicated HTTPS origin for Cue Connect, without a path or credentials."
}

android {
    namespace = "me.cuetv.player"
    compileSdk = 35
    defaultConfig {
        applicationId = "me.cuetv.player"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        minSdk = 23
        targetSdk = 35
        versionCode = 8
        versionName = "0.5.0"
        buildConfigField("String", "CONNECT_ORIGIN", "\"$connectOrigin\"")
    }
    buildFeatures { compose = true; buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
kotlin { jvmToolchain(17) }

dependencies {
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.google.code.gson:gson:2.10.1")
    implementation("com.google.zxing:core:3.5.3")
    implementation(platform("androidx.compose:compose-bom:2025.05.00"))
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.media3:media3-exoplayer:1.6.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.6.1")
    implementation("androidx.media3:media3-ui:1.6.1")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test:core-ktx:1.6.1")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test.uiautomator:uiautomator:2.3.0")
}

// Bundle the phone form crypto locally. No third-party scripts at pairing time.
val phoneJs by configurations.creating { isTransitive = false }
dependencies { add(phoneJs.name, "org.webjars.npm:sjcl:1.0.8") }
val bundlePhone by tasks.registering(Sync::class) {
    from({ zipTree(phoneJs.singleFile) }) {
        include("**/1.0.8/sjcl.js", "**/1.0.8/LICENSE.txt", "**/1.0.8/LICENSE")
        eachFile { path = name }
        includeEmptyDirs = false
    }
    into(layout.buildDirectory.dir("phone"))
    doLast { check(destinationDir.resolve("sjcl.js").isFile) }
}
android.sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("phone"))
tasks.named("preBuild") { dependsOn(bundlePhone) }
