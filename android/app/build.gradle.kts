import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseSigning = keystorePropertiesFile.exists()
val resolvedKeystoreFile: File? =
    if (hasReleaseSigning) {
        FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
        val rawPath = keystoreProperties.getProperty("storeFile")?.trim().orEmpty()
        val storePasswordVal = keystoreProperties.getProperty("storePassword").orEmpty()
        val keyAliasVal = keystoreProperties.getProperty("keyAlias").orEmpty()
        val keyPasswordVal = keystoreProperties.getProperty("keyPassword").orEmpty()
        if (rawPath.isEmpty() ||
            storePasswordVal.isBlank() ||
            keyAliasVal.isBlank() ||
            keyPasswordVal.isBlank()
        ) {
            throw org.gradle.api.GradleException(
                "android/key.properties is incomplete; storeFile, storePassword, keyAlias, and keyPassword are required.",
            )
        }
        val f = File(rawPath)
        val resolved = if (f.isAbsolute) f else rootProject.file(rawPath)
        if (!resolved.exists()) {
            throw org.gradle.api.GradleException(
                "Keystore file referenced by android/key.properties does not exist: ${resolved.path}",
            )
        }
        resolved
    } else {
        null
    }

android {
    namespace = "io.github.hisame1119.ytm_lyrics"
    // The Cast plugin needs 37.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    defaultConfig {
        applicationId = "io.github.hisame1119.ytm_lyrics"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = resolvedKeystoreFile
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (hasReleaseSigning) {
                    signingConfigs.getByName("release")
                } else {
                    signingConfigs.getByName("debug")
                }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
