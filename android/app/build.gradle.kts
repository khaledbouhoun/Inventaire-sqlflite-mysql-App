import java.util.Base64

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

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

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
    if (releaseBuild && (apiKey.isEmpty() || apiKey == "your-api-key-here")) {
        throw GradleException(
            "API_KEY is missing: release builds must be made with " +
                "`flutter build apk --release --dart-define-from-file=env.json` " +
                "(or scripts/build_release.ps1 / scripts/build_release.sh). " +
                "Copy env.example.json to env.json and set API_KEY."
        )
    }
}
