import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties()
if (keyPropertiesFile.exists()) {
    keyProperties.load(FileInputStream(keyPropertiesFile))
}
val releaseStoreFilePath = keyProperties.getProperty("storeFile")?.trim()
// Relative to the folder key.properties sits in (android/), where the keystore
// is kept; android/app/ is tried after it for the Flutter docs' layout. Plain
// file(it) only looked in android/app/, so the keystore was never found and
// release builds came out unsigned without a word.
val releaseStoreFile = releaseStoreFilePath?.let { path ->
    listOf(rootProject.file(path), file(path)).firstOrNull { it.exists() }
        ?: rootProject.file(path)
}
val hasReleaseSigning =
    !keyProperties.getProperty("keyAlias").isNullOrBlank() &&
    !keyProperties.getProperty("keyPassword").isNullOrBlank() &&
    !keyProperties.getProperty("storePassword").isNullOrBlank() &&
    releaseStoreFile?.exists() == true

android {
    namespace = "com.cybrosys.mobobarcode"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.cybrosys.mobobarcode"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
                storeFile = releaseStoreFile
                storePassword = keyProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

// A release build without the upload key is refused instead of producing an
// APK/AAB that cannot be installed or uploaded.
gradle.taskGraph.whenReady {
    val buildsRelease = allTasks.any {
        it.project == project &&
            (it.name.startsWith("assembleRelease") || it.name.startsWith("bundleRelease"))
    }
    if (buildsRelease && !hasReleaseSigning) {
        throw GradleException(
            "Release signing is not configured: android/key.properties needs " +
                "storePassword, keyPassword, keyAlias and a storeFile that exists " +
                "(looked for ${releaseStoreFile?.path ?: "<no storeFile>"}).",
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}
