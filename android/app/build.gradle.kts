import java.util.Properties

plugins {
    id("com.android.application")
// The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing key: taken from environment variables (CI) or from
// android/key.properties (gitignored). See docs/ANDROID_SIGNING.md.
val keyProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.isFile) file.inputStream().use { load(it) }
}

val releaseKey = mapOf(
    "storeFile" to "ANDROID_KEYSTORE_PATH",
    "storePassword" to "ANDROID_KEYSTORE_PASSWORD",
    "keyAlias" to "ANDROID_KEY_ALIAS",
    "keyPassword" to "ANDROID_KEY_PASSWORD",
).mapValues { (property, env) ->
    System.getenv(env)?.ifBlank { null }
        ?: keyProperties.getProperty(property)?.ifBlank { null }
}

val hasReleaseKey = releaseKey.values.all { it != null }

// A half-configured key must not silently fall back to the debug key.
require(hasReleaseKey || releaseKey.values.all { it == null }) {
    "Incomplete Android release signing config, missing: " +
        releaseKey.filterValues { it == null }.keys.joinToString()
}

android {
    namespace = "com.rumbledev.rumble"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "27.1.12297006"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        compilerOptions {
            jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.rumbledev.rumble"
        // Minimum SDK 26 for AAudio support
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Restrict to 64-bit architectures supported by native dependencies
        ndk {
            abiFilters.addAll(listOf("arm64-v8a", "x86_64"))
        }
    }

    packaging {
        jniLibs {
            // Native libs (libmpv, rust lib) are loaded from the extracted
            // files; AGP 9 wants this here instead of
            // android:extractNativeLibs in the manifest.
            useLegacyPackaging = true
        }
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                storeFile = file(releaseKey.getValue("storeFile")!!)
                storePassword = releaseKey.getValue("storePassword")
                keyAlias = releaseKey.getValue("keyAlias")
                keyPassword = releaseKey.getValue("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Without a release key, sign with this machine's debug key so
            // `flutter run --release` works. Never publish such an APK: Android
            // cannot update an app with one signed by a different key.
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
    }
}

flutter {
    source = "../.."
}
