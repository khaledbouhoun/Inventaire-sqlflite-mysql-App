import java.io.FileInputStream
import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// Release signing: the PERMANENT release key, never the debug key.
// Read from android/key.properties (git-ignored) or from environment
// variables (CI). The keystore itself lives OUTSIDE the repository.
// See docs/RELEASE_SIGNING.md.
//   storeFile=/absolute/path/to/inventaire-release.jks
//   storePassword=...
//   keyAlias=inventaire-release
//   keyPassword=...
// ---------------------------------------------------------------------------
val keyProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.isFile) FileInputStream(f).use { load(it) }
}
fun signingValue(property: String, env: String): String? =
    (keyProperties.getProperty(property) ?: System.getenv(env))?.trim()?.takeIf { it.isNotEmpty() }

val releaseStoreFile = signingValue("storeFile", "ANDROID_KEYSTORE_PATH")
val releaseStorePassword = signingValue("storePassword", "ANDROID_KEYSTORE_PASSWORD")
val releaseKeyAlias = signingValue("keyAlias", "ANDROID_KEY_ALIAS")
val releaseKeyPassword = signingValue("keyPassword", "ANDROID_KEY_PASSWORD")
val releaseSigningConfigured = listOf(releaseStoreFile, releaseStorePassword, releaseKeyAlias, releaseKeyPassword).all { it != null } &&
    file(releaseStoreFile!!).isFile

android {
    namespace = "com.example.invontaire_local"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.invontaire_local"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseSigningConfigured) {
            create("release") {
                storeFile = file(releaseStoreFile!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // No fallback to the debug key: without the release key the
            // release build stops (see the check at the end of this file).
            signingConfig = if (releaseSigningConfigured) signingConfigs.getByName("release") else null
        }
    }
}

flutter {
    source = "../.."
}

// ---------------------------------------------------------------------------
// Refuse to produce a release APK/AAB without API_KEY.
// A plain `flutter build apk` (without --dart-define-from-file=env.json) used
// to build an app whose every request was rejected with HTTP 401.
// Build with scripts/build_release.ps1 (Windows) or scripts/build_release.sh.
// ---------------------------------------------------------------------------
val dartDefines: Map<String, String> =
    (project.findProperty("dart-defines") as String?)
        ?.split(",")
        ?.mapNotNull { encoded ->
            runCatching { String(Base64.getDecoder().decode(encoded), Charsets.UTF_8) }.getOrNull()
        }
        ?.mapNotNull { entry ->
            val i = entry.indexOf('=')
            if (i > 0) entry.substring(0, i) to entry.substring(i + 1) else null
        }
        ?.toMap()
        ?: emptyMap()

gradle.taskGraph.whenReady {
    val releaseBuild = allTasks.any { task ->
        task.project == project &&
            (task.name.startsWith("assemble") || task.name.startsWith("bundle")) &&
            task.name.endsWith("Release")
    }
    val apiKey = dartDefines["API_KEY"].orEmpty().trim()
    if (releaseBuild && !releaseSigningConfigured) {
        throw GradleException(
            "Release signing key not configured: create android/key.properties (git-ignored) " +
                "or set ANDROID_KEYSTORE_PATH / ANDROID_KEYSTORE_PASSWORD / ANDROID_KEY_ALIAS / " +
                "ANDROID_KEY_PASSWORD. Release APKs are never signed with the debug key. " +
                "See docs/RELEASE_SIGNING.md."
        )
    }
    if (releaseBuild && (apiKey.isEmpty() || apiKey == "your-api-key-here")) {
        throw GradleException(
            "API_KEY is missing: release builds must be made with " +
                "`flutter build apk --release --dart-define-from-file=env.json` " +
                "(or scripts/build_release.ps1 / scripts/build_release.sh). " +
                "Copy env.example.json to env.json and set API_KEY."
        )
    }
}
