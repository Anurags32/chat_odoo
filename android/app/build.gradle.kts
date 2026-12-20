import java.util.Base64

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.nspl_odoo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.nspl_odoo"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Keep Android firebase_messaging_installation_id_enabled strictly in sync
        // with Dart `--dart-define=USE_FCM_FID=true|false` (or `-PfcmFidEnabled=true|false`).
        // Defaults to false until Odoo backend confirms FID support.
        val fcmFidEnabled: Boolean = run {
            val gradleOverride =
                project.findProperty("fcmFidEnabled")?.toString()?.trim()?.lowercase()
            if (gradleOverride == "true" || gradleOverride == "false") {
                return@run gradleOverride.toBoolean()
            }
            val dartDefinesProp = project.findProperty("dart-defines")?.toString().orEmpty()
            if (dartDefinesProp.isNotBlank()) {
                for (entry in dartDefinesProp.split(",")) {
                    val decoded = runCatching {
                        String(Base64.getDecoder().decode(entry.trim()), Charsets.UTF_8)
                    }.getOrNull() ?: continue
                    if (decoded.startsWith("USE_FCM_FID=")) {
                        return@run decoded
                            .substringAfter("USE_FCM_FID=")
                            .trim()
                            .equals("true", ignoreCase = true)
                    }
                }
            }
            false
        }
        manifestPlaceholders["firebaseMessagingInstallationIdEnabled"] =
            fcmFidEnabled.toString()
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
